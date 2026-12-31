import Testing

@Suite struct DataLineTests {
    @Test func aLineHasEachMetricAndOneHexByteForEachCore() {
        let line = DataLine(cpu: .init(total: 12.34, cores: [0, 50.4, 100]), gpu: 7, mem: 21.456, memTotal: 64,
                            superFlags: [true, false, false])
        #expect(line.text == #"{"cpu":12.3,"gpu":7.0,"mem":21.46,"mem_total":64.00,"cores":"003264","super":"010000"}"#)
    }

    @Test func anUnknownValueHasNoKey() {
        let line = DataLine(cpu: nil, gpu: nil, mem: nil, memTotal: 64, superFlags: [true])
        #expect(line.text == #"{"mem_total":64.00}"#)
    }

    @Test func aMacWithNoClusterTypesHasNoSuperKey() {
        let line = DataLine(cpu: .init(total: 1, cores: [1, 2]), gpu: nil, mem: nil, memTotal: 8, superFlags: [])
        #expect(line.text == #"{"cpu":1.0,"mem_total":8.00,"cores":"0102"}"#)
    }

    @Test func theSuperBytesHaveTheSameCountAsTheCores() {
        let short = DataLine(cpu: .init(total: 1, cores: [1, 2]), gpu: nil, mem: nil, memTotal: 8, superFlags: [true])
        #expect(short.text.hasSuffix(#""super":"0100"}"#))
        let long = DataLine(cpu: .init(total: 1, cores: [1]), gpu: nil, mem: nil, memTotal: 8, superFlags: [true, true])
        #expect(long.text.hasSuffix(#""super":"01"}"#))
    }
}
