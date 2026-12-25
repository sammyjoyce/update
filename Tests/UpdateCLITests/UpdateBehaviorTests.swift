import Foundation
import Testing

// MARK: - Which programs run

@Test(arguments: [("brew_path", "brew_upgrade_cask"), ("mas_path", "mas_upgrade")])
func projectConfigCannotChooseAProgram(key: String, action: String) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew")
    try sandbox.addTool("bin/mas")
    let planted = try sandbox.addTool("planted")
    try sandbox.write(json: [key: planted.path], to: ".update/config.json")
    let appID = try sandbox.appID("Kettle")
    let plan = try sandbox.writePlan(appIDs: [appID], actions: [["type": action, "app_id": appID, "details": ["token": "kettle", "track_id": 42] as [String: Any]]])

    _ = try sandbox.run(["apps", "update", "--input", plan.path, "--yes"])

    #expect(sandbox.calls("planted").isEmpty)
    #expect(sandbox.calls(key == "brew_path" ? "bin/brew" : "bin/mas").count == 1)
    #expect(try sandbox.run(["config", "set", key, planted.path, "--scope", "project"]).exitCode == 2)
}

@Test func projectConfigCannotTurnOffQuarantine() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"))
    try sandbox.write(json: ["brew_no_quarantine": true], to: ".update/config.json")

    _ = try sandbox.run(["apps", "update", "name:Kettle", "--yes"])

    #expect(sandbox.calls("bin/brew").contains("upgrade --cask kettle"))
}

@Test(arguments: [true, false])
func shortCommandRunsItselfAndNotAFileInTheCurrentFolder(installedAsLink: Bool) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try FileManager.default.createDirectory(at: sandbox.url("bin"), withIntermediateDirectories: true)
    if installedAsLink {
        try FileManager.default.createSymbolicLink(at: sandbox.url("bin/update"), withDestinationURL: Sandbox.binary)
    } else {
        try FileManager.default.copyItem(at: Sandbox.binary, to: sandbox.url("bin/update"))
    }
    try sandbox.addTool("elsewhere/update")

    let run = try sandbox.runThroughPath(["list"], binFolder: "bin", folder: "elsewhere")

    #expect(run.exitCode == 0)
    #expect((run.json["items"] as? [[String: Any]])?.first?["name"] as? String == "Kettle")
    #expect(sandbox.calls("elsewhere/update").isEmpty)
}

@Test(arguments: [[], ["--dry-run"]])
func namesThatStartWithADashAreRefused(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew")
    try sandbox.addTool("bin/mas")
    let appID = try sandbox.appID("Kettle")

    let actions: [[String: Any]] = [
        ["type": "brew_upgrade_cask", "app_id": appID, "token": "--force"],
        ["type": "brew_upgrade_cask", "app_id": appID, "details": ["token": "--force"]],
        ["type": "mas_upgrade", "app_id": appID, "details": ["track_id": "--version"]],
        ["type": "mas_upgrade", "app_id": appID, "details": ["track_id": -1]],
    ]
    for action in actions {
        let plan = try sandbox.writePlan(appIDs: [appID], actions: [action])
        let run = try sandbox.run(["apps", "update", "--input", plan.path, "--yes"] + extraFlags)
        #expect(run.exitCode == 2)
        #expect(run.errorCode == "invalid_input")
    }
    let adopt = try sandbox.run(["apps", "adopt", "name:Kettle", "--cask=--force", "--yes"] + extraFlags)
    #expect(adopt.exitCode == 2)

    #expect(sandbox.calls("bin/brew").isEmpty)
    #expect(sandbox.calls("bin/mas").isEmpty)
}

// MARK: - What counts as updated

@Test func homebrewThatDidNothingIsAFailure() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"), onUpgrade: "echo 'Warning: Not upgrading kettle' >&2")

    let run = try sandbox.run(["apps", "update", "name:Kettle", "--yes"])
    #expect(run.exitCode == 1)
    #expect(run.statuses == ["runtime_failed"])
    #expect(run.messages.first?.contains("still version 1.0.0") == true)
    #expect(run.messages.first?.contains("Not upgrading kettle") == true)

    let reinstall = try sandbox.run(["apps", "update", "name:Kettle", "--yes", "--reinstall"])
    #expect(reinstall.exitCode == 0)
    #expect(reinstall.statuses == ["updated"])
    #expect(try sandbox.savedApps().first?["installed_version"] as? String == "1.0.0")
}

@Test(arguments: [[], ["--reinstall"]])
func appStoreThatDidNothingIsAFailure(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Paper", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/mas")
    let appID = try sandbox.appID("Paper")
    let plan = try sandbox.writePlan(appIDs: [appID], actions: [["type": "mas_upgrade", "app_id": appID, "details": ["track_id": 42]]])

    let run = try sandbox.run(["apps", "update", "--input", plan.path, "--yes"] + extraFlags)
    #expect(sandbox.calls("bin/mas") == ["upgrade 42"])
    #expect(run.exitCode == 1)
    #expect(run.statuses == ["runtime_failed"])

    try sandbox.addTool("bin/mas", onUpgrade: try sandbox.installing("Paper", version: "2.0.0"))
    #expect(try sandbox.run(["apps", "update", "--input", plan.path, "--yes"] + extraFlags).exitCode == 0)
}

@Test(arguments: [("6.0.11 (35001)", "6.0.11 (35001)"), ("6.0.10", "35001")])
func updateCountsWhenTheAppChangedEvenIfTheCaskVersionLooksDifferent(version: String, build: String) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "6.0.10")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "6.0.11.35001"), onUpgrade: try sandbox.installing("Kettle", version: version, build: build))

    let run = try sandbox.run(["apps", "update", "name:Kettle", "--yes"])

    #expect(run.exitCode == 0)
    #expect(run.statuses == ["updated"])
    #expect(try sandbox.savedApps().first?["installed_version"] as? String == version)
}

@Test func updateChecksAgainInsteadOfTrustingTheLastCheck() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "1.0.0"))
    #expect(try sandbox.run(["apps", "update", "name:Kettle", "--yes"]).statuses == ["up_to_date"])

    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"))
    #expect(try sandbox.run(["apps", "update", "name:Kettle", "--dry-run"]).statuses == ["planned"])

    // The app updated itself in the meantime.
    try sandbox.addApp("Kettle", version: "3.0.0")
    #expect(try sandbox.run(["apps", "update", "name:Kettle", "--yes"]).statuses == ["up_to_date"])
    #expect(!sandbox.calls("bin/brew").contains("upgrade --cask kettle"))
}

// MARK: - Plans, ignore rules and exit codes

@Test(arguments: [[], ["--dry-run"]])
func replayedPlanReportsAppsWithoutAnAction(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addSparkleApp("Lantern", installed: "1.0.0", available: "2.0.0")
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"), onUpgrade: try sandbox.installing("Kettle", version: "3.0.0"))

    func replay(_ selectors: String...) throws -> CommandRun {
        let dryRun = try sandbox.run(["apps", "update"] + selectors + ["--dry-run"])
        let plan = try sandbox.write(json: try #require(dryRun.json["plan"] as? [String: Any]), to: "plan.json")
        return try sandbox.run(["apps", "update", "--input", plan.path, "--yes"] + extraFlags)
    }

    let manualOnly = try replay("name:Lantern")
    #expect(manualOnly.exitCode == 1)
    #expect(manualOnly.statuses == ["manual_update_required"])

    let mixed = try replay("name:Lantern", "name:Kettle")
    #expect(mixed.exitCode == 3)
    #expect(Set(mixed.statuses) == ["manual_update_required", extraFlags.isEmpty ? "updated" : "planned"])

    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "1.0.0"))
    let current = try replay("name:Kettle")
    #expect(current.exitCode == 0)
    #expect(current.statuses == ["up_to_date"])
}

@Test(arguments: ["Apps", "Other"])
func ignoredAppStaysIgnoredAfterAnotherScan(scannedFolder: String) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew", cask: ("kettle", "Kettle", "3.0.0"))
    #expect(try sandbox.run(["ignores", "add", "name:Kettle"]).exitCode == 0)

    try sandbox.scan(scannedFolder)
    let run = try sandbox.run(["apps", "update", "--all", "--yes"])

    #expect(run.statuses.isEmpty)
    #expect(!sandbox.calls("bin/brew").contains("upgrade --cask kettle"))
    #expect(try sandbox.savedApps().count == 1)
}

@Test func appThatComesBackIsNoLongerMissing() throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.scan()
    try sandbox.scan("Other")
    try sandbox.scan()
    #expect(try sandbox.savedApps().map { $0["tracking_state"] as? String } == ["active"])
}

@Test(arguments: [[], ["--dry-run"]])
func adoptEndsWithAnExitCodeThatFitsItsResults(extraFlags: [String]) throws {
    let sandbox = try Sandbox()
    defer { sandbox.remove() }
    try sandbox.addApp("Kettle", version: "1.0.0")
    try sandbox.addApp("Paper", version: "1.0.0")
    try sandbox.scan()
    try sandbox.addTool("bin/brew")

    let failed = try sandbox.run(["apps", "adopt", "name:Paper", "--yes"] + extraFlags)
    #expect(failed.statuses == ["validation_failed"])
    #expect(failed.exitCode == 1)

    let adopted = try sandbox.run(["apps", "adopt", "name:Kettle", "--cask", "kettle", "--yes"] + extraFlags)
    #expect(adopted.exitCode == 0)

    let kettle = try sandbox.appID("Kettle")
    let plan = try sandbox.writePlan(command: "apps.adopt", appIDs: [kettle, try sandbox.appID("Paper")], actions: [["type": "brew_adopt_cask", "app_id": kettle, "token": "kettle"]])
    let replayed = try sandbox.run(["apps", "adopt", "--input", plan.path, "--yes"] + extraFlags)
    #expect(replayed.exitCode == 3)
    #expect(replayed.statuses.contains("validation_failed"))
}
