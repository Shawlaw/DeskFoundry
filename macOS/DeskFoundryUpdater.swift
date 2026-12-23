import AppKit
import Darwin
import Foundation

private struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct LaunchPendingError: LocalizedError {
    var errorDescription: String? { "Application launch did not complete; recovery data was retained." }
}

private let files = FileManager.default
private let parentTimeout: TimeInterval = 30
private let startupTimeout: TimeInterval = 30

private struct Options {
    let current: URL
    let candidate: URL
    let parentPID: pid_t
    let bundleID: String
    let version: String
    let token: String
    let ready: URL?
    let proceed: URL?

    init(_ arguments: [String]) throws {
        let required = Set(["--current-app", "--candidate-app", "--parent-pid",
                            "--bundle-id", "--version", "--token"])
        guard arguments.first == "install", arguments.count % 2 == 1 else {
            throw UpdateError("Expected install with paired options.")
        }
        var values: [String: String] = [:]
        for index in stride(from: 1, to: arguments.count, by: 2) {
            let key = arguments[index]
            guard (required.contains(key) || key == "--ready-file" || key == "--proceed-file"), values[key] == nil else {
                throw UpdateError("Unknown or duplicate option.")
            }
            values[key] = arguments[index + 1]
        }
        guard required.isSubset(of: Set(values.keys)),
              let pid = pid_t(values["--parent-pid"]!), pid > 1, pid != getpid(),
              UUID(uuidString: values["--token"]!) != nil,
              !values["--bundle-id"]!.isEmpty, !values["--version"]!.isEmpty else {
            throw UpdateError("Invalid install options.")
        }
        current = try Self.appURL(values["--current-app"]!)
        candidate = try Self.appURL(values["--candidate-app"]!)
        guard current != candidate,
              !candidate.path.hasPrefix(current.path + "/"),
              !current.path.hasPrefix(candidate.path + "/") else {
            throw UpdateError("App paths must identify separate bundles.")
        }
        parentPID = pid
        bundleID = values["--bundle-id"]!
        version = values["--version"]!
        token = values["--token"]!
        if let readyPath = values["--ready-file"] {
            guard readyPath.hasPrefix("/") else { throw UpdateError("Ready path must be absolute.") }
            ready = URL(fileURLWithPath: readyPath)
        } else {
            ready = nil
        }
        if let proceedPath = values["--proceed-file"] {
            guard proceedPath.hasPrefix("/"), let ready,
                  URL(fileURLWithPath: proceedPath).standardizedFileURL != ready.standardizedFileURL else {
                throw UpdateError("Proceed requires a separate absolute ready path.")
            }
            proceed = URL(fileURLWithPath: proceedPath)
        } else {
            proceed = nil
        }
    }

    private static func appURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw UpdateError("App paths must be absolute.") }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard url.pathExtension == "app", values.isSymbolicLink == false, values.isDirectory == true else {
            throw UpdateError("Expected an existing non-symlink .app directory.")
        }
        return url.resolvingSymlinksInPath()
    }
}

private func validate(_ url: URL, id: String, version: String? = nil) throws {
    guard let bundle = Bundle(url: url),
          bundle.bundleIdentifier == id,
          let actual = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
          !actual.isEmpty, version == nil || actual == version,
          let executable = bundle.executableURL,
          executable.resolvingSymlinksInPath().path.hasPrefix(url.path + "/"),
          files.isExecutableFile(atPath: executable.path) else {
        throw UpdateError("Bundle identity, version or executable is invalid.")
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    process.arguments = ["--verify", "--deep", "--strict", url.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw UpdateError("Code signature verification failed.")
    }
}

private func spin(until deadline: Date, condition: () -> Bool) -> Bool {
    while !condition() {
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    return true
}

private func runningParent(_ options: Options) throws -> NSRunningApplication? {
    if let parent = NSRunningApplication(processIdentifier: options.parentPID), !parent.isTerminated {
        guard parent.bundleIdentifier == options.bundleID,
              parent.bundleURL?.resolvingSymlinksInPath() == options.current else {
            throw UpdateError("Parent PID does not belong to the installed app.")
        }
        return parent
    }
    guard kill(options.parentPID, 0) == -1, errno == ESRCH else {
        throw UpdateError("Unable to identify parent process.")
    }
    return nil
}

private func exchange(_ first: URL, _ second: URL) throws {
    let status = first.path.withCString { firstPath in
        second.path.withCString { secondPath in
            renameatx_np(AT_FDCWD, firstPath, AT_FDCWD, secondPath, UInt32(RENAME_SWAP))
        }
    }
    guard status == 0 else {
        throw UpdateError("Atomic bundle exchange failed (errno \(errno)).")
    }
}

private func launch(_ app: URL, arguments: [String]) throws -> NSRunningApplication {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.createsNewApplicationInstance = true
    config.arguments = arguments
    var result: Result<NSRunningApplication, Error>?
    NSWorkspace.shared.openApplication(at: app, configuration: config) { application, error in
        DispatchQueue.main.async {
            if let application {
                result = .success(application)
            } else {
                result = .failure(error ?? UpdateError("Application launch failed."))
            }
        }
    }
    guard spin(until: Date(timeIntervalSinceNow: 15), condition: { result != nil }),
          let result else {
        throw LaunchPendingError()
    }
    return try result.get()
}

private func stop(_ app: NSRunningApplication) -> Bool {
    if app.isTerminated { return true }
    _ = app.terminate()
    if spin(until: Date(timeIntervalSinceNow: 5), condition: { app.isTerminated }) { return true }
    _ = app.forceTerminate()
    return spin(until: Date(timeIntervalSinceNow: 5), condition: { app.isTerminated })
}

private func install(_ options: Options) throws {
    let parent = try runningParent(options)
    try validate(options.current, id: options.bundleID)
    try validate(options.candidate, id: options.bundleID, version: options.version)

    // Exclusive sibling directory keeps the old bundle and candidate on the installed volume.
    let work = options.current.deletingLastPathComponent()
        .appendingPathComponent(".\(options.current.lastPathComponent).deskfoundry-update", isDirectory: true)
    try files.createDirectory(at: work, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    let staged = work.appendingPathComponent(options.current.lastPathComponent, isDirectory: true)
    let ack = work.appendingPathComponent("startup-ack")
    let token = Data(options.token.utf8)
    func matchesToken(_ path: URL?) -> Bool {
        guard let path else { return true }
        return (try? Data(contentsOf: path)) == token
    }
    var retainWork = false
    defer {
        for marker in [options.ready, options.proceed] {
            if let marker, matchesToken(marker) {
                try? files.removeItem(at: marker)
            }
        }
        if !retainWork {
            do { try files.removeItem(at: work) }
            catch { fputs("Update cleanup failed: \(error.localizedDescription)\n", stderr) }
        } else {
            fputs("Recovery data retained at \(work.path)\n", stderr)
        }
    }

    try files.copyItem(at: options.candidate, to: staged)
    try validate(staged, id: options.bundleID, version: options.version)
    if let ready = options.ready {
        try token.write(to: ready, options: .atomic)
    }
    if let parent {
        guard spin(until: Date(timeIntervalSinceNow: parentTimeout), condition: {
            parent.isTerminated || !matchesToken(options.ready)
        }) else {
            throw UpdateError("Installed app did not exit before timeout.")
        }
    }
    guard matchesToken(options.ready), matchesToken(options.proceed) else {
        throw UpdateError("Update handoff was cancelled or not confirmed.")
    }

    // If the app restarted while staging, leave the installed bundle untouched.
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: options.bundleID)
        .contains(where: { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == options.current }) else {
        throw UpdateError("Installed app is still running.")
    }

    do {
        try exchange(options.current, staged)
    } catch {
        _ = try? launch(options.current, arguments: [])
        throw error
    }
    retainWork = true
    var launched: NSRunningApplication?
    do {
        let app = try launch(options.current, arguments: [
            "--deskfoundry-update-ack", ack.path,
            "--deskfoundry-update-token", options.token
        ])
        launched = app
        guard app.bundleIdentifier == options.bundleID,
              app.bundleURL?.resolvingSymlinksInPath() == options.current else {
            throw UpdateError("Unexpected relaunched application identity.")
        }
        let finished = spin(until: Date(timeIntervalSinceNow: startupTimeout)) {
            app.isTerminated || (try? Data(contentsOf: ack)) == token
        }
        guard finished, !app.isTerminated, (try? Data(contentsOf: ack)) == token else {
            throw UpdateError("Updated app failed to acknowledge startup.")
        }
        retainWork = false
    } catch let error as LaunchPendingError {
        // Launch Services may still start the application after its callback timed out.
        throw error
    } catch {
        // Never swap out a bundle while its newly launched application is running.
        if let launched,
           launched.bundleIdentifier == options.bundleID,
           launched.bundleURL?.resolvingSymlinksInPath() == options.current {
            guard stop(launched) else { throw UpdateError("Unable to stop updated app for rollback.") }
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: options.bundleID)
            .contains(where: { !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath() == options.current }) else {
            throw UpdateError("Updated app is still running; automatic rollback could not proceed.")
        }
        try exchange(options.current, staged)
        _ = try launch(options.current, arguments: [])
        retainWork = false
        throw UpdateError("Update rolled back: \(error.localizedDescription)")
    }
}

do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    try install(options)
} catch {
    fputs("DeskFoundryUpdater: \(error.localizedDescription)\n", stderr)
    exit(1)
}
