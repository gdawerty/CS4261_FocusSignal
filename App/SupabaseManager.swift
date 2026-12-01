import Foundation
import Supabase
import FocusSignalCore

/// Supabase is used only for authentication. All study data goes through Azure.
@MainActor
public final class SupabaseManager: ObservableObject {
    public static let shared = SupabaseManager()
    private let client = SupabaseClient(
        supabaseURL: URL(string: "https://ynhkcmohkvktbdbvptaf.supabase.co")!,
        supabaseKey: "sb_publishable_VeK9MXVm71-70yb1tLyEHA_ONmoopFd")
    private let base = URL(string: "https://focussignal-api-cadra3ajgabpfhgh.canadacentral-01.azurewebsites.net")!
    @Published var userID: UUID?
    @Published private(set) var participantCode: String?
    private func cachedCode(for owner: UUID) -> String? {
        UserDefaults.standard.string(forKey: "studyParticipantCode.\(owner.uuidString)")
    }
    private func rememberCode(_ code: String, owner: UUID) {
        UserDefaults.standard.set(code, forKey: "studyParticipantCode.\(owner.uuidString)")
        if userID == owner { participantCode = code }
    }
    private struct Participant: Decodable { let participant_code: String }
    private struct UploadReceipt: Decodable { let participant_code: String? }
    func fetchParticipantCode() async {
        guard let owner = userID else { return }
        do {
            let data = try await request("api/participant")
            guard userID == owner else { return }
            let profile = try decoder.decode(Participant.self, from: data)
            rememberCode(profile.participant_code, owner: owner)
        } catch {
            if participantCode == nil { message = "Connect to finish assigning your study code, then retry uploads." }
        }
    }
    @Published var message = "Sign in to upload study sessions."
    @Published var cloudHistory: [CloudRow] = []
    @Published var statuses: [UUID: String] = [:]
    private var busy = false
    private var nextRetry = Date.distantPast
    private var queue: [UUID: Entry] = [:]
    private var storageURL: URL?
    private var storageReady = false
    private let encoder: JSONEncoder = { let e=JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .sortedKeys; return e }()
    private let decoder: JSONDecoder = { let d=JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    struct CloudRow: Decodable, Identifiable {
        let id: UUID
        let revision: Int
        let session_data: CloudSession
    }
    struct CloudSession: Decodable {
        let startedAt: Date
        let status: String
        let mode: String
    }
    private struct Entry: Codable {
        let owner: UUID
        let consentAt: Date
        var revision: Int = 0
        var acknowledged: Int = 0
        var fingerprint: Data?
        var body: Data?
    }
    private struct Envelope: Encodable {
        let revision: Int
        let consent_version = "study-v1"
        let consent_at: Date
        let observed_at: Date
        let session: StudySession
    }
    private struct StudySession: Encodable {
        let id: UUID
        let participantCode: String?
        let mode: TriggerMode
        let experimentCondition: ExperimentCondition?
        let startedAt: Date
        let scheduledEnd: Date
        let endedAt: Date?
        let status: SessionStatus
        let endReason: SessionEndReason?
        let triggers: [StudyTrigger]
        let decisions: [StudyDecision]
        let ratings: SessionRatings?
        init(_ s: FocusSession, code: String?) {
            id=s.id; participantCode=code; mode=s.mode; experimentCondition=s.experimentCondition
            startedAt=s.startedAt; scheduledEnd=s.scheduledEnd; endedAt=s.endedAt; status=s.status
            endReason=s.endReason; ratings=s.ratings
            triggers=s.triggers.map(StudyTrigger.init); decisions=s.decisions.map(StudyDecision.init)
        }
    }
    private struct StudyTrigger: Encodable {
        let id: UUID; let timestamp: Date; let kind: TriggerKind
        let attemptCount: Int?; let reportedIntent: ReportedIntent?
        init(_ t: TriggerRecord) { id=t.id; timestamp=t.timestamp; kind=t.kind; attemptCount=t.attemptCount; reportedIntent=t.reportedIntent }
    }
    private struct StudyDecision: Encodable {
        let id: UUID; let triggerID: UUID; let timestamp: Date; let decision: Decision
        let continueReason: ContinueReason?; let reopenObservationEndsAt: Date?; let reopenedAt: Date?
        init(_ d: DecisionRecord) { id=d.id; triggerID=d.triggerID; timestamp=d.timestamp; decision=d.decision; continueReason=d.continueReason; reopenObservationEndsAt=d.reopenObservationEndsAt; reopenedAt=d.reopenedAt }
    }

    private init() {
        do {
            let directory=try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("StudyUpload", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var excluded=directory; var values=URLResourceValues(); values.isExcludedFromBackup=true; try excluded.setResourceValues(values)
            let file=directory.appendingPathComponent("queue.json")
            if FileManager.default.fileExists(atPath: file.path) { queue=try decoder.decode([UUID:Entry].self, from: Data(contentsOf:file)) }
            storageURL=file; storageReady=true
            userID=client.auth.currentSession?.user.id
            participantCode=userID.flatMap { cachedCode(for: $0) }
            updateStatuses()
            Task { await fetchParticipantCode() }
        } catch { message="Upload queue could not be read. Data is preserved; contact the study team." }
    }
    private func persist() throws {
        guard storageReady, let storageURL else { throw URLError(.cannotWriteToFile) }
        try encoder.encode(queue).write(to:storageURL,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
    private func updateStatuses() {
        statuses=queue.filter { $0.value.owner == userID }.mapValues { $0.revision > 0 && $0.acknowledged == $0.revision ? "Uploaded" : "Pending" }
    }
    func signIn(email: String, password: String) async {
        do {
            let session=try await client.auth.signIn(email:email,password:password)
            userID=session.user.id; participantCode=cachedCode(for: session.user.id); updateStatuses(); message="Signed in. Study uploads use Azure."; nextRetry = .distantPast
            await flush(); await fetchHistory()
        } catch { message="Sign-in failed. Check your email, password, and connection." }
    }
    func signUp(email: String, password: String) async {
        do { _ = try await client.auth.signUp(email:email,password:password); message="Account created. Confirm your email if requested, then sign in." }
        catch { message="Could not create account. Check your details or contact the study team." }
    }
    func signOut() async {
        guard !busy else { message="Wait for the current upload before signing out."; return }
        do { try await client.auth.signOut(); userID=nil; participantCode=nil; cloudHistory=[]; statuses=[:]; message="Signed out. Queued data stays assigned to its original account." }
        catch { message="Could not sign out. Try again when connected." }
    }
    /// Called before a new study session starts; historical sessions are never auto-enrolled.
    func enroll(id: UUID, consentAt: Date) throws {
        guard let userID, participantCode != nil else { throw URLError(.userAuthenticationRequired) }
        queue[id]=Entry(owner:userID,consentAt:consentAt)
        try persist(); updateStatuses()
    }
    func capture(_ sessions: [FocusSession]) {
        guard storageReady else { return }
        do {
            var changed=false
            for session in sessions {
                guard var entry=queue[session.id], entry.owner == userID else { continue }
                let dto=StudySession(session, code: cachedCode(for: entry.owner))
                let fingerprint=try encoder.encode(dto)
                // Record completion of follow-up windows even if no new event is emitted.
                let followupDue=session.decisions.contains { d in
                    guard let end=d.reopenObservationEndsAt else { return false }
                    return d.reopenedAt == nil && end <= Date() && session.endedAt == nil
                }
                let observationRefresh=followupDue && entry.body.map { data in
                    guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any], let value=object["observed_at"] as? String, let date=ISO8601DateFormatter().date(from:value) else { return false }
                    return session.decisions.contains { $0.reopenObservationEndsAt.map { $0 > date && $0 <= Date() } == true }
                } == true
                if fingerprint != entry.fingerprint || observationRefresh {
                    entry.revision += 1; entry.fingerprint=fingerprint
                    entry.body=try encoder.encode(Envelope(revision:entry.revision,consent_at:entry.consentAt,observed_at:Date(),session:dto))
                    queue[session.id]=entry; changed=true
                }
            }
            try persist()
            if changed { updateStatuses() }
            if Date() >= nextRetry { Task { await flush() } }
        } catch { message="Could not save upload queue. Session remains stored locally." }
    }
    private func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        let session=try await client.auth.session
        guard session.user.id == userID else { throw URLError(.userAuthenticationRequired) }
        var r=URLRequest(url:base.appendingPathComponent(path)); r.httpMethod=method; r.timeoutInterval=25
        r.setValue("Bearer \(session.accessToken)",forHTTPHeaderField:"Authorization")
        r.setValue("application/json",forHTTPHeaderField:"Content-Type"); r.httpBody=body
        let (data,response)=try await URLSession.shared.data(for:r)
        guard let http=response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain:"FocusSignalAPI",code:(response as? HTTPURLResponse)?.statusCode ?? 0, userInfo:[NSLocalizedDescriptionKey:"Azure rejected the request. Sign in again for 401; contact the team for 403/409."])
        }
        return data
    }
    func retry() async { nextRetry = .distantPast; await flush() }
    private func flush() async {
        guard !busy, storageReady, let owner=userID, Date() >= nextRetry else { return }
        busy=true
        defer {
            busy=false
            if nextRetry <= Date() { nextRetry=Date().addingTimeInterval(30) }
        }
        nextRetry=Date().addingTimeInterval(30)
        if participantCode == nil { await fetchParticipantCode() }
        var uploadedAny=false
        while let id=queue.keys.sorted(by: { $0.uuidString < $1.uuidString }).first(where: { id in
            guard let entry=queue[id] else { return false }
            return entry.owner == owner && entry.revision > entry.acknowledged
        }) {
            guard let entry=queue[id], let body=entry.body else { break }
            do {
                let response = try await request("api/sessions/\(id.uuidString)",method:"PUT",body:body)
                let receipt = try decoder.decode(UploadReceipt.self, from: response)
                if let code = receipt.participant_code { rememberCode(code, owner: owner) }
                if var latest=queue[id] {
                    latest.acknowledged=max(latest.acknowledged,entry.revision)
                    queue[id]=latest
                    try persist()
                }
                uploadedAny=true
                updateStatuses()
            } catch {
                statuses[id]="Failed — will retry"; message="Upload failed (\((error as NSError).code)). Local data is retained; retry when connected."
                return
            }
        }
        if uploadedAny { message="Study data uploaded to Azure." }
    }
    func fetchHistory() async {
        guard userID != nil else { return }
        struct Page: Decodable { let sessions:[CloudRow] }
        do {
            // Each page is fetched through Azure and scoped to the verified owner.
            var all:[CloudRow]=[]; var offset=0
            while true {
                var components=URLComponents(url:base.appendingPathComponent("api/sessions"),resolvingAgainstBaseURL:false)!
                components.queryItems=[URLQueryItem(name:"limit",value:"100"),URLQueryItem(name:"offset",value:String(offset))]
                let session=try await client.auth.session
                guard session.user.id == userID else { return }
                var req=URLRequest(url:components.url!); req.setValue("Bearer \(session.accessToken)",forHTTPHeaderField:"Authorization");req.timeoutInterval=25
                let (bytes,response)=try await URLSession.shared.data(for:req)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let page=try decoder.decode(Page.self,from:bytes);all += page.sessions
                if page.sessions.count < 100 { break };offset += 100
            }
            cloudHistory=all
        } catch { message="Could not retrieve Azure history. Local sessions remain available." }
    }
}
