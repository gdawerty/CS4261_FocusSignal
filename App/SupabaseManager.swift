import Foundation
import Supabase
import FocusSignalCore

@MainActor
public final class SupabaseManager {
    public static let shared = SupabaseManager()

    // Put your Supabase project URL and anon public key here:
    private let client = SupabaseClient(
        supabaseURL: URL(string: "https://ynhkcmohkvktbdbvptaf.supabase.co")!,
        supabaseKey: "sb_publishable_VeK9MXVm71-70yb1tLyEHA_ONmoopFd"
    )

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    // Matches your exact SQL table columns:
    private struct SessionRow: Codable {
        let id: UUID
        let participant_code: String?
        let title: String
        let mode: String
        let experiment_condition: String?
        let started_at: String
        let ended_at: String?
        let status: String
        let attempt_count: Int
        let unlock_count: Int
        let session_data: FocusSession
    }

    @discardableResult
    public func syncSession(_ session: FocusSession) async -> Result<Void, Error> {
        let row = SessionRow(
            id: session.id,
            participant_code: session.participantCode,
            title: session.title,
            mode: session.mode.rawValue,
            experiment_condition: session.experimentCondition?.rawValue,
            started_at: Self.isoFormatter.string(from: session.startedAt),
            ended_at: session.endedAt.map { Self.isoFormatter.string(from: $0) },
            status: session.status.rawValue,
            attempt_count: session.triggers.count,
            unlock_count: session.decisions.filter { $0.decision == .continue }.count,
            session_data: session
        )

        do {
            try await client
                .from("focus_sessions")
                .upsert(row)
                .execute()
            print("Successfully synced session \(session.id) to Supabase")
            return .success(())
        } catch {
            print("Failed to sync session to Supabase: \(error)")
            return .failure(error)
        }
    }

    public func syncAll(sessions: [FocusSession]) async {
        for session in sessions {
            _ = await syncSession(session)
        }
    }

    public func fetchSessions() async -> Result<[FocusSession], Error> {
        do {
            let rows: [SessionRow] = try await client
                .from("focus_sessions")
                .select()
                .order("started_at", ascending: false)
                .execute()
                .value
            return .success(rows.map(\.session_data))
        } catch {
            print("Failed to fetch sessions from Supabase: \(error)")
            return .failure(error)
        }
    }
}
