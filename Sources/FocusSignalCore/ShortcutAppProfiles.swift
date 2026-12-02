import Foundation
import Darwin

public enum ShortcutAppPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case instagram, tiktok, youtube, reddit, snapchat

    public var id: String { rawValue }
    public var alias: String { rawValue }
    public var displayName: String {
        switch self {
        case .instagram: "Instagram"
        case .tiktok: "TikTok"
        case .youtube: "YouTube"
        case .reddit: "Reddit"
        case .snapchat: "Snapchat"
        }
    }

    /// Editable best-effort destination used after Continue; third-party app routing may vary.
    public var suggestedReturnURL: String {
        switch self {
        case .instagram: "instagram://app"
        case .tiktok: "https://www.tiktok.com/"
        case .youtube: "https://www.youtube.com/"
        case .reddit: "https://www.reddit.com/"
        case .snapchat: "https://www.snapchat.com/"
        }
    }
}

public struct ShortcutAppProfile: Codable, Equatable, Identifiable, Sendable {
    public let alias: String
    public var displayName: String
    public var isEnabled: Bool
    public var returnURL: String?
    public let preset: ShortcutAppPreset?

    public var id: String { alias }

    public init(alias: String, displayName: String, isEnabled: Bool = true,
                returnURL: String? = nil, preset: ShortcutAppPreset? = nil) {
        self.alias = alias
        self.displayName = displayName
        self.isEnabled = isEnabled
        self.returnURL = returnURL
        self.preset = preset
    }
}

public enum ShortcutAppProfileError: LocalizedError, Equatable {
    case emptyName, nameTooLong, invalidReturnURL, duplicatePreset, missingProfile
    case corruptStore, lockFailed

    public var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name for this app."
        case .nameTooLong: "App names must be 64 characters or fewer."
        case .invalidReturnURL: "Enter a valid app return URL, or leave it blank."
        case .duplicatePreset: "That app profile has already been added."
        case .missingProfile: "This app profile no longer exists."
        case .corruptStore: "Saved app profiles could not be read and were left unchanged."
        case .lockFailed: "App profiles are busy or unavailable. Please try again."
        }
    }
}

/// App profiles are a local configuration for user-created Shortcuts automations. They do
/// not represent installed-app discovery, and their names/URLs are not session-study data.
public struct ShortcutAppProfileCatalog: Codable, Equatable, Sendable {
    public private(set) var profiles: [ShortcutAppProfile]
    public private(set) var selectedAliases: Set<String>

    public init(profiles: [ShortcutAppProfile], selectedAliases: Set<String>) {
        self.profiles = profiles
        self.selectedAliases = selectedAliases
    }

    public static var compatibilityDefaults: Self {
        let profiles = [
            ShortcutAppProfile(alias: "video", displayName: "Video app"),
            ShortcutAppProfile(alias: "feed", displayName: "Social feed"),
            ShortcutAppProfile(alias: "forum", displayName: "Forum app")
        ]
        return Self(profiles: profiles, selectedAliases: Set(profiles.map(\.alias)))
    }

    public var enabledProfiles: [ShortcutAppProfile] {
        profiles.filter(\.isEnabled).sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    public var selectedProfiles: [ShortcutAppProfile] {
        enabledProfiles.filter { selectedAliases.contains($0.alias) }
    }

    public func profile(forAlias alias: String) -> ShortcutAppProfile? {
        profiles.first { $0.alias == alias }
    }

    /// Profiles exposed as named choices in the Shortcuts App Intent parameter picker.
    /// Disabled profiles are omitted, but renaming never changes the persistent alias.
    public func intentProfiles(matching query: String? = nil) -> [ShortcutAppProfile] {
        let profiles = enabledProfiles
        guard let query = query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return profiles
        }
        return profiles.filter {
            $0.displayName.localizedStandardContains(query) || $0.alias.localizedCaseInsensitiveContains(query)
        }
    }

    /// Resolve persistent Shortcuts entity identifiers while preserving the caller's order.
    public func intentProfiles(forAliases aliases: [String]) -> [ShortcutAppProfile] {
        let enabledByAlias = Dictionary(uniqueKeysWithValues: enabledProfiles.map { ($0.alias, $0) })
        return aliases.compactMap { enabledByAlias[$0] }
    }

    /// Add a preset with its stable, readable alias. The alias is never derived from its name.
    public mutating func addPreset(_ preset: ShortcutAppPreset) throws {
        guard profile(forAlias: preset.alias) == nil else { throw ShortcutAppProfileError.duplicatePreset }
        profiles.append(ShortcutAppProfile(alias: preset.alias, displayName: preset.displayName,
                                           returnURL: preset.suggestedReturnURL, preset: preset))
        selectedAliases.insert(preset.alias)
    }

    /// Custom aliases are opaque and stable for the profile's lifetime. Use the alias—not the
    /// mutable display name—in the Shortcuts App Intent parameter.
    @discardableResult
    public mutating func addCustom(displayName: String, returnURL: String? = nil) throws -> String {
        let name = try Self.validatedName(displayName)
        let canonicalURL = try Self.validatedReturnURL(returnURL)
        var alias: String
        repeat {
            alias = "app_" + UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        } while profile(forAlias: alias) != nil
        profiles.append(ShortcutAppProfile(alias: alias, displayName: name, returnURL: canonicalURL))
        selectedAliases.insert(alias)
        return alias
    }

    public mutating func update(alias: String, displayName: String,
                                isEnabled: Bool, returnURL: String?) throws {
        let name = try Self.validatedName(displayName)
        let canonicalURL = try Self.validatedReturnURL(returnURL)
        guard let index = profiles.firstIndex(where: { $0.alias == alias }) else {
            throw ShortcutAppProfileError.missingProfile
        }
        profiles[index].displayName = name
        profiles[index].isEnabled = isEnabled
        profiles[index].returnURL = canonicalURL
    }

    public mutating func setEnabled(_ enabled: Bool, for alias: String) throws {
        guard let index = profiles.firstIndex(where: { $0.alias == alias }) else {
            throw ShortcutAppProfileError.missingProfile
        }
        profiles[index].isEnabled = enabled
    }

    public mutating func setSelected(_ selected: Bool, for alias: String) throws {
        guard profiles.contains(where: { $0.alias == alias }) else {
            throw ShortcutAppProfileError.missingProfile
        }
        if selected { selectedAliases.insert(alias) }
        else { selectedAliases.remove(alias) }
    }

    public mutating func delete(alias: String) {
        profiles.removeAll { $0.alias == alias }
        selectedAliases.remove(alias)
    }

    /// A saved URL takes precedence; otherwise, use the value already configured in the
    /// existing Record FocusSignal App Open automation.
    public func effectiveReturnURL(for alias: String, automationValue: String?) -> String? {
        ShortcutReturnURL.canonicalString(profile(forAlias: alias)?.returnURL)
            ?? ShortcutReturnURL.canonicalString(automationValue)
    }

    private static func validatedName(_ rawValue: String) throws -> String {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ShortcutAppProfileError.emptyName }
        guard value.count <= 64 else { throw ShortcutAppProfileError.nameTooLong }
        return value
    }

    private static func validatedReturnURL(_ rawValue: String?) throws -> String? {
        guard let rawValue, !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let value = ShortcutReturnURL.canonicalString(rawValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ShortcutAppProfileError.invalidReturnURL
        }
        return value
    }
}

/// Stored separately from session records and shared with the background App Intent through
/// the same app container. A lock protects the app UI and intent from lost updates.
public final class ShortcutAppProfileStore: @unchecked Sendable {
    private let directory: URL
    private var dataURL: URL { directory.appendingPathComponent("shortcut-app-profiles.json") }
    private var lockURL: URL { directory.appendingPathComponent("shortcut-app-profiles.lock") }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func read() throws -> ShortcutAppProfileCatalog {
        try locked {
            guard FileManager.default.fileExists(atPath: dataURL.path) else {
                let defaults = ShortcutAppProfileCatalog.compatibilityDefaults
                try writeUnlocked(defaults)
                return defaults
            }
            do {
                return try JSONDecoder().decode(ShortcutAppProfileCatalog.self, from: Data(contentsOf: dataURL))
            } catch {
                throw ShortcutAppProfileError.corruptStore
            }
        }
    }

    @discardableResult
    public func update(_ change: (inout ShortcutAppProfileCatalog) throws -> Void) throws -> ShortcutAppProfileCatalog {
        try locked {
            var catalog: ShortcutAppProfileCatalog
            if FileManager.default.fileExists(atPath: dataURL.path) {
                do { catalog = try JSONDecoder().decode(ShortcutAppProfileCatalog.self, from: Data(contentsOf: dataURL)) }
                catch { throw ShortcutAppProfileError.corruptStore }
            } else {
                catalog = .compatibilityDefaults
            }
            try change(&catalog)
            try writeUnlocked(catalog)
            return catalog
        }
    }

    public func reset() throws {
        try locked { try writeUnlocked(.compatibilityDefaults) }
    }

    private func writeUnlocked(_ catalog: ShortcutAppProfileCatalog) throws {
        let bytes = try JSONEncoder().encode(catalog)
        #if os(iOS)
        try bytes.write(to: dataURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try bytes.write(to: dataURL, options: .atomic)
        #endif
    }

    private func locked<T>(_ operation: () throws -> T) throws -> T {
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw ShortcutAppProfileError.lockFailed }
        defer { close(descriptor) }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EWOULDBLOCK || errno == EINTR), ProcessInfo.processInfo.systemUptime < deadline else {
                throw ShortcutAppProfileError.lockFailed
            }
            usleep(5_000)
        }
        defer { flock(descriptor, LOCK_UN) }
        return try operation()
    }
}
