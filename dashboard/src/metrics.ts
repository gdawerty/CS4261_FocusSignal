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

export type ConditionMetricKey = "sessions" | "goBack" | "intent" | "reopen" | "early" | "taskReturn" | "usefulness" | "annoyance";
export type ConditionMetric = { numerator: number; denominator: number; kind?: "percent" | "rating"; value?: number | null };

export function conditionMetric(rows: SessionRow[], key: ConditionMetricKey): ConditionMetric {
  if (key === "sessions") return { numerator: rows.length, denominator: 0 };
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
