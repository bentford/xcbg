import Darwin
import Foundation

/// Runs a command in its own process group with stdout and stderr merged into one pipe,
/// and stdin from /dev/null.
///
/// Foundation's `Process` can't start a new process group, and without one, stopping
/// xcb would leave xcodebuild, xcbeautify or `log stream` running. Here `stop()` signals
/// the whole group, the way Ctrl+C does in a terminal.
public final class ChildProcess: @unchecked Sendable {
    public private(set) var pid: pid_t = 0
    private let lock = NSLock()
    private var exited = false
    private var readSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "xcbg.child-process")

    public init() {}

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return pid != 0 && !exited
    }

    /// Starts the process. `onOutput` gets each chunk of output and `onExit` the exit status
    /// (128 + signal number if it was killed), both on the main queue. `onExit` comes after
    /// the last `onOutput`.
    public func start(
        executable: String,
        arguments: [String],
        directory: String,
        environment: [String: String],
        onOutput: @escaping @Sendable (Data) -> Void,
        onExit: @escaping @Sendable (Int32) -> Void
    ) throws {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { throw ChildProcessError.pipe(errno) }
        let (readFD, writeFD) = (fds[0], fds[1])

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeFD, 1)
        posix_spawn_file_actions_adddup2(&actions, writeFD, 2)
        posix_spawn_file_actions_addchdir_np(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // New process group (pgid = child pid); default signal handlers and no blocked
        // signals (the spawning thread may block SIGINT); and close every
        // other descriptor, so one workspace's pipe never leaks into another's children.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var childPID: pid_t = 0
        let result = posix_spawn(&childPID, executable, &actions, &attributes, argv, envp)
        close(writeFD)
        guard result == 0 else {
            close(readFD)
            throw ChildProcessError.spawn(executable, result)
        }
        lock.lock()
        pid = childPID
        lock.unlock()

        let done = DispatchGroup()

        done.enter()
        let source = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: queue)
        source.setEventHandler { [weak source] in
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = read(readFD, &buffer, buffer.count)
            if count > 0 {
                let data = Data(buffer[0..<count])
                DispatchQueue.main.async { onOutput(data) }
            } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                source?.cancel()
            }
        }
        source.setCancelHandler {
            close(readFD)
            done.leave()
        }
        readSource = source
        source.resume()

        var status: Int32 = 0
        done.enter()
        Thread.detachNewThread { [weak self] in
            while waitpid(childPID, &status, 0) == -1 && errno == EINTR {}
            self?.markExited()
            // A grandchild that outlives xcb could hold the pipe open; don't wait on it forever
            self?.queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.readSource?.cancel() }
            done.leave()
        }

        done.notify(queue: .main) {
            onExit(Self.exitCode(fromWaitStatus: status))
        }
    }

    /// Interrupts the process group like Ctrl+C, then escalates to SIGTERM and SIGKILL
    /// if it's still running after a few seconds.
    public func stop() {
        let group = pid
        guard group != 0, isRunning else { return }
        Darwin.kill(-group, SIGINT)
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.isRunning else { return }
            Darwin.kill(-group, SIGTERM)
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.isRunning else { return }
                Darwin.kill(-group, SIGKILL)
            }
        }
    }

    /// Kills the process group immediately, e.g. when the app quits.
    public func forceKill() {
        let group = pid
        guard group != 0, isRunning else { return }
        Darwin.kill(-group, SIGKILL)
    }

    private func markExited() {
        lock.lock()
        exited = true
        lock.unlock()
    }

    /// Decodes a `waitpid` status: the exit code, or 128 + signal like a shell.
    public static func exitCode(fromWaitStatus status: Int32) -> Int32 {
        let signal = status & 0x7f
        if signal == 0 { return (status >> 8) & 0xff }
        return 128 + signal
    }
}

public enum ChildProcessError: LocalizedError {
    case pipe(Int32)
    case spawn(String, Int32)

    public var errorDescription: String? {
        switch self {
        case .pipe(let code): "Could not create a pipe: \(String(cString: strerror(code)))"
        case .spawn(let path, let code): "Could not run \(path): \(String(cString: strerror(code)))"
        }
    }
}
