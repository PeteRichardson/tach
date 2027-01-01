import Foundation
import Testing

@Suite struct PullReaderTests {
    @Test func aPullGivesItsNumber() {
        #expect(PullReader.pull(Data(#"{"pull":42}"#.utf8)) == 42)
    }

    @Test(arguments: ["", "garbage", #"{"pul":1}"#, #"{"pull":"1"}"#, #"{"pull":true}"#, "[1]", #"{"pull":1.5}"#,
                      #"{"pull":-1}"#])
    func aDifferentLineIsNotAPull(_ line: String) {
        #expect(PullReader.pull(Data(line.utf8)) == nil)
    }

    @Test func aPullCanArriveInParts() {
        var reader = PullReader()
        #expect(reader.newestPull(adding: Data(#"{"pul"#.utf8)) == nil)
        #expect(reader.newestPull(adding: Data("l\":7}\n{\"pull\"".utf8)) == 7)
        #expect(reader.newestPull(adding: Data(":8}\r\n".utf8)) == 8)
    }

    @Test func onlyTheNewestPullCounts() {
        var reader = PullReader()
        #expect(reader.newestPull(adding: Data("{\"pull\":1}\n{\"pull\":2}\nnoise\n".utf8)) == 2)
    }

    @Test func aLongLineOfNoiseIsDropped() {
        var reader = PullReader()
        #expect(reader.newestPull(adding: Data(repeating: 65, count: 2000)) == nil)
        #expect(reader.newestPull(adding: Data("{\"pull\":3}\n".utf8)) == 3)
    }
}

@Suite struct MemoryWindowTests {
    @Test func itKeepsTheLowAndTheHighSinceTheLastReply() {
        var window = MemoryWindow(5, at: 1)
        window.add(7, at: 2)
        window.add(6, at: 3)
        #expect((window.newest, window.lo, window.hi, window.at) == (6, 5, 7, 3))
        // The next window starts at the newest read.
        window.restart()
        #expect((window.newest, window.lo, window.hi, window.at) == (6, 6, 6, 3))
        window.add(9, at: 4)
        #expect((window.newest, window.lo, window.hi, window.at) == (9, 6, 9, 4))
    }
}

@Suite struct ReplyTests {
    private func memory() -> MemoryWindow {
        var window = MemoryWindow(60.9, at: 1)
        window.add(61.456, at: 2)
        window.add(61.234, at: 990)
        return window
    }

    /// The line that the firmware tests read (`FULL` in device/src/wire.rs), with cores.
    @Test func aFullReplyHasEachKey() {
        let reply = Reply(pull: 7, t: 1000, cpu: (.init(total: 12.34, cores: [0, 50.4, 100, 9.6]), 999),
                          gpu: (45.67, 950), mem: memory(), memTotal: 128, superFlags: [true, false, true])
        #expect(reply.text == #"{"pull":7,"v":2,"t":1000,"hz":10.0,"cpu":12.3,"tc":999,"cores":"0032640a","super":"01000100","#
            + #""gpu":45.7,"tg":950,"mem":61.23,"mem_lo":60.90,"mem_hi":61.46,"tm":990,"mem_total":128.0,"ok":true}"#)
    }

    @Test func anUnknownValueHasNoKey() {
        let reply = Reply(pull: 3, t: 0, cpu: nil, gpu: nil, mem: nil, memTotal: 8, superFlags: [true])
        #expect(reply.text == #"{"pull":3,"v":2,"t":0,"hz":10.0,"mem_total":8.0,"ok":false}"#)
    }

    @Test func theLongestReplyFitsTheDeviceBuffer() {
        let t: Int64 = 1_000_000_000_000
        let reply = Reply(pull: .max, t: t, cpu: (.init(total: 100, cores: Array(repeating: 100, count: 64)), t),
                          gpu: (100, t), mem: MemoryWindow(1023.99, at: t), memTotal: 1024,
                          superFlags: Array(repeating: true, count: 64))
        #expect(reply.text.utf8.count <= Reply.maxBytes)
    }

    @Test func theSamplerAnswersOnThisMac() async throws {
        var sampler = Sampler()
        try await Task.sleep(for: .milliseconds(200))
        let reply = sampler.reply(to: 1)
        #expect(reply.cpu?.reading.cores.count == ProcessInfo.processInfo.processorCount)
        #expect(reply.mem != nil)
    }
}
