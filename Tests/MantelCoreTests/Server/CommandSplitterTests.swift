import Foundation
import Testing

@testable import MantelCore

@Suite("CommandSplitter")
struct CommandSplitterTests {
    func split(_ inputs: String...) -> [String] {
        var splitter = CommandSplitter()
        return inputs.flatMap { splitter.split(Data($0.utf8)) }.map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func splitsAdjacentObjects() {
        #expect(split(#"{"a":1}{"b":2}"#) == [#"{"a":1}"#, #"{"b":2}"#])
    }

    @Test func ignoresNewlinesAndSpacesBetweenObjects() {
        #expect(split("{\"a\":1}\n \n{\"b\":2}\n") == [#"{"a":1}"#, #"{"b":2}"#])
    }

    @Test func keepsPrettyPrintedObjectWhole() {
        let pretty = "{\n  \"a\": 1,\n  \"b\": 2\n}"

        #expect(split(pretty) == [pretty])
    }

    @Test func joinsObjectSplitAcrossReads() {
        #expect(split(#"{"a":"x"#, #"y"}"#) == [#"{"a":"xy"}"#])
    }

    @Test func ignoresBracesAndEscapedQuotesInStrings() {
        let command = #"{"path":"/a}{\"b\\"}"#

        #expect(split(command, #"{"b":2}"#) == [command, #"{"b":2}"#])
    }

    @Test func returnsGarbageSeparately() {
        #expect(split(#"not json{"a":1}"#) == ["not json", #"{"a":1}"#])
    }

    @Test func recoversFromMissingBrace() {
        #expect(split(#"{"a":1"#, #"{"b":2}"#) == [#"{"a":1"#, #"{"b":2}"#])
    }

    @Test func recoversFromUnterminatedStringAtNewline() {
        #expect(split("{\"a\":\"x\n", #"{"b":2}"#) == [#"{"a":"x"#, #"{"b":2}"#])
    }

    @Test func dropsOversizedCommand() {
        let oversized = #"{"a":""# + String(repeating: "x", count: CommandSplitter.maxCommandBytes)

        #expect(split(oversized, "\n", #"{"b":2}"#).last == #"{"b":2}"#)
    }
}
