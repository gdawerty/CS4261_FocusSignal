import SwiftUI
import Combine
import FamilyControls
import FocusSignalCore

struct FocusRootView: View {
    @ObservedObject var model: SessionViewModel
    @Environment(\.scenePhase) private var scenePhase
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            if let session = model.active {
                ActiveSessionView(model: model, session: session)
            } else if let session = model.results {
                SessionResultsView(model: model, sessionID: session.id)
            } else {
                HomeView(model: model)
            }
        }
        .onReceive(refresh) { _ in
            if scenePhase == .active { model.refresh() }
        }
        .sheet(item: Binding(get: { model.active?.pendingTrigger }, set: { _ in })) { trigger in
            FrictionView(model: model, trigger: trigger).interactiveDismissDisabled()
        }
        .onOpenURL { _ = model.handleExternalURL($0) }
        .alert("FocusSignal", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }
}

private struct HomeView: View {
    @ObservedObject var model: SessionViewModel
    @State private var showingSetup = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "scope").font(.system(size: 44)).foregroundStyle(.indigo).accessibilityHidden(true)
                    Text("Make room for focus.").font(.largeTitle.bold())
                    Text("Choose the apps that distract you. Get a moment to reconsider when their usage adds up during your study session.")
                        .foregroundStyle(.secondary)
                    Button("Set Up Focus Session") { showingSetup = true }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .accessibilityIdentifier("setupSession").disabled(!model.isReady)
                }.padding(.vertical, 12)
            }
            Section("Study account") {
                NavigationLink {
                    StudyAccountView(model: model)
                } label: {
                    Label("Sign in / create account", systemImage: "person.crop.circle")
                        .foregroundStyle(.indigo)
                }
                .accessibilityIdentifier("studyAccountLink")
                Text("Sign in and give study-upload consent before starting a session.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Distracting apps") {
                NavigationLink {
                    ManageDistractingAppsView(model: model)
                } label: {
                    Label("Manage Distracting Apps", systemImage: "square.stack.3d.up")
                        .foregroundStyle(.indigo)
                }
                .accessibilityIdentifier("manageDistractingApps")
                Text("Save app profiles and choose which ones to include in each focus session.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Recent sessions") {
                if model.database.sessions.isEmpty {
                    Text("No focus sessions recorded yet.").foregroundStyle(.secondary).font(.subheadline)
                } else {
                    ForEach(model.database.sessions.suffix(3).reversed()) { session in
                        Button { model.presentedResultsID = session.id } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(session.title).foregroundStyle(.primary).font(.headline)
                                    Spacer()
                                    Text(session.status == .completed ? "Completed" : session.status == .cancelled ? "Cancelled" : "Active")
                                        .font(.caption2.bold())
                                        .foregroundStyle(session.status == .completed ? .green : .secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color(.systemGray6))
                                        .clipShape(Capsule())
                                }
                                Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(session.mode == .simulated ? "Demo" : session.mode == .shortcuts ? "Shortcuts · \(session.experimentCondition?.title ?? "Legacy")" : "Device")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                NavigationLink {
                    AllSessionsView(model: model)
                } label: {
                    Label(
                        model.database.sessions.isEmpty
                            ? "View All Past Sessions"
                            : "View All Past Sessions (\(model.database.sessions.count))",
                        systemImage: "clock.arrow.circlepath"
                    )
                    .foregroundStyle(.indigo)
                }
            }
            Section("Data export") {
                SessionCSVExportLink(
                    title: "Export All Test Data (CSV)",
                    filename: "FocusSignal-Test-Data.csv",
                    csv: model.exportCSV(),
                    accessibilityIdentifier: "export.allSessions"
                )
            }
        }
        .navigationTitle("FocusSignal")
        .sheet(isPresented: $showingSetup) {
            NavigationStack { FocusSetupView(model: model) }
        }
        .task {
            model.fetchFromCloud()
        }
    }
}

private struct AppProfileEditorRoute: Identifiable {
    let alias: String?
    var id: String { alias ?? "new-custom-app" }
}

private struct ManageDistractingAppsView: View {
    @ObservedObject var model: SessionViewModel
    @State private var editorRoute: AppProfileEditorRoute?
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                Text("These profiles are labels for your own Shortcuts automations. FocusSignal does not scan your phone or detect installed apps automatically.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                if model.appProfiles.profiles.isEmpty {
                    ContentUnavailableView("No Apps Saved", systemImage: "square.stack.3d.up", description: Text("Add a preset or create a custom profile."))
                }
                ForEach(model.appProfiles.profiles) { profile in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Button {
                                editorRoute = AppProfileEditorRoute(alias: profile.alias)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(profile.displayName).font(.headline).foregroundStyle(.primary)
                                    Text(profile.alias).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    if !profile.isEnabled {
                                        Text("Disabled for new sessions").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("appProfile.edit.\(profile.alias)")
                            Toggle("Enable \(profile.displayName)", isOn: Binding(
                                get: { profile.isEnabled },
                                set: { setEnabled($0, alias: profile.alias) }
                            ))
                            .labelsHidden()
                            .accessibilityIdentifier("appProfile.enabled.\(profile.alias)")
                        }
                        NavigationLink {
                            ShortcutAutomationGuideView(model: model, alias: profile.alias)
                        } label: {
                            HStack {
                                Label("Automation setup", systemImage: "bolt.horizontal.circle")
                                Spacer(minLength: 8)
                                AutomationVerificationBadge(status: model.automationVerificationStatus(alias: profile.alias))
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                        .accessibilityIdentifier("automationSetup.\(profile.alias)")
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Saved app profiles")
            } footer: {
                Text("Renaming a profile does not change its alias. Existing automations must keep using that alias.")
            }
            Section("Using a profile with Shortcuts") {
                Text("Open Automation Setup for each profile for version-specific steps. iOS 26 and later can use the single Activate FocusSignal action; earlier versions and devices can use the existing conditional-URL fallback. You still create one Personal Automation per real app.")
                Text("App names, aliases and return URLs are saved only on this device. A saved return URL overrides the automation’s Return URL field; if the saved URL is blank, the automation value remains the fallback.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Distracting Apps")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("Add a preset") {
                        ForEach(ShortcutAppPreset.allCases) { preset in
                            Button(preset.displayName) { addPreset(preset) }
                                .disabled(model.appProfiles.profile(forAlias: preset.alias) != nil)
                        }
                    }
                    Button("Add Custom App…", systemImage: "plus") {
                        editorRoute = AppProfileEditorRoute(alias: nil)
                    }
                } label: {
                    Label("Add App", systemImage: "plus")
                }
                .accessibilityIdentifier("addAppProfile")
            }
        }
        .sheet(item: $editorRoute) { route in
            NavigationStack {
                AppProfileEditorView(
                    model: model,
                    profile: route.alias.flatMap { model.appProfiles.profile(forAlias: $0) }
                )
            }
        }
        .alert("App profiles", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func addPreset(_ preset: ShortcutAppPreset) {
        do { try model.addAppPreset(preset) }
        catch { errorMessage = error.localizedDescription }
    }

    private func setEnabled(_ enabled: Bool, alias: String) {
        do { try model.setAppEnabled(enabled, alias: alias) }
        catch { errorMessage = error.localizedDescription }
    }
}

private struct AppProfileEditorView: View {
    @ObservedObject var model: SessionViewModel
    let profile: ShortcutAppProfile?
    @Environment(\.dismiss) private var dismiss
    @State private var displayName: String
    @State private var returnURL: String
    @State private var isEnabled: Bool
    @State private var copied = false
    @State private var errorMessage: String?
    @State private var confirmingDelete = false

    init(model: SessionViewModel, profile: ShortcutAppProfile?) {
        self.model = model
        self.profile = profile
        _displayName = State(initialValue: profile?.displayName ?? "")
        _returnURL = State(initialValue: profile?.returnURL ?? "")
        _isEnabled = State(initialValue: profile?.isEnabled ?? true)
    }

    var body: some View {
        Form {
            Section("App profile") {
                TextField("Display name", text: $displayName)
                    .textInputAutocapitalization(.words)
                    .accessibilityIdentifier("appProfile.displayName")
                if let profile {
                    LabeledContent("Shortcuts alias", value: profile.alias)
                        .font(.caption.monospaced())
                        .accessibilityIdentifier("appProfile.alias")
                    Button(copied ? "Alias copied" : "Copy alias") {
                        UIPasteboard.general.string = profile.alias
                        copied = true
                    }
                    .accessibilityIdentifier("appProfile.copyAlias")
                    Toggle("Enabled for new sessions", isOn: $isEnabled)
                        .accessibilityIdentifier("appProfile.editorEnabled")
                } else {
                    Text("FocusSignal will create a stable alias when you save. Use that alias in the Shortcuts action.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Optional return URL") {
                TextField("For example, instagram://app", text: $returnURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("appProfile.returnURL")
                if let suggestedURL = profile?.preset?.suggestedReturnURL,
                   returnURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Use suggested return URL") { returnURL = suggestedURL }
                        .accessibilityIdentifier("appProfile.useSuggestedReturnURL")
                    Text("Suggested: \(suggestedURL)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Text("This is only used after Continue. Preset links are editable suggestions; third-party app routing can vary. If left blank, FocusSignal uses the Return URL already set in that app’s automation, if any.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if profile != nil {
                Section {
                    Button("Delete App Profile", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("appProfile.delete")
                }
            }
        }
        .navigationTitle(profile == nil ? "Custom App" : "Edit App")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).accessibilityIdentifier("appProfile.save")
            }
        }
        .confirmationDialog("Delete this app profile?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete App Profile", role: .destructive) { deleteProfile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes it from future selections and Shortcuts profile management. Existing session records and active-session aliases are unchanged.")
        }
        .alert("Could Not Save App Profile", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save() {
        do {
            if let profile {
                try model.editAppProfile(alias: profile.alias, displayName: displayName,
                                         isEnabled: isEnabled, returnURL: returnURL)
            } else {
                _ = try model.addCustomApp(displayName: displayName, returnURL: returnURL)
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func deleteProfile() {
        guard let profile else { return }
        do {
            try model.deleteAppProfile(alias: profile.alias)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct AllSessionsView: View {
    @ObservedObject var model: SessionViewModel
    @State private var searchText = ""

    private var filteredSessions: [FocusSession] {
        let all = model.database.sessions.reversed()
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Array(all)
        }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            ($0.participantCode?.localizedCaseInsensitiveContains(searchText) == true) ||
            $0.mode.rawValue.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        List {
            if filteredSessions.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "No Sessions Recorded" : "No Matching Sessions",
                    systemImage: "clock.badge.questionmark",
                    description: Text(searchText.isEmpty ? "Complete a focus session or fetch your past sessions from Supabase." : "Try adjusting your search query.")
                )
            } else {
                ForEach(filteredSessions) { session in
                    NavigationLink {
                        SessionResultsView(model: model, sessionID: session.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(session.title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text(session.status == .completed ? "Completed" : session.status == .cancelled ? "Cancelled" : "Active")
                                    .font(.caption2.bold())
                                    .foregroundStyle(session.status == .completed ? .green : .secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(.systemGray6))
                                    .clipShape(Capsule())
                            }
                            HStack {
                                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                Text("·")
                                Text(session.mode == .simulated ? "Demo" : session.mode == .shortcuts ? "Shortcuts" : "Device")
                                if let condition = session.experimentCondition {
                                    Text("(\(condition.title))")
                                }
                                if let code = session.participantCode {
                                    Text("· ID: \(code)")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            HStack(spacing: 12) {
                                Label("\(session.triggers.count) interventions", systemImage: "hand.raised")
                                Label("\(session.decisions.count) decisions", systemImage: "arrow.triangle.branch")
                                if let ratings = session.ratings {
                                    Label("★ \(ratings.usefulness)/5", systemImage: "star.fill")
                                        .foregroundStyle(.orange)
                                }
                            }
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .accessibilityIdentifier("pastSessionRow")
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search by title or participant code")
        .navigationTitle("All Past Sessions")
        .refreshable {
            model.fetchFromCloud()
        }
        .task {
            model.fetchFromCloud()
        }
    }
}

private struct FocusSetupView: View {
    @ObservedObject var model: SessionViewModel
    @ObservedObject private var cloud = SupabaseManager.shared
    @ObservedObject private var authorization = AuthorizationCenter.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title = "Studying"
    @State private var experimentCondition = ExperimentCondition.behaviorTriggered
    @State private var mode = ScreenTimeRuntime.isShortcutDemoBuild ? TriggerMode.shortcuts : .simulated
    @State private var configuration = SessionConfiguration()
    @State private var selection = FamilyActivitySelection(includeEntireCategory: false)
    @State private var picking = false
    var body: some View {
        Form {
            Section("Session") {
                TextField("What are you focusing on?", text: $title).accessibilityIdentifier("sessionTitle")
                if model.isShortcutDemoBuild {
                    Label("Shortcuts app-open prototype", systemImage: "arrowshape.turn.up.right")
                        .accessibilityIdentifier("sessionMode")
                } else {
                    Picker("Mode", selection: $mode) {
                        Text("Demo").tag(TriggerMode.simulated)
                        Text("Shortcuts").tag(TriggerMode.shortcuts)
                        Text("Real device").tag(TriggerMode.deviceActivity)
                    }.pickerStyle(.segmented).accessibilityIdentifier("sessionMode")
                }
                Picker("Session length", selection: $configuration.durationMinutes) {
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) minutes").tag($0) }
                }
            }
            if mode == .shortcuts {
                Section("Experiment") {
                    if model.allowsDeveloperConditionOverride {
                        Picker("Test condition", selection: $experimentCondition) {
                            ForEach(ExperimentCondition.allCases, id: \.self) { condition in
                                Text(condition.title).tag(condition)
                            }
                        }.pickerStyle(.segmented).accessibilityIdentifier("experimentCondition")
                        Text("UI-test override only. Test sessions are not uploaded.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let enrollment = cloud.participantEnrollment,
                              enrollment.ownerID == cloud.userID {
                        LabeledContent("Assigned condition", value: enrollment.condition.title)
                            .accessibilityIdentifier("assignedExperimentCondition")
                        Text(enrollment.condition == .everyOpen
                             ? "One reported app open triggers an intervention. A shared 60-second cooldown applies after each decision."
                             : "Triggers after 3 reported opens within 5 minutes. A shared 60-second cooldown applies after each decision.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Assigned condition", value: "Awaiting consent and connection")
                            .accessibilityIdentifier("assignedExperimentCondition")
                        Text("After you consent, FocusSignal receives your condition automatically. It cannot be changed for study sessions.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Shortcuts app-open automations") {
                    Text("Profiles are local labels, not an automatically detected list of installed apps. Create one App → Is Opened automation for each profile, and use its stable alias in Record FocusSignal App Open. Keep the existing If result is true → focussignal-shortcuts://intervention → Open URLs flow.")
                    NavigationLink("Manage Distracting Apps") {
                        ManageDistractingAppsView(model: model)
                    }
                    .accessibilityIdentifier("manageDistractingAppsFromSetup")
                    ForEach(model.appProfiles.enabledProfiles) { profile in
                        Toggle(profile.displayName, isOn: Binding(
                            get: { model.appProfiles.selectedAliases.contains(profile.alias) },
                            set: { updateSelection($0, alias: profile.alias) }
                        ))
                        .accessibilityIdentifier("setupApp.\(profile.alias)")
                        if model.appProfiles.selectedAliases.contains(profile.alias) {
                            Text("Shortcuts alias: \(profile.alias)").font(.caption.monospaced())
                        }
                    }
                    if model.selectedAppAliases.isEmpty {
                        Text("Select at least one enabled app to start a session.").font(.footnote).foregroundStyle(.red)
                    }
                }
            } else if mode == .simulated {
                Section {
                    Text("Local developer test only. Choose either condition to exercise the trigger logic. These simulated sessions stay on this device and are never uploaded.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("Local test condition", selection: $experimentCondition) {
                        ForEach(ExperimentCondition.allCases, id: \.self) { condition in
                            Text(condition.title).tag(condition)
                        }
                    }.pickerStyle(.segmented).accessibilityIdentifier("localTestCondition")
                    NavigationLink("Manage Distracting Apps") {
                        ManageDistractingAppsView(model: model)
                    }
                    ForEach(model.appProfiles.enabledProfiles) { profile in
                        Toggle(profile.displayName, isOn: Binding(
                            get: { model.appProfiles.selectedAliases.contains(profile.alias) },
                            set: { updateSelection($0, alias: profile.alias) }
                        ))
                        .accessibilityIdentifier("setupApp.\(profile.alias)")
                    }
                    Picker("Cooldown after a decision", selection: $configuration.cooldownSeconds) {
                        Text("None (demo)").tag(0.0)
                        Text("30 seconds").tag(30.0)
                        Text("60 seconds").tag(60.0)
                    }
                } header: { Text("Simulated distracting apps") }
            } else {
                Section("Screen Time access") {
                    if !model.canMonitor {
                        Text("Real mode requires a physical iPhone, Family Controls signing, and an App Group. Demo mode works here without those.")
                    }
                    Label(ScreenTimeRuntime.authorized ? "Access allowed" : "Access needed", systemImage: ScreenTimeRuntime.authorized ? "checkmark.shield" : "hand.raised")
                    Button(model.isAuthorizing ? "Requesting access…" : "Allow Screen Time Access") { Task { await model.authorize() } }
                        .disabled(!model.canMonitor || model.isAuthorizing)
                    Button("Choose Distracting Apps (\(selection.applicationTokens.count))") { picking = true }
                        .disabled(!model.canMonitor || !ScreenTimeRuntime.authorized)
                    if !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty {
                        Text("Remove entire categories and websites. This version supports individual apps only.").foregroundStyle(.red)
                    }
                    ForEach(Array(selection.applicationTokens), id: \.self) { Label($0) }
                }
                Section {
                    Picker("Combined usage threshold", selection: $configuration.usageThresholdSeconds) {
                        Text("30 seconds").tag(30)
                        Text("60 seconds").tag(60)
                        Text("2 minutes").tag(120)
                    }
                    Text("Only selected apps count. Productive apps you leave unselected remain available. Usage before this session is excluded.")
                    Text("One usage threshold is armed for this session. iOS controls the callback and shield timing.")
                        .font(.footnote).foregroundStyle(.secondary)
                } header: { Text("When to intervene") }
            }
            Section {
                Text(mode == .shortcuts
                     ? "Continue proceeds this time; it does not exempt the app for the session. Later opens can be evaluated again after the shared cooldown."
                     : "Continue allows the chosen app for the rest of this session. Go Back leaves the shield in place.")
                    .font(.footnote)
                Button("Start Focus Session") {
                    if model.start(title: title, mode: mode, configuration: configuration,
                                   experimentCondition: mode == .simulated || model.allowsDeveloperConditionOverride ? experimentCondition : nil,
                                   selection: selection, demoAppIDs: model.selectedAppAliases) { dismiss() }
                }.accessibilityIdentifier("startFocusSession")
                    .disabled(mode == .simulated || mode == .shortcuts
                              ? (model.selectedAppAliases.isEmpty || (mode == .shortcuts && !model.allowsDeveloperConditionOverride &&
                                 (cloud.userID == nil || cloud.participantEnrollment?.ownerID != cloud.userID ||
                                  cloud.participantEnrollment == nil || !model.studyConsent)))
                              : (!model.canMonitor || !ScreenTimeRuntime.authorized || selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty ||
                                 (!model.allowsDeveloperConditionOverride && (cloud.userID == nil || cloud.participantEnrollment?.ownerID != cloud.userID || cloud.participantEnrollment == nil || !model.studyConsent))))
            }
        }
        .navigationTitle("Set up focus")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .familyActivityPicker(isPresented: $picking, selection: $selection)
    }

    private func updateSelection(_ selected: Bool, alias: String) {
        do { try model.setAppSelected(selected, alias: alias) }
        catch { model.errorMessage = error.localizedDescription }
    }
}

private struct ActiveSessionView: View {
    @ObservedObject var model: SessionViewModel
    let session: FocusSession
    @State private var cancelling = false
    private var shortcutURLScheme: String {
        model.isShortcutDemoBuild ? ShortcutAttemptURL.shortcutDemoScheme : ShortcutAttemptURL.scheme
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label(session.mode == .simulated ? "Demo session" : session.mode == .shortcuts ? "Shortcuts session" : "Real-device session", systemImage: "circle.dotted")
                        .foregroundStyle(.indigo)
                    Text(session.title).font(.largeTitle.bold()).accessibilityIdentifier("activeSession")
                    Text(timerInterval: session.startedAt...session.scheduledEnd, countsDown: true)
                        .font(.system(size: 42, weight: .medium, design: .rounded)).monospacedDigit()
                    Text("remaining").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical)
            }
            Section("Intervention") {
                if session.mode == .simulated {
                    Text("\(session.configuration.attemptThreshold) selected-app attempts within \(Int(session.configuration.windowSeconds / 60)) minutes")
                    Text("Use the Testing Panel to simulate app opens.").foregroundStyle(.secondary)
                    NavigationLink("Testing Panel") { DeveloperPanel(model: model) }.accessibilityIdentifier("testingPanel")
                } else if session.mode == .shortcuts {
                    Text("\(session.configuration.attemptThreshold) selected app opens within \(Int(session.configuration.windowSeconds / 60)) minutes")
                    Text("The background Shortcut action counts opens without showing FocusSignal. It returns true only at the threshold; the automation then opens the pending intervention. This app does not observe other apps directly or block them.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(session.apps, id: \.id) { app in
                        Text("Shortcut alias: \(app.id)").font(.caption.monospaced())
                    }
                    // This convenience route generates a synthetic event. Keep it out of assigned
                    // participant sessions and their research opening/intervention counts.
                    if session.participantCode == nil,
                       let app = session.apps.first,
                       let url = ShortcutAttemptURL.make(appID: app.id, scheme: shortcutURLScheme) {
                        Link("Send sample event (test; opens FocusSignal)", destination: url)
                            .accessibilityIdentifier("shortcutTestLink")
                    }
                    Text(model.demoFeedback).font(.footnote).accessibilityIdentifier("shortcutFeedback")
                } else {
                    Text(session.triggers.isEmpty ? "Waiting for \(session.configuration.usageThresholdSeconds) seconds of selected-app usage." : "Usage threshold reached. Selected apps are shielded unless you chose Continue.")
                    Text("\(session.apps.count) apps selected · \(session.allowedAppIDs.count) allowed for this session")
                    Text("FocusSignal does not receive a live usage timer or count app opens. A shield can appear while an app is in use; timing is managed by iOS.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                LabeledContent("Trigger episodes", value: "\(session.triggers.count)")
                LabeledContent("Recorded decisions", value: "\(session.decisions.count)")
                NavigationLink("View Event Log") { EventLogView(session: session) }
            }
            Section {
                Button("End Session") { model.end() }.accessibilityIdentifier("endSession")
                Button("Cancel Session", role: .destructive) { cancelling = true }
            }
        }
        .navigationTitle("Focus in progress")
        .confirmationDialog("Cancel this session?", isPresented: $cancelling, titleVisibility: .visible) {
            Button("Cancel Session", role: .destructive) { model.end(cancelled: true) }
        } message: { Text("Your decisions will be kept and FocusSignal’s restrictions removed.") }
    }
}

private struct DeveloperPanel: View {
    @ObservedObject var model: SessionViewModel
    @State private var resetting = false
    var body: some View {
        List {
            Section {
                Text("These buttons generate test events only. They do not open or observe other apps.")
                if let session = model.active {
                    Text("Rule: \(session.configuration.attemptThreshold) attempts / \(Int(session.configuration.windowSeconds)) seconds; cooldown \(Int(session.configuration.cooldownSeconds)) seconds")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(session.apps) { app in
                        let name = model.appProfiles.profile(forAlias: app.id)?.displayName ?? app.id
                        Button("Simulate \(name)") { model.attempt(appID: app.id) }
                            .accessibilityIdentifier("simulate.\(app.id)")
                    }
                    Button("Simulate productive app (ignored)") { model.attempt(appID: "productive") }
                        .accessibilityIdentifier("simulate.productive")
                    Button("Trigger Intervention Now") {
                        if let app = session.apps.first(where: { !session.allowedAppIDs.contains($0.id) }) { model.attempt(appID: app.id, force: true) }
                    }.disabled(session.apps.allSatisfy { session.allowedAppIDs.contains($0.id) })
                        .accessibilityIdentifier("triggerNow")
                    Text("Attempts in current window: \(session.attemptTimes.count)").accessibilityIdentifier("attemptCount")
                    Text("Trigger episodes: \(session.triggers.count)").accessibilityIdentifier("triggerCount")
                    Text(model.demoFeedback).font(.footnote).accessibilityIdentifier("demoFeedback")
                    NavigationLink("View Event Log") { EventLogView(session: session) }
                }
            } header: { Text("Demo controls") }
            Section {
                Text("To change thresholds, cancel this session and start a new one. Each session keeps the rule used for its results.").font(.footnote)
                Button("Reset Session", role: .destructive) { resetting = true }
            }
        }
        .navigationTitle("Testing Panel")
        .confirmationDialog("Reset the current session?", isPresented: $resetting, titleVisibility: .visible) {
            Button("Reset Session", role: .destructive) { model.end(cancelled: true) }
        } message: { Text("This ends the session and keeps its test results.") }
    }
}

private struct FrictionView: View {
    @ObservedObject var model: SessionViewModel
    let trigger: TriggerRecord
    @State private var reportedIntent: ReportedIntent?
    @State private var choosingContinueReason = false

    init(model: SessionViewModel, trigger: TriggerRecord) {
        self.model = model
        self.trigger = trigger
        _reportedIntent = State(initialValue: trigger.reportedIntent)
    }

    private var requiresIntent: Bool {
        model.active?.mode == .shortcuts && model.active?.experimentCondition != nil
    }

    private var askingIntent: Bool { requiresIntent && reportedIntent == nil }

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "scope").font(.system(size: 58)).foregroundStyle(.indigo).accessibilityHidden(true)
            Text(askingIntent ? "Was this actually distracting?" : choosingContinueReason ? "Why do you want to continue?" : "Back to your focus?")
                .font(.largeTitle.bold()).multilineTextAlignment(.center).accessibilityIdentifier("frictionTitle")
            Text(askingIntent
                 ? "Tell us whether this moment felt distracting. This is your self-report, not an automatic classification."
                 : choosingContinueReason
                    ? "Choose a reason before FocusSignal returns you to the app."
                    : model.active?.mode == .shortcuts
                        ? "Do you want to pause or continue?"
                        : "You’ve reached the simulated distraction threshold. Do you want to keep going?")
                .multilineTextAlignment(.center)
            Text(model.active?.mode == .shortcuts ? "Shortcuts event · no other app is blocked" : "Demo intervention · no other app is blocked")
                .font(.caption).foregroundStyle(.secondary)
            if askingIntent {
                ForEach(ReportedIntent.allCases, id: \.self) { intent in
                    Button(intent.title) {
                        if model.reportIntent(intent, trigger: trigger) { reportedIntent = intent }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .accessibilityIdentifier("reportedIntent.\(intent.rawValue)")
                }
            } else if choosingContinueReason {
                ForEach(ContinueReason.allCases, id: \.self) { reason in
                    Button(reason.title) { model.decide(.continue, trigger: trigger, continueReason: reason) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .accessibilityIdentifier("continueReason.\(reason.rawValue)")
                }
                Button("Back to choices") { choosingContinueReason = false }
                    .buttonStyle(.bordered).accessibilityIdentifier("continueReason.cancel")
            } else {
                if let reportedIntent {
                    Text("Your response: \(reportedIntent.title)").font(.footnote).foregroundStyle(.secondary)
                }
                Button("Go Back") { model.decide(.goBack, trigger: trigger) }
                    .buttonStyle(.borderedProminent).controlSize(.large).accessibilityIdentifier("friction.goBack")
                Button("Continue") { choosingContinueReason = true }
                    .buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("friction.continue")
            }
            Text(model.active?.mode == .shortcuts
                 ? "Continue proceeds this time. Later reported opens can be evaluated again after the shared cooldown."
                 : "Continue allows this demo app until the session ends.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(28)
    }
}

private struct SessionResultsView: View {
    @ObservedObject var model: SessionViewModel
    @ObservedObject private var cloud = SupabaseManager.shared
    @Environment(\.dismiss) private var dismiss
    let sessionID: UUID
    @State private var usefulness = 3
    @State private var annoyance = 3
    @State private var endReason = ""
    @State private var returnedToTask = ""
    @State private var hasLoadedFeedback = false
    @State private var lastSavedFeedback: SessionFeedbackDraft?
    @State private var feedbackSaveTask: Task<Void, Never>?
    @State private var feedbackSaveMessage: String?
    func percentage(_ fraction: Double?) -> String { fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }

    var body: some View {
        Group {
            if let session = model.database.sessions.first(where: { $0.id == sessionID }) {
                resultsContent(for: session)
            } else {
                ContentUnavailableView(
                    "Session Not Found",
                    systemImage: "clock.badge.questionmark",
                    description: Text("This session is no longer available on this device.")
                )
            }
        }
    }

    @ViewBuilder
    private func resultsContent(for session: FocusSession) -> some View {
        let metrics = SessionMetrics(session: session)
        List {
            Section {
                Text(session.title).font(.title.bold())
                Text("\(session.mode == .simulated ? "Demo" : session.mode == .shortcuts ? "Shortcuts" : "Device") · \(session.status.rawValue.capitalized)")
            }
            Section("Session results") {
                LabeledContent("Trigger condition", value: session.experimentCondition?.title ?? "Not assigned")
                if let participantCode = session.participantCode {
                    LabeledContent("Participant code", value: participantCode)
                }
                LabeledContent("Session duration", value: metrics.sessionDurationSeconds.map {
                    "\(Int(($0 / 60).rounded())) minutes"
                } ?? "—")
                if session.mode == .shortcuts {
                    LabeledContent("Reported app openings", value: metrics.reportedAppOpenings.map { String($0) } ?? "Unknown")
                    LabeledContent("Openings that triggered interventions", value: metrics.interventionOpenings.map { String($0) } ?? "Unknown")
                    LabeledContent("Below threshold", value: metrics.belowThresholdOpenings.map { String($0) } ?? "Unknown")
                    LabeledContent("Suppressed by cooldown or pending prompt", value: metrics.suppressedOpenings.map { String($0) } ?? "Unknown")
                    LabeledContent("Interventions per reported opening", value: metrics.interventionsPerReportedOpening.map { percentage($0) } ?? "Unknown")
                    LabeledContent("Interventions per hour", value: metrics.interventionsPerHour.map { String(format: "%.2f", $0) } ?? "Unknown")
                    Text("These counts include only selected-app opens reported by configured Shortcuts automations. They are not complete device activity or screen time. An app reopening caused by Continue can also generate a report.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent("Trigger episodes", value: "\(metrics.triggerCount)").accessibilityIdentifier("results.triggers")
                LabeledContent("Go Back", value: "\(metrics.goBackCount) (\(percentage(metrics.goBackFraction)))").accessibilityIdentifier("results.goBack")
                LabeledContent("Continue", value: "\(metrics.continueCount) (\(percentage(metrics.continueFraction)))").accessibilityIdentifier("results.continue")
                Text("Percentages use recorded decisions. A shield being applied is not counted as a confirmed view. Multiple decisions may follow one usage threshold.")
                    .font(.footnote).foregroundStyle(.secondary)
                NavigationLink("View Event Log") { EventLogView(session: session) }
            }
            if metrics.continueCount > 0 {
                Section("Continue reasons") {
                    ForEach(ContinueReason.allCases, id: \.self) { reason in
                        LabeledContent(reason.title, value: "\(metrics.continueReasonCounts[reason, default: 0])")
                    }
                }
            }
            if session.mode == .shortcuts && session.experimentCondition != nil {
                Section("Intervention fit · self-reported") {
                    LabeledContent("Distracting", value: "\(metrics.distractingInterventionCount)")
                    LabeledContent("Intentional", value: "\(metrics.intentionalInterventionCount)")
                    LabeledContent("Unsure", value: "\(metrics.unsureInterventionCount)")
                    LabeledContent("No response", value: "\(metrics.unansweredIntentCount)")
                    LabeledContent("False-positive estimate", value: percentage(metrics.falsePositiveRate))
                    Text("Intentional reports ÷ (intentional + distracting reports). Unsure and unanswered interventions are excluded. This is participant self-report, not an automatic classification.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("After Go Back · 3-minute follow-up") {
                if metrics.reopenTrackingAvailable {
                    if metrics.trackedGoBackCount == 0 {
                        Text(metrics.goBackCount == 0
                             ? "No Shortcut Go Back decisions were recorded."
                             : "No follow-up data is available for this session’s Go Back decisions.")
                    } else {
                        if metrics.trackedGoBackCount < metrics.goBackCount {
                            Text("Follow-up was recorded for \(metrics.trackedGoBackCount) of \(metrics.goBackCount) Go Back decisions; older decisions may not include it.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        LabeledContent("Go Back decisions tracked", value: "\(metrics.trackedGoBackCount)")
                        LabeledContent("Reopened (reported)", value: "\(metrics.reopenedAfterGoBackCount)")
                            .accessibilityIdentifier("results.reopened")
                        LabeledContent("No reopen observed", value: "\(metrics.noReopenObservedCount)")
                            .accessibilityIdentifier("results.noReopen")
                        LabeledContent("Incomplete follow-up", value: "\(metrics.incompleteFollowUpCount)")
                            .accessibilityIdentifier("results.incomplete")
                        LabeledContent("Reopen rate · completed windows", value: percentage(metrics.reopenRate))
                    }
                    Text("A reopen means a Shortcut automation reported any selected-app open within 3 minutes after Go Back. “No reopen observed” is not proof the person stayed away: an automation may be disabled, fail to run, or the session may stop observing.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if session.mode == .simulated {
                    Text("Demo events are simulated, so they cannot verify real social-app opens after Go Back.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Device Activity reports aggregate usage, not each app open, so this mode cannot measure a 3-minute reopen after Go Back.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Export") {
                SessionCSVExportLink(
                    title: "Export This Session (CSV)",
                    filename: "FocusSignal-\(session.participantCode ?? "Session")-\(Int(session.startedAt.timeIntervalSince1970)).csv",
                    csv: model.exportCSV(sessionID: session.id),
                    accessibilityIdentifier: "export.currentSession"
                )
                Text("The CSV contains a row per intervention, plus a summary row for sessions with no interventions. Share it with AirDrop or save it to Files.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Post-session feedback") {
                Picker("Usefulness", selection: $usefulness) { ForEach(1...5, id: \.self) { Text("\($0)").tag($0) } }
                    .accessibilityIdentifier("feedback.usefulness")
                Picker("Annoyance", selection: $annoyance) { ForEach(1...5, id: \.self) { Text("\($0)").tag($0) } }
                    .accessibilityIdentifier("feedback.annoyance")
                Picker("Did you return to your intended task?", selection: $returnedToTask) {
                    Text("Prefer not to answer").tag("")
                    ForEach(TaskReturnReport.allCases, id: \.self) { answer in
                        Text(answer.title).tag(answer.rawValue)
                    }
                }.accessibilityIdentifier("taskReturnPicker")
                if let endedAt = session.endedAt, endedAt < session.scheduledEnd {
                    Picker("Why did you end early?", selection: $endReason) {
                        Text("Prefer not to answer").tag("")
                        ForEach(SessionEndReason.allCases, id: \.self) { reason in
                            Text(reason.title).tag(reason.rawValue)
                        }
                    }.accessibilityIdentifier("endReasonPicker")
                }
                Text("Feedback saves automatically on this device. Consented study sessions sync changes to the dashboard when online. Task return and early-ending reasons are optional self-reports.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(feedbackSaveMessage ?? feedbackStatus(for: session))
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("feedback.autosaveStatus")
            }
            Button("Done") {
                if model.presentedResultsID == session.id {
                    model.presentedResultsID = nil
                } else {
                    dismiss()
                }
            }
            .accessibilityIdentifier("resultsDone")
        }
        .navigationTitle("Session results")
        .onAppear {
            usefulness = session.ratings?.usefulness ?? 3
            annoyance = session.ratings?.annoyance ?? 3
            endReason = session.endReason?.rawValue ?? ""
            returnedToTask = session.ratings?.returnedToTask?.rawValue ?? ""
            lastSavedFeedback = session.ratings == nil ? nil : currentFeedback
            hasLoadedFeedback = true
        }
        .onChange(of: usefulness) { _, _ in scheduleFeedbackAutosave(sessionID: session.id) }
        .onChange(of: annoyance) { _, _ in scheduleFeedbackAutosave(sessionID: session.id) }
        .onChange(of: endReason) { _, _ in scheduleFeedbackAutosave(sessionID: session.id) }
        .onChange(of: returnedToTask) { _, _ in scheduleFeedbackAutosave(sessionID: session.id) }
        .onDisappear {
            feedbackSaveTask?.cancel()
            saveFeedbackIfChanged(sessionID: session.id, draft: currentFeedback)
        }
    }

    private var currentFeedback: SessionFeedbackDraft {
        SessionFeedbackDraft(usefulness: usefulness, annoyance: annoyance,
                             endReason: endReason, returnedToTask: returnedToTask)
    }

    private func feedbackStatus(for session: FocusSession) -> String {
        if let uploadStatus = cloud.statuses[session.id] {
            return "Feedback saved · study upload: \(uploadStatus)"
        }
        return session.ratings == nil
            ? "Change a response to save feedback automatically."
            : "Feedback saved on this device."
    }

    private func scheduleFeedbackAutosave(sessionID: UUID) {
        guard hasLoadedFeedback else { return }
        let draft = currentFeedback
        guard draft != lastSavedFeedback else { return }
        feedbackSaveTask?.cancel()
        feedbackSaveMessage = "Saving feedback…"
        feedbackSaveTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: 350_000_000) }
            catch { return }
            guard !Task.isCancelled else { return }
            saveFeedbackIfChanged(sessionID: sessionID, draft: draft)
        }
    }

    private func saveFeedbackIfChanged(sessionID: UUID, draft: SessionFeedbackDraft) {
        guard hasLoadedFeedback, draft != lastSavedFeedback else { return }
        let saved = model.rate(sessionID: sessionID, usefulness: draft.usefulness,
                               annoyance: draft.annoyance,
                               endReason: SessionEndReason(rawValue: draft.endReason),
                               returnedToTask: TaskReturnReport(rawValue: draft.returnedToTask))
        if saved {
            lastSavedFeedback = draft
            feedbackSaveMessage = nil
        } else {
            feedbackSaveMessage = "Feedback could not be saved. Please try changing a response again."
        }
    }
}

private struct SessionFeedbackDraft: Equatable, Sendable {
    let usefulness: Int
    let annoyance: Int
    let endReason: String
    let returnedToTask: String
}

private struct EventLogView: View {
    let session: FocusSession
    var body: some View {
        List {
            Section("Source") {
                Text(session.mode == .simulated ? "Simulated test events" : session.mode == .shortcuts ? "Shortcuts app-open URLs and button decisions" : "Device Activity and shield button callbacks")
            }
            Section("Triggers") {
                if session.triggers.isEmpty { Text("No trigger events yet.") }
                ForEach(session.triggers) { trigger in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trigger.kind == .usageThreshold ? "Usage threshold reached" : trigger.kind == .manual ? "Manual demo trigger" : session.mode == .shortcuts ? "Reported app-open threshold reached" : "Repeated simulated attempts")
                        Text(trigger.timestamp.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        if let intent = trigger.reportedIntent {
                            Text("Self-report: \(intent.title)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Decisions") {
                if session.decisions.isEmpty { Text("No decisions recorded.") }
                ForEach(session.decisions) { decision in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(decision.decision == .goBack ? "Go Back" : "Continue\(decision.continueReason.map { " · \($0.title)" } ?? "")")
                        Text(decision.timestamp.formatted(date: .omitted, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        if let endsAt = decision.reopenObservationEndsAt {
                            if let reopenedAt = decision.reopenedAt {
                                Text("Selected app reopened (reported) at \(reopenedAt.formatted(date: .omitted, time: .standard))")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if (session.endedAt ?? Date()) >= endsAt {
                                Text("No reopen observed within 3 minutes")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Follow-up incomplete")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Event log")
    }
}


private struct StudyAccountView: View {
    @ObservedObject var model: SessionViewModel
    @ObservedObject private var cloud = SupabaseManager.shared
    @State private var email = ""
    @State private var password = ""
    var body: some View {
        Form {
            Section("Study account") {
                if cloud.userID == nil {
                    TextField("Email", text: $email).textInputAutocapitalization(.never).keyboardType(.emailAddress).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                    Button("Sign in") { Task { await cloud.signIn(email: email, password: password); password = "" } }
                    Button("Create account") { Task { await cloud.signUp(email: email, password: password); password = "" } }
                } else {
                    Text("Signed in")
                    LabeledContent("Participant code", value: cloud.participantCode ?? "Awaiting connection")
                        .accessibilityIdentifier("assignedParticipantCode")
                    LabeledContent("Assigned condition", value: cloud.participantEnrollment?.condition.title ?? "Awaiting connection")
                        .accessibilityIdentifier("assignedExperimentCondition")
                    if cloud.participantEnrollment == nil {
                        if model.studyConsent {
                            Button("Get study assignment") { Task { await cloud.refreshParticipantEnrollment() } }
                        } else {
                            Text("Consent to study uploads to receive an automatic participant ID and condition.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Sign out") { Task { await cloud.signOut(); model.studyConsent = false } }.disabled(model.active != nil)
                }
                Text(cloud.message).font(.caption)
            }
            Section("Study consent") {
                Text("Consented study sessions upload timing, intervention decisions, intent responses, reopening observations, usefulness and annoyance ratings, optional reasons for ending early, optional task-return feedback, and your automatically assigned pseudonymous participant ID and condition through Azure. Your signed-in account determines which sessions you own. App content, app tokens, and return URLs are not uploaded. Offline records upload when this app is opened and connected. Local developer test sessions are not uploaded. Contact the study team to request deletion of uploaded records.")
                Toggle("I consent to upload new study sessions", isOn: $model.studyConsent).disabled(model.active != nil)
                Text("Consent applies to new sessions. End the current session before changing accounts or consent. Earlier local sessions are not uploaded automatically.").font(.caption)
            }
            Section("Upload status") {
                ForEach(cloud.statuses.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                    LabeledContent(String(id.uuidString.prefix(8)), value: cloud.statuses[id] ?? "Pending")
                }
                Button("Retry uploads") { model.syncAllToCloud() }
            }
            Section("My Azure history") {
                Button("Refresh history") { model.fetchFromCloud() }
                ForEach(cloud.cloudHistory) { row in
                    VStack(alignment: .leading) {
                        Text(row.session_data.startedAt.formatted())
                        Text("\(row.session_data.mode) · \(row.session_data.status)").font(.caption)
                    }
                }
            }
        }
        .navigationTitle("Study account")
        .onChange(of: model.studyConsent) { _, accepted in
            guard accepted, cloud.userID != nil, cloud.participantEnrollment == nil else { return }
            Task { await cloud.refreshParticipantEnrollment() }
        }
    }
}
