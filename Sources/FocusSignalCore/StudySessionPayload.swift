import Foundation

/// Explicit privacy-limited wire representation used for consented study uploads.
/// App profiles, selected-app IDs/tokens, return URLs, and local titles are intentionally omitted.
public struct StudySessionPayload: Encodable, Sendable {
    private let id: UUID
    private let participantCode: String?
    private let mode: TriggerMode
    private let experimentCondition: ExperimentCondition?
    private let startedAt: Date
    private let scheduledEnd: Date
    private let endedAt: Date?
    private let status: SessionStatus
    private let endReason: SessionEndReason?
    private let reportedAppOpenings: Int?
    private let interventionOpenings: Int?
    private let belowThresholdOpenings: Int?
    private let suppressedOpenings: Int?
    private let triggers: [StudyTrigger]
    private let decisions: [StudyDecision]
    private let ratings: SessionRatings?

    public init(session: FocusSession, participantCode: String?) {
        id = session.id
        self.participantCode = participantCode
        mode = session.mode
        experimentCondition = session.experimentCondition
        startedAt = session.startedAt
        scheduledEnd = session.scheduledEnd
        endedAt = session.endedAt
        status = session.status
        endReason = session.endReason
        reportedAppOpenings = session.reportedAppOpenings
        interventionOpenings = session.interventionOpenings
        belowThresholdOpenings = session.belowThresholdOpenings
        suppressedOpenings = session.suppressedOpenings
        triggers = session.triggers.map(StudyTrigger.init)
        decisions = session.decisions.map(StudyDecision.init)
        ratings = session.ratings
    }

    private struct StudyTrigger: Encodable, Sendable {
        let id: UUID
        let timestamp: Date
        let kind: TriggerKind
        let attemptCount: Int?
        let reportedIntent: ReportedIntent?

        init(_ trigger: TriggerRecord) {
            id = trigger.id
            timestamp = trigger.timestamp
            kind = trigger.kind
            attemptCount = trigger.attemptCount
            reportedIntent = trigger.reportedIntent
        }
    }

    private struct StudyDecision: Encodable, Sendable {
        let id: UUID
        let triggerID: UUID
        let timestamp: Date
        let decision: Decision
        let continueReason: ContinueReason?
        let reopenObservationEndsAt: Date?
        let reopenedAt: Date?

        init(_ decision: DecisionRecord) {
            id = decision.id
            triggerID = decision.triggerID
            timestamp = decision.timestamp
            self.decision = decision.decision
            continueReason = decision.continueReason
            reopenObservationEndsAt = decision.reopenObservationEndsAt
            reopenedAt = decision.reopenedAt
        }
    }
}
