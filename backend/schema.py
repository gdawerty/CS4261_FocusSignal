"""Strict, privacy-limited wire format. Times are ISO 8601 UTC."""
from datetime import datetime
from typing import Literal
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field, model_validator

class Strict(BaseModel):
    model_config = ConfigDict(extra='forbid')

class Trigger(Strict):
    id: UUID
    timestamp: datetime
    kind: Literal['repeatedAttempts', 'manual', 'usageThreshold']
    attemptCount: int | None = Field(default=None, ge=0)
    reportedIntent: Literal['intentional','distracting','unsure'] | None = None

class Decision(Strict):
    id: UUID
    triggerID: UUID
    timestamp: datetime
    decision: Literal['goBack','continue']
    continueReason: Literal['takingBreak','needSomething','browsing'] | None = None
    reopenObservationEndsAt: datetime | None = None
    reopenedAt: datetime | None = None

class Ratings(Strict):
    usefulness: int = Field(ge=1, le=5)
    annoyance: int = Field(ge=1, le=5)
    returnedToTask: Literal['yes','partly','no','unsure'] | None = None

class Session(Strict):
    id: UUID
    participantCode: str | None = Field(default=None, max_length=64)
    mode: Literal['simulated','shortcuts','deviceActivity']
    experimentCondition: Literal['everyOpen','behaviorTriggered'] | None = None
    startedAt: datetime
    scheduledEnd: datetime
    endedAt: datetime | None = None
    status: Literal['active','completed','cancelled','interrupted']
    endReason: Literal['completedGoal','neededBreak','lostFocus','technicalIssue','other'] | None = None
    # Optional so sessions created before opening instrumentation remain explicitly unknown.
    reportedAppOpenings: int | None = Field(default=None, ge=0)
    interventionOpenings: int | None = Field(default=None, ge=0)
    belowThresholdOpenings: int | None = Field(default=None, ge=0)
    suppressedOpenings: int | None = Field(default=None, ge=0)
    triggers: list[Trigger] = Field(max_length=5000)
    decisions: list[Decision] = Field(max_length=5000)
    ratings: Ratings | None = None

    @model_validator(mode='after')
    def consistent(self):
        times = [self.startedAt, self.scheduledEnd, self.endedAt]
        times += [t.timestamp for t in self.triggers]
        times += [v for d in self.decisions for v in (d.timestamp,d.reopenObservationEndsAt,d.reopenedAt)]
        if any(t is not None and t.tzinfo is None for t in times):
            raise ValueError('Timezone required')
        if self.scheduledEnd <= self.startedAt or (self.endedAt and self.endedAt < self.startedAt):
            raise ValueError('Invalid session times')
        if (self.status == 'active') != (self.endedAt is None):
            raise ValueError('End time must match status')
        if self.status == 'active' and self.ratings is not None:
            raise ValueError('Post-session feedback requires an ended session')
        if self.endReason is not None and (self.status == 'active' or self.endedAt is None or self.endedAt >= self.scheduledEnd):
            raise ValueError('Early-ending reason requires an early-ended session')
        opening_counts = (self.reportedAppOpenings, self.interventionOpenings,
                          self.belowThresholdOpenings, self.suppressedOpenings)
        if any(value is not None for value in opening_counts):
            if self.mode != 'shortcuts' or any(value is None for value in opening_counts):
                raise ValueError('Opening counts are available only as a complete Shortcuts-session measurement')
            if sum(opening_counts[1:]) != self.reportedAppOpenings:
                raise ValueError('Every reported app opening must have exactly one outcome')
            reported_interventions = sum(trigger.kind == 'repeatedAttempts' for trigger in self.triggers)
            if self.interventionOpenings != reported_interventions:
                raise ValueError('Intervention-opening count must match recorded Shortcut interventions')
        triggers = {t.id: t for t in self.triggers}
        if len(triggers) != len(self.triggers) or len({d.id for d in self.decisions}) != len(self.decisions):
            raise ValueError('Duplicate event IDs')
        if len({d.triggerID for d in self.decisions}) != len(self.decisions):
            raise ValueError('One decision per trigger')
        for d in self.decisions:
            if d.triggerID not in triggers or d.timestamp < triggers[d.triggerID].timestamp:
                raise ValueError('Invalid trigger reference')
            if d.reopenObservationEndsAt and (d.decision != 'goBack' or self.mode != 'shortcuts' or d.reopenObservationEndsAt < d.timestamp):
                raise ValueError('Invalid follow-up')
            if d.reopenedAt and (not d.reopenObservationEndsAt or not d.timestamp <= d.reopenedAt <= d.reopenObservationEndsAt):
                raise ValueError('Invalid reopening')
        return self

class Upload(Strict):
    revision: int = Field(ge=1, le=2147483647)
    consent_version: Literal['study-v1']
    consent_at: datetime
    observed_at: datetime
    session: Session

    @model_validator(mode='after')
    def consent(self):
        if self.observed_at.tzinfo is None or self.observed_at < self.session.startedAt:
            raise ValueError('Invalid observation timestamp')
        if self.consent_at.tzinfo is None or self.consent_at > self.session.startedAt:
            raise ValueError('Consent must precede session')
        return self


def metrics(data, observed_at):
    s = Session.model_validate(data)
    # Never infer observation from server wall-clock time after the last upload.
    through = min(s.endedAt or observed_at, observed_at)
    intents = {k: sum(t.reportedIntent == k for t in s.triggers) for k in ['intentional','distracting','unsure']}
    back = [d for d in s.decisions if d.decision == 'goBack']
    tracked = [d for d in back if d.reopenObservationEndsAt is not None]
    reopened = sum(d.reopenedAt is not None for d in tracked)
    no_reopen = sum(d.reopenedAt is None and d.reopenObservationEndsAt <= through for d in tracked)
    classified = intents['intentional'] + intents['distracting']
    measured_openings = s.reportedAppOpenings is not None
    completed_duration = (s.endedAt-s.startedAt).total_seconds() if s.endedAt else None
    return dict(interventions=len(s.triggers), go_back=len(back), continued=len(s.decisions)-len(back),
        ended_early=bool(s.endedAt and s.endedAt < s.scheduledEnd),
        end_reason=s.endReason,
        returned_to_task=s.ratings.returnedToTask if s.ratings else None,
        **intents, unanswered=len(s.triggers)-sum(intents.values()),
        go_back_rate=len(back)/len(s.decisions) if s.decisions else None,
        intentional_interruption_rate=intents['intentional']/classified if classified else None,
        reopened=reopened, no_reopen_observed=no_reopen, incomplete_followup=len(tracked)-reopened-no_reopen,
        reopen_rate=reopened/(reopened+no_reopen) if reopened+no_reopen else None,
        usefulness=s.ratings.usefulness if s.ratings else None, annoyance=s.ratings.annoyance if s.ratings else None,
        duration_seconds=completed_duration,
        reported_app_openings=s.reportedAppOpenings,
        intervention_openings=s.interventionOpenings,
        below_threshold_openings=s.belowThresholdOpenings,
        suppressed_openings=s.suppressedOpenings,
        interventions_per_opening=(s.interventionOpenings/s.reportedAppOpenings
                                   if measured_openings and s.reportedAppOpenings else None),
        interventions_per_hour=(s.interventionOpenings/(completed_duration/3600)
                                if measured_openings and completed_duration and completed_duration > 0 else None),
        **{'continue_'+reason: sum(d.decision == 'continue' and d.continueReason == reason for d in s.decisions) for reason in ['takingBreak','needSomething','browsing']})
