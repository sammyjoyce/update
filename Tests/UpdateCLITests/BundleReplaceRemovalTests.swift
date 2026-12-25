import Foundation
import Testing

// These tests run the built `update` binary against invented app bundles in a temporary
// folder. Feeds and archives are file:// URLs, so nothing here needs the network.

@Test(arguments: [[], ["--dry-run"]])
func sparkleUpdateIsReportedButNotInstalled(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.scan()

    let run = try sandbox.run(["apps", "update", "name:Lantern", "--provider", "sparkle", "--yes"] + extraFlags)

    #expect(run.exitCode == 1)
    #expect(run.statuses == ["manual_update_required"])
    #expect(run.messages.first?.contains("Version 2.0.0 is available from sparkle") == true)
    #expect(run.actionTypes.isEmpty)
    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")
}

@Test(arguments: [[], ["--dry-run"]])
func electronUpdateIsReportedButNotInstalled(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addElectronApp("Quill", installed: "1.0.0", available: "2.0.0")
    try sandbox.scan()

    let run = try sandbox.run(["apps", "update", "name:Quill", "--provider", "electron", "--yes"] + extraFlags)

    #expect(run.exitCode == 1)
    #expect(run.statuses == ["manual_update_required"])
    #expect(try sandbox.installedVersion("Quill") == "1.0.0")
}

@Test func checkStillReportsTheNewerVersion() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.scan()

    let run = try sandbox.run(["apps", "check", "name:Lantern", "--provider", "sparkle"])

    let app = try #require((run.json["items"] as? [[String: Any]])?.first)
    let candidate = try #require(app["selected_candidate"] as? [String: Any])
    #expect(run.exitCode == 0)
    #expect(app["update_state"] as? String == "available")
    #expect(candidate["available_version"] as? String == "2.0.0")
    #expect(candidate["executor"] as? String == "manual")
}

@Test(arguments: ["update", "adopt"], [[], ["--dry-run"]])
func planWithBundleReplaceIsRefused(command: String, extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.scan()
    let plan = try sandbox.write(json: [
        "plan_id": "plan_saved",
        "command": "apps.\(command)",
        "created_at": "2026-04-02T00:00:00Z",
        "dry_run": true,
        "requested_selectors": ["name:Lantern"],
        "resolved_app_ids": [try sandbox.appID("Lantern")],
        "preconditions": [],
        "actions": [[
            "type": "bundle_replace",
            "app_id": try sandbox.appID("Lantern"),
            "details": ["candidate_version": "2.0.0", "download_url": sandbox.archiveURL("Lantern").absoluteString],
        ]],
    ], to: "plan.json")

    let run = try sandbox.run(["apps", command, "--input", plan.path, "--yes"] + extraFlags)

    #expect(run.exitCode == 2)
    #expect(run.errorCode == "unsupported_action")
    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")
}

@Test(arguments: ["sparkle", "github", "electron"], [[], ["--dry-run"]])
func stateAndConfigFromV1StillLoad(provider: String, extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.writeConfig(["manual_sources": [[
        "match": ["bundle_id": "com.example.Lantern"],
        "provider": "github",
        "repository": "example/lantern",
        "asset_pattern": "*.zip",
        "executor": "bundle_replace",
        "team_id": "ABCDE12345",
    ]]])
    try sandbox.writeV1State(app: "Lantern", provider: provider)

    let list = try sandbox.run(["apps", "list"])
    #expect(list.exitCode == 0)
    let config = try sandbox.run(["config", "show"])
    #expect(config.exitCode == 0)

    let run = try sandbox.run(["apps", "update", "name:Lantern", "--yes"] + extraFlags)
    #expect(run.exitCode == 1)
    #expect(run.statuses == ["manual_update_required"])
    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")
}

@Test(arguments: [[], ["--dry-run"]])
func allowSudoIsRefused(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.scan()
    let request = try sandbox.write(json: ["selectors": ["name:Lantern"], "provider": "sparkle", "allow_sudo": true], to: "request.json")

    let flag = try sandbox.run(["apps", "update", "name:Lantern", "--provider", "sparkle", "--allow-sudo", "--yes"] + extraFlags)
    #expect(flag.exitCode == 2)
    #expect(flag.errorCode == "removed_option")

    let file = try sandbox.run(["apps", "update", "--input", request.path, "--yes"] + extraFlags)
    #expect(file.exitCode == 2)
    #expect(file.errorCode == "removed_option")

    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")
}

@Test(arguments: [[], ["--dry-run"]])
func homebrewUpdateStillRunsNextToARefusedOne(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.writeConfig([
        "brew_path": try sandbox.addFakeBrew(cask: "kettle", app: "Kettle", version: "3.0.0").path,
        "provider_priority": ["brew", "sparkle"],
    ])
    try sandbox.scan()

    let run = try sandbox.run(["apps", "update", "name:Kettle", "name:Lantern", "--yes"] + extraFlags)
    let dryRun = !extraFlags.isEmpty

    #expect(run.exitCode == 3)
    #expect(Set(run.statuses) == ["manual_update_required", dryRun ? "planned" : "updated"])
    #expect(run.actionTypes == ["brew_upgrade_cask"])
    #expect(try sandbox.brewCalls().contains("upgrade --cask kettle") == !dryRun)
    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")

    let brewOnly = try sandbox.run(["apps", "update", "name:Kettle", "--yes", "--reinstall"] + extraFlags)
    #expect(brewOnly.exitCode == 0)
}

private struct CommandRun {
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

private struct Sandbox {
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

    func run(_ arguments: [String]) throws -> CommandRun {
        let binary = Bundle(for: BundleToken.self).bundleURL.deletingLastPathComponent().appendingPathComponent("update")
        let (exitCode, output) = try launch(binary, arguments + ["--format", "json"])
        let json = try JSONSerialization.jsonObject(with: output) as? [String: Any]
        return CommandRun(exitCode: exitCode, json: json ?? [:])
    }

    func scan() throws {
        let run = try run(["scan", "run", "--locations", apps.path])
        try #require(run.exitCode == 0)
    }

    private func launch(_ executable: URL, _ arguments: [String]) throws -> (Int32, Data) {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = root
        process.environment = [
            "HOME": root.path,
            "PATH": "/usr/bin:/bin",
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

    func writeConfig(_ values: [String: Any]) throws {
        try write(json: values.merging(["locations": [apps.path]]) { value, _ in value }, to: "config/update/config.json")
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
        let state = try JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any]
        let app = (state?["apps"] as? [[String: Any]])?.first { $0["name"] as? String == name }
        return try #require(app?["app_id"] as? String)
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

    func addFakeBrew(cask: String, app: String, version: String) throws -> URL {
        let brew = try write(Data("""
        #!/bin/sh
        echo "$*" >> "\(root.path)/brew-calls"
        [ "$1" = info ] && echo '{"casks":[{"token":"\(cask)","name":["\(app)"],"version":"\(version)","artifacts":[]}]}'
        exit 0
        """.utf8), to: "bin/brew")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        return brew
    }

    func brewCalls() throws -> String {
        try String(contentsOf: root.appendingPathComponent("brew-calls"), encoding: .utf8)
    }

    func archiveURL(_ name: String) -> URL { root.appendingPathComponent("feeds/\(name).zip") }

    func installedVersion(_ name: String) throws -> String? {
        let plist = try Data(contentsOf: apps.appendingPathComponent("\(name).app/Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        return info?["CFBundleShortVersionString"] as? String
    }

    private func writeBundle(_ name: String, version: String, feed: URL?, in folder: String) throws {
        var info = ["CFBundleIdentifier": "com.example.\(name)", "CFBundleName": name, "CFBundleShortVersionString": version]
        info["SUFeedURL"] = feed?.absoluteString
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try write(plist, to: "\(folder)/\(name).app/Contents/Info.plist")
    }
}
