import { describe, expect, it } from "vitest";
import { codedParticipantSummary, conditionMetric, conditionOrderSummary, csvForSessions, filterSessions, mean, ratio, utcDay } from "./metrics";
import type { Filters, SessionRow } from "./types";

const row = (overrides: Partial<SessionRow> = {}): SessionRow => ({
  id: "session-1",
  participant_code: "P-01",
  assignment_type: "enrollment",
  mode: "shortcuts",
  condition: "everyOpen",
  status: "completed",
  ended_early: false,
  end_reason: null,
  returned_to_task: null,
  started_at: "2026-11-20T15:00:00Z",
  ended_at: "2026-11-20T15:20:00Z",
  interventions: 3,
  go_back: 1,
  continued: 2,
  intentional: 2,
  distracting: 1,
  unsure: 0,
  unanswered: 0,
  go_back_rate: 1 / 3,
  intentional_interruption_rate: 2 / 3,
  reopened: 1,
  no_reopen_observed: 0,
  incomplete_followup: 0,
  reopen_rate: 1,
  usefulness: 4,
  annoyance: 2,
  duration_seconds: 1200,
  continue_takingBreak: 0,
  continue_needSomething: 1,
  continue_browsing: 1,
  ...overrides,
});

describe("dashboard data helpers", () => {
  it("filters records by mode, condition, participant, and inclusive UTC dates", () => {
    const records = [
      row(),
      row({ id: "session-2", started_at: "2026-11-21T03:00:00Z", condition: "behaviorTriggered" }),
      row({ id: "session-3", participant_code: "P-02", started_at: "2026-11-22T03:00:00Z", mode: "simulated" }),
    ];
    const filters: Filters = {
      mode: "shortcuts", condition: "", assignmentType: "enrollment", participant: "P-01", from: "2026-11-20", through: "2026-11-21",
    };
    expect(filterSessions(records, filters).map((record) => record.id)).toEqual(["session-2", "session-1"]);
  });

  it("keeps legacy sessions out of assigned-experiment analytics unless selected", () => {
    const records = [
      row(),
      row({ id: "legacy", assignment_type: "legacy", condition: "behaviorTriggered" }),
    ];
    const filters: Filters = {
      mode: "shortcuts", condition: "", assignmentType: "enrollment", participant: "", from: "", through: "",
    };
    expect(filterSessions(records, filters).map((record) => record.id)).toEqual(["session-1"]);
    expect(filterSessions(records, { ...filters, assignmentType: "legacy" }).map((record) => record.id)).toEqual(["legacy"]);
    expect(filterSessions(records, { ...filters, assignmentType: "" })).toHaveLength(2);
  });

  it("counts repeat use only for known pseudonymous codes across distinct UTC dates", () => {
    const records = [
      row(),
      row({ id: "same-day", started_at: "2026-11-20T23:59:00Z" }),
      row({ id: "next-day", started_at: "2026-11-21T00:01:00Z" }),
      row({ id: "unknown", participant_code: "Unknown", started_at: "2026-11-22T00:01:00Z" }),
      row({ id: "uncoded", participant_code: null, started_at: "2026-11-23T00:01:00Z" }),
    ];
    expect(codedParticipantSummary(records)).toEqual({ participants: 1, multiDay: 1 });
    expect(utcDay("2026-11-21T00:01:00Z")).toBe("2026-11-21");
  });

  it("keeps missing ratings unknown and returns null for an empty denominator", () => {
    expect(mean([row({ usefulness: 5 }), row({ id: "missing", usefulness: null })], "usefulness")).toBe(5);
    expect(mean([row({ usefulness: null })], "usefulness")).toBeNull();
    expect(ratio(0, 0)).toBeNull();
    expect(ratio(1, 4)).toBe(0.25);
  });

  it("uses the planned, non-zero denominators for condition metrics", () => {
    const records = [
      row({ status: "completed", ended_early: true, go_back: 1, continued: 1, intentional: 1, distracting: 1, unsure: 3, unanswered: 2, reopened: 1, no_reopen_observed: 1, incomplete_followup: 4 }),
      row({ id: "active", status: "active", ended_at: null, go_back: 0, continued: 1, intentional: 0, distracting: 0, unsure: 1, unanswered: 1, reopened: 0, no_reopen_observed: 0, incomplete_followup: 1 }),
    ];
    expect(conditionMetric(records, "goBack")).toMatchObject({ numerator: 1, denominator: 3 });
    expect(conditionMetric(records, "intent")).toMatchObject({ numerator: 1, denominator: 2 });
    expect(conditionMetric(records, "reopen")).toMatchObject({ numerator: 1, denominator: 2 });
    expect(conditionMetric(records, "early")).toMatchObject({ numerator: 1, denominator: 1 });
  });

  it("compares task return only among definite participant reports", () => {
    const records = [
      row({ returned_to_task: "yes" }),
      row({ id: "partly", returned_to_task: "partly" }),
      row({ id: "no", returned_to_task: "no" }),
      row({ id: "unsure", returned_to_task: "unsure" }),
      row({ id: "missing", returned_to_task: null }),
    ];
    expect(conditionMetric(records, "taskReturn")).toMatchObject({ numerator: 2, denominator: 3 });
  });

  it("derives the first recorded condition in timestamp order per coded participant", () => {
    const records = [
      row({ id: "later", condition: "behaviorTriggered", started_at: "2026-11-21T15:00:00Z" }),
      row({ id: "earlier", condition: "everyOpen", started_at: "2026-11-20T15:00:00Z" }),
      row({ id: "other", participant_code: "P-02", condition: null }),
      row({ id: "unknown", participant_code: "Unknown", condition: "everyOpen" }),
    ];
    expect(conditionOrderSummary(records)).toEqual({ participants: 2, everyOpenFirst: 1, behaviorTriggeredFirst: 0, unassignedFirst: 1 });
  });

  it("exports only the supplied filtered records and protects spreadsheet formulas", () => {
    const csv = csvForSessions([row({ participant_code: "=HYPERLINK(\"https://bad\")" })]);
    expect(csv.split("\r\n")[0]).toContain("assignment_type");
    expect(csv).toContain("\"'=HYPERLINK(\"\"https://bad\"\")\"");
    expect(csv.split("\r\n")).toHaveLength(2);
    expect(csvForSessions([]).split("\r\n")).toHaveLength(1);
  });
});
