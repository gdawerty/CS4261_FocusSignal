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

    // Matches your exact SQL table columns:
    private struct SessionRow: Encodable {
        let id: UUID
        let participant_code: String?
        let title: String
        let mode: String
        let experiment_condition: String?
        let started_at: Date
        let ended_at: Date?
        let status: String
        let attempt_count: Int
        let unlock_count: Int
        let session_data: FocusSession
    }

    public func syncSession(_ session: FocusSession) async {
        let row = SessionRow(
            id: session.id,
            participant_code: session.participantCode,
            title: session.title,
            mode: session.mode.rawValue,
            experiment_condition: session.experimentCondition?.rawValue,
            started_at: session.startedAt,
            ended_at: session.endedAt,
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
        } catch {
            print("Failed to sync session to Supabase: \(error.localizedDescription)")
        }
    }

    public func syncAll(sessions: [FocusSession]) async {
        for session in sessions {
            await syncSession(session)
        }
    }
}
