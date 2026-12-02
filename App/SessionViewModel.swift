import SwiftUI
import FamilyControls
import UIKit
import FocusSignalCore

@MainActor
final class SessionViewModel: ObservableObject {
    @Published var database = SessionDatabase()
    @Published var errorMessage: String?
    @Published var presentedResultsID: UUID?
    @Published var demoFeedback = ""
    @Published var isAuthorizing = false
    @Published var studyConsent = false
    @Published private(set) var appProfiles = ShortcutAppProfileCatalog.compatibilityDefaults
    @Published private(set) var automationSetup = ShortcutAutomationSetupCatalog()
    private var runtime: ScreenTimeRuntime?
    private var appProfileStore: ShortcutAppProfileStore?
    private var automationSetupStore: ShortcutAutomationSetupStore?
    private var refreshCount = 0

    var active: FocusSession? { database.activeSession }
    var canMonitor: Bool { runtime?.canMonitor == true }
    var isShortcutDemoBuild: Bool { ScreenTimeRuntime.isShortcutDemoBuild }
    var isReady: Bool { runtime != nil }
    var allowsDeveloperConditionOverride: Bool { isUITesting }
    var results: FocusSession? { database.sessions.first { $0.id == presentedResultsID } }
    var selectedAppAliases: Set<String> { Set(appProfiles.selectedProfiles.map(\.alias)) }
    private var isUITesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-testing")
        #else
        false
        #endif
    }

    func exportCSV(sessionID: UUID? = nil) -> String {
        let sessions = sessionID.map { id in database.sessions.filter { $0.id == id } } ?? database.sessions
        return SessionCSVExporter.csv(sessions: sessions)
    }

    init() {
        do {
            let runtime = try ScreenTimeRuntime()
            self.runtime = runtime
            let profileStore = try ShortcutAppProfileStore(directory: runtime.store.directory)
            self.appProfileStore = profileStore
            let setupStore = try ShortcutAutomationSetupStore(directory: runtime.store.directory)
            self.automationSetupStore = setupStore
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--ui-testing-reset") && ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                try runtime.deleteAll()
                try profileStore.reset()
                try setupStore.reset()
            }
            #endif
            do { appProfiles = try profileStore.read() }
            catch { errorMessage = error.localizedDescription }
            do { automationSetup = try setupStore.read() }
            catch { errorMessage = error.localizedDescription }
            try runtime.reconcile()
            database = try runtime.store.read()
        } catch { errorMessage = error.localizedDescription }
        fetchFromCloud()
    }

    func updateAppProfiles(_ change: (inout ShortcutAppProfileCatalog) throws -> Void) throws {
        guard let appProfileStore else { throw FocusError.corruptStore }
        appProfiles = try appProfileStore.update(change)
    }

    func addAppPreset(_ preset: ShortcutAppPreset) throws {
        try updateAppProfiles { try $0.addPreset(preset) }
    }

    @discardableResult
    func addCustomApp(displayName: String, returnURL: String?) throws -> String {
        var createdAlias: String?
        try updateAppProfiles { createdAlias = try $0.addCustom(displayName: displayName, returnURL: returnURL) }
        guard let createdAlias else { throw ShortcutAppProfileError.corruptStore }
        return createdAlias
    }

    func editAppProfile(alias: String, displayName: String, isEnabled: Bool, returnURL: String?) throws {
        try updateAppProfiles {
            try $0.update(alias: alias, displayName: displayName, isEnabled: isEnabled, returnURL: returnURL)
        }
    }

    func setAppEnabled(_ enabled: Bool, alias: String) throws {
        try updateAppProfiles { try $0.setEnabled(enabled, for: alias) }
    }

    func setAppSelected(_ selected: Bool, alias: String) throws {
        try updateAppProfiles { try $0.setSelected(selected, for: alias) }
    }

    func deleteAppProfile(alias: String) throws {
        try updateAppProfiles { $0.delete(alias: alias) }
        if let automationSetupStore {
            automationSetup = try automationSetupStore.update { $0.removeProfile(alias: alias) }
        }
    }

    func automationVerificationStatus(alias: String) -> ShortcutAutomationVerificationStatus {
        let enabled = appProfiles.profile(forAlias: alias)?.isEnabled == true
        return automationSetup.status(for: alias, enabled: enabled)
    }

    func automationMethod(alias: String) -> ShortcutAutomationMethod {
        automationSetup.record(for: alias)?.preferredMethod
            ?? ShortcutAutomationMethod.recommended(dynamicForegroundAvailable: Self.supportsDynamicForeground)
    }

    func setAutomationMethod(_ method: ShortcutAutomationMethod, alias: String) {
        guard let automationSetupStore else { return }
        do {
            automationSetup = try automationSetupStore.update { $0.setPreferredMethod(method, for: alias) }
        } catch { errorMessage = error.localizedDescription }
    }

    func beginAutomationVerification(alias: String, method: ShortcutAutomationMethod) {
        guard appProfiles.profile(forAlias: alias)?.isEnabled == true,
              let automationSetupStore else { return }
        do {
            automationSetup = try automationSetupStore.update {
                $0.beginVerification(for: alias, method: method)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func cancelAutomationVerification() {
        guard let automationSetupStore else { return }
        do {
            automationSetup = try automationSetupStore.update { $0.cancelPendingVerifications() }
        } catch { errorMessage = error.localizedDescription }
    }

    private static var supportsDynamicForeground: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    func refresh(force: Bool = false) {
        guard let runtime else { return }
        perform {
            let previousID = active?.id
            refreshCount += 1
            if force || refreshCount % 5 == 0 { try runtime.reconcile() }
            let updated = try runtime.store.read()
            if updated != database { database = updated }
            if let automationSetupStore {
                let updatedSetup = try automationSetupStore.read()
                if updatedSetup != automationSetup { automationSetup = updatedSetup }
            }
            if let previousID, active == nil { presentedResultsID = previousID }
            captureStudyDataIfAllowed()
        }
    }

    func authorize() async {
        isAuthorizing = true
        defer { isAuthorizing = false }
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            refresh(force: true)
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func start(title: String, mode: TriggerMode, configuration: SessionConfiguration,
               experimentCondition: ExperimentCondition? = nil,
               selection: FamilyActivitySelection, demoAppIDs: Set<String>) -> Bool {
        guard let runtime else { return false }
        let cloud = SupabaseManager.shared
        let profile = cloud.participantEnrollment
        let localDemo = mode == .simulated
        // Only local demos and UI tests may select an arm. Normal study sessions use
        // the server-issued assignment. Local demos never enter the upload queue.
        guard isUITesting || localDemo ||
                (studyConsent && cloud.userID != nil && profile?.ownerID == cloud.userID && profile?.isValid == true) else {
            errorMessage = "Sign in, connect to receive your assigned study condition, and consent before starting a study session."
            return false
        }
        let assignedCondition: ExperimentCondition?
        if isUITesting || localDemo {
            assignedCondition = experimentCondition
        } else {
            assignedCondition = profile?.condition
        }
        let uploadToStudy = !isUITesting && !localDemo
        let consentAt = Date()
        let newID = UUID()
        let succeeded = perform {
            if uploadToStudy {
                try cloud.enroll(id: newID, consentAt: consentAt)
            }
            if let automationSetupStore {
                automationSetup = try automationSetupStore.update { $0.cancelPendingVerifications() }
            }
            try runtime.start(title: title, mode: mode, configuration: configuration,
                              experimentCondition: assignedCondition, participantCode: uploadToStudy ? profile?.participantCode : nil,
                              selection: selection, demoAppIDs: demoAppIDs, sessionID: newID)
            presentedResultsID = nil
            demoFeedback = ""
            database = try runtime.store.read()
            if active != nil {
                captureStudyDataIfAllowed()
            }
        }
        return succeeded
    }

    @discardableResult
    func reportIntent(_ intent: ReportedIntent, trigger: TriggerRecord) -> Bool {
        guard let runtime, let session = active else { return false }
        var accepted = false
        let succeeded = perform {
            accepted = try runtime.mutate {
                $0.reportIntent(sessionID: session.id, triggerID: trigger.id, intent: intent, at: Date())
            }
            database = try runtime.store.read()
            if !accepted { throw FocusError.invalidDecision }
        }
        return succeeded && accepted
    }

    func attempt(appID: String, force: Bool = false) {
        guard let runtime, let session = active else { return }
        perform {
            let trigger = try runtime.mutate { state in
                state.simulateAttempt(sessionID: session.id, appID: appID, at: Date(), force: force)
            }
            database = try runtime.store.read()
            if !session.apps.contains(where: { $0.id == appID }) {
                demoFeedback = "Ignored: this app isn’t selected."
            } else if session.allowedAppIDs.contains(appID) {
                demoFeedback = "Allowed until this session ends."
            } else if trigger != nil {
                demoFeedback = "Simulated intervention triggered."
            } else {
                demoFeedback = "\(active?.attemptTimes.count ?? 0) of \(session.configuration.attemptThreshold) attempts in the current window."
            }
        }
    }

    @discardableResult
    func handleExternalURL(_ url: URL, at date: Date = Date()) -> Bool {
        if ShortcutInterventionURL.route(from: url) != nil {
            return handleShortcutIntervention(url)
        }
        guard let appID = ShortcutAttemptURL.appID(from: url),
              let runtime, let session = active, session.mode == .shortcuts,
              session.participantCode == nil else { return false }
        return perform {
            let trigger = try runtime.mutate(at: date) {
                $0.recordShortcutAttempt(sessionID: session.id, appID: appID, at: date)
            }
            database = try runtime.store.read()
            if !session.apps.contains(where: { $0.id == appID }) {
                demoFeedback = "Ignored: this Shortcuts app alias isn’t selected."
            } else if session.allowedAppIDs.contains(appID) {
                demoFeedback = "Ignored: this app is currently exempt from interruption."
            } else if trigger != nil {
                demoFeedback = "Shortcuts app-open threshold reached."
            } else {
                demoFeedback = "\(active?.attemptTimes.count ?? 0) of \(session.configuration.attemptThreshold) app opens in the current window."
            }
        }
    }

    @discardableResult
    func handleShortcutIntervention(_ url: URL) -> Bool {
        guard let route = ShortcutInterventionURL.route(from: url), let runtime else { return false }
        do {
            try runtime.reconcile()
            let updated = try runtime.store.read()
            guard let session = updated.activeSession,
                  session.mode == .shortcuts,
                  let pendingTriggerID = session.pendingTriggerID,
                  route.sessionID == nil || route.sessionID == session.id,
                  route.triggerID == nil || route.triggerID == pendingTriggerID else {
                database = updated
                return false
            }
            database = updated
            demoFeedback = "Shortcuts app-open threshold reached. Choose Continue to proceed to that app if a return URL was configured."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func decide(_ decision: Decision, trigger: TriggerRecord, continueReason: ContinueReason? = nil) {
        guard let runtime, let session = active, let appID = trigger.appID else { return }
        var returnDestination: URL?
        let succeeded = perform {
            let accepted = try runtime.mutate {
                $0.decide(sessionID: session.id, appID: appID, triggerID: trigger.id,
                          decision: decision, at: Date(), continueReason: continueReason)
            }
            database = try runtime.store.read()
            if !accepted { throw FocusError.invalidDecision }
            if decision == .continue, session.mode == .shortcuts,
               let canonical = ShortcutReturnURL.canonicalString(trigger.returnURL) {
                returnDestination = URL(string: canonical)
                demoFeedback = "Continue recorded for this open. Later app opens can be evaluated again; returning now."
            } else if decision == .continue, session.mode == .shortcuts {
                demoFeedback = "Continue recorded for this open. Switch back manually; later app opens can be evaluated again."
            } else if decision == .continue {
                demoFeedback = "Continue recorded. This app alias is allowed until the session ends. Switch back to the app manually."
            } else {
                demoFeedback = "Go Back recorded. The configured cooldown is active."
            }
        }
        guard succeeded, let returnDestination else { return }
        UIApplication.shared.open(returnDestination) { [weak self] didOpen in
            guard !didOpen else { return }
            Task { @MainActor [weak self] in
                self?.demoFeedback = "Continue is recorded, but iOS could not open the return URL. Switch back to the app manually."
            }
        }
    }

    func end(cancelled: Bool = false) {
        guard let runtime, let id = active?.id else { return }
        perform {
            try runtime.end(id, status: cancelled ? .cancelled : .completed)
            database = try runtime.store.read()
            presentedResultsID = id
            captureStudyDataIfAllowed()
        }
    }

    @discardableResult
    func rate(sessionID: UUID, usefulness: Int, annoyance: Int,
              endReason: SessionEndReason?, returnedToTask: TaskReturnReport?) -> Bool {
        guard let runtime else { return false }
        let saved = perform {
            try runtime.mutate {
                try $0.rate(sessionID: sessionID, usefulness: usefulness, annoyance: annoyance,
                            endReason: endReason, returnedToTask: returnedToTask)
            }
            database = try runtime.store.read()
        }
        guard saved else { return false }
        guard !isUITesting else { return true }

        // Rating changes happen after the session's initial upload. Force the latest
        // revision through Azure now instead of waiting for the normal retry interval.
        Task { await SupabaseManager.shared.retry() }
        return true
    }

    func syncAllToCloud() {
        guard !isUITesting else { return }
        SupabaseManager.shared.capture(database.sessions)
        Task { await SupabaseManager.shared.retry() }
    }

    func fetchFromCloud() {
        guard !isUITesting else { return }
        Task { await SupabaseManager.shared.fetchHistory() }
    }

    func deleteAll() {
        guard let runtime else { return }
        perform {
            try runtime.deleteAll()
            database = try runtime.store.read()
            presentedResultsID = nil
            demoFeedback = ""
        }
    }

    @discardableResult
    private func perform(_ work: () throws -> Void) -> Bool {
        do { try work(); captureStudyDataIfAllowed(); return true }
        catch { errorMessage = error.localizedDescription; return false }
    }

    private func captureStudyDataIfAllowed() {
        guard !isUITesting else { return }
        SupabaseManager.shared.capture(database.sessions)
    }
}
