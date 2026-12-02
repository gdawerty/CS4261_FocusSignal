import XCTest
@testable import FocusSignalCore

final class ShortcutAppProfileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FocusSignalProfiles-\(UUID())")
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testCompatibilityProfilesKeepExistingShortcutsAliasesSelected() {
        let catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        XCTAssertEqual(Set(catalog.profiles.map(\.alias)), Set(["video", "feed", "forum"]))
        XCTAssertEqual(catalog.selectedAliases, Set(["video", "feed", "forum"]))
        XCTAssertEqual(catalog.selectedProfiles.count, 3)
    }

    func testPresetAndCustomProfilesHaveStableValidAliasesAndAreSelected() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        try catalog.addPreset(.instagram)
        let customAlias = try catalog.addCustom(displayName: "My reading app")

        XCTAssertEqual(catalog.profile(forAlias: "instagram")?.displayName, "Instagram")
        XCTAssertTrue(ShortcutAttemptURL.make(appID: "instagram", scheme: ShortcutAttemptURL.shortcutDemoScheme) != nil)
        XCTAssertTrue(ShortcutAttemptURL.make(appID: customAlias, scheme: ShortcutAttemptURL.shortcutDemoScheme) != nil)
        XCTAssertEqual(catalog.selectedProfiles.count, 5)
        XCTAssertThrowsError(try catalog.addPreset(.instagram)) {
            XCTAssertEqual($0 as? ShortcutAppProfileError, .duplicatePreset)
        }
    }

    func testBuiltInPresetsHaveSuggestedReturnURLs() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        for preset in ShortcutAppPreset.allCases {
            try catalog.addPreset(preset)
            XCTAssertEqual(catalog.profile(forAlias: preset.alias)?.returnURL, preset.suggestedReturnURL)
        }
        XCTAssertEqual(catalog.profile(forAlias: "youtube")?.returnURL, "https://www.youtube.com/")
        XCTAssertEqual(catalog.profile(forAlias: "instagram")?.returnURL, "instagram://app")
        XCTAssertEqual(catalog.profile(forAlias: "tiktok")?.returnURL, "https://www.tiktok.com/")
        XCTAssertEqual(catalog.profile(forAlias: "reddit")?.returnURL, "https://www.reddit.com/")
        XCTAssertEqual(catalog.profile(forAlias: "snapchat")?.returnURL, "https://www.snapchat.com/")
    }

    func testRenameEditAndDisableNeverChangeAliasOrSelectionPreference() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        try catalog.addPreset(.tiktok)
        try catalog.update(alias: "tiktok", displayName: "Short videos", isEnabled: false,
                           returnURL: "  tiktok://  ")

        XCTAssertEqual(catalog.profile(forAlias: "tiktok")?.alias, "tiktok")
        XCTAssertEqual(catalog.profile(forAlias: "tiktok")?.displayName, "Short videos")
        XCTAssertEqual(catalog.profile(forAlias: "tiktok")?.returnURL, "tiktok://")
        XCTAssertTrue(catalog.selectedAliases.contains("tiktok"), "Disabling preserves selection for re-enable")
        XCTAssertFalse(catalog.selectedProfiles.contains { $0.alias == "tiktok" })
        try catalog.setEnabled(true, for: "tiktok")
        XCTAssertTrue(catalog.selectedProfiles.contains { $0.alias == "tiktok" })
    }

    func testDeleteRemovesFutureSelectionButDoesNotRewriteExistingSessionOrEvents() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        try catalog.addPreset(.reddit)
        let selected = try XCTUnwrap(catalog.selectedProfiles.first { $0.alias == "reddit" })
        let started = Date(timeIntervalSince1970: 1_000)
        var database = SessionDatabase()
        let session = try database.start(title: "Study", mode: .shortcuts, configuration: .init(),
                                         apps: [SelectedApp(id: selected.alias)], at: started)

        catalog.delete(alias: selected.alias)
        XCTAssertNil(catalog.profile(forAlias: "reddit"))
        XCTAssertFalse(catalog.selectedAliases.contains("reddit"))

        XCTAssertNil(database.recordShortcutOpen(appID: "not-selected", at: started.addingTimeInterval(1)))
        XCTAssertNil(database.recordShortcutOpen(appID: "reddit", at: started.addingTimeInterval(1)))
        XCTAssertNil(database.recordShortcutOpen(appID: "reddit", at: started.addingTimeInterval(2)))
        let trigger = try XCTUnwrap(database.recordShortcutOpen(appID: "reddit", at: started.addingTimeInterval(3)))
        XCTAssertEqual(trigger.appID, "reddit")
        XCTAssertEqual(database.sessions.first?.id, session.id)
        XCTAssertEqual(database.activeSession?.apps.map(\.id), ["reddit"])
    }

    func testReturnURLUsesProfileOverrideAndSupportsExistingAutomationFallback() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        try catalog.addPreset(.instagram)
        XCTAssertEqual(catalog.effectiveReturnURL(for: "instagram", automationValue: "instagram://legacy"),
                       "instagram://app")
        try catalog.update(alias: "instagram", displayName: "Insta", isEnabled: true,
                           returnURL: "instagram://custom")
        XCTAssertEqual(catalog.effectiveReturnURL(for: "instagram", automationValue: "instagram://legacy"),
                       "instagram://custom")
        XCTAssertEqual(catalog.effectiveReturnURL(for: "unknown", automationValue: "instagram://legacy"),
                       "instagram://legacy")
    }

    func testRejectsInvalidNamesAndReturnURLsWithoutMutation() throws {
        var catalog = ShortcutAppProfileCatalog.compatibilityDefaults
        XCTAssertThrowsError(try catalog.addCustom(displayName: " \n ")) {
            XCTAssertEqual($0 as? ShortcutAppProfileError, .emptyName)
        }
        XCTAssertThrowsError(try catalog.addCustom(displayName: "Bad", returnURL: "focussignal://attempt?app=feed")) {
            XCTAssertEqual($0 as? ShortcutAppProfileError, .invalidReturnURL)
        }
        XCTAssertEqual(catalog.profiles.count, 3)
    }

    func testStorePersistsProfilesSelectionAndEditsAcrossInstances() throws {
        let first = try ShortcutAppProfileStore(directory: directory)
        var catalog = try first.read()
        try catalog.addPreset(.snapchat)
        try first.update { $0 = catalog }
        try first.update {
            try $0.update(alias: "snapchat", displayName: "Snap", isEnabled: false,
                          returnURL: "snapchat://")
            try $0.setSelected(false, for: "feed")
        }

        let second = try ShortcutAppProfileStore(directory: directory)
        let restored = try second.read()
        XCTAssertEqual(restored.profile(forAlias: "snapchat")?.displayName, "Snap")
        XCTAssertEqual(restored.profile(forAlias: "snapchat")?.returnURL, "snapchat://")
        XCTAssertFalse(try XCTUnwrap(restored.profile(forAlias: "snapchat")).isEnabled)
        XCTAssertTrue(restored.selectedAliases.contains("snapchat"))
        XCTAssertFalse(restored.selectedAliases.contains("feed"))
    }

    func testStoreStartsWithCompatibilityDefaultsAndCanResetForIsolatedUITests() throws {
        let store = try ShortcutAppProfileStore(directory: directory)
        XCTAssertEqual(try store.read(), .compatibilityDefaults)
        try store.update { try $0.addPreset(.youtube) }
        try store.reset()
        XCTAssertEqual(try store.read(), .compatibilityDefaults)
    }
}
