import Foundation
import IOKit

// tachd: answers the pulls of the Tach device. Without a device it only waits for a notification
// from IOKit, and takes no samples.

func log(_ message: String) {
    let time = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                                         timeZone: .current, calendar: .current))
    FileHandle.standardError.write(Data("\(time) \(message)\n".utf8))
}

/// One open port. It owns `fd`. Open the port before you make this object: a dispatch source that
/// is released before it starts stops the process.
@MainActor
final class Connection {
    let path: String
    private let fd: Int32
    private let source: any DispatchSourceRead
    private let gapTimer = DispatchSource.makeTimerSource(queue: .main)
    private var reader = PullReader()
    private var sampler = Sampler()
    private let onEnd: (String) -> Void

    init(_ path: String, fd: Int32, onEnd: @escaping (String) -> Void) {
        self.path = path
        self.fd = fd
        self.onEnd = onEnd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { autoreleasepool { self?.receive() } }
        }
        source.setCancelHandler { Darwin.close(fd) }
        gapTimer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sampler.readMemory() }
        }
        restartGapTimer()
        source.activate()
        gapTimer.activate()
    }

    func close() {
        source.cancel()
        gapTimer.cancel()
    }

    /// The timer fires only when the pulls stop for a time. The next reply then still has the low
    /// and the high of the gap.
    private func restartGapTimer() {
        gapTimer.schedule(deadline: .now() + .milliseconds(50), repeating: .milliseconds(50), leeway: .milliseconds(10))
    }

    private func receive() {
        var bytes = [UInt8](repeating: 0, count: 1024)
        let count = read(fd, &bytes, bytes.count)
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0 else { return onEnd(count == 0 ? "end of file" : String(cString: strerror(errno))) }
        guard let pull = reader.newestPull(adding: Data(bytes[..<count])) else { return }
        restartGapTimer()
        let line = Array((sampler.reply(to: pull).text + "\n").utf8)
        // If the buffer is full, the device misses this reply and pulls again on its next frame.
        if write(fd, line, line.count) < 0, errno != EAGAIN, errno != EINTR {
            onEnd(String(cString: strerror(errno)))
        }
    }
}

/// Connects when a device appears, and disconnects when it goes away.
@MainActor
final class Daemon {
    private let notifications = IONotificationPortCreate(kIOMainPortDefault)
    private var appearedServices: io_iterator_t = 0
    private var removedServices: io_iterator_t = 0
    private var connection: Connection?
    private var retryIsSet = false
    private var lastOpenError: String?

    /// `self` must live until the process ends, because IOKit keeps a pointer to it.
    func start() {
        IONotificationPortSetDispatchQueue(notifications, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let onAppear: IOServiceMatchingCallback = { context, services in
            let daemon = Unmanaged<Daemon>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { daemon.appeared(services) }
        }
        let onRemove: IOServiceMatchingCallback = { context, services in
            let daemon = Unmanaged<Daemon>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { daemon.removed(services) }
        }
        let results = [
            IOServiceAddMatchingNotification(notifications, kIOFirstMatchNotification, TachPort.serialPorts,
                                             onAppear, context, &appearedServices),
            IOServiceAddMatchingNotification(notifications, kIOTerminatedNotification, TachPort.serialPorts,
                                             onRemove, context, &removedServices),
        ]
        guard results.allSatisfy({ $0 == KERN_SUCCESS }) else {
            log("cannot watch for USB devices: \(results)")
            exit(1)
        }
        // The first read of each iterator also finds the devices that are there now.
        removed(removedServices)
        appeared(appearedServices)
        if connection == nil, lastOpenError == nil { log("waiting for a Tach device") }
    }

    private func appeared(_ services: io_iterator_t) {
        if !TachPort.paths(services).isEmpty { connect() }
    }

    private func removed(_ services: io_iterator_t) {
        if let connection, TachPort.paths(services).contains(connection.path) { disconnect("device removed") }
    }

    private func connect() {
        guard connection == nil, let path = TachPort.find() else { return }
        do {
            connection = Connection(path, fd: try TachPort.open(path)) { [weak self] in self?.disconnect($0) }
            lastOpenError = nil
            log("connected to \(path)")
        } catch {
            // Another program can have the port. Write the same error only one time.
            let message = "cannot open \(path): \(error.localizedDescription)"
            if message != lastOpenError { log(message) }
            lastOpenError = message
            retry()
        }
    }

    private func disconnect(_ reason: String) {
        guard let connection else { return }
        connection.close()
        self.connection = nil
        log("disconnected: \(reason)")
        retry()  // for an error while the device is still there
    }

    /// Without a device, `connect` does nothing, and the retries stop.
    private func retry() {
        guard !retryIsSet else { return }
        retryIsSet = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                self.retryIsSet = false
                self.connect()
            }
        }
    }
}

let daemon = Daemon()
daemon.start()
CFRunLoopRun()
