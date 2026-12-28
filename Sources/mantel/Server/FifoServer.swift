import Foundation

public enum FifoError: Error, Equatable {
    case createFailed(errno: Int32)
    case openFailed(errno: Int32)
    case alreadyRunning
}

/// Reads JSON commands from a named pipe (FIFO) and dispatches them to the handler.
/// Mutable state is only touched on `queue`, the handler runs there too.
public final class FifoServer: @unchecked Sendable {
    private let fifoPath: String
    private let commandHandler: @Sendable (Command) -> Void
    private let queue = DispatchQueue(label: "com.dimfred.mantel.fifo", qos: .userInitiated)

    private var fileDescriptor: Int32?
    private var sources: [any DispatchSourceProtocol] = []
    private var splitter = CommandSplitter()

    public init(fifoPath: String, commandHandler: @escaping @Sendable (Command) -> Void) {
        self.fifoPath = fifoPath
        self.commandHandler = commandHandler
    }

    // The last reference can be dropped by an event handler on `queue`, `queue.sync` would deadlock there.
    deinit {
        close()
    }

    /// Create FIFO and start reading. Throws `alreadyRunning` when another process reads it.
    public func start() throws {
        try queue.sync { try listen() }
    }

    public func stop() {
        queue.sync { close() }
    }

    private func listen() throws {
        guard !Self.hasReader(fifoPath) else {
            throw FifoError.alreadyRunning
        }

        unlink(fifoPath)
        guard mkfifo(fifoPath, 0o666) == 0 else {
            throw FifoError.createFailed(errno: errno)
        }

        // O_RDWR: our own writer end keeps the FIFO open between clients. Reopening per client
        // loses writes that land between EOF and close().
        let descriptor = open(fifoPath, O_RDWR | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw FifoError.openFailed(errno: errno)
        }
        let watchDescriptor = fcntl(descriptor, F_DUPFD_CLOEXEC, 0)
        guard watchDescriptor >= 0 else {
            let code = errno
            Darwin.close(descriptor)
            throw FifoError.openFailed(errno: code)
        }

        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        reader.setEventHandler { [weak self] in self?.readAvailable() }
        reader.setCancelHandler { Darwin.close(descriptor) }

        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: watchDescriptor, eventMask: [.delete, .rename], queue: queue)
        watcher.setEventHandler { [weak self] in self?.recreate() }
        watcher.setCancelHandler { Darwin.close(watchDescriptor) }

        fileDescriptor = descriptor
        splitter = CommandSplitter()
        sources = [reader, watcher]
        reader.activate()
        watcher.activate()
        logger.info("Listening on \(self.fifoPath, privacy: .public)")
    }

    private func readAvailable() {
        guard let fileDescriptor else { return }
        var buffer = [UInt8](repeating: 0, count: 65536)

        while true {
            let count = read(fileDescriptor, &buffer, buffer.count)
            if count > 0 {
                for chunk in splitter.split(Data(buffer[..<count])) {
                    dispatch(chunk)
                }
                continue
            }
            if count < 0, errno == EINTR {
                continue
            }
            if count < 0, errno != EAGAIN {
                logger.error("Failed to read FIFO: errno \(errno)")
            }
            return
        }
    }

    private func dispatch(_ chunk: Data) {
        let command: Command
        do {
            command = try JSONDecoder().decode(Command.self, from: chunk)
        } catch {
            logger.error("Failed to decode: \(error)")
            return
        }
        commandHandler(command)
    }

    private func recreate() {
        logger.notice("FIFO deleted, recreating \(self.fifoPath, privacy: .public)")
        readAvailable()
        close()
        do {
            try listen()
        } catch {
            logger.error("Failed to recreate FIFO: \(error)")
        }
    }

    private func close() {
        guard let fileDescriptor else { return }
        if Self.isSameFile(fileDescriptor, fifoPath) {
            unlink(fifoPath)
        }
        for source in sources {
            source.cancel()
        }
        sources = []
        self.fileDescriptor = nil
    }

    /// A non-blocking open for writing only succeeds on a FIFO while someone reads it.
    private static func hasReader(_ path: String) -> Bool {
        let descriptor = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { Darwin.close(descriptor) }

        var info = stat()
        return fstat(descriptor, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
    }

    private static func isSameFile(_ descriptor: Int32, _ path: String) -> Bool {
        var opened = stat()
        var current = stat()
        guard fstat(descriptor, &opened) == 0, lstat(path, &current) == 0 else { return false }
        return opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }
}
