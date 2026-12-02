import AppIntents
import FocusSignalCore

/// Runs from an app-open personal automation without bringing FocusSignal forward.
/// Returns `true` only when a pending intervention has been saved.
struct RecordShortcutAppOpenIntent: AppIntent {
    static let title: LocalizedStringResource = "Record FocusSignal App Open"
    static let description = IntentDescription(
        "Counts this app open and returns true only when FocusSignal needs to show an intervention."
    )

    // iOS 16.4–25 compatibility. On iOS 26+, supportedModes below explicitly prefers background.
    static var openAppWhenRun: Bool { false }

    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "FocusSignal app alias", default: "feed")
    var appAlias: String

    @Parameter(title: "Return URL (optional)", default: "")
    var returnURL: String

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let outcome = try ShortcutAppOpenProcessor.process(alias: appAlias, automationReturnURL: returnURL)
        // Verification events intentionally return false so the existing If/URL fallback
        // remains quiet and the verification attempt never enters study records.
        return .result(value: outcome == .interventionReached)
    }
}
