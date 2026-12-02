// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { App } from "./App";
import type { SessionRow } from "./types";

const session = (overrides: Partial<SessionRow> = {}): SessionRow => ({
  id: "session-a",
  participant_code: "P-01",
  assignment_type: "enrollment",
  mode: "shortcuts",
  condition: "behaviorTriggered",
  status: "completed",
  ended_early: false,
  end_reason: null,
  returned_to_task: "yes",
  started_at: "2026-11-25T14:00:00Z",
  ended_at: "2026-11-25T14:20:00Z",
  interventions: 3,
  go_back: 1,
  continued: 2,
  intentional: 1,
  distracting: 1,
  unsure: 1,
  unanswered: 0,
  go_back_rate: 1 / 3,
  intentional_interruption_rate: 0.5,
  reopened: 0,
  no_reopen_observed: 1,
  incomplete_followup: 0,
  reopen_rate: 0,
  usefulness: 4,
  annoyance: 2,
  duration_seconds: 1200,
  reported_app_openings: 5,
  intervention_openings: 3,
  below_threshold_openings: 2,
  suppressed_openings: 0,
  interventions_per_opening: 0.6,
  interventions_per_hour: 9,
  continue_takingBreak: 0,
  continue_needSomething: 1,
  continue_browsing: 1,
  ...overrides,
});

const response = (payload: unknown) => ({ ok: true, json: async () => payload }) as Response;

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe("study dashboard", () => {
  it("signs in, excludes simulated records, and filters study modes", async () => {
    const records = [
      session({ ended_early: true, end_reason: "neededBreak", usefulness: null, annoyance: null }),
      session({ id: "session-b", participant_code: "P-02", mode: "simulated", condition: "everyOpen", status: "cancelled", usefulness: null, annoyance: null }),
      session({ id: "session-c", participant_code: "P-03", assignment_type: "legacy", condition: "everyOpen" }),
    ];
    vi.stubGlobal("fetch", vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url === "/auth-config") return response({ url: "https://study.example.supabase.co", key: "public-test-key" });
      if (url.includes("/auth/v1/token?grant_type=password")) {
        return response({ access_token: "test-access-token", refresh_token: "test-refresh-token", expires_in: 3600 });
      }
      if (url.startsWith("/api/admin/sessions?")) return response({ sessions: records });
      return { ok: false, json: async () => ({ error: "unexpected test request" }) } as Response;
    }));

    render(<App />);
    fireEvent.change(screen.getByLabelText("Email"), { target: { value: "team@example.com" } });
    fireEvent.change(screen.getByLabelText("Password"), { target: { value: "not-a-real-password" } });
    fireEvent.click(screen.getByRole("button", { name: /sign in/i }));

    await screen.findByText("Loaded 2 sessions.");
    expect(screen.getByRole("heading", { name: "Study operations" })).toBeTruthy();
    expect(screen.getByRole("heading", { name: "App-opening outcomes" })).toBeTruthy();
    expect(screen.getByRole("heading", { name: "Reported openings across study days" })).toBeTruthy();
    expect(screen.getByText("Interventions per opening")).toBeTruthy();
    expect(screen.queryByText("Not instrumented yet")).toBeNull();
    expect(screen.queryByText("current data coverage")).toBeNull();
    expect(screen.getByRole("heading", { name: "Condition order" })).toBeTruthy();
    expect(screen.getAllByText("Needed a break").length).toBeGreaterThanOrEqual(2);
    expect(screen.getByText("Returned to intended task · self-reported")).toBeTruthy();
    expect(screen.queryByText("Simulated")).toBeNull();
    const summary = screen.getByText((_, element) => element?.classList.contains("summary-line") ?? false);
    expect(summary.textContent).toContain("1 session in this view");
    const tables = screen.getAllByRole("table");
    const table = tables[tables.length - 1];
    expect(within(table).getByText("P-01")).toBeTruthy();
    expect(within(table).queryByText("P-02")).toBeNull();

    fireEvent.change(screen.getByLabelText("Mode"), { target: { value: "" } });
    expect(within(table).queryByText("P-02")).toBeNull();
    expect(within(table).getAllByText("Unknown").length).toBeGreaterThan(0);

    fireEvent.change(screen.getByLabelText("Record cohort"), { target: { value: "legacy" } });
    expect(within(table).getByText("P-03")).toBeTruthy();
    expect(within(table).getByText("Legacy / uncontrolled")).toBeTruthy();
  });
});
