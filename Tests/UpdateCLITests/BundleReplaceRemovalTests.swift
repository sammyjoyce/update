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
    let appID = try sandbox.appID("Lantern")
    let plan = try sandbox.writePlan(command: "apps.\(command)", appIDs: [appID], actions: [[
        "type": "bundle_replace",
        "app_id": appID,
        "details": ["candidate_version": "2.0.0", "download_url": sandbox.archiveURL("Lantern").absoluteString],
    ]])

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
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"), onUpgrade: try sandbox.installing("Kettle", version: "3.0.0"))
    try sandbox.scan()

    let run = try sandbox.run(["apps", "update", "name:Kettle", "name:Lantern", "--yes"] + extraFlags)
    let dryRun = !extraFlags.isEmpty

    #expect(run.exitCode == 3)
    #expect(Set(run.statuses) == ["manual_update_required", dryRun ? "planned" : "updated"])
    #expect(run.actionTypes == ["brew_upgrade_cask"])
    #expect(sandbox.calls("bin/brew").contains("upgrade --cask kettle") == !dryRun)
    #expect(try sandbox.installedVersion("Lantern") == "1.0.0")

    let brewOnly = try sandbox.run(["apps", "update", "name:Kettle", "--yes", "--reinstall"] + extraFlags)
    #expect(brewOnly.exitCode == 0)
}
