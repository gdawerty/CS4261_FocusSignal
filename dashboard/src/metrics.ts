import type { Filters, SessionRow } from "./types";

export const CONDITION_LABELS: Record<string, string> = {
  everyOpen: "Every Open",
  behaviorTriggered: "Behavior Triggered",
};

export function filterSessions(rows: SessionRow[], filters: Filters): SessionRow[] {
  return rows.filter((row) => {
    const day = utcDay(row.started_at);
    return (!filters.mode || row.mode === filters.mode)
      && (!filters.condition || row.condition === filters.condition)
      && (!filters.assignmentType || row.assignment_type === filters.assignmentType)
      && (!filters.participant || row.participant_code === filters.participant)
      && (!filters.from || day >= filters.from)
      && (!filters.through || day <= filters.through);
  }).sort((a, b) => b.started_at.localeCompare(a.started_at));
}

export function utcDay(timestamp: string): string {
  const parsed = new Date(timestamp);
  return Number.isNaN(parsed.valueOf()) ? "" : parsed.toISOString().slice(0, 10);
}

export function sum(rows: SessionRow[], field: keyof SessionRow): number {
  return rows.reduce((total, row) => {
    const value = row[field];
    return typeof value === "number" && Number.isFinite(value) ? total + value : total;
  }, 0);
}

export function mean(rows: SessionRow[], field: "usefulness" | "annoyance"): number | null {
  const values = rows.map((row) => row[field]).filter((value): value is number =>
    typeof value === "number" && Number.isFinite(value));
  return values.length ? values.reduce((total, value) => total + value, 0) / values.length : null;
}

export function ratio(numerator: number, denominator: number): number | null {
  return denominator > 0 ? numerator / denominator : null;
}

export type OpeningSummary = {
  measuredSessions: number;
  shortcutSessions: number;
  reportedOpenings: number | null;
  interventionOpenings: number | null;
  belowThresholdOpenings: number | null;
  suppressedOpenings: number | null;
  interventionsPerOpening: number | null;
  interventionsPerHour: number | null;
  measuredHours: number;
  hourlyInterventions: number;
  hourlyInterventionCount: number;
};

/** Aggregate only sessions with the new counters; missing historical values stay unknown. */
export function openingSummary(rows: SessionRow[]): OpeningSummary {
  const shortcutRows = rows.filter((row) => row.mode === "shortcuts");
  const measured = shortcutRows.filter((row) => row.reported_app_openings != null
    && row.intervention_openings != null && row.below_threshold_openings != null
    && row.suppressed_openings != null);
  const durationRows = measured.filter((row) => row.duration_seconds != null && row.duration_seconds > 0);
  const reportedOpenings = measured.length ? sum(measured, "reported_app_openings") : null;
  const interventionOpenings = measured.length ? sum(measured, "intervention_openings") : null;
  const belowThresholdOpenings = measured.length ? sum(measured, "below_threshold_openings") : null;
  const suppressedOpenings = measured.length ? sum(measured, "suppressed_openings") : null;
  const measuredHours = durationRows.reduce((total, row) => total + (row.duration_seconds ?? 0) / 3600, 0);
  const hourlyInterventionCount = durationRows.reduce((total, row) => total + row.interventions, 0);
  return {
    measuredSessions: measured.length,
    shortcutSessions: shortcutRows.length,
    reportedOpenings,
    interventionOpenings,
    belowThresholdOpenings,
    suppressedOpenings,
    interventionsPerOpening: reportedOpenings == null ? null : ratio(interventionOpenings ?? 0, reportedOpenings),
    interventionsPerHour: measuredHours > 0 ? hourlyInterventionCount / measuredHours : null,
    measuredHours,
    hourlyInterventions: measuredHours > 0 ? hourlyInterventionCount / measuredHours : 0,
    hourlyInterventionCount,
  };
}

export type ParticipantOpeningUsage = {
  participantCode: string;
  condition: string | null;
  sessionCount: number;
  studyDays: number;
  openings: OpeningSummary;
};

export function participantOpeningUsage(rows: SessionRow[]): ParticipantOpeningUsage[] {
  const byParticipant = new Map<string, SessionRow[]>();
  for (const row of rows) {
    const code = row.participant_code?.trim();
    if (!code || code.toLowerCase() === "unknown") continue;
    const participantRows = byParticipant.get(code) ?? [];
    participantRows.push(row);
    byParticipant.set(code, participantRows);
  }
  return [...byParticipant.entries()].map(([participantCode, participantRows]) => {
    const conditions = [...new Set(participantRows.map((row) => row.condition).filter((value): value is string => value != null))];
    return {
      participantCode,
      condition: conditions.length === 1 ? conditions[0] : null,
      sessionCount: participantRows.length,
      studyDays: new Set(participantRows.map((row) => utcDay(row.started_at)).filter(Boolean)).size,
      openings: openingSummary(participantRows),
    };
  }).sort((a, b) => a.participantCode.localeCompare(b.participantCode));
}

export type ConditionMetricKey = "sessions" | "interventions" | "openings" | "interventionOpeningRate" | "interventionsPerHour" | "goBack" | "intent" | "reopen" | "early" | "taskReturn" | "usefulness" | "annoyance";
export type ConditionMetric = {
  numerator: number;
  denominator: number;
  kind?: "percent" | "rating" | "count" | "rate";
  value?: number | null;
  measuredSessions?: number;
  totalSessions?: number;
};

export function conditionMetric(rows: SessionRow[], key: ConditionMetricKey): ConditionMetric {
  if (key === "sessions") return { numerator: rows.length, denominator: 0 };
  if (key === "interventions") {
    return { numerator: sum(rows, "interventions"), denominator: rows.length, kind: "count",
      value: sum(rows, "interventions"), measuredSessions: rows.length, totalSessions: rows.length };
  }
  if (key === "openings") {
    const summary = openingSummary(rows);
    return { numerator: summary.reportedOpenings ?? 0, denominator: summary.measuredSessions,
      kind: "count", value: summary.reportedOpenings, measuredSessions: summary.measuredSessions,
      totalSessions: summary.shortcutSessions };
  }
  if (key === "interventionOpeningRate") {
    const summary = openingSummary(rows);
    return { numerator: summary.interventionOpenings ?? 0, denominator: summary.reportedOpenings ?? 0,
      kind: "percent", measuredSessions: summary.measuredSessions, totalSessions: summary.shortcutSessions };
  }
  if (key === "interventionsPerHour") {
    const summary = openingSummary(rows);
    return { numerator: summary.hourlyInterventionCount, denominator: summary.measuredHours,
      kind: "rate", value: summary.interventionsPerHour, measuredSessions: summary.measuredSessions,
      totalSessions: summary.shortcutSessions };
  }
  if (key === "goBack") {
    const goBack = sum(rows, "go_back");
    return { numerator: goBack, denominator: goBack + sum(rows, "continued"), kind: "percent" };
  }
  if (key === "intent") {
    const intentional = sum(rows, "intentional");
    return { numerator: intentional, denominator: intentional + sum(rows, "distracting"), kind: "percent" };
  }
  if (key === "reopen") {
    const reopened = sum(rows, "reopened");
    return { numerator: reopened, denominator: reopened + sum(rows, "no_reopen_observed"), kind: "percent" };
  }
  if (key === "early") {
    const ended = rows.filter((row) => row.status !== "active");
    const early = ended.filter((row) => row.ended_early).length;
    return { numerator: early, denominator: ended.length, kind: "percent" };
  }
  if (key === "taskReturn") {
    const reported = rows.filter((row) => row.returned_to_task === "yes" || row.returned_to_task === "partly" || row.returned_to_task === "no");
    const returned = reported.filter((row) => row.returned_to_task === "yes" || row.returned_to_task === "partly").length;
    return { numerator: returned, denominator: reported.length, kind: "percent" };
  }
  const field = key === "usefulness" ? "usefulness" : "annoyance";
  return { numerator: 0, denominator: 0, kind: "rating", value: mean(rows, field) };
}

export function conditionOrderSummary(rows: SessionRow[]) {
  const sessionsByParticipant = new Map<string, SessionRow[]>();
  for (const row of rows) {
    const code = row.participant_code?.trim();
    if (!code || code.toLowerCase() === "unknown") continue;
    const sessions = sessionsByParticipant.get(code) ?? [];
    sessions.push(row);
    sessionsByParticipant.set(code, sessions);
  }
  let everyOpenFirst = 0;
  let behaviorTriggeredFirst = 0;
  let unassignedFirst = 0;
  for (const sessions of sessionsByParticipant.values()) {
    sessions.sort((a, b) => a.started_at.localeCompare(b.started_at));
    if (sessions[0].condition === "everyOpen") everyOpenFirst += 1;
    else if (sessions[0].condition === "behaviorTriggered") behaviorTriggeredFirst += 1;
    else unassignedFirst += 1;
  }
  return { participants: sessionsByParticipant.size, everyOpenFirst, behaviorTriggeredFirst, unassignedFirst };
}

export function codedParticipantSummary(rows: SessionRow[]) {
  const datesByParticipant = new Map<string, Set<string>>();
  for (const row of rows) {
    const code = row.participant_code?.trim();
    const day = utcDay(row.started_at);
    if (!code || code.toLowerCase() === "unknown" || !day) continue;
    const dates = datesByParticipant.get(code) ?? new Set<string>();
    dates.add(day);
    datesByParticipant.set(code, dates);
  }
  return {
    participants: datesByParticipant.size,
    multiDay: [...datesByParticipant.values()].filter((dates) => dates.size > 1).length,
  };
}

export function conditionRows(rows: SessionRow[], condition: string) {
  return rows.filter((row) => row.condition === condition);
}

export function csvForSessions(rows: SessionRow[]): string {
  const columns: (keyof SessionRow)[] = [
    "id", "participant_code", "assignment_type", "mode", "condition", "status", "started_at", "ended_at",
    "duration_seconds", "interventions", "intentional", "distracting", "unsure", "unanswered",
    "reported_app_openings", "intervention_openings", "below_threshold_openings", "suppressed_openings",
    "interventions_per_opening", "interventions_per_hour",
    "go_back", "continued", "go_back_rate", "intentional_interruption_rate", "reopened",
    "no_reopen_observed", "incomplete_followup", "reopen_rate", "usefulness", "annoyance",
    "continue_takingBreak", "continue_needSomething", "continue_browsing", "ended_early",
    "end_reason", "returned_to_task",
  ];
  const escape = (value: unknown) => {
    const text = value == null ? "" : String(value);
    const safe = /^[=+@-]/.test(text) ? `'${text}` : text;
    return `"${safe.replaceAll('"', '""')}"`;
  };
  return [columns, ...rows.map((row) => columns.map((column) => row[column]))]
    .map((line) => line.map(escape).join(","))
    .join("\r\n");
}
