import Darwin
import Foundation

public struct RunRequest {
    /// Runs with the same key never overlap.
    public var key: String
    /// A command line for `<shell> -lc`.
    public var command: String
    public var directory: URL
    public var environment: [String: String]
    public var timeout: TimeInterval

    public init(key: String, command: String, directory: URL, environment: [String: String], timeout: TimeInterval) {
        self.key = key
        self.command = command
        self.directory = directory
        self.environment = environment
        self.timeout = timeout
    }
}

public struct RunOutcome: Equatable {
    /// The exit status, or 128 + the signal number when the shell was killed by a signal.
    public var exitCode: Int32
    public var timedOut: Bool
    public var stdout: String
    public var stderr: String
    public var duration: TimeInterval

    public init(exitCode: Int32, timedOut: Bool, stdout: String, stderr: String, duration: TimeInterval) {
        self.exitCode = exitCode
        self.timedOut = timedOut
        self.stdout = stdout
        self.stderr = stderr
        self.duration = duration
    }
}

/// The environment a plugin run gets: `base` plus the UTILITY_TRAY_* variables.
public func runEnvironment(base: [String: String], pluginDir: URL, dataDir: URL, reason: String) -> [String: String] {
    var e = base
    e["UTILITY_TRAY"] = "1"
    e["UTILITY_TRAY_PLUGIN_DIR"] = pluginDir.path
    e["UTILITY_TRAY_DATA_DIR"] = dataDir.path
    e["UTILITY_TRAY_REASON"] = reason
    return e
}

/// Reads one pipe without blocking, keeping the first `limit` bytes and discarding the rest.
private final class PipeReader {
    let fd: Int32
    private(set) var data = Data()
    private let limit: Int
    private var source: DispatchSourceRead?
    private var closed = false

    init(fd: Int32, limit: Int, queue: DispatchQueue) {
        self.fd = fd
        self.limit = limit
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        s.setEventHandler { [weak self] in self?.drain() }
        s.setCancelHandler { [fd] in close(fd) }
        source = s
        s.resume()
    }

    /// Reads everything available now. Call only on the reader's queue.
    func drain() {
        guard !closed else { return }
        var buf = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = read(fd, &buf, buf.count)
            if n > 0 {
                let room = limit - data.count
                if room > 0 { data.append(contentsOf: buf[0..<min(n, room)]) }
            } else if n == 0 {
                finish()
                return
            } else {
                if errno == EINTR { continue }
                if errno != EAGAIN { finish() }
                return
            }
        }
    }

    /// Stops reading and closes the pipe (a background child may still hold its other end).
    func finish() {
        guard !closed else { return }
        closed = true
        source?.cancel()
        source = nil
    }
}

/// Runs commands in their own process group, with a timeout, capped output, and no overlap per key.
public final class Runner {
    private let shell: String
    private let killGrace: TimeInterval
    private let outputLimit: Int
    private let lock = NSLock()
    private var running: [String: pid_t] = [:]

    public init(shell: String = "/bin/zsh", killGrace: TimeInterval = 5, outputLimit: Int = 65_536) {
        self.shell = shell
        self.killGrace = killGrace
        self.outputLimit = outputLimit
    }

    public func isRunning(_ key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running[key] != nil
    }

    /// Asks every running command's group to stop (SIGTERM).
    public func stopAll() {
        lock.lock()
        let pids = Array(running.values)
        lock.unlock()
        for pid in pids where pid > 0 { kill(-pid, SIGTERM) }
    }

    /// Starts `r`; `completion` runs on the main queue. Returns false, and runs nothing, while a run with the
    /// same key is still going.
    @discardableResult
    public func start(_ r: RunRequest, completion: @escaping (RunOutcome) -> Void) -> Bool {
        lock.lock()
        if running[r.key] != nil {
            lock.unlock()
            return false
        }
        running[r.key] = 0
        lock.unlock()

        let began = Date()
        let queue = DispatchQueue(label: "utility-tray.run.\(r.key)")
        var outPipe: [Int32] = [-1, -1], errPipe: [Int32] = [-1, -1]
        guard pipe(&outPipe) == 0, pipe(&errPipe) == 0 else {
            finishEarly(r.key, began, completion)
            return true
        }
        let pid = spawn(r, stdoutFd: outPipe[1], stderrFd: errPipe[1])
        close(outPipe[1])
        close(errPipe[1])
        guard let pid else {
            close(outPipe[0])
            close(errPipe[0])
            finishEarly(r.key, began, completion)
            return true
        }
        lock.lock()
        running[r.key] = pid
        lock.unlock()

        let out = PipeReader(fd: outPipe[0], limit: outputLimit, queue: queue)
        let err = PipeReader(fd: errPipe[0], limit: outputLimit, queue: queue)
        var exited = false
        var timedOut = false

        queue.asyncAfter(deadline: .now() + r.timeout) { [killGrace] in
            guard !exited else { return }
            timedOut = true
            kill(-pid, SIGTERM)
            queue.asyncAfter(deadline: .now() + killGrace) { kill(-pid, SIGKILL) }
        }

        DispatchQueue.global().async { [weak self] in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            queue.async {
                exited = true
                // Give the pipes a moment to deliver what the command wrote last, then stop reading even if
                // a background child still holds them open.
                queue.asyncAfter(deadline: .now() + 0.2) {
                    out.drain()
                    err.drain()
                    out.finish()
                    err.finish()
                    let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
                    let outcome = RunOutcome(exitCode: code, timedOut: timedOut,
                                             stdout: String(decoding: out.data, as: UTF8.self),
                                             stderr: String(decoding: err.data, as: UTF8.self),
                                             duration: Date().timeIntervalSince(began))
                    self?.release(r.key)
                    DispatchQueue.main.async { completion(outcome) }
                }
            }
        }
        return true
    }

    private func release(_ key: String) {
        lock.lock()
        running[key] = nil
        lock.unlock()
    }

    /// The shell could not be started: report it like a missing command.
    private func finishEarly(_ key: String, _ began: Date, _ completion: @escaping (RunOutcome) -> Void) {
        release(key)
        let o = RunOutcome(exitCode: 127, timedOut: false, stdout: "", stderr: "cannot start \(shell)",
                           duration: Date().timeIntervalSince(began))
        DispatchQueue.main.async { completion(o) }
    }

    /// posix_spawn in a new process group, in the request's directory, with only stdin (/dev/null), stdout
    /// and stderr open, and default signal handling.
    private func spawn(_ r: RunRequest, stdoutFd: Int32, stderrFd: Int32) -> pid_t? {
        var fa: posix_spawn_file_actions_t?
        var attr: posix_spawnattr_t?
        posix_spawn_file_actions_init(&fa)
        posix_spawnattr_init(&attr)
        defer {
            posix_spawn_file_actions_destroy(&fa)
            posix_spawnattr_destroy(&attr)
        }
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fa, stdoutFd, 1)
        posix_spawn_file_actions_adddup2(&fa, stderrFd, 2)
        posix_spawn_file_actions_addchdir_np(&fa, r.directory.path)

        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        posix_spawnattr_setsigmask(&attr, &noSignals)
        posix_spawnattr_setsigdefault(&attr, &allSignals)
        posix_spawnattr_setpgroup(&attr, 0)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK
                                              | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))

        // Spelled out: older compilers cannot infer these element types.
        let words: [String] = [shell, "-lc", r.command]
        let pairs: [String] = r.environment.map { "\($0.key)=\($0.value)" }
        let argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = pairs.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, shell, &fa, &attr, argv, envp)
        return rc == 0 ? pid : nil
    }
}
