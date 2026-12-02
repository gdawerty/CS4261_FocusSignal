import Foundation
import Darwin

/// A locally remembered setup path. The choice is guidance only; iOS doesn't let apps
/// create or inspect a participant's Personal Automations.
public enum ShortcutAutomationMethod: String, Codable, CaseIterable, Sendable {
    case activateIntent
    case conditionalURL

    public var title: String {
        switch self {
        case .activateIntent: "Single FocusSignal action (iOS 26+)"
        case .conditionalURL: "Conditional URL fallback (iOS 17.4+)"
        }
    }

    public static func recommended(dynamicForegroundAvailable: Bool) -> Self {
        dynamicForegroundAvailable ? .activateIntent : .conditionalURL
    }
}

public enum ShortcutAutomationVerificationStatus: Equatable, Sendable {
    case disabled
    case unverified
    case waiting
    case verified(at: Date)
}

public struct ShortcutAutomationSetupRecord: Codable, Equatable, Sendable {
    public var preferredMethod: ShortcutAutomationMethod
    public private(set) var verificationRequestedAt: Date?
    public private(set) var verifiedAt: Date?

    public init(preferredMethod: ShortcutAutomationMethod = .conditionalURL,
                verificationRequestedAt: Date? = nil, verifiedAt: Date? = nil) {
        self.preferredMethod = preferredMethod
        self.verificationRequestedAt = verificationRequestedAt
        self.verifiedAt = verifiedAt
    }

    fileprivate mutating func requestVerification(at date: Date) {
        verificationRequestedAt = date
    }

    fileprivate mutating func confirmVerification(at date: Date) {
        verificationRequestedAt = nil
        verifiedAt = date
    }

    fileprivate mutating func cancelVerification() {
        verificationRequestedAt = nil
    }
}

/// Setup and verification state is deliberately distinct from session records. A matching
/// event is consumed here before the app-open processor can record it in a study session.
public struct ShortcutAutomationSetupCatalog: Codable, Equatable, Sendable {
    private(set) var records: [String: ShortcutAutomationSetupRecord] = [:]

    public init() {}

    public func record(for alias: String) -> ShortcutAutomationSetupRecord? {
        records[alias]
    }

    public func status(for alias: String, enabled: Bool, at date: Date = Date()) -> ShortcutAutomationVerificationStatus {
        guard enabled else { return .disabled }
        guard let record = records[alias] else { return .unverified }
        if let requestedAt = record.verificationRequestedAt,
           date >= requestedAt,
           date.timeIntervalSince(requestedAt) <= Self.verificationWindowSeconds {
            return .waiting
        }
        if let verifiedAt = record.verifiedAt { return .verified(at: verifiedAt) }
        return .unverified
    }

    public mutating func setPreferredMethod(_ method: ShortcutAutomationMethod, for alias: String) {
        var record = records[alias] ?? ShortcutAutomationSetupRecord()
        record.preferredMethod = method
        records[alias] = record
    }

    public mutating func beginVerification(for alias: String, method: ShortcutAutomationMethod,
                                           at date: Date = Date()) {
        var record = records[alias] ?? ShortcutAutomationSetupRecord()
        record.preferredMethod = method
        record.requestVerification(at: date)
        records[alias] = record
    }

    /// Returns true only for a pending, unexpired request for the same stable app alias.
    /// A stale request is cleared but the event is left for ordinary session processing.
    @discardableResult
    public mutating func consumeVerificationEvent(for alias: String,
                                                  at date: Date = Date()) -> Bool {
        guard var record = records[alias], let requestedAt = record.verificationRequestedAt else { return false }
        guard date >= requestedAt, date.timeIntervalSince(requestedAt) <= Self.verificationWindowSeconds else {
            record.cancelVerification()
            records[alias] = record
            return false
        }
        record.confirmVerification(at: date)
        records[alias] = record
        return true
    }

    public mutating func cancelPendingVerifications() {
        for alias in Array(records.keys) {
            records[alias]?.cancelVerification()
        }
    }

    public mutating func removeProfile(alias: String) {
        records.removeValue(forKey: alias)
    }

    public static let verificationWindowSeconds: TimeInterval = 600
}

/// Persistent app-local onboarding/verification data. It is not included in session uploads.
public final class ShortcutAutomationSetupStore: @unchecked Sendable {
    private let directory: URL
    private var dataURL: URL { directory.appendingPathComponent("shortcut-automation-setup.json") }
    private var lockURL: URL { directory.appendingPathComponent("shortcut-automation-setup.lock") }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func read() throws -> ShortcutAutomationSetupCatalog {
        try locked {
            guard FileManager.default.fileExists(atPath: dataURL.path) else { return .init() }
            do { return try JSONDecoder().decode(ShortcutAutomationSetupCatalog.self, from: Data(contentsOf: dataURL)) }
            catch { throw ShortcutAppProfileError.corruptStore }
        }
    }

    @discardableResult
    public func update(_ change: (inout ShortcutAutomationSetupCatalog) throws -> Void) throws -> ShortcutAutomationSetupCatalog {
        try locked {
            var catalog: ShortcutAutomationSetupCatalog
            if FileManager.default.fileExists(atPath: dataURL.path) {
                do { catalog = try JSONDecoder().decode(ShortcutAutomationSetupCatalog.self, from: Data(contentsOf: dataURL)) }
                catch { throw ShortcutAppProfileError.corruptStore }
            } else {
                catalog = .init()
            }
            try change(&catalog)
            let bytes = try JSONEncoder().encode(catalog)
            #if os(iOS)
            try bytes.write(to: dataURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try bytes.write(to: dataURL, options: .atomic)
            #endif
            return catalog
        }
    }

    public func reset() throws {
        try update { $0 = .init() }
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
