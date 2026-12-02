import AppIntents
import FocusSignalCore

/// App Intents entity identity is the profile's stable alias, never its editable name.
struct ShortcutAppProfileEntity: AppEntity, Identifiable {
    let id: String
    let displayName: String

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Distracting app")
    static let defaultQuery = ShortcutAppProfileEntityQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)", subtitle: "\(id)")
    }

    init(profile: ShortcutAppProfile) {
        id = profile.alias
        displayName = profile.displayName
    }
}
struct ShortcutAppProfileEntityQuery: EntityStringQuery {
    func suggestedEntities() async throws -> [ShortcutAppProfileEntity] {
        try catalog().intentProfiles().map(ShortcutAppProfileEntity.init(profile:))
    }

    func entities(for identifiers: [String]) async throws -> [ShortcutAppProfileEntity] {
        try catalog().intentProfiles(forAliases: identifiers).map(ShortcutAppProfileEntity.init(profile:))
    }

    func entities(matching string: String) async throws -> [ShortcutAppProfileEntity] {
        try catalog().intentProfiles(matching: string).map(ShortcutAppProfileEntity.init(profile:))
    }

    private func catalog() throws -> ShortcutAppProfileCatalog {
        let runtime = try ScreenTimeRuntime()
        return try ShortcutAppProfileStore(directory: runtime.store.directory).read()
    }
}

enum ShortcutAppOpenOutcome: Equatable {
    case ignored
    case verificationReceived
    case belowThreshold
    case interventionReached
}

/// The legacy action and the new entity-based action share the same event processor.
/// Verification is consumed first and is never appended to SessionDatabase or uploaded.
enum ShortcutAppOpenProcessor {
    static func process(alias: String, automationReturnURL: String? = nil,
                        requireEnabledProfile: Bool = false, at date: Date = Date()) throws -> ShortcutAppOpenOutcome {
        guard ScreenTimeRuntime.isShortcutDemoBuild else { return .ignored }
        let runtime = try ScreenTimeRuntime()
        let profileStore = try ShortcutAppProfileStore(directory: runtime.store.directory)
        let profiles = try profileStore.read()
        let profile = profiles.profile(forAlias: alias)
        if requireEnabledProfile, profile?.isEnabled != true { return .ignored }

        if profile?.isEnabled == true {
            let setupStore = try ShortcutAutomationSetupStore(directory: runtime.store.directory)
            var matchedVerification = false
            _ = try setupStore.update {
                matchedVerification = $0.consumeVerificationEvent(for: alias, at: date)
            }
            if matchedVerification { return .verificationReceived }
        }

        let effectiveReturnURL = profiles.effectiveReturnURL(for: alias, automationValue: automationReturnURL)
        let didTrigger = try runtime.mutate(at: date) { state in
            state.recordShortcutOpen(appID: alias, returnURL: effectiveReturnURL, at: date) != nil
        }
        return didTrigger ? .interventionReached : .belowThreshold
    }
}

/// Recommended one-action path on iOS 26+. The system may deny or require confirmation for
/// a background-to-foreground transition; in that case the event remains saved and we direct
/// the user to open FocusSignal manually or install the conditional-URL fallback.
@available(iOS 26.0, *)
struct ActivateFocusSignalIntent: AppIntent {
    static let title: LocalizedStringResource = "Activate FocusSignal"
    static let description = IntentDescription(
        "Records an open of the selected distracting app and brings FocusSignal forward only when an intervention is due."
    )
    static var isDiscoverable: Bool { ScreenTimeRuntime.isShortcutDemoBuild }
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Distracting app")
    var profile: ShortcutAppProfileEntity

    func perform() async throws -> some IntentResult {
        let outcome = try ShortcutAppOpenProcessor.process(
            alias: profile.id,
            requireEnabledProfile: true
        )
        guard outcome == .interventionReached,
              systemContext.currentMode == .background else {
            return .result()
        }

        let dialog = IntentDialog("FocusSignal has an intervention ready to show.")
        guard systemContext.currentMode.canContinueInForeground else {
            throw needsToContinueInForegroundError(
                IntentDialog("The intervention is saved. Open FocusSignal manually or use the conditional-URL automation."),
                alwaysConfirm: true
            )
        }
        do {
            try await continueInForeground(dialog, alwaysConfirm: false)
        } catch {
            throw needsToContinueInForegroundError(
                IntentDialog("The intervention is saved, but iOS did not open FocusSignal. Open it manually or use the conditional-URL automation."),
                alwaysConfirm: true
            )
        }
        return .result()
    }
}
