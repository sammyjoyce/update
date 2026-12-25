import Foundation
import Testing

struct CommandRun {
    var exitCode: Int32
    var json: [String: Any]

    var statuses: [String] { results.compactMap { $0["status"] as? String } }
    var messages: [String] { results.compactMap { $0["message"] as? String } }
    var errorCode: String? { (json["error"] as? [String: Any])?["code"] as? String }
    var actionTypes: [String] {
        let plan = json["plan"] as? [String: Any]
        return (plan?["actions"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String }
    }

    private var results: [[String: Any]] { json["results"] as? [[String: Any]] ?? [] }
}

private final class BundleToken {}

struct Sandbox {
    let root: URL
    private var apps: URL { root.appendingPathComponent("Apps") }
    private var stateFile: URL { root.appendingPathComponent("data/update/state.json") }

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("update-cli-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try writeConfig([:])
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    // MARK: - Running update

    static let binary = Bundle(for: BundleToken.self).bundleURL.deletingLastPathComponent().appendingPathComponent("update")

    func run(_ arguments: [String]) throws -> CommandRun {
        try run(Self.binary, arguments)
    }

    /// Lets the PATH find `update`, as a shell does, with `folder` as the current folder.
    func runThroughPath(_ arguments: [String], binFolder: String, folder: String) throws -> CommandRun {
        try run(URL(fileURLWithPath: "/usr/bin/env"), ["update"] + arguments, folder: folder, path: "\(url(binFolder).path):/usr/bin:/bin")
    }

    private func run(_ executable: URL, _ arguments: [String], folder: String = "", path: String = "/usr/bin:/bin") throws -> CommandRun {
        let (exitCode, output) = try launch(executable, arguments + ["--format", "json"], folder: folder, path: path)
        let json = try JSONSerialization.jsonObject(with: output) as? [String: Any]
        return CommandRun(exitCode: exitCode, json: json ?? [:])
    }

    func scan(_ folder: String = "Apps") throws {
        let run = try run(["scan", "run", "--locations", url(folder).path])
        try #require(run.exitCode == 0)
    }

    private func launch(_ executable: URL, _ arguments: [String], folder: String = "", path: String = "/usr/bin:/bin") throws -> (Int32, Data) {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = url(folder)
        process.environment = [
            "HOME": root.path,
            "PATH": path,
            "TMPDIR": root.path,
            "XDG_CONFIG_HOME": root.appendingPathComponent("config").path,
            "XDG_DATA_HOME": root.appendingPathComponent("data").path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    // MARK: - Files

    func url(_ path: String) -> URL { path.isEmpty ? root : root.appendingPathComponent(path) }

    @discardableResult
    func write(json: [String: Any], to path: String) throws -> URL {
        try write(try JSONSerialization.data(withJSONObject: json), to: path)
    }

    @discardableResult
    private func write(_ data: Data, to path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    /// Leaves out the App Store and GitHub, and names programs that don't exist until a test adds them.
    func writeConfig(_ values: [String: Any]) throws {
        let safe: [String: Any] = [
            "locations": [apps.path],
            "provider_priority": ["brew", "sparkle", "electron"],
            "brew_path": url("bin/brew").path,
            "mas_path": url("bin/mas").path,
        ]
        try write(json: values.merging(safe) { value, _ in value }, to: "config/update/config.json")
    }

    func writePlan(command: String = "apps.update", appIDs: [String], actions: [[String: Any]]) throws -> URL {
        try write(json: [
            "plan_id": "plan_saved",
            "command": command,
            "created_at": "2026-04-02T00:00:00Z",
            "dry_run": true,
            "requested_selectors": [],
            "resolved_app_ids": appIDs,
            "preconditions": [],
            "actions": actions,
        ], to: "plan.json")
    }

    /// The shape v1.0.0 saved after `apps check`, including its executor name.
    func writeV1State(app: String, provider: String) throws {
        let candidate: [String: Any] = [
            "provider": provider,
            "executor": "bundle_replace",
            "discovered_by": ["manual_mapping"],
            "available_version": "2.0.0",
            "download_url": archiveURL(app).absoluteString,
            "requires_sudo": false,
            "confidence": "high",
            "stale": false,
            "selection_reason_codes": ["newer_version"],
            "rejection_reason_codes": [],
            "details": [:],
        ]
        try write(json: ["ignores": [], "skips": [], "apps": [[
            "app_id": "app_saved",
            "name": app,
            "bundle_id": "com.example.\(app)",
            "path": apps.appendingPathComponent("\(app).app").path,
            "installed_version": "1.0.0",
            "selectors": ["canonical": "id:app_saved", "accepted": []],
            "tracking_state": "active",
            "adoption_state": "unmanaged",
            "update_state": "available",
            "selected_candidate": candidate,
            "candidates": [candidate],
            "stale": false,
        ]]], to: "data/update/state.json")
    }

    func appID(_ name: String) throws -> String {
        try #require(try savedApps().first { $0["name"] as? String == name }?["app_id"] as? String)
    }

    func savedApps() throws -> [[String: Any]] {
        let state = try JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any]
        return state?["apps"] as? [[String: Any]] ?? []
    }

    // MARK: - Invented apps

    func addApp(_ name: String, version: String, feed: URL? = nil) throws {
        try writeBundle(name, version: version, feed: feed, in: "Apps")
    }

    func addSparkleApp(_ name: String, installed: String, available: String) throws {
        let feed = try write(Data("""
        <?xml version="1.0"?>
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
        <enclosure url="\(archiveURL(name).absoluteString)" sparkle:version="\(available)" sparkle:shortVersionString="\(available)"/>
        </item></channel></rss>
        """.utf8), to: "feeds/\(name).xml")
        try addApp(name, version: installed, feed: feed)

        try writeBundle(name, version: available, feed: feed, in: "next")
        let next = root.appendingPathComponent("next/\(name).app")
        let (exitCode, _) = try launch(URL(fileURLWithPath: "/usr/bin/ditto"), ["-c", "-k", "--keepParent", next.path, archiveURL(name).path])
        try #require(exitCode == 0)
    }

    func addElectronApp(_ name: String, installed: String, available: String) throws {
        let feed = try write(Data("version: \(available)\n".utf8), to: "feeds/latest-mac.yml")
        try addApp(name, version: installed)
        try write(Data("url: \(feed.absoluteString)\n".utf8), to: "Apps/\(name).app/Contents/Resources/app-update.yml")
        try write(Data(), to: "Apps/\(name).app/Contents/Frameworks/Electron Framework.framework/Electron Framework")
    }

    /// Stands in for brew and mas. It writes down its arguments, answers `brew info` with `cask`,
    /// and runs `onUpgrade` for upgrade, reinstall and install.
    @discardableResult
    func addTool(_ name: String, cask: (token: String, app: String, version: String)? = nil, onUpgrade: String = ":") throws -> URL {
        let casks = cask.map { #"{"token":"\#($0.token)","name":["\#($0.app)"],"version":"\#($0.version)","artifacts":[]}"# } ?? ""
        let tool = try write(Data("""
        #!/bin/sh
        echo "$*" >> "$0-calls"
        case "$1" in
          info) echo '{"casks":[\(casks)]}' ;;
          upgrade|reinstall|install) \(onUpgrade) ;;
        esac
        exit 0
        """.utf8), to: name)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool
    }

    /// Shell code for `onUpgrade` that puts another version of an app in place.
    func installing(_ name: String, version: String, build: String? = nil) throws -> String {
        try writeBundle(name, version: version, build: build, feed: nil, in: "next")
        return "cp '\(url("next/\(name).app/Contents/Info.plist").path)' '\(url("Apps/\(name).app/Contents/Info.plist").path)'"
    }

    func calls(_ tool: String) -> [String] {
        let text = try? String(contentsOf: url("\(tool)-calls"), encoding: .utf8)
        return text?.split(separator: "\n").map(String.init) ?? []
    }

    func archiveURL(_ name: String) -> URL { root.appendingPathComponent("feeds/\(name).zip") }

    func installedVersion(_ name: String) throws -> String? {
        let plist = try Data(contentsOf: apps.appendingPathComponent("\(name).app/Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        return info?["CFBundleShortVersionString"] as? String
    }

    private func writeBundle(_ name: String, version: String, build: String? = nil, feed: URL?, in folder: String) throws {
        var info = ["CFBundleIdentifier": "com.example.\(name)", "CFBundleName": name, "CFBundleShortVersionString": version]
        info["CFBundleVersion"] = build
        info["SUFeedURL"] = feed?.absoluteString
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try write(plist, to: "\(folder)/\(name).app/Contents/Info.plist")
    }
}
