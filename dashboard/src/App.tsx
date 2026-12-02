import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import {
  CONDITION_LABELS,
  codedParticipantSummary,
  conditionOrderSummary,
  conditionMetric,
  conditionRows,
  csvForSessions,
  filterSessions,
  mean,
  openingSummary,
  participantOpeningUsage,
  ratio,
  sum,
  utcDay,
} from "./metrics";
import type { AuthConfig, AuthSession, Filters, SessionRow } from "./types";
import type { ConditionMetricKey } from "./metrics";

type AuthResponse = Partial<AuthSession> & { access_token: string; refresh_token: string; expires_in?: number };
type AdminResponse = { sessions: SessionRow[] };

const initialFilters: Filters = {
  mode: "shortcuts",
  condition: "",
  assignmentType: "enrollment",
  participant: "",
  from: "",
  through: "",
};

async function jsonRequest<T>(url: string, options?: RequestInit): Promise<T> {
  const response = await fetch(url, options);
  let payload: Record<string, unknown> = {};
  try {
    payload = await response.json() as Record<string, unknown>;
  } catch {
    // Keep useful HTTP errors even when a proxy returns non-JSON text.
  }
  if (!response.ok) {
    throw new Error(String(payload.error_description ?? payload.msg ?? payload.error ?? `Request failed (${response.status})`));
  }
  return payload as T;
}

function expiresAt(response: AuthResponse): AuthSession {
  return {
    access_token: response.access_token,
    refresh_token: response.refresh_token,
    expires_at: response.expires_at ?? Math.floor(Date.now() / 1000) + (response.expires_in ?? 3600),
  };
}

function formatPercent(value: number | null): string {
  return value == null ? "Unknown" : `${Math.round(value * 100)}%`;
}

function formatRating(value: number | null): string {
  return value == null ? "Unknown" : `${value.toFixed(1)} / 5`;
}

function formatDate(timestamp: string | null): string {
  if (!timestamp) return "Unknown";
  const date = new Date(timestamp);
  return Number.isNaN(date.valueOf()) ? "Unknown" : new Intl.DateTimeFormat(undefined, {
    dateStyle: "medium", timeStyle: "short", timeZone: "UTC",
  }).format(date) + " UTC";
}

function display(value: number | null | undefined): string {
  return value == null ? "Unknown" : String(value);
}

function formatDuration(seconds: number | null): string {
  if (seconds == null || !Number.isFinite(seconds)) return "Unknown";
  const minutes = Math.floor(seconds / 60);
  const remainingSeconds = Math.round(seconds % 60);
  if (minutes < 1) return `${remainingSeconds}s`;
  const hours = Math.floor(minutes / 60);
  const remainingMinutes = minutes % 60;
  return hours ? `${hours}h ${remainingMinutes}m` : `${minutes}m`;
}

function downloadCSV(rows: SessionRow[]) {
  if (!rows.length) return;
  const blob = new Blob([csvForSessions(rows)], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = "FocusSignal-filtered-study-data.csv";
  link.click();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function metricLabel(metric: ReturnType<typeof conditionMetric>, key: string): string {
  if (key === "sessions") return String(metric.numerator);
  if (key === "interventions") return String(metric.numerator);
  if (metric.kind === "rating") return formatRating(metric.value ?? null);
  if (metric.kind === "count") {
    return metric.value == null ? "Unknown" : `${metric.value} · ${metric.measuredSessions}/${metric.totalSessions} measured`;
  }
  if (metric.kind === "rate") {
    return metric.value == null ? "Unknown" : `${metric.value.toFixed(2)}/h · ${metric.numerator}/${metric.denominator.toFixed(1)}h`;
  }
  if (metric.kind === "percent") return `${formatPercent(ratio(metric.numerator, metric.denominator))} · ${metric.numerator}/${metric.denominator}`;
  return "—";
}

function comparisonWidth(metric: ReturnType<typeof conditionMetric>, maxValue = 1): number {
  if (metric.kind === "rating") return metric.value == null ? 0 : Math.max(0, Math.min(100, metric.value * 20));
  if (metric.kind === "percent") {
    const value = ratio(metric.numerator, metric.denominator);
    return value == null ? 0 : Math.max(0, Math.min(100, value * 100));
  }
  if (metric.kind === "count" || metric.kind === "rate") {
    return metric.value == null ? 0 : Math.max(0, Math.min(100, metric.value / maxValue * 100));
  }
  return 0;
}

function MetricCard({ title, value, detail, accent = "blue" }: { title: string; value: string; detail: string; accent?: string }) {
  return <article className={`metric-card accent-${accent}`}>
    <div className="metric-label">{title}</div>
    <div className="metric-value">{value}</div>
    <div className="metric-detail">{detail}</div>
  </article>;
}

function ComparisonPanel({ rows }: { rows: SessionRow[] }) {
  const comparisons: { key: ConditionMetricKey; label: string; note: string }[] = [
    { key: "sessions", label: "Sessions started", note: "Recorded starts" },
    { key: "interventions", label: "Total interventions", note: "Recorded intervention episodes" },
    { key: "openings", label: "Reported app openings", note: "Known Shortcut reports · coverage shown" },
    { key: "interventionOpeningRate", label: "Interventions per reported opening", note: "Intervention-causing opens / reported opens" },
    { key: "interventionsPerHour", label: "Interventions per hour", note: "Interventions / recorded hours in ended measured sessions" },
    { key: "early", label: "Early-ended sessions", note: "Ended before scheduled time / ended sessions" },
    { key: "goBack", label: "Go Back decisions", note: "Go Back / all recorded decisions" },
    { key: "intent", label: "Intentional intent share", note: "Intentional / intentional + distracting reports" },
    { key: "reopen", label: "Reported reopenings", note: "Reopened / complete observed follow-ups" },
    { key: "taskReturn", label: "Reported task return", note: "Yes or partly / definite responses" },
    { key: "usefulness", label: "Mean usefulness", note: "Rated sessions; 1–5 scale" },
    { key: "annoyance", label: "Mean annoyance", note: "Rated sessions; 1–5 scale" },
  ];
  const arms = [
    { id: "everyOpen", label: CONDITION_LABELS.everyOpen, color: "teal" },
    { id: "behaviorTriggered", label: CONDITION_LABELS.behaviorTriggered, color: "violet" },
  ];
  return <section className="panel">
    <div className="section-heading">
      <div><p className="eyebrow">Experiment comparison</p><h2>Compare conditions</h2></div>
      <span className="muted-note">Uses the selected participant, mode, and dates; includes both conditions.</span>
    </div>
    <div className="comparison-grid">
      {comparisons.map((comparison) => {
        const values = arms.map((arm) => conditionMetric(conditionRows(rows, arm.id), comparison.key));
        const maxBarValue = Math.max(1, ...values.map((metric) => metric.value ?? 0));
        return <div className="comparison-row" key={comparison.key}>
          <div className="comparison-title"><strong>{comparison.label}</strong><span>{comparison.note}</span></div>
          {arms.map((arm, index) => <div className="comparison-value" key={arm.id}>
            <div className="comparison-caption"><span>{arm.label}</span><strong>{metricLabel(values[index], comparison.key)}</strong></div>
            {comparison.key !== "sessions" && <div className="bar-track" aria-label={`${arm.label}: ${metricLabel(values[index], comparison.key)}`}>
              <div className={`bar-fill ${arm.color}`} style={{ width: `${comparisonWidth(values[index], maxBarValue)}%` }} />
            </div>}
          </div>)}
        </div>;
      })}
    </div>
    <p className="chart-footnote">Rates use the denominator stated beside each metric. “Unknown” follow-ups and missing ratings are excluded, not treated as zero.</p>
  </section>;
}

function DailySessions({ rows }: { rows: SessionRow[] }) {
  const days = useMemo(() => {
    const counts = new Map<string, { everyOpen: number; behavior: number; other: number }>();
    for (const row of rows) {
      const day = utcDay(row.started_at);
      if (!day) continue;
      const entry = counts.get(day) ?? { everyOpen: 0, behavior: 0, other: 0 };
      if (row.condition === "everyOpen") entry.everyOpen += 1;
      else if (row.condition === "behaviorTriggered") entry.behavior += 1;
      else entry.other += 1;
      counts.set(day, entry);
    }
    return [...counts.entries()].sort(([a], [b]) => a.localeCompare(b)).slice(-30);
  }, [rows]);
  const max = Math.max(1, ...days.map(([, count]) => count.everyOpen + count.behavior + count.other));
  return <section className="panel">
    <div className="section-heading">
      <div><p className="eyebrow">Multi-day use</p><h2>Session starts over time</h2></div>
      <span className="muted-note">Latest 30 UTC dates in the filtered data</span>
    </div>
    {days.length ? <div className="timeline" role="img" aria-label="Daily session starts, grouped by experiment condition">
      {days.map(([day, counts]) => {
        const total = counts.everyOpen + counts.behavior + counts.other;
        return <div className="timeline-day" key={day} title={`${day}: ${total} session${total === 1 ? "" : "s"}`}>
          <div className="timeline-count">{total}</div>
          <div className="timeline-track">
            {counts.everyOpen > 0 && <span className="timeline-segment teal" style={{ height: `${Math.max(5, counts.everyOpen / max * 100)}%` }} />}
            {counts.behavior > 0 && <span className="timeline-segment violet" style={{ height: `${Math.max(5, counts.behavior / max * 100)}%` }} />}
            {counts.other > 0 && <span className="timeline-segment gray" style={{ height: `${Math.max(5, counts.other / max * 100)}%` }} />}
          </div>
          <span className="timeline-date">{day.slice(5)}</span>
        </div>;
      })}
    </div> : <EmptyChart message="No session starts match these filters." />}
    <div className="legend"><span><i className="dot teal" />Every Open</span><span><i className="dot violet" />Behavior Triggered</span><span><i className="dot gray" />Unassigned condition</span></div>
  </section>;
}

function ConditionOrderPanel({ rows }: { rows: SessionRow[] }) {
  const summary = conditionOrderSummary(rows.filter((row) => row.mode === "shortcuts"));
  const entries = [
    { label: "Every Open first", value: summary.everyOpenFirst, color: "teal" },
    { label: "Behavior Triggered first", value: summary.behaviorTriggeredFirst, color: "violet" },
    { label: "Unassigned first session", value: summary.unassignedFirst, color: "gray" },
  ];
  return <section className="panel condition-order-panel">
    <div className="section-heading"><div><p className="eyebrow">Study sequence</p><h2>Condition order</h2></div></div>
    <p className="muted-note">First recorded Shortcuts condition by coded participant · {summary.participants} participants</p>
    <Breakdown title="Starting condition" rows={[]} entries={entries} empty="No coded participants yet." />
  </section>;
}

function EmptyChart({ message }: { message: string }) {
  return <div className="empty-chart">{message}</div>;
}

function Breakdown({ title, rows, entries, empty }: {
  title: string;
  rows: SessionRow[];
  entries: { label: string; field?: keyof SessionRow; value?: number; color: string }[];
  empty: string;
}) {
  const values = entries.map((entry) => ({ ...entry, count: entry.value ?? (entry.field ? sum(rows, entry.field) : 0) }));
  const max = Math.max(1, ...values.map((entry) => entry.count));
  const total = values.reduce((acc, entry) => acc + entry.count, 0);
  return <div className="breakdown">
    <h3>{title}</h3>
    {total ? <div className="breakdown-list">{values.map((entry) => <div className="breakdown-row" key={entry.label}>
      <div className="breakdown-label"><span>{entry.label}</span><strong>{entry.count}</strong></div>
      <div className="bar-track"><div className={`bar-fill ${entry.color}`} style={{ width: `${entry.count / max * 100}%` }} /></div>
    </div>)}</div> : <p className="empty-inline">{empty}</p>}
  </div>;
}

function OutcomePanels({ rows }: { rows: SessionRow[] }) {
  const untrackedGoBack = Math.max(0, sum(rows, "go_back") - sum(rows, "reopened") - sum(rows, "no_reopen_observed") - sum(rows, "incomplete_followup"));
  return <section className="panel">
    <div className="section-heading"><div><p className="eyebrow">What participants reported</p><h2>Interventions & follow-up</h2></div></div>
    <div className="breakdown-grid">
      <Breakdown title="Intervention decisions" rows={rows} empty="No intervention decisions recorded."
        entries={[{ label: "Go Back", field: "go_back", color: "violet" }, { label: "Continue", field: "continued", color: "teal" }]} />
      <Breakdown title="Reported intent at intervention" rows={rows} empty="No intent reports recorded."
        entries={[{ label: "Intentional use", field: "intentional", color: "teal" }, { label: "Distracting use", field: "distracting", color: "violet" }, { label: "Unsure", field: "unsure", color: "gold" }, { label: "No response", field: "unanswered", color: "gray" }]} />
      <Breakdown title="Go Back follow-up (3 minutes)" rows={rows} empty="No follow-up observations recorded yet."
        entries={[{ label: "Reopened reported", field: "reopened", color: "rose" }, { label: "No reopen observed", field: "no_reopen_observed", color: "teal" }, { label: "Tracked window incomplete", field: "incomplete_followup", color: "gold" }, { label: "No follow-up tracking", value: untrackedGoBack, color: "gray" }]} />
      <Breakdown title="Reasons given for Continue" rows={rows} empty="No Continue reasons recorded."
        entries={[{ label: "Taking a break", field: "continue_takingBreak", color: "blue" }, { label: "Needed something", field: "continue_needSomething", color: "teal" }, { label: "Browsing", field: "continue_browsing", color: "violet" }]} />
    </div>
    <p className="chart-footnote">A “no reopen observed” outcome only means no reopen was reported during a completed observation window; it does not prove the person avoided the app.</p>
  </section>;
}

function OpeningOutcomePanel({ rows }: { rows: SessionRow[] }) {
  const summary = openingSummary(rows);
  const measured = summary.measuredSessions > 0;
  return <section className="panel">
    <div className="section-heading"><div><p className="eyebrow">Shortcut-reported activity</p><h2>App-opening outcomes</h2></div></div>
    <p className="muted-note">Counters available for {summary.measuredSessions} of {summary.shortcutSessions} Shortcuts sessions in this view.</p>
    <div className="breakdown-grid">
      <Breakdown title="Reported app-opening outcomes" rows={[]} empty={measured ? "No selected-app openings were reported in measured sessions." : "Opening counters are unavailable for these sessions."}
        entries={[
          { label: "Triggered an intervention", value: summary.interventionOpenings ?? 0, color: "violet" },
          { label: "Below threshold", value: summary.belowThresholdOpenings ?? 0, color: "teal" },
          { label: "Suppressed by cooldown or pending prompt", value: summary.suppressedOpenings ?? 0, color: "gold" },
        ]} />
    </div>
    <p className="chart-footnote">These are reports from configured Shortcuts automations, not complete device activity or screen time. Continue may reopen an app and create another reported opening.</p>
  </section>;
}

function ParticipantUsagePanel({ rows }: { rows: SessionRow[] }) {
  const participants = participantOpeningUsage(rows);
  return <section className="panel records-panel">
    <div className="section-heading"><div><p className="eyebrow">Participant-level use</p><h2>Reported openings across study days</h2><p className="muted-note">Groups by the selected mode and participant. Date and condition filters are ignored here to show each participant’s full sequence; unavailable counters remain unknown.</p></div></div>
    {participants.length ? <div className="table-wrap"><table>
      <thead><tr><th>Participant ID</th><th>Condition</th><th>Sessions / study days</th><th>Measured sessions</th><th>Reported openings</th><th>Intervention openings</th><th>Interventions / opening</th><th>Interventions / hour</th></tr></thead>
      <tbody>{participants.map((participant) => <tr key={participant.participantCode}>
        <td>{participant.participantCode}</td>
        <td>{participant.condition ? CONDITION_LABELS[participant.condition] ?? participant.condition : "Mixed or unknown"}</td>
        <td>{participant.sessionCount} / {participant.studyDays}</td>
        <td>{participant.openings.measuredSessions} / {participant.openings.shortcutSessions}</td>
        <td>{display(participant.openings.reportedOpenings)}</td>
        <td>{display(participant.openings.interventionOpenings)}</td>
        <td>{formatPercent(participant.openings.interventionsPerOpening)}</td>
        <td>{participant.openings.interventionsPerHour == null ? "Unknown" : `${participant.openings.interventionsPerHour.toFixed(2)}/h`}</td>
      </tr>)}</tbody>
    </table></div> : <EmptyChart message="No coded participants match these filters." />}
  </section>;
}

function FeedbackPanel({ rows }: { rows: SessionRow[] }) {
  const usefulness = mean(rows, "usefulness");
  const annoyance = mean(rows, "annoyance");
  const usefulnessN = rows.filter((row) => row.usefulness != null).length;
  const annoyanceN = rows.filter((row) => row.annoyance != null).length;
  const earlyRows = rows.filter((row) => row.ended_early);
  const endReasonLabels: Record<string, string> = {
    completedGoal: "Finished planned task",
    neededBreak: "Needed a break",
    lostFocus: "Lost focus",
    technicalIssue: "Technical issue",
    other: "Other",
  };
  const endReasons = Object.entries(endReasonLabels).map(([reason, label]) => ({
    label, value: earlyRows.filter((row) => row.end_reason === reason).length, color: "violet",
  }));
  const taskReturnLabels: Record<string, string> = { yes: "Yes", partly: "Partly", no: "No", unsure: "Not sure" };
  const taskReturn = Object.entries(taskReturnLabels).map(([answer, label]) => ({
    label, value: rows.filter((row) => row.returned_to_task === answer).length, color: answer === "yes" || answer === "partly" ? "teal" : "gold",
  }));
  return <section className="panel feedback-panel">
    <div className="section-heading"><div><p className="eyebrow">Post-session feedback</p><h2>Participant feedback</h2></div></div>
    <div className="feedback-grid">
      <div className="rating-card">
        <div className="rating-number">{formatRating(usefulness)}</div><div className="rating-title">Usefulness</div>
        <div className="rating-track"><span style={{ width: `${(usefulness ?? 0) * 20}%` }} /></div><p>{usefulnessN} rated session{usefulnessN === 1 ? "" : "s"} · 1–5 scale</p>
      </div>
      <div className="rating-card">
        <div className="rating-number">{formatRating(annoyance)}</div><div className="rating-title">Annoyance</div>
        <div className="rating-track annoyance"><span style={{ width: `${(annoyance ?? 0) * 20}%` }} /></div><p>{annoyanceN} rated session{annoyanceN === 1 ? "" : "s"} · 1–5 scale</p>
      </div>
    </div>
    <div className="breakdown-grid feedback-breakdowns">
      <Breakdown title="Reasons for ending early" rows={[]} entries={endReasons} empty="No early-ended sessions in this view." />
      <Breakdown title="Returned to intended task · self-reported" rows={[]} entries={taskReturn} empty="No task-return responses recorded." />
    </div>
  </section>;
}

function SessionTable({ rows }: { rows: SessionRow[] }) {
  if (!rows.length) return <div className="empty-state"><div className="empty-icon">⌕</div><h3>No matching sessions</h3><p>Try widening the date range or clearing one of the filters.</p></div>;
  return <div className="table-wrap"><table>
    <thead><tr>
      <th>Participant ID</th><th>Record cohort</th><th>Started (UTC)</th><th>Ended (UTC)</th><th>Duration</th><th>Condition</th><th>Mode</th><th>Status</th><th>End reason</th><th>Returned to task</th>
      <th>Prompts</th><th>Go Back</th><th>Continue</th><th>Intentional share</th><th>Reopen</th><th>Useful</th><th>Annoyance</th>
      <th>Reported openings</th><th>Intervention openings</th><th>Below threshold</th><th>Suppressed openings</th><th>Interventions / opening</th><th>Interventions / hour</th>
    </tr></thead>
    <tbody>{rows.map((row) => <tr key={row.id}>
      <td>{row.participant_code || "Unknown"}</td>
      <td>{row.assignment_type === "enrollment" ? "Assigned experiment" : "Legacy / uncontrolled"}</td>
      <td>{formatDate(row.started_at)}</td><td>{formatDate(row.ended_at)}</td><td>{formatDuration(row.duration_seconds)}</td>
      <td><span className={`condition-pill ${row.condition === "everyOpen" ? "teal" : row.condition === "behaviorTriggered" ? "violet" : "gray"}`}>{row.condition ? CONDITION_LABELS[row.condition] ?? row.condition : "Unknown"}</span></td>
      <td>{row.mode === "shortcuts" ? "Shortcuts" : row.mode}</td>
      <td><span className={`status-pill status-${row.status}`}>{row.status}</span></td>
      <td>{row.end_reason ? ({ completedGoal: "Finished planned task", neededBreak: "Needed a break", lostFocus: "Lost focus", technicalIssue: "Technical issue", other: "Other" } as Record<string, string>)[row.end_reason] ?? row.end_reason : "—"}</td>
      <td>{row.returned_to_task ? ({ yes: "Yes", partly: "Partly", no: "No", unsure: "Not sure" } as Record<string, string>)[row.returned_to_task] ?? row.returned_to_task : "—"}</td>
      <td>{display(row.interventions)}</td><td>{display(row.go_back)}</td><td>{display(row.continued)}</td>
      <td>{formatPercent(row.intentional_interruption_rate)}</td>
      <td>{row.reopen_rate == null ? "Unknown" : `${formatPercent(row.reopen_rate)} (${row.reopened}/${row.reopened + row.no_reopen_observed})`}</td>
      <td>{display(row.usefulness)}</td><td>{display(row.annoyance)}</td>
      <td>{display(row.reported_app_openings)}</td><td>{display(row.intervention_openings)}</td>
      <td>{display(row.below_threshold_openings)}</td><td>{display(row.suppressed_openings)}</td>
      <td>{formatPercent(row.interventions_per_opening)}</td>
      <td>{row.interventions_per_hour == null ? "Unknown" : row.interventions_per_hour.toFixed(2)}</td>
    </tr>)}</tbody>
  </table></div>;
}

export function App() {
  const [auth, setAuth] = useState<AuthSession | null>(null);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [rows, setRows] = useState<SessionRow[]>([]);
  const [filters, setFilters] = useState<Filters>(initialFilters);
  const [loading, setLoading] = useState(false);
  const [status, setStatus] = useState("");
  const [updatedAt, setUpdatedAt] = useState<string | null>(null);
  const [config, setConfig] = useState<AuthConfig | null>(null);
  const authRef = useRef<AuthSession | null>(null);
  const configRef = useRef<AuthConfig | null>(null);
  const busyRef = useRef(false);
  const generationRef = useRef(0);

  useEffect(() => { authRef.current = auth; }, [auth]);
  useEffect(() => { configRef.current = config; }, [config]);

  const load = useCallback(async () => {
    const currentAuth = authRef.current;
    const currentConfig = configRef.current;
    if (!currentAuth || !currentConfig || busyRef.current) return;
    busyRef.current = true;
    setLoading(true);
    setStatus("Loading study records…");
    const requestGeneration = generationRef.current;
    try {
      let activeAuth = currentAuth;
      if (Date.now() >= activeAuth.expires_at * 1000 - 60_000) {
        const refreshed = await jsonRequest<AuthResponse>(`${currentConfig.url}/auth/v1/token?grant_type=refresh_token`, {
          method: "POST",
          headers: { apikey: currentConfig.key, "Content-Type": "application/json" },
          body: JSON.stringify({ refresh_token: activeAuth.refresh_token }),
        });
        activeAuth = expiresAt(refreshed);
        authRef.current = activeAuth;
        setAuth(activeAuth);
      }

      const collected: SessionRow[] = [];
      for (let offset = 0; ; offset += 100) {
        const query = new URLSearchParams({ limit: "100", offset: String(offset) });
        const response = await jsonRequest<AdminResponse>(`/api/admin/sessions?${query}`, {
          headers: { Authorization: `Bearer ${activeAuth.access_token}` },
        });
        collected.push(...response.sessions);
        if (response.sessions.length < 100) break;
      }
      if (requestGeneration !== generationRef.current) return;
      const studyRows = collected.filter((row) => row.mode !== "simulated");
      setRows(studyRows);
      setUpdatedAt(new Date().toISOString());
      setStatus(`Loaded ${studyRows.length} session${studyRows.length === 1 ? "" : "s"}.`);
    } catch (error) {
      if (requestGeneration !== generationRef.current) return;
      setStatus(error instanceof Error ? error.message : "Could not load study data.");
    } finally {
      busyRef.current = false;
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    if (!auth) return undefined;
    void load();
    const timer = window.setInterval(() => {
      if (!document.hidden) void load();
    }, 30_000);
    return () => window.clearInterval(timer);
  }, [Boolean(auth), load]);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setStatus("Signing in…");
    try {
      const publicConfig = await jsonRequest<AuthConfig>("/auth-config");
      const response = await jsonRequest<AuthResponse>(`${publicConfig.url}/auth/v1/token?grant_type=password`, {
        method: "POST",
        headers: { apikey: publicConfig.key, "Content-Type": "application/json" },
        body: JSON.stringify({ email, password }),
      });
      const signedIn = expiresAt(response);
      configRef.current = publicConfig;
      authRef.current = signedIn;
      setConfig(publicConfig);
      setAuth(signedIn);
      setPassword("");
      setStatus("Signed in. Loading authorized study records…");
    } catch (error) {
      setStatus(error instanceof Error ? error.message : "Sign-in failed. Check your credentials and connection.");
    }
  }

  function signOut() {
    generationRef.current += 1;
    busyRef.current = false;
    setLoading(false);
    authRef.current = null;
    configRef.current = null;
    setAuth(null);
    setConfig(null);
    setRows([]);
    setFilters(initialFilters);
    setUpdatedAt(null);
    setStatus("Signed out on this browser.");
  }

  const participantOptions = useMemo(() => [...new Set(rows
    .map((row) => row.participant_code?.trim())
    .filter((code): code is string => Boolean(code && code.toLowerCase() !== "unknown")))].sort(), [rows]);
  const visibleRows = useMemo(() => filterSessions(rows, filters), [rows, filters]);
  const comparisonFilters = { ...filters, condition: "" };
  const comparisonRows = useMemo(() => filterSessions(rows, comparisonFilters), [rows, filters]);

  const codedParticipants = codedParticipantSummary(visibleRows);
  const completedFollowups = sum(visibleRows, "reopened") + sum(visibleRows, "no_reopen_observed");
  const intentional = sum(visibleRows, "intentional");
  const classifiableIntent = intentional + sum(visibleRows, "distracting");
  const endedRows = visibleRows.filter((row) => row.status !== "active");
  const earlyEnded = endedRows.filter((row) => row.ended_early).length;
  const sequenceFilters = { ...filters, condition: "", from: "", through: "" };
  const sequenceRows = useMemo(() => filterSessions(rows, sequenceFilters), [rows, filters.mode, filters.participant]);
  const taskReturnMetric = conditionMetric(visibleRows, "taskReturn");
  const overallUsefulness = mean(visibleRows, "usefulness");
  const overallAnnoyance = mean(visibleRows, "annoyance");
  const openingTotals = openingSummary(visibleRows);

  const setFilter = (key: keyof Filters, value: string) => setFilters((previous) => ({ ...previous, [key]: value }));
  const lastUpdated = updatedAt ? `Updated ${formatDate(updatedAt)}` : "Not refreshed yet";

  return <main className="app-shell">
    <header className="topbar">
      <a className="brand" href="/" aria-label="FocusSignal study operations home"><span className="brand-mark">F</span><span>FocusSignal<small>STUDY OPERATIONS</small></span></a>
      {auth && <div className="topbar-actions"><span className="access-badge"><i />Authorized team</span><button className="button button-quiet" onClick={signOut}>Sign out</button></div>}
    </header>

    {!auth ? <section className="login-layout">
      <div className="login-intro"><p className="eyebrow">Research workspace</p><h1>Make the study easier to understand.</h1><p>Review consented FocusSignal sessions, compare study conditions, and export the currently filtered records.</p><div className="privacy-line"><span className="lock-mark">✓</span><span>Team access is restricted. Sign-in tokens stay in this browser session.</span></div></div>
      <form className="login-card" onSubmit={signIn}>
        <div className="login-icon">↗</div><h2>Sign in to continue</h2><p>Use your authorized study-team account.</p>
        <label>Email<input type="email" value={email} onChange={(event) => setEmail(event.target.value)} autoComplete="username" required /></label>
        <label>Password<input type="password" value={password} onChange={(event) => setPassword(event.target.value)} autoComplete="current-password" required /></label>
        <button className="button button-primary" type="submit">Sign in <span aria-hidden="true">→</span></button>
        <p className="login-help">Participant accounts do not grant dashboard access.</p>
      </form>
    </section> : <>
      <section className="page-heading">
        <div><p className="eyebrow">Study overview</p><h1>Study operations</h1><p>Multi-day use, condition outcomes, and participant-reported feedback.</p></div>
        <div className="heading-actions"><span className="last-updated">{lastUpdated}</span><button className="button button-secondary" onClick={() => void load()} disabled={loading}>{loading ? <span className="spinner" /> : <span aria-hidden="true">↻</span>} Refresh</button></div>
      </section>

      <section className="filter-panel" aria-label="Filter study sessions">
        <div className="filter-heading"><div><h2>Explore records</h2><p>Analytics default to the automatically assigned experiment. Legacy records are kept separate; choose All records only when you want to inspect both cohorts together.</p></div><button className="text-button" onClick={() => setFilters(initialFilters)}>Reset filters</button></div>
        <div className="filter-grid">
          <label>Mode<select value={filters.mode} onChange={(event) => setFilter("mode", event.target.value)}><option value="shortcuts">Shortcuts</option><option value="deviceActivity">Device Activity</option><option value="">All study modes</option></select></label>
          <label>Record cohort<select value={filters.assignmentType} onChange={(event) => setFilter("assignmentType", event.target.value)}><option value="enrollment">Assigned experiment</option><option value="legacy">Legacy / uncontrolled</option><option value="">All records</option></select></label>
          <label>Condition<select value={filters.condition} onChange={(event) => setFilter("condition", event.target.value)}><option value="">Both conditions</option><option value="everyOpen">Every Open</option><option value="behaviorTriggered">Behavior Triggered</option></select></label>
          <label>Participant ID<select value={filters.participant} onChange={(event) => setFilter("participant", event.target.value)}><option value="">All participants</option>{participantOptions.map((code) => <option key={code} value={code}>{code}</option>)}</select></label>
          <label>From date (UTC)<input type="date" value={filters.from} onChange={(event) => setFilter("from", event.target.value)} /></label>
          <label>Through date (UTC)<input type="date" value={filters.through} onChange={(event) => setFilter("through", event.target.value)} /></label>
        </div>
      </section>

      <div className="summary-line"><span><strong>{visibleRows.length}</strong> session{visibleRows.length === 1 ? "" : "s"} in this view</span><span>{codedParticipants.participants} coded participant{codedParticipants.participants === 1 ? "" : "s"} · {codedParticipants.multiDay} returned on multiple UTC days</span></div>

      <section className="metric-grid" aria-label="Study summary metrics">
        <MetricCard title="Sessions started" value={String(visibleRows.length)} detail="Recorded session starts" accent="blue" />
        <MetricCard title="Total interventions" value={String(sum(visibleRows, "interventions"))} detail="Recorded intervention episodes" accent="blue" />
        <MetricCard title="Reported app openings" value={display(openingTotals.reportedOpenings)} detail={`${openingTotals.measuredSessions} of ${openingTotals.shortcutSessions} Shortcut sessions measured`} accent="teal" />
        <MetricCard title="Interventions per opening" value={formatPercent(openingTotals.interventionsPerOpening)} detail={`${display(openingTotals.interventionOpenings)} intervention-causing / ${display(openingTotals.reportedOpenings)} reports`} accent="violet" />
        <MetricCard title="Interventions per hour" value={openingTotals.interventionsPerHour == null ? "Unknown" : openingTotals.interventionsPerHour.toFixed(2)} detail={`${openingTotals.measuredHours.toFixed(1)} recorded hours in ended measured sessions`} accent="gold" />
        <MetricCard title="Repeat use" value={`${codedParticipants.multiDay} / ${codedParticipants.participants}`} detail="Coded participants on multiple days" accent="teal" />
        <MetricCard title="Early endings" value={formatPercent(ratio(earlyEnded, endedRows.length))} detail={`${earlyEnded} ended before schedule of ${endedRows.length} ended`} accent="rose" />
        <MetricCard title="Intentional intent share" value={formatPercent(ratio(intentional, classifiableIntent))} detail={`${intentional} / ${classifiableIntent} classified reports`} accent="violet" />
        <MetricCard title="Reported reopenings" value={formatPercent(ratio(sum(visibleRows, "reopened"), completedFollowups))} detail={`${sum(visibleRows, "reopened")} / ${completedFollowups} completed follow-ups`} accent="gold" />
        <MetricCard title="Returned to task" value={formatPercent(ratio(taskReturnMetric.numerator, taskReturnMetric.denominator))} detail={`${taskReturnMetric.numerator} / ${taskReturnMetric.denominator} definite self-reports`} accent="teal" />
        <MetricCard title="Mean usefulness" value={formatRating(overallUsefulness)} detail={`${visibleRows.filter((row) => row.usefulness != null).length} rated sessions · annoyance ${formatRating(overallAnnoyance)}`} accent="blue" />
      </section>

      <div className="dashboard-grid">
        <div className="dashboard-main"><DailySessions rows={visibleRows} /><ParticipantUsagePanel rows={sequenceRows} /><ConditionOrderPanel rows={sequenceRows} /><ComparisonPanel rows={comparisonRows} /><OpeningOutcomePanel rows={visibleRows} /><OutcomePanels rows={visibleRows} /><FeedbackPanel rows={visibleRows} /></div>
        <aside className="side-rail">
          <section className="panel side-panel"><p className="eyebrow">How to read this</p><h2>Keep the denominator in view</h2>
            <ul className="definition-list">
              <li><strong>Intent share</strong><span>Intentional reports divided by intentional + distracting. Unsure and unanswered are not classified.</span></li>
              <li><strong>Reopen rate</strong><span>Reported reopens divided by completed follow-up observations. Incomplete windows are separate.</span></li>
              <li><strong>Early ending</strong><span>Sessions ended before their scheduled time divided by ended sessions; active sessions are omitted.</span></li>
              <li><strong>Repeat use</strong><span>Requires a pseudonymous participant code and starts on more than one UTC calendar day.</span></li>
              <li><strong>Opening rates</strong><span>Use only measured Shortcut-session reports; historical sessions without counters remain unknown. They are not complete device usage.</span></li>
            </ul>
          </section>
          <section className="panel side-panel scope-panel"><div className="scope-icon">i</div><h3>Limits of the current data</h3><p>Legacy records were collected before persistent experiment assignment and are excluded by default. “No reopen observed” is not proof of no app use. Results describe reported events, not causal effects.</p><a href="https://focussignal-api-cadra3ajgabpfhgh.canadacentral-01.azurewebsites.net/health" target="_blank" rel="noreferrer">Service health <span aria-hidden="true">↗</span></a></section>
        </aside>
      </div>

      <section className="panel records-panel">
        <div className="section-heading records-heading"><div><p className="eyebrow">Session-level records</p><h2>Filtered sessions</h2><p className="muted-note">Consent-based study sessions matching the selected filters.</p></div>
          <button className="button button-secondary" onClick={() => downloadCSV(visibleRows)} disabled={!visibleRows.length}>Export filtered CSV <span aria-hidden="true">↓</span></button>
        </div>
        <SessionTable rows={visibleRows} />
      </section>
    </>}
    <footer className="page-footer"><span>FocusSignal · Authorized study use only</span><span id="status" role="status" aria-live="polite">{status}</span></footer>
  </main>;
}
