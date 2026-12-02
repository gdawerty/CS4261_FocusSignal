export type SessionRow = {
  id: string;
  participant_code: string | null;
  assignment_type: "enrollment" | "legacy" | string;
  mode: "shortcuts" | "deviceActivity" | "simulated" | string;
  condition: "everyOpen" | "behaviorTriggered" | string | null;
  status: "active" | "completed" | "cancelled" | "interrupted" | string;
  ended_early: boolean;
  end_reason: "completedGoal" | "neededBreak" | "lostFocus" | "technicalIssue" | "other" | string | null;
  returned_to_task: "yes" | "partly" | "no" | "unsure" | string | null;
  started_at: string;
  ended_at: string | null;
  interventions: number;
  go_back: number;
  continued: number;
  intentional: number;
  distracting: number;
  unsure: number;
  unanswered: number;
  go_back_rate: number | null;
  intentional_interruption_rate: number | null;
  reopened: number;
  no_reopen_observed: number;
  incomplete_followup: number;
  reopen_rate: number | null;
  usefulness: number | null;
  annoyance: number | null;
  duration_seconds: number | null;
  reported_app_openings: number | null;
  intervention_openings: number | null;
  below_threshold_openings: number | null;
  suppressed_openings: number | null;
  interventions_per_opening: number | null;
  interventions_per_hour: number | null;
  continue_takingBreak: number;
  continue_needSomething: number;
  continue_browsing: number;
};

export type AuthSession = {
  access_token: string;
  refresh_token: string;
  expires_at: number;
};

export type AuthConfig = { url: string; key: string };

export type Filters = {
  mode: string;
  condition: string;
  assignmentType: string;
  participant: string;
  from: string;
  through: string;
};
