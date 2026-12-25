import Foundation

public struct ExecutionOutcome: Sendable {
    public var result: MutationResult
    public var updatedRecord: AppRecord?

    public init(result: MutationResult, updatedRecord: AppRecord? = nil) {
        self.result = result
        self.updatedRecord = updatedRecord
    }
}

public actor UpdateExecutor {
    private let brewSource: BrewSource
    private let appStoreSource: AppStoreSource

    public init(timeout: TimeInterval = 30) {
        let runner = ProcessRunner(timeout: timeout)
        self.brewSource = BrewSource(processRunner: runner)
        self.appStoreSource = AppStoreSource(processRunner: runner)
    }

    public func executeUpdate(
        action: PlanAction,
        record: AppRecord,
        config: UpdateConfig,
        reinstall: Bool,
        noQuarantine: Bool
    ) async -> ExecutionOutcome {
        switch action.type {
        case "brew_upgrade_cask":
            return await executeBrewUpgrade(action: action, record: record, config: config, reinstall: reinstall, noQuarantine: noQuarantine)
        case "mas_upgrade":
            return await executeMasUpgrade(action: action, record: record, config: config)
        default:
            return failure(record: record, status: .validation_failed, message: "Unknown update action '\(action.type)'.")
        }
    }

    public func executeAdopt(
        action: PlanAction,
        record: AppRecord,
        config: UpdateConfig,
        reinstall: Bool
    ) async -> ExecutionOutcome {
        guard action.type == "brew_adopt_cask" else {
            return failure(record: record, status: .validation_failed, message: "Unknown adopt action '\(action.type)'.")
        }

        let token = action.token ?? stringDetail(action, key: "token")
        guard let token else {
            return failure(record: record, status: .validation_failed, message: "Missing Homebrew cask token for adoption.")
        }

        do {
            let result = try await brewSource.adoptCask(token: token, config: config, reinstall: reinstall)
            guard result.succeeded else {
                return failure(record: record, status: classifyProcessFailure(result), message: nonEmptyMessage(result.stderr, fallback: "Homebrew adopt failed."))
            }

            var updated = record
            updated.adoptionState = .adopted
            updated.lastCheckedAt = ISO8601DateFormatter().string(from: Date())
            return ExecutionOutcome(
                result: MutationResult(appId: record.appId, selector: record.selectors.canonical, status: .adopted, message: "Adopted into Homebrew cask management."),
                updatedRecord: updated
            )
        } catch let error as UpdateError {
            return failure(record: record, status: map(error: error), message: error.message)
        } catch {
            return failure(record: record, status: .runtime_failed, message: error.localizedDescription)
        }
    }

    private func executeBrewUpgrade(
        action: PlanAction,
        record: AppRecord,
        config: UpdateConfig,
        reinstall: Bool,
        noQuarantine: Bool
    ) async -> ExecutionOutcome {
        let token = action.token ?? stringDetail(action, key: "token")
        guard let token else {
            return failure(record: record, status: .validation_failed, message: "Missing Homebrew cask token for update.")
        }

        do {
            let result = try await brewSource.upgradeCask(
                token: token,
                config: config,
                reinstall: reinstall,
                noQuarantine: noQuarantine
            )
            guard result.succeeded else {
                return failure(record: record, status: classifyProcessFailure(result), message: nonEmptyMessage(result.stderr, fallback: "Homebrew upgrade failed."))
            }

            return successUpdate(record: record, action: action, message: "Updated with Homebrew.")
        } catch let error as UpdateError {
            return failure(record: record, status: map(error: error), message: error.message)
        } catch {
            return failure(record: record, status: .runtime_failed, message: error.localizedDescription)
        }
    }

    private func executeMasUpgrade(
        action: PlanAction,
        record: AppRecord,
        config: UpdateConfig
    ) async -> ExecutionOutcome {
        let trackID = stringDetail(action, key: "track_id")
        guard let trackID else {
            return failure(record: record, status: .validation_failed, message: "Missing App Store track id for update.")
        }

        do {
            let result = try await appStoreSource.upgradeApp(trackID: trackID, config: config)
            guard result.succeeded else {
                return failure(record: record, status: classifyProcessFailure(result), message: nonEmptyMessage(result.stderr, fallback: "App Store upgrade failed."))
            }

            return successUpdate(record: record, action: action, message: "Updated with the App Store.")
        } catch let error as UpdateError {
            return failure(record: record, status: map(error: error), message: error.message)
        } catch {
            return failure(record: record, status: .runtime_failed, message: error.localizedDescription)
        }
    }

    private func successUpdate(record: AppRecord, action: PlanAction, message: String) -> ExecutionOutcome {
        var updated = record
        let candidateVersion = stringDetail(action, key: "candidate_version") ?? record.selectedCandidate?.availableVersion
        updated.installedVersion = candidateVersion ?? updated.installedVersion
        updated.updateState = .up_to_date
        updated.lastCheckedAt = ISO8601DateFormatter().string(from: Date())
        if let selected = updated.selectedCandidate, let candidateVersion {
            var newSelected = selected
            newSelected.availableVersion = candidateVersion
            updated.selectedCandidate = newSelected
        }
        return ExecutionOutcome(
            result: MutationResult(appId: record.appId, selector: record.selectors.canonical, status: .updated, message: message),
            updatedRecord: updated
        )
    }

    private func failure(record: AppRecord, status: ItemStatus, message: String) -> ExecutionOutcome {
        ExecutionOutcome(result: MutationResult(appId: record.appId, selector: record.selectors.canonical, status: status, message: message), updatedRecord: nil)
    }

    private func map(error: UpdateError) -> ItemStatus {
        switch error.code {
        case "tool_missing": return .tool_missing
        case "permission_denied": return .permission_denied
        case "validation_failed": return .validation_failed
        case "precondition_failed": return .precondition_failed
        default: return .runtime_failed
        }
    }

    private func classifyProcessFailure(_ result: ProcessResult) -> ItemStatus {
        let stderr = result.stderr.lowercased()
        if stderr.contains("not found") || stderr.contains("no such file") {
            return .tool_missing
        }
        if stderr.contains("permission") || stderr.contains("not permitted") || stderr.contains("operation not permitted") {
            return .permission_denied
        }
        return .runtime_failed
    }

    private func stringDetail(_ action: PlanAction, key: String) -> String? {
        guard let value = action.details?[key] else { return nil }
        switch value {
        case .string(let string): return string
        case .int(let int): return String(int)
        case .double(let double): return String(double)
        default: return nil
        }
    }

    private func nonEmptyMessage(_ message: String, fallback: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
