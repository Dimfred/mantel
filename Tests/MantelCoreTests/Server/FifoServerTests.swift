import Foundation
import Testing

@testable import MantelCore

@Suite("FifoServer")
struct FifoServerTests {
    let path = FileManager.default.temporaryDirectory
        .appendingPathComponent("mantel-test-\(UUID().uuidString).fifo").path

    func makeServer() -> (FifoServer, AsyncStream<Command>) {
        let (stream, continuation) = AsyncStream<Command>.makeStream()
        let server = FifoServer(fifoPath: path) { command in
            continuation.yield(command)
        }
        return (server, stream)
    }

    func write(_ payload: String) async throws {
        let target = path
        try await Task.detached {
            let handle = try #require(FileHandle(forWritingAtPath: target))
            // A lost reader must fail the test with EPIPE, not kill the test runner with SIGPIPE.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            try handle.write(contentsOf: Data(payload.utf8))
            try handle.close()
        }.value
    }

    func next(_ iterator: inout AsyncStream<Command>.Iterator) async -> Command? {
        await iterator.next()
    }

    func identifier(of command: Command?) -> String? {
        switch command {
        case .hide(let c), .show(let c), .toggle(let c), .remove(let c): c.identifier
        case .add(let c): c.identifier
        case .clear, nil: nil
        }
    }

    @Test func startCreatesFifo() throws {
        let (server, _) = makeServer()
        try server.start()
        defer { server.stop() }

        #expect(isFifo(path))
    }

    @Test(.timeLimit(.minutes(1))) func dispatchesWrittenCommand() async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()

        try await write(#"{"action":"hide","identifier":"preview"}"#)

        let command = await next(&iterator)
        guard case .hide(let hide) = command else {
            Issue.record("Expected hide, got \(String(describing: command))")
            return
        }
        #expect(hide.identifier == "preview")
    }

    @Test(.timeLimit(.minutes(1))) func dispatchesSequentialWritesInOrder() async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()

        var received: [String?] = []
        for id in ["a", "b", "c"] {
            try await write(#"{"action":"show","identifier":"\#(id)"}"#)
            received.append(identifier(of: await next(&iterator)))
        }

        #expect(received == ["a", "b", "c"])
    }

    @Test(.timeLimit(.minutes(1))) func invalidJsonIsSkippedAndServerKeepsReading() async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()

        try await write("not json")
        try await write(#"{"action":"clear"}"#)

        let command = await next(&iterator)
        guard case .clear = command else {
            Issue.record("Expected clear, got \(String(describing: command))")
            return
        }
    }

    @Test(.timeLimit(.minutes(1))) func burstFromParallelWritersLosesNothing() async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()
        let writers = 5
        let perWriter = 10

        try await withThrowingTaskGroup(of: Void.self) { group in
            for writer in 0..<writers {
                group.addTask {
                    for index in 0..<perWriter {
                        try await write(#"{"action":"show","identifier":"\#(writer)-\#(index)"}"#)
                    }
                }
            }
            try await group.waitForAll()
        }

        var received: [String] = []
        for _ in 0..<(writers * perWriter) {
            received.append(try #require(identifier(of: await next(&iterator))))
        }
        for writer in 0..<writers {
            let own = received.filter { $0.hasPrefix("\(writer)-") }
            #expect(own == (0..<perWriter).map { "\(writer)-\($0)" })
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["", "\n"])
    func dispatchesEveryCommandOfOneWrite(separator: String) async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()

        let commands = ["a", "b"].map { #"{"action":"show","identifier":"\#($0)"}"# }
        try await write(commands.joined(separator: separator))

        #expect(identifier(of: await next(&iterator)) == "a")
        #expect(identifier(of: await next(&iterator)) == "b")
    }

    @Test(.timeLimit(.minutes(1))) func recreatesDeletedFifo() async throws {
        let (server, stream) = makeServer()
        try server.start()
        defer { server.stop() }
        var iterator = stream.makeAsyncIterator()

        #expect(unlink(path) == 0)
        try #require(try await eventually { isFifo(path) })
        try await write(#"{"action":"show","identifier":"after"}"#)

        #expect(identifier(of: await next(&iterator)) == "after")
    }

    @Test func stopReleasesReader() async throws {
        var server: FifoServer? = makeServer().0
        weak let released = server
        try server?.start()

        server?.stop()
        server = nil

        #expect(try await eventually { released == nil })
    }

    @Test func secondServerLeavesRunningOneAlone() async throws {
        let (first, _) = makeServer()
        let (second, _) = makeServer()
        try first.start()
        defer { first.stop() }

        #expect(throws: FifoError.alreadyRunning) {
            try second.start()
        }
        second.stop()

        #expect(isFifo(path))
    }

    @Test func startReplacesStaleFifo() throws {
        #expect(mkfifo(path, 0o666) == 0)
        let (server, _) = makeServer()

        try server.start()
        server.stop()

        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func startReplacesStaleFileAtPath() throws {
        #expect(FileManager.default.createFile(atPath: path, contents: Data("stale".utf8)))
        let (server, _) = makeServer()

        try server.start()
        defer { server.stop() }

        #expect(isFifo(path))
    }

    @Test func stopRemovesFifo() throws {
        let (server, _) = makeServer()
        try server.start()

        server.stop()

        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func startInMissingDirectoryThrows() {
        let server = FifoServer(fifoPath: "/nonexistent-\(UUID().uuidString)/mantel.fifo") { _ in }

        #expect(throws: FifoError.createFailed(errno: ENOENT)) {
            try server.start()
        }
    }
}

private func eventually(_ condition: () -> Bool) async throws -> Bool {
    for _ in 0..<200 {
        if condition() {
            return true
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private func isFifo(_ path: String) -> Bool {
    var info = stat()
    guard stat(path, &info) == 0 else { return false }
    return (info.st_mode & S_IFMT) == S_IFIFO
}
