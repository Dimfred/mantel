# server

Source: `Sources/mantel/Server/`
Tests: `Tests/MantelCoreTests/Server/`

## Responsibility

Receive raw command bytes from clients, decode, hand `Command` to a `@Sendable` handler.

## Key types / interfaces

- `FifoServer(fifoPath:commandHandler:)`: `start()` (unlink + `mkfifo 0666`, throws `FifoError`), `stop()` (unlink, only if the path is still our FIFO)
- One `O_RDWR | O_NONBLOCK` fd for the whole lifetime; read + vnode dispatch sources on one serial queue, which guards all state
- `CommandSplitter`: byte stream → one chunk per JSON object, broken input comes out as its own chunk so decoding logs it

## Decisions

- FIFO only, no socket: clients are shell scripts, `echo … > fifo` is the simplest client; unused `SocketServer` deleted (T015)
- Own writer end (`O_RDWR`) → never EOF, no reopen gap that loses writes (T010)
- Splitter assumes flat commands: `{` outside a string starts a new command (recovery after a truncated one)
- Single instance: a non-blocking open for writing succeeds → somebody reads the FIFO → `alreadyRunning` (T011)
- Handler is called off-main; the app hops to main before touching `WindowManager`

## Known gaps

- Writes > `PIPE_BUF` (512 bytes) from parallel clients can interleave → both commands logged as invalid and skipped
