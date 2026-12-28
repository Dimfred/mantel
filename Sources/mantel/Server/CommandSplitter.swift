import Foundation

/// Splits the FIFO byte stream into JSON objects, one chunk per command.
///
/// Commands are flat, so a `{` outside a string always starts a new command. That and
/// "no raw newline inside a JSON string" let the stream recover after a truncated command.
/// Broken input is returned as its own chunk so that decoding reports it.
struct CommandSplitter {
    static let maxCommandBytes = 65536

    private enum State {
        case between
        case object
        case string
        case escape
    }

    private var state = State.between
    private var chunk = Data()

    mutating func split(_ input: Data) -> [Data] {
        var chunks: [Data] = []
        for byte in input {
            consume(byte, into: &chunks)
            if chunk.count >= Self.maxCommandBytes {
                finish(into: &chunks)
            }
        }
        return chunks
    }

    private mutating func consume(_ byte: UInt8, into chunks: inout [Data]) {
        switch (state, byte) {
        case (.between, UInt8(ascii: "{")), (.object, UInt8(ascii: "{")):
            finish(into: &chunks)
            chunk.append(byte)
            state = .object
        case (.object, UInt8(ascii: "}")):
            chunk.append(byte)
            finish(into: &chunks)
        case (.between, UInt8(ascii: "\n")), (.string, UInt8(ascii: "\n")), (.escape, UInt8(ascii: "\n")):
            finish(into: &chunks)
        case (.between, UInt8(ascii: " ")) where chunk.isEmpty:
            return
        case (.object, UInt8(ascii: "\"")), (.escape, _):
            chunk.append(byte)
            state = .string
        case (.string, UInt8(ascii: "\"")):
            chunk.append(byte)
            state = .object
        case (.string, UInt8(ascii: "\\")):
            chunk.append(byte)
            state = .escape
        default:
            chunk.append(byte)
        }
    }

    private mutating func finish(into chunks: inout [Data]) {
        if !chunk.isEmpty {
            chunks.append(chunk)
        }
        chunk = Data()
        state = .between
    }
}
