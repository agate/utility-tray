import XCTest
@testable import UtilityTrayCore

final class RunnerTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ut-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func req(_ cmd: String, key: String = "k", in d: URL? = nil, env: [String: String] = [:], timeout: TimeInterval = 10) -> RunRequest {
        var e = ProcessInfo.processInfo.environment
        e.merge(env) { $1 }
        return RunRequest(key: key, command: cmd, directory: d ?? dir, environment: e, timeout: timeout)
    }

    /// Runs one request and waits for its outcome.
    private func run(_ r: RunRequest, runner: Runner = Runner(), wait: TimeInterval = 10) -> RunOutcome? {
        let done = expectation(description: "done")
        var result: RunOutcome?
        XCTAssertTrue(runner.start(r) { result = $0; done.fulfill() })
        self.wait(for: [done], timeout: wait)
        return result
    }

    /// realpath(3): Foundation's resolvingSymlinksInPath drops the /private prefix that `pwd -P` keeps.
    private func realPath(_ u: URL) -> String {
        guard let p = realpath(u.path, nil) else { return u.path }
        defer { free(p) }
        return String(cString: p)
    }

    func testCapturesStdoutStderrAndExitCode() throws {
        let o = try XCTUnwrap(run(req("echo out; echo err >&2; exit 3")))
        XCTAssertEqual(o.stdout, "out\n")
        XCTAssertEqual(o.stderr, "err\n")
        XCTAssertEqual(o.exitCode, 3)
        XCTAssertFalse(o.timedOut)
    }

    func testRunsInRequestedDirectoryAndEnvironment() throws {
        let o = try XCTUnwrap(run(req("pwd -P; echo $FOO", env: ["FOO": "bar"])))
        XCTAssertEqual(o.stdout, realPath(dir) + "\nbar\n")
    }

    func testRunsInDirectoryWithSpaces() throws {
        let d = dir.appendingPathComponent("a dir 'q'", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let o = try XCTUnwrap(run(req("pwd -P", in: d)))
        XCTAssertEqual(o.stdout, realPath(d) + "\n")
    }

    func testTimeoutKillsTheWholeGroup() throws {
        let pidFile = dir.appendingPathComponent("bg.pid")
        let start = Date()
        let o = try XCTUnwrap(run(req("sleep 30 & echo $! > '\(pidFile.path)'; sleep 30; wait", timeout: 1),
                                  runner: Runner(killGrace: 1)))
        XCTAssertTrue(o.timedOut)
        // No exit-code check: a login shell stopped while still loading its profile may exit 0.
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        usleep(200_000)
        XCTAssertEqual(kill(pid, 0), -1, "background child should be gone")
    }

    func testTermIgnoringCommandIsKilledAfterGrace() throws {
        let start = Date()
        let o = try XCTUnwrap(run(req("trap '' TERM; sleep 30", timeout: 1), runner: Runner(killGrace: 1)))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertEqual(o.exitCode, 137)
        XCTAssertTrue(o.timedOut)
    }

    func testSameKeyCannotOverlap() {
        let runner = Runner()
        let done = expectation(description: "first done")
        XCTAssertTrue(runner.start(req("sleep 0.5", key: "a")) { _ in done.fulfill() })
        XCTAssertTrue(runner.isRunning("a"))
        XCTAssertFalse(runner.start(req("true", key: "a")) { _ in XCTFail("must not run") })
        let other = expectation(description: "other done")
        XCTAssertTrue(runner.start(req("true", key: "b")) { _ in other.fulfill() })
        wait(for: [done, other], timeout: 5)
        XCTAssertFalse(runner.isRunning("a"))
    }

    func testBackgroundChildDoesNotBlockCompletion() throws {
        let start = Date()
        let o = try XCTUnwrap(run(req("sleep 100 & echo hi"), wait: 5))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(o.stdout, "hi\n")
    }

    func testLargeOutputIsCappedWithoutDeadlock() throws {
        let o = try XCTUnwrap(run(req("head -c 5000000 /dev/zero | tr '\\0' a")))
        XCTAssertEqual(o.stdout.utf8.count, 65_536)
        XCTAssertEqual(o.exitCode, 0)
    }

    func testInvalidUTF8IsDecodedLossily() throws {
        let o = try XCTUnwrap(run(req("printf '\\377ok'")))
        XCTAssertTrue(o.stdout.hasSuffix("ok"), o.stdout)
    }

    func testMissingCommandIs127() throws {
        XCTAssertEqual(try XCTUnwrap(run(req("no-such-cmd-xyz"))).exitCode, 127)
    }

    func testCompletionRunsOnMainQueue() {
        let done = expectation(description: "done")
        Runner().start(req("true")) { _ in
            XCTAssertTrue(Thread.isMainThread)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testRunEnvironmentAddsUtilityTrayVariables() {
        let e = runEnvironment(base: ["PATH": "/x"], pluginDir: URL(fileURLWithPath: "/p/a"),
                               dataDir: URL(fileURLWithPath: "/d/a"), reason: "click")
        XCTAssertEqual(e["UTILITY_TRAY"], "1")
        XCTAssertEqual(e["UTILITY_TRAY_REASON"], "click")
        XCTAssertEqual(e["UTILITY_TRAY_PLUGIN_DIR"], "/p/a")
        XCTAssertEqual(e["UTILITY_TRAY_DATA_DIR"], "/d/a")
        XCTAssertEqual(e["PATH"], "/x")
    }
}
