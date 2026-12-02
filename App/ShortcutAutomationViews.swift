import SwiftUI
import FocusSignalCore

struct ShortcutAutomationGuideView: View {
    @ObservedObject var model: SessionViewModel
    let alias: String
    @State private var method: ShortcutAutomationMethod

    init(model: SessionViewModel, alias: String) {
        self.model = model
        self.alias = alias
        _method = State(initialValue: model.automationMethod(alias: alias))
    }

    private var profile: ShortcutAppProfile? { model.appProfiles.profile(forAlias: alias) }
    private var isVerified: Bool {
        if case .verified = model.automationVerificationStatus(alias: alias) { return true }
        return false
    }

    var body: some View {
        Group {
            if let profile {
                guide(for: profile)
            } else {
                ContentUnavailableView("App Profile Removed", systemImage: "trash",
                                       description: Text("This setup guide is no longer available."))
            }
        }
        .navigationTitle("App Automation Setup")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !Self.dynamicForegroundAvailable, method == .activateIntent {
                method = .conditionalURL
            }
            model.setAutomationMethod(method, alias: alias)
        }
        .onChange(of: method) { _, newValue in
            model.setAutomationMethod(newValue, alias: alias)
        }
    }

    @ViewBuilder
    private func guide(for profile: ShortcutAppProfile) -> some View {
        Form {
            Section {
                Text("iOS requires you to create Personal Automations. FocusSignal cannot create, inspect, or keep them enabled for you. Create one automation for \(profile.displayName); you only need to do this once, not every focus session.")
                    .font(.subheadline)
                Text("Your profile and its alias stay on this device. The app name is a label you choose; it is not an installed-app scan.")
                    .font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("Before you start")
            }

            Section("Choose a setup method") {
                if #available(iOS 26.0, *) {
                    Picker("Automation method", selection: $method) {
                        Text(ShortcutAutomationMethod.activateIntent.title).tag(ShortcutAutomationMethod.activateIntent)
                        Text(ShortcutAutomationMethod.conditionalURL.title).tag(ShortcutAutomationMethod.conditionalURL)
                    }
                    .accessibilityIdentifier("automationMethodPicker")
                    Text(method == .activateIntent
                         ? "Recommended on iOS 26 and later. FocusSignal stays in the background until it needs to show an intervention. iOS may still require confirmation or decline to bring it forward."
                         : "Use this established method if the single-action method does not reliably open FocusSignal.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Recommended method", value: ShortcutAutomationMethod.conditionalURL.title)
                    Text("The single-action dynamic foreground method requires iOS 26 or later. Use the conditional-URL fallback on this device.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Set up \(profile.displayName)") {
                if #available(iOS 26.0, *), method == .activateIntent {
                    numberedStep(1, "In Shortcuts, open Automation, tap +, choose App, and select \(profile.displayName). Choose Is Opened and Run Immediately.")
                    numberedStep(2, "Add the Activate FocusSignal action and choose the \(profile.displayName) profile. Save the Personal Automation.")
                    Text("No alias entry, return URL, If statement, or intervention URL is needed in this automation.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    numberedStep(1, "In Shortcuts, open Automation, tap +, choose App, and select \(profile.displayName). Choose Is Opened and Run Immediately.")
                    numberedStep(2, "Add Record FocusSignal App Open. Set its alias to \(profile.alias). The alias is stable even if you rename this profile.")
                    numberedStep(3, "Add If for the action result being true. Inside it, open the URL focussignal-shortcuts://intervention. Leave Otherwise empty. The Return URL is optional and is used only when you choose Continue.")
                    Text("A Return URL saved in this profile takes precedence over one entered in the Shortcuts action. App-specific URL schemes may be undocumented; test them on your iPhone. If one fails, return to the app manually.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section("Verify this app-open event") {
                AutomationVerificationBadge(status: model.automationVerificationStatus(alias: alias))
                    .accessibilityIdentifier("automationStatus.\(alias)")
                if model.automationVerificationStatus(alias: alias) == .waiting {
                    Text("FocusSignal is waiting up to 10 minutes. Leave FocusSignal, open \(profile.displayName) from its icon, then return here. The matching event is consumed as verification and excluded from any active session.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Cancel verification", role: .cancel) { model.cancelAutomationVerification() }
                        .accessibilityIdentifier("automation.cancelVerification")
                } else {
                    Text("Verification confirms that FocusSignal received an event for this profile. It cannot inspect the automation, prove it is enabled, or identify whether the event came from a Personal Automation or a manually run Shortcut. Open the real app during this check.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(isVerified ? "Verify Again" : "Start Verification") {
                        model.beginAutomationVerification(alias: alias, method: method)
                    }
                    .disabled(!profile.isEnabled)
                    .accessibilityIdentifier("automation.verify.\(alias)")
                }
            }

            Section("Use it in a focus session") {
                Text("Select \(profile.displayName) in Set Up Focus Session. Its automation reports each open; the session condition determines when an intervention is due. With no active session, the action stays quiet.")
                if !profile.isEnabled {
                    Text("This profile is disabled. Enable it in Manage Distracting Apps before creating a session or verifying it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("automationGuide.\(alias)")
    }

    private func numberedStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline.monospacedDigit()).foregroundStyle(.indigo)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    private static var dynamicForegroundAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
}

struct AutomationVerificationBadge: View {
    let status: ShortcutAutomationVerificationStatus

    var body: some View {
        switch status {
        case .disabled:
            Label("Disabled", systemImage: "pause.circle").foregroundStyle(.secondary)
        case .unverified:
            Label("Not verified", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        case .waiting:
            Label("Waiting for app open", systemImage: "hourglass").foregroundStyle(.orange)
        case .verified(let date):
            Label("Event received · \(date.formatted(date: .abbreviated, time: .shortened))",
                  systemImage: "checkmark.seal.fill").foregroundStyle(.green)
        }
    }
}
