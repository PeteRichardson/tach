import Foundation
import IOKit
import IOKit.serial

/// The USB identity of the device (device/src/link.rs). 16c0:27dd is a test pair that other
/// devices can also use, so the product name must match too.
enum TachPort {
    private static let vendor = 0x16C0, product = 0x27DD, name = "tach device"

    static var serialPorts: CFDictionary { IOServiceMatching(kIOSerialBSDServiceValue) }

    /// The path of a connected device, or nil.
    static func find() -> String? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, serialPorts, &services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        return paths(services).first
    }

    /// The paths of the Tach devices in `services`. This reads the iterator to its end, which
    /// IOKit also needs before it sends the next notification.
    static func paths(_ services: io_iterator_t) -> [String] {
        var found: [String] = []
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            // The USB properties are on a parent of the serial port.
            func property(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, nil,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            if property("idVendor") as? Int == vendor, property("idProduct") as? Int == product,
               property("USB Product Name") as? String == name, let path = property(kIOCalloutDeviceKey) as? String {
                found.append(path)
            }
        }
        return found
    }

    /// Open the port in raw mode, for this process only. The DTR signal tells the device that a
    /// program is there, and the device then starts to pull.
    static func open(_ path: String) throws(POSIXError) -> Int32 {
        func fail() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw fail() }
        // Swift does not import these macros: _IO('t', 13) and _IO('t', 121).
        let TIOCEXCL: UInt = 0x2000_740D, TIOCSDTR: UInt = 0x2000_7479
        var options = termios()
        guard ioctl(fd, TIOCEXCL) == 0, tcgetattr(fd, &options) == 0 else {
            defer { close(fd) }
            throw fail()
        }
        cfmakeraw(&options)
        options.c_cflag |= tcflag_t(CLOCAL | CREAD | HUPCL)
        guard tcsetattr(fd, TCSANOW, &options) == 0, tcflush(fd, TCIOFLUSH) == 0, ioctl(fd, TIOCSDTR) == 0 else {
            defer { close(fd) }
            throw fail()
        }
        return fd
    }
}
