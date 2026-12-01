import type { PptxApplyRequest } from "@/components/ccb/pptx-retheme-view";
import type { ProjectOpenAnswer } from "./project-open";
import type { RunLive, RunWindowState } from "./run-live";
import type { ResponseOption } from "./response-modes";

// Client for the StreamHub PowerShell server. Every call carries the session token that
// the server injects into index.html, so other pages cannot use the API.

const token =
  document.querySelector<HTMLMetaElement>('meta[name="ccb-token"]')?.content ?? "";

/** The page holds a stale session token (older StreamHub install): reload once (not again within 10 s) to get the current one. */
function reloadOnStaleToken() {
  const last = Number(sessionStorage.getItem("ccb-reload") ?? 0);
  if (Date.now() - last > 10_000) {
    sessionStorage.setItem("ccb-reload", String(Date.now()));
    location.reload();
  }
}

/** The server's error as one line: message, hint, and the error id and code (the id is also in the log). */
function serverErrorText(status: number, data: { error?: string; errId?: string; code?: string; hint?: string }): string {
  const hint = data.hint ? ` ${data.hint}` : "";
  const id = data.errId ? ` (error ${data.errId}${data.code ? `, ${data.code}` : ""})` : "";
  return `${data.error ?? `HTTP ${status}`}${hint}${id}`;
}

async function call<T>(method: "GET" | "POST", path: string, body?: unknown): Promise<T> {
  const res = await fetch(path, {
    method,
    headers: {
      "X-CCB-Token": token,
      ...(body === undefined ? {} : { "Content-Type": "application/json" }),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  // Not JSON (an empty or HTML error page): no details, the status below still reports the failure.
  const data = await res.json().catch(() => ({}));
  if (res.status === 403) {
    reloadOnStaleToken();
    throw new Error("session expired; reload the page");
  }
  if (!res.ok) throw new Error(serverErrorText(res.status, data));
  return data as T;
}

export type Mode = "ask" | "auto" | "plan";

export interface Preview {
  path: string;
  exists: boolean;
  old: string | null;
  new: string | null;
  /** A change to an existing file in several places: its blocks, to approve each on its own. */
  hunks?: ChangeBlock[] | ChangeBlock | null;
}

/** One block of a change (StreamHub's Get-LineHunks): where it is and its first changed line. */
export interface ChangeBlock {
  index: number;
  oldStart: number;
  oldCount: number;
  newStart: number;
  newCount: number;
  first: string;
}

/** One file of a change set, before and right after it (History). */
export interface ChangeFileDiff {
  path: string;
  changeSet: string;
  old: string | null;
  new: string;
  /** The file existed before the change set (false: the change set created it). */
  exists: boolean;
  deleted: boolean;
  binary: boolean;
  /** "later": a newer change set changed the file again, so "after" is its state right after this one; "now": the file as it is now. */
  after: "now" | "later";
  laterId?: string | null;
}

export interface TodoItem {
  done: boolean;
  text: string;
}

/** One file an undo restored: the lines that came back (added) and went (removed), and its diff. */
export interface UndoChange {
  path: string;
  /** The step had created the file, so the undo removed it. */
  deleted?: boolean;
  added?: number;
  removed?: number;
  /** Not a text file: restored without line counts. */
  binary?: boolean;
  preview?: Preview | null;
}

/** One package.json of the project: how many packages it lists and which are not installed. */
export interface PackageItem {
  folder: string;
  total: number;
  missing: string[];
  error?: string;
}

/** How a project's pages are built (project setup, asked before a new project's first request). */
export type BuildForm = "single" | "modular" | "copilot";

/** One project setup question with its choices. */
export interface SetupChoice {
  id: string;
  question: string;
  options: { value: string; label: string; help: string }[] | { value: string; label: string; help: string };
  /** Several answers at once (checkboxes). */
  multi?: boolean;
  /** "project": asked once and saved for the project; "request": asked whenever a request triggers it. */
  scope?: string;
}

/** A setup question answered for the project, as the Project setup section lists it. */
export interface SetupAnswer {
  id: string;
  question: string;
  value: string;
  label: string;
}

/** The open project's setup: the build form and a live data file outside the project. */
export interface ProjectSetup {
  build: BuildForm | "";
  live: { path: string; copy: string; found: boolean } | null;
  chosenBy?: string;
  chosenAt?: string;
  answers?: SetupAnswer[];
}

export interface AgentEvent {
  seq: number;
  /** runbook-choice: the message the person sent, to send on to Copilot. */
  request?: string;
  /** task-unfinished: what the final checks found, and the message Continue sends to Copilot. */
  continueText?: string;
  /** packages-needed: the folder of the package.json ('' = the project root) and whether npm is installed. */
  folder?: string;
  npm?: boolean;
  /** Restored from the chat history after a restart (not live). */
  restored?: boolean;
  type:
    | "user"
    | "assistant"
    | "action"
    | "action-result"
    | "todos"
    | "done"
    | "status"
    | "error"
    | "project"
    | "checkpoint"
    | "undo"
    | "human-required"
    | "newchat"
    | "fetch"
    | "runbook"
    | "chain"
    | "script"
    | "review"
    | "kind"
    | "checks"
    | "clarify"
    | "plan-ready"
    | "next-steps"
    /** Researcher made a research plan and waits for the person's answers. */
    | "agent-plan"
    /** A message named a runbook: run it, or send the message to Copilot (the person chooses). */
    | "runbook-choice"
    /** A package.json lists packages node_modules does not have: run npm install (the person chooses). */
    | "packages-needed"
    /** Copilot ended a task that changed files without reporting it done; StreamHub checked the files anyway. */
    | "task-unfinished"
    /** An answer-only task refused Copilot's file edits: apply them, or send the request again as a change. */
    | "edits-refused"
    /** Settings > Privacy > Clear chat history: the chat shows nothing from before it. */
    | "history-cleared"
    /** A new project's first request builds a page without saying how: StreamHub asks first. */
    | "setup-choice"
    /** A new project already holds files of the person's: what are they for (by type)? */
    | "files-intake"
    /** Check this page in full: the summary, the report, and the fix list to send to Copilot. */
    | "page-report"
    /** Theme from your colours (command menu): the card with the colours to start from. */
    | "theme-card"
    /** The tidy-up list (command menu): what the project likely no longer uses, to tick. */
    | "tidy-list"
    /** Apply a PowerPoint template: the decks to choose from, or the layout per slide and the element choices (pptx-retheme-card.tsx). */
    | "pptx-plan"
    /** Build a deck from an outline: the outlines and templates to choose from (pptx-outline-card.tsx). */
    | "pptx-outline"
    /** After asking Copilot to save a file of its own workspace: its OneDrive links to fetch (sandbox-card.tsx). */
    | "sandbox-fetch";
  time: string;
  /** When it happened, as an ISO stamp (the time column next to each chat item). */
  at?: string;
  text?: string;
  uncertain?: number;
  references?: Reference[];
  used?: number;
  max?: number;
  id?: string;
  action?: string;
  target?: string;
  status?: string;
  preview?: Preview | null;
  warning?: string | null;
  /** web: what the person can allow from now on when approving (most specific first). */
  allowOptions?: string[] | string | null;
  error?: string;
  ok?: boolean;
  summary?: string;
  output?: string;
  changed?: boolean;
  /** Who approved or rejected an action: "user" (web app), "api" or "mcp". */
  decidedBy?: string;
  /** A run the person opened in a console window (its output stays there). */
  window?: boolean;
  items?: TodoItem[];
  files?: string[];
  /** edits-refused: the id of the refused edits (for replay) and how many there were. */
  replayId?: string;
  count?: number;
  /** Failed step: possible reasons and what happens next. */
  reasons?: string[];
  next?: string;
  /** next-steps: follow-ups found in Copilot's last reply, offered as one-click prompts. */
  steps?: string[];
  /** A "checks" event: the round's file-check findings. */
  findings?: CheckFinding[];
  /** error: id also written to the log, category, what to do, technical detail, StreamHub version. */
  errId?: string;
  code?: string;
  hint?: string;
  detail?: string;
  version?: string;
  /** user: the agent the message went to; assistant: the agent that answered (from Copilot's stream). */
  agent?: string;
  /** checkpoint: what asked for the change set, and lines added/removed per file. */
  title?: string;
  counts?: ChangeCount[] | ChangeCount;
  changeSet?: string;
  name?: string;
  path?: string;
  /** undo: per file what came back and what went. */
  changes?: UndoChange[] | UndoChange;
  /** setup-choice: the questions, whether a live data file can be chosen, a path the request named,
   * and whether the message went with Clarify first (the answer keeps it). */
  choices?: SetupChoice[] | SetupChoice;
  /** files-intake: the person's files by type, with the uses for each type. */
  groups?: IntakeGroup[] | IntakeGroup;
  /** page-report: the findings as one request for Copilot ('' when nothing was found), and the page. */
  fixRequest?: string;
  page?: string;
  /** theme-card: the colours to start from, whether the project has the kit's tokens, and dark blocks. */
  colours?: ThemeColours;
  hasKit?: boolean;
  dark?: boolean;
  /** tidy-list: the items (a single one may arrive as an object). */
  tidyItems?: TidyItem[] | TidyItem;
  /** pptx-plan / pptx-outline: the card's data (normalised by pptx-retheme-view.ts / pptx-outline-view.ts). */
  pptx?: Record<string, unknown>;
  /** assistant: files the reply names in Copilot's own workspace (sandbox:/mnt/data/NAME). */
  sandboxFiles?: string[] | string;
  /** sandbox-fetch: the file asked for, the links in Copilot's answer, and whether Copilot asked for a confirmation. */
  file?: string;
  links?: string[] | string;
  human?: boolean;
  live?: boolean;
  suggest?: string;
  clarify?: boolean;
}

export interface AppState {
  /** location: the folders the project sits in, e.g. ["OneDrive", "StreamHub", "budget tracker"]. */
  project: { name: string; path: string; location?: string[] } | null;
  mode: Mode;
  busy: boolean;
  progress: string;
  copilot: "idle" | "connecting" | "ready" | "error";
  copilotMessage: string;
  /** Not connected: when StreamHub tries again by itself ('' once it stopped trying; then the person checks). */
  copilotRetryAt?: string;
  throttle: { used: number; max: number };
  credits: { remaining: number; total: number; resetAt: string } | null;
  todos: TodoItem[];
  promptLimit: number;
  workIq: "on" | "off" | "leave";
  workIqActual: string | null;
  workIqAvailable: boolean;
  /** A chat Copilot was left running in at the time cap: Read the answer opens it later. */
  pendingChat?: { since: string } | null;
  logLevel: "off" | "info" | "verbose" | "trace";
  /** Installed StreamHub version (version.txt), or git-<sha> for a development copy. */
  version: string;
  /** This run of the app: a new value after a restart, when event numbers start over. */
  instance?: string;
  /** Every task, newest first, whatever started it (you, an MCP client, ...). */
  queue?: QueueEntry[];
  /** Copilot's response mode: leave (as set in Copilot), auto, quick or deep (Think deeper). */
  responseMode?: string;
  responseModeActual?: string | null;
  /** What Copilot's response picker offers on this tenant (read when StreamHub connects). */
  responseOptions?: ResponseOption[] | ResponseOption;
  /** The project's own check from "verify:" in AGENTS.md, if any. */
  verify?: string | null;
  /** Scheduled messages, fetches and runbooks. */
  schedules?: ScheduleItem[];
  /** Set while the queue waits for Copilot's daily limit to reset (local time). */
  pausedUntil?: string | null;
  /** Release tag (v0.1.12) and the commit it was built from (short hash). */
  release?: string;
  commit?: string;
  /** What StreamHub itself is busy with (indexing, scanning for issues); shown like "waiting for Copilot". */
  activity?: Activity | null;
  /** The running turn is about how something looks (the waiting indicator's art lines). */
  look?: boolean;
  /** The running task's status for the waiting card (null when nothing runs). */
  work?: WorkStatus | null;
  /** The command running now: its last output lines (shown like a console on its run card). */
  runLive?: RunLive | null;
  /** Set when the app folder is not the release as shipped (files missing or different): what is wrong. */
  installProblem?: string;
  /** Commands opened in a console window that still run. */
  runWindows?: RunWindowState[] | RunWindowState;
  /** Where the project is served read-only (images in Markdown), e.g. /preview/TOKEN/. */
  previewBase?: string;
  /** Where the app opened: copilot-tab (a tab in the Copilot window), side-by-side or browser. */
  appWindow?: string;
  /** The app is a tab in StreamHub's Edge: external links open through it (see lib/links.ts). */
  appInEdge?: boolean;
  /** One-time hints already shown, by name (e.g. splitView), with when. */
  hints?: Record<string, string>;
  /** Changes when the project's issue details change (reload the Issues panel). */
  issueStamp?: string;
}

/** What the running task is doing (WorkStatus.psm1): times are local ISO stamps from this computer. */
export interface WorkStatus {
  kind: string;
  startedAt: string;
  /** What StreamHub is doing now, and since when. */
  phase: string;
  phaseAt: string;
  /** The last sign of life: any step, reply data, or Copilot's page showing it is at work. */
  lastSignAt: string;
  /** The last reply data from Copilot ('' when none yet). */
  lastDataAt: string;
  round: number;
  actions: number;
  changed: number;
  /** While waiting for Copilot: how long StreamHub waits in all, and without any sign (0 otherwise). */
  waitSec: number;
  stallSec: number;
  steps: { at: string; text: string }[] | { at: string; text: string };
}

export interface Activity {
  label: string;
  /** What kind of work: newchat, page, syntax, tests, index, wait, agent, busy, convert, install, download (empty from older servers). */
  kind?: string;
  done: number;
  total: number;
  current: string;
  /** true: the background index run (the app stays usable); false: a step of the current task. */
  background: boolean;
}

export type IssueCategory = "error" | "secret" | "health";
export type IssueStatus = "open" | "fixing" | "gave up" | "ignored";

export interface IssueItem {
  id: string;
  path: string;
  line: number;
  category: IssueCategory;
  message: string;
  status: IssueStatus;
  attempts: number;
  note: string;
}

export interface IssueSummary {
  name: string;
  root: string;
  updated: string | null;
  files: number;
  open: Record<IssueCategory, number>;
  fixing: number;
  gaveUp: number;
  ignored: number;
}

export interface IssueReport {
  items: IssueItem[];
  summary: IssueSummary | null;
  projects: IssueSummary[];
  indexing: { running: boolean; last: { files: number; scanned: number; ms: number; at: string } | null; error: string | null };
  settings: { enabled: boolean; autoFix: IssueCategory[]; maxAttempts: number };
}

export interface Reference {
  title: string | null;
  url: string | null;
  kind: string | null;
}

/** Size and type of a project, from its file names and sizes. */
export interface ProjectOverview {
  files: number;
  bytes: number;
  /** Main languages, most files first (at most 3). */
  languages: string[];
  sourceFiles: number;
  /** The listing stopped at 5000 files. */
  capped: boolean;
}

export interface ProjectInfo {
  name: string;
  path: string;
  modified: string;
  overview?: ProjectOverview | null;
}

/** How a message is sent: as a coding task, clarify first, plan first, with Think deeper. */
export interface ChatOptions {
  asCoding?: boolean;
  /** Send to Copilot without checking whether the message asks to run a runbook. */
  noRunbook?: boolean;
  /** Send as a request to change files, whatever its words (the edits-refused card). */
  asChange?: boolean;
  /** Apply the edits an answer-only turn refused, by their id (edits-refused), then let Copilot finish. */
  replay?: string;
  /** The answer to the setup card: how the project is built, a live data file, and the other questions by id. */
  setup?: { build?: BuildForm; liveSource?: string; answers?: Record<string, string> };
  clarify?: boolean;
  planFirst?: boolean;
  /** The original request, when the text adds answers or plan feedback to it. */
  request?: string;
  thinkDeeper?: boolean;
  /** The request's section in PLAN.md, and what to record there. */
  planId?: string;
  answers?: { question: string; answer: string }[];
  skipped?: boolean;
  feedback?: string;
  approve?: boolean;
  /** Ask one of Copilot's agents (it is mentioned in the message). */
  agent?: "auto" | "researcher" | "analyst";
  /** An answer to the agent's plan: goes into the agent's chat, without a new mention. */
  agentAnswer?: boolean;
}

/** A saved code review (reviews/<id>.json) in the list. */
export interface ReviewSummary {
  id: string;
  created: string;
  scopeText: string;
  files: number;
  messages: number;
  high: number;
  medium: number;
  low: number;
  unverified: number;
  ignored?: number;
  report: string;
}

/** One finding: verified = its quoted lines are in the file; general = about the whole project. */
export interface ReviewFinding {
  id: string;
  file: string;
  line: number;
  severity: "high" | "medium" | "low";
  category: string;
  title: string;
  detail: string;
  quote: string;
  suggestion: string;
  status: "verified" | "unverified" | "general";
  reason?: string;
  fixQueueId?: string;
  /** The user marked it as not a real problem; later reviews leave the same line out. */
  ignored?: boolean;
}

export interface ReviewDetail {
  id: string;
  created: string;
  scopeText: string;
  files: string[];
  messages: number;
  overall: string | null;
  findings: ReviewFinding[];
}

/** A schedule: what runs (message, fetch or runbook) and when. */
export interface ScheduleItem {
  id: string;
  title: string;
  kind: "chat" | "fetch" | "runbook" | "chain" | "script";
  name: string;
  /** The message, for a scheduled message. */
  text?: string;
  repeat: "once" | "daily" | "weekdays" | "weekly";
  times: string[];
  at: string;
  days: number[];
  when: string;
  enabled: boolean;
  nextRun: string | null;
  lastRun: string | null;
  lastQueueId: string | null;
  project: string | null;
  /** The project's folder (the app shows the schedules of the open project). */
  projectRoot?: string | null;
}

export interface ScheduleSpec {
  kind: "chat" | "fetch" | "runbook" | "chain" | "script";
  text?: string;
  name?: string;
  title?: string;
  repeat: "once" | "daily" | "weekdays" | "weekly";
  at?: string;
  days?: number[];
  times?: string[];
}

/** One file of a change set: lines added and removed. */
export interface ChangeCount {
  path: string;
  added: number;
  removed: number;
  created?: boolean;
  deleted?: boolean;
}

/** One finding of a round's file check: error breaks the file, warning is a likely mistake. */
export interface CheckFinding {
  path: string;
  line: number;
  text: string;
  level: "error" | "warning";
  source: string;
}

/** An optional tool on this computer (Settings > This computer). */
export interface ToolItem {
  name: string;
  label: string;
  status: "OK" | "INFO" | "WARN";
  detail: string;
  hint: string;
  canInstall: boolean;
  /** The newest release from the tool's official source, and whether it is newer than the installed one. */
  latest?: string | null;
  update?: boolean;
  install: { state: "running" | "pending" | "done" | "failed"; message: string; at: string } | null;
}

/** One of the project's hooks (.streamhub/hooks.json). */
export interface HookItem {
  event: "afterEdit" | "beforeDone" | "afterTask";
  run: string;
  match: string;
  name: string;
}

/** A change set in the History tab. */
export interface ChangeSetView {
  seq: number;
  time: string;
  files: string[];
  title?: string;
  counts?: ChangeCount[];
  /** The change set's id (its backup), for Undo to here. */
  changeSet?: string;
}

/** A task in the queue. */
export interface QueueEntry {
  id: string;
  kind: string;
  title: string;
  source: string;
  status: "queued" | "running" | "awaiting" | "done" | "failed" | "cancelled";
  project: string | null;
  /** The project's folder (the app shows the queue of the open project). */
  projectRoot?: string | null;
  created: string;
  started: string | null;
  finished: string | null;
  messages: number;
  summary: string | null;
  error: string | null;
  errId?: string | null;
  resultPath: string | null;
  /** E.g. why it waits, or that a schedule was missed while StreamHub was closed. */
  note?: string | null;
  changed?: string[];
  /** The change set this task made (its card on the History tab). */
  changeSeq?: number | null;
  jobId?: string | null;
}

/** A project runbook (Runbooks/<name>.runbook.md) and its output file. */
export interface RunbookItem {
  name: string;
  title: string;
  path: string;
  output: string;
  lastRun: string | null;
  /** From the library beside the projects (shared/Runbooks/), usable by every project in the folder. */
  shared?: boolean;
}

/** One step of a chain. */
export interface ChainStep {
  kind: "runbook" | "fetch" | "script" | "download";
  target: string;
  /** Files from earlier steps a runbook step gets as data. */
  with?: string[];
  /** Plain arguments of a script step; where a download step saves the file. */
  args?: string;
}

/** A chain (Runbooks/<name>.chain.md): runbooks and scripts run one after another. */
export interface ChainItem {
  name: string;
  title: string;
  path: string;
  stopOnError: boolean;
  steps: ChainStep[];
  /** Why it cannot run now (unknown runbook, missing script...). */
  problems: string[];
  /** From the library beside the projects (shared/Runbooks/). */
  shared?: boolean;
}

export interface RunbookTemplate {
  id: string;
  title: string;
}

/** Edge's caches in StreamHub's profile: their size, the whole profile, and a clear waiting for the next start. */
export interface EdgeCacheInfo {
  cacheBytes: number;
  profileBytes: number;
  pending: boolean;
}

/** An adjustable setting (config\harness.local.json). */
export interface Setting {
  key: string;
  group: string;
  label: string;
  help: string;
  /** number / select; toggle (on or off); commands (a list, one per line); info (shown, not changeable); text (one line, checked by the server). */
  type: "number" | "select" | "toggle" | "commands" | "list" | "info" | "text";
  /** For a list: what the empty box says. */
  placeholder?: string;
  value: string | number | boolean | string[] | null;
  default: string | number | boolean | string[] | null;
  custom: boolean;
  min?: number;
  max?: number;
  options?: string[];
}

/**
 * Settings > Sign-in: single sign-on with the Windows work account in StreamHub's Edge profile.
 * profileSso: the switch on Edge's profile page; unavailable = no work account on this PC.
 * copilot: where the Copilot tab is (chat = signed in).
 */
/** Settings > Copilot APIs (lib/GraphAuth.psm1 Get-GraphStatus, Get-GraphRegistrationInfo; Server Get-GraphView). */
export interface GraphView {
  status: {
    wanted: boolean;
    configured: boolean;
    tenantOk: boolean;
    clientOk: boolean;
    signedIn: boolean;
    account: string;
    name: string;
    signedInAt: string;
    /** Tokens on this computer belong to another tenant or app registration. */
    otherApp: boolean;
    /** Permissions the settings need that the sign-in does not carry. */
    missing: string[];
  };
  registration: {
    supportedAccounts: string;
    platform: string;
    redirectUri: string;
    publicClientFlows: string;
    clientSecret: string;
    permissionType: string;
    permissions: string[];
    adminConsent: string;
    licence: string;
    cloud: string;
  };
  settings: { route: string; retrieval: string; signInMethod: string; timeZone: string };
  /** A device code sign-in in progress. */
  device: { userCode: string; verificationUri: string; expiresAt: string } | null;
  browserPending: boolean;
  /** An admin consent page is open; its answer comes back to the server. */
  consentPending: boolean;
  note: string;
}

export interface GraphCheck {
  name: string;
  ok: boolean;
  /** incomplete: it worked, but something is still missing (permissions without consent). Absent = from ok. */
  state?: "works" | "incomplete" | "failed";
  text: string;
}

export interface SsoStatus {
  workAccount: boolean;
  profileSso: "on" | "on-auto" | "off" | "managed" | "signed-in-work" | "not-found" | "unavailable" | "edge-not-running" | "unknown";
  /** How Copilot signs in from the next start: StreamHub's profile, or a private session (single sign-on off). */
  signIn?: "single-sign-on" | "private";
  /** The account StreamHub's Edge profile is signed in with. */
  profileAccount?: "work" | "personal" | "none" | "unknown";
  switchLabel?: string;
  copilot: "chat" | "sign-in page" | "other page" | "no tab" | "edge not running";
  /** With "other page": the site the Copilot tab is on instead (host only). */
  copilotHost?: string | null;
  checkedAt?: string;
}

/** A runbook with a text answer (Runbooks/<name>.prompt.md; once called a fetch prompt) and its latest answer (Runbooks/Exports/<name>.md). */
export interface FetchItem {
  name: string;
  prompt: string;
  promptPath: string;
  output: string;
  fetchedAt: string | null;
  outputSize: number;
  /** From the library beside the projects (shared/Runbooks/). */
  shared?: boolean;
  /** Optional header: web, work or both; the only websites to use; pages read and added as data. */
  sources?: string;
  sites?: string;
  pages?: string;
  /** Optional header: the agent that answers (researcher, analyst) and project files to attach. */
  agent?: string;
  files?: string;
}

/** The header fields of a text runbook when it is saved. */
export interface FetchWeb {
  sources: "" | "web" | "work" | "both";
  sites: string;
  pages: string;
  /** Ask one of Copilot's agents instead of Copilot itself. */
  agent?: "" | "researcher" | "analyst";
  /** Project files to attach (comma separated). */
  files?: string;
}

export interface FileInfo {
  path: string;
  size: number;
  /** Lines added / removed since the project was opened (only for changed files). */
  added?: number;
  removed?: number;
  /** Created since the project was opened (shown as new, also without lines to count). */
  created?: boolean;
}

// Whatever the server (and Copilot behind it) sends, the UI only ever renders strings here.
const TEXT_FIELDS = ["text", "target", "summary", "output", "error", "warning", "status", "action", "id", "decidedBy", "errId", "code", "hint", "detail", "version"] as const;

function asText(v: unknown): string | undefined {
  if (v === null || v === undefined) return undefined;
  return typeof v === "string" ? v : typeof v === "object" ? JSON.stringify(v) : String(v);
}

/** A list of non-empty strings. */
function asTexts(list: unknown[]): string[] {
  return list.map((s) => asText(s) ?? "").filter(Boolean);
}

const asArray = (v: unknown): unknown[] => (Array.isArray(v) ? v : []);

/** How each structured field is cleaned when an event has it. */
const FIELD_RULES: Record<string, (v: unknown) => unknown> = {
  references: (v) =>
    asArray(v)
      .filter((r): r is Reference => !!r && typeof r === "object")
      .map((r) => ({ title: asText(r.title) ?? null, url: asText(r.url) ?? null, kind: asText(r.kind) ?? null })),
  items: asArray,
  files: asArray,
  steps: (v) => asTexts(asArray(v)),
  reasons: (v) => asTexts(Array.isArray(v) ? v : [v]), // a single reason becomes a list
  next: asText,
};

export function normalizeEvent(raw: AgentEvent): AgentEvent {
  const e = { ...raw } as Record<string, unknown>;
  for (const k of TEXT_FIELDS) if (k in e) e[k] = asText(e[k]);
  for (const [k, clean] of Object.entries(FIELD_RULES)) if (e[k] !== undefined) e[k] = clean(e[k]);
  return e as unknown as AgentEvent;
}

/** Reports a page error to the StreamHub log (best effort). */
export function reportClientError(message: string, detail: Record<string, unknown> = {}) {
  fetch("/api/clientlog", {
    method: "POST",
    headers: { "X-CCB-Token": token, "Content-Type": "application/json" },
    body: JSON.stringify({ message, ...detail }),
  }).catch(() => {}); // the log is out of reach: reporting that would only fail the same way
}

/** A list from the server; a single object (PowerShell can unroll a list of one) becomes a list. */
function asList<T>(v: T[] | T | null | undefined): T[] {
  return Array.isArray(v) ? v : v && typeof v === "object" ? [v] : [];
}

export const api = {
  poll: (after: number) =>
    call<{ events: AgentEvent[]; state: AppState }>("GET", `/api/poll?after=${after}`).then((r) => ({
      ...r,
      events: (Array.isArray(r.events) ? r.events : []).map(normalizeEvent),
    })),
  projects: () => call<{ root: string; projects: ProjectInfo[] }>("GET", "/api/projects"),
  projectsQuick: () => call<{ root: string; projects: ProjectInfo[] }>("GET", "/api/projects?quick=1"),
  createProject: (name: string) => call<ProjectOpenAnswer & { path: string }>("POST", "/api/projects", { name }),
  openProject: (path: string) => call<ProjectOpenAnswer>("POST", "/api/project/open", { path }),
  files: () => call<{ files: FileInfo[] }>("GET", "/api/files"),
  file: (path: string) =>
    call<{ path: string; text: string; truncated?: boolean; note?: string }>("GET", `/api/file?path=${encodeURIComponent(path)}`),
  /** The file's https address in the OneDrive / SharePoint folder that syncs it; url null (with a reason) otherwise. */
  fileWebUrl: (path: string) =>
    call<{ url: string | null; reason?: string }>("GET", `/api/file-web-url?path=${encodeURIComponent(path)}`),
  changeFile: (changeSet: string, path: string) =>
    call<ChangeFileDiff>("GET", `/api/changeset/file?id=${encodeURIComponent(changeSet)}&path=${encodeURIComponent(path)}`),
  chat: (text: string, opts: ChatOptions = {}) => call<{ ok: boolean }>("POST", "/api/chat", { text, ...opts }),
  /** The Copilot tab of StreamHub's Edge to the front (the waiting card's Show Copilot). */
  showCopilot: () => call<{ ok: boolean; shown: boolean }>("POST", "/api/copilot/show"),
  openLink: (url: string) => call<{ ok: boolean; opened: boolean }>("POST", "/api/open-link", { url }),
  setResponseMode: (value: string) => call<{ ok: boolean }>("POST", "/api/response-mode", { value }),
  /** The app's theme, so the Copilot tab can show the same (setting copilotTheme). */
  setCopilotTheme: (theme: "light" | "dark" | "system") => call<{ ok: boolean }>("POST", "/api/copilot-theme", { theme }),
  sharePoint: () => call<{ sources: SharePointSource[] | SharePointSource; site: string; page: string; pages: string[] | string }>("GET", "/api/sharepoint").then((r) => ({ sources: asList(r.sources), site: r.site ?? "", page: r.page ?? "", pages: asList(r.pages) })),
  linkSharePoint: (url: string) => call<{ source: SharePointSource; sources: SharePointSource[] | SharePointSource }>("POST", "/api/sharepoint/link", { url }).then((r) => ({ source: r.source, sources: asList(r.sources) })),
  unlinkSharePoint: (spItemUrl: string) => call<{ sources: SharePointSource[] | SharePointSource }>("POST", "/api/sharepoint/unlink", { spItemUrl }).then((r) => ({ sources: asList(r.sources) })),
  publishSharePoint: (b: { site: string; file: string; confirm?: boolean; replace?: boolean }) =>
    call<{ target: string; exists: boolean; replaced: boolean; findings: string[] | string }>("POST", "/api/sharepoint/publish", b).then((r) => ({ target: r.target, exists: !!r.exists, replaced: !!r.replaced, findings: asList(r.findings) })),
  databases: () => call<{ items: DbConnection[] | DbConnection }>("GET", "/api/databases").then((r) => asList(r.items)),
  dbOp: (b: { op: "add" | "remove" | "test"; name: string; server?: string; database?: string; trustCertificate?: boolean }) =>
    call<{ ok: boolean; items?: DbConnection[] | DbConnection; error?: string }>("POST", "/api/databases", b).then((r) => ({ ok: r.ok, error: r.error ?? "", items: asList(r.items) })),
  exportPage: (page: string, format: "pdf" | "pptx") => call<{ ok: boolean; queued: string }>("POST", "/api/export", { page, format }),
  pptxDecks: () =>
    call<{ templates: string[] | string; contents: string[] | string; template: string; content: string }>("GET", "/api/pptx/decks").then((r) => ({ ...r, templates: asList(r.templates), contents: asList(r.contents) })),
  pptxPlan: (template: string, content: string) => call<{ ok: boolean; queued: string }>("POST", "/api/pptx/plan", { template, content }),
  pptxAsk: (template: string, content: string) => call<{ ok: boolean; queued: string }>("POST", "/api/pptx/ask", { template, content }),
  pptxAskElement: (template: string, content: string, element: string) => call<{ ok: boolean; queued: string }>("POST", "/api/pptx/ask-element", { template, content, element }),
  pptxApply: (request: PptxApplyRequest) => call<{ ok: boolean; queued: string; path: string }>("POST", "/api/pptx/apply", request),
  pptxOutline: () => call<{ ok: boolean }>("POST", "/api/pptx/outline"),
  pptxBuild: (outline: string, template: string) => call<{ ok: boolean; queued: string; path: string }>("POST", "/api/pptx/build", { outline, template }),
  sandboxSave: (name: string) => call<{ ok: boolean; queued: string }>("POST", "/api/sandbox/save", { name }),
  sandboxFetch: (url: string, file: string) => call<{ ok: boolean; queued: string }>("POST", "/api/sandbox/fetch", { url, file }),
  checkPage: (page: string) => call<{ ok: boolean; queued: string }>("POST", "/api/page-report", { page }),
  comparePage: (changeSet: string, page: string) => call<{ ok: boolean; queued: string }>("POST", "/api/page-compare", { changeSet, page }),
  writeOverview: () => call<{ ok: boolean; queued: string }>("POST", "/api/overview"),
  packageProject: (includeSource: boolean) => call<{ ok: boolean; queued: string }>("POST", "/api/share-package", { includeSource }),
  intake: (choices: Record<string, string>) =>
    call<{ ok: boolean; moved: string[] | string; queued: string | null }>("POST", "/api/intake", { choices }).then((r) => ({ moved: asList(r.moved), queued: r.queued })),
  themeOpen: () => call<{ ok: boolean }>("POST", "/api/kit-theme/card"),
  themePreview: (c: ThemeColours) =>
    call<ThemePreview>("POST", "/api/kit-theme/preview", c).then((p) => ({
      ...p,
      light: p.light ?? {},
      dark: p.dark ?? {},
      // A list of one string can arrive as a plain string (api.ts asList only wraps objects).
      adjusted: Array.isArray(p.adjusted) ? p.adjusted : p.adjusted ? [String(p.adjusted)] : [],
      notes: Array.isArray(p.notes) ? p.notes : p.notes ? [String(p.notes)] : [],
    })),
  themeApply: (c: ThemeColours) => call<{ ok: boolean; queued: string | null }>("POST", "/api/kit-theme/apply", c),
  tidyList: () => call<{ ok: boolean; queued: string }>("POST", "/api/tidy/list"),
  tidyApply: (ids: string[]) => call<{ ok: boolean; queued: string | null }>("POST", "/api/tidy/apply", { ids }),
  testRuns: () => call<{ items: TestRunItem[] | TestRunItem; dir: string }>("GET", "/api/testruns").then((r) => ({ dir: r.dir, items: asList(r.items) })),
  saveTestRun: (name: string) => call<{ ok: boolean; path: string; fullPath: string; steps: number }>("POST", "/api/testruns/save", { name }),
  runTestRun: (name: string) => call<{ ok: boolean; project: string; steps: number }>("POST", "/api/testruns/run", { name }),
  sessionReport: () => call<{ ok: boolean; path: string; fullPath: string }>("POST", "/api/session-report"),
  dataProfileSources: () => call<{ ok: boolean; items: DataProfileSource[] | DataProfileSource }>("GET", "/api/data-profile/sources").then((r) => ({ items: asList(r.items) })),
  dataProfile: (source: string) => call<{ ok: boolean; queued: string }>("POST", "/api/data-profile", { source }),
  runbookFromChat: () => call<{ ok: boolean; queued?: string; name?: string; reason?: string; error?: string }>("POST", "/api/runbook-from-chat"),
  fetchList: () => call<{ items: FetchItem[] }>("GET", "/api/fetch").then((r) => (Array.isArray(r.items) ? r.items : [])),
  saveFetch: (name: string, prompt: string, web?: FetchWeb) => call<{ ok: boolean; item: FetchItem }>("POST", "/api/fetch", { name, prompt, ...(web ?? {}) }),
  runFetch: (name: string) => call<{ ok: boolean }>("POST", "/api/fetch/run", { name }),
  runbooks: () =>
    call<{ runbooks: RunbookItem[]; templates: RunbookTemplate[] }>("GET", "/api/runbooks").then((r) => ({
      runbooks: asList(r.runbooks),
      templates: asList(r.templates),
    })),
  createRunbook: (template: string, name: string) => call<{ ok: boolean; item: RunbookItem }>("POST", "/api/runbooks", { template, name }),
  runRunbook: (name: string) => call<{ ok: boolean }>("POST", "/api/runbooks/run", { name }),
  /** The open project's setup (build form, live data file); null without a project. */
  projectSetup: () => call<{ setup: ProjectSetup | null }>("GET", "/api/project-setup").then((r) => r.setup),
  /** Changes the open project's setup: build form and/or live data file ('' removes it). */
  saveProjectSetup: (b: { build?: BuildForm | ""; liveSource?: string; forget?: string }) => call<{ ok: boolean; setup: ProjectSetup }>("POST", "/api/project-setup", b),
  /** The project's package.json files and the packages not installed yet. */
  packages: () =>
    call<{ items: PackageItem[] | PackageItem; npm: boolean }>("GET", "/api/packages").then((r) => ({ npm: r.npm, items: Array.isArray(r.items) ? r.items : r.items ? [r.items] : [] })),
  /** npm install for one folder ('' = the project root), or every folder with missing packages. */
  /** Runs a command in a real console window in the project (the person can answer its questions). */
  runInWindow: (command: string) => call<{ ok: boolean; id: string }>("POST", "/api/run/window", { command }),
  installPackages: (folder?: string) => call<{ ok: boolean }>("POST", "/api/packages/install", folder === undefined ? {} : { folder }),
  chains: () =>
    call<{ chains: ChainItem[]; scripts: string[] }>("GET", "/api/chains").then((r) => ({
      chains: asList(r.chains).map((c) => ({ ...c, steps: asList(c.steps), problems: asList(c.problems) })),
      scripts: asList(r.scripts),
    })),
  createChain: (name: string) => call<{ ok: boolean }>("POST", "/api/chains", { name }),
  runChain: (name: string) => call<{ ok: boolean }>("POST", "/api/chains/run", { name }),
  runScript: (path: string) => call<{ ok: boolean }>("POST", "/api/scripts/run", { path }),
  hooks: () =>
    call<{ exists: boolean; error: string | null; hooks: HookItem[]; path: string }>("GET", "/api/hooks").then((r) => ({ ...r, hooks: Array.isArray(r.hooks) ? r.hooks : r.hooks ? [r.hooks as unknown as HookItem] : [] })),
  createHooks: () => call<{ ok: boolean; path: string }>("POST", "/api/hooks/create"),
  tools: () => call<{ tools: ToolItem[] }>("GET", "/api/tools").then((r) => (Array.isArray(r.tools) ? r.tools : r.tools ? [r.tools as unknown as ToolItem] : [])),
  ignoreCheck: (path: string, text: string, source: string) => call<{ ok: boolean }>("POST", "/api/checks/ignore", { path, text, source }),
  installTool: (name: string) => call<{ ok: boolean; started: boolean }>("POST", "/api/tools/install", { name }),
  /** Add a runbook, script or download step to a chain, or remove / move one (index from 0). */
  chainSteps: (name: string, op: "add" | "remove" | "up" | "down", opts: { kind?: "runbook" | "script" | "download"; target?: string; args?: string; index?: number } = {}) =>
    call<{ ok: boolean }>("POST", "/api/chains/steps", { name, op, ...opts }),
  /** skip: the blocks of a change the person leaves out (approving the rest). */
  approve: (id: string, decision: "approve" | "reject", note = "", skip: number[] = [], allow = "") =>
    call<{ ok: boolean }>("POST", "/api/approve", { id, decision, note, by: "user", ...(skip.length ? { skip } : {}), ...(allow ? { allow } : {}) }),
  webAllow: () => call<{ items: string[] | string }>("GET", "/api/web-allow").then((r) => asList(r.items)),
  removeWebAllow: (remove: string) => call<{ items: string[] | string }>("POST", "/api/web-allow", { remove }).then((r) => asList(r.items)),
  setMode: (mode: Mode) => call<{ ok: boolean }>("POST", "/api/mode", { mode }),
  /** Edge's caches in StreamHub's own profile (never the sign-in). */
  edgeCache: () => call<EdgeCacheInfo>("GET", "/api/edge-cache"),
  /** What Copilot's response picker offers, as last read, and when. */
  responseOptions: () =>
    call<{ read: string; options: ResponseOption[] | ResponseOption | null }>("GET", "/api/response-options").then((r) => ({
      read: r.read || "",
      options: Array.isArray(r.options) ? r.options : r.options ? [r.options] : [],
    })),
  /** Reads Copilot's response picker again now (a small task; the result shows in the chat). */
  refreshResponseOptions: () => call<{ ok: boolean }>("POST", "/api/response-options/refresh"),
  readAnswer: () => call<{ ok: boolean; queueId: string }>("POST", "/api/read-answer"),
  clearEdgeCache: () => call<{ freedNow: number; pending: boolean; info: EdgeCacheInfo }>("POST", "/api/edge-cache/clear"),
  newChat: () => call<{ ok: boolean }>("POST", "/api/newchat"),
  undo: (to?: string) => call<{ ok: boolean }>("POST", "/api/undo", to ? { to } : {}),
  stop: () => call<{ ok: boolean }>("POST", "/api/stop"),
  connect: () => call<{ ok: boolean }>("POST", "/api/connect"),
  cancelQueued: (id: string) => call<{ ok: boolean }>("POST", "/api/queue/cancel", { id }),
  resumeQueue: () => call<{ ok: boolean }>("POST", "/api/queue/resume"),
  reviewEstimate: (scope: string, paths: string[]) =>
    call<{ files: number; skipped: number; batches: number; messages: number; scopeText: string }>("POST", "/api/reviews/estimate", { scope, paths }),
  runReview: (scope: string, paths: string[], focus: string[]) => call<{ ok: boolean; id: string }>("POST", "/api/reviews/run", { scope, paths, focus }),
  reviews: () => call<{ reviews: ReviewSummary[] }>("GET", "/api/reviews").then((r) => (Array.isArray(r.reviews) ? r.reviews : r.reviews ? [r.reviews as unknown as ReviewSummary] : [])),
  getReview: (id: string) =>
    call<{ review: ReviewDetail }>("POST", "/api/reviews/get", { id }).then((r) => ({
      ...r.review,
      files: asList(r.review.files),
      findings: asList(r.review.findings),
    })),
  fixFindings: (id: string, ids: string[]) => call<{ ok: boolean; tasks: number }>("POST", "/api/reviews/fix", { id, ids }),
  ignoreFindings: (id: string, ids: string[], undo = false) => call<{ ok: boolean }>("POST", "/api/reviews/ignore", { id, ids, undo }),
  createSchedule: (spec: ScheduleSpec) => call<{ ok: boolean; id: string }>("POST", "/api/schedules", spec),
  editSchedule: (id: string, spec: ScheduleSpec) => call<{ ok: boolean }>("POST", "/api/schedules/edit", { id, ...spec }),
  updateSchedule: (id: string, change: { enabled?: boolean }) => call<{ ok: boolean }>("POST", "/api/schedules/update", { id, ...change }),
  deleteSchedule: (id: string) => call<{ ok: boolean }>("POST", "/api/schedules/delete", { id }),
  runSchedule: (id: string) => call<{ ok: boolean }>("POST", "/api/schedules/run", { id }),
  showProject: () => call<{ ok: boolean }>("POST", "/api/project/show"),
  issues: () =>
    call<IssueReport>("GET", "/api/issues").then((r) => ({
      ...r,
      items: asList(r.items),
      projects: asList(r.projects),
      settings: { ...r.settings, autoFix: asList(r.settings?.autoFix) },
    })),
  reindexIssues: (force = false) => call<{ ok: boolean; started: boolean }>("POST", "/api/issues/reindex", { force }),
  fixIssues: (paths: string[], categories: IssueCategory[]) => call<{ ok: boolean; queued: number; issues: number }>("POST", "/api/issues/fix", { paths, categories }),
  ignoreIssues: (ids: string[], undo = false) => call<{ ok: boolean }>("POST", "/api/issues/ignore", { ids, undo }),
  clearHistory: () => call<{ ok: boolean }>("POST", "/api/history/clear"),
  markHintShown: (name: string) => call<{ ok: boolean }>("POST", "/api/hints", { name }),
  resetSettings: () =>
    call<{ ok: boolean; changed: string[]; settings: Setting[] }>("POST", "/api/settings/reset").then((r) => ({ ...r, changed: asList(r.changed), settings: asList(r.settings) })),
  settings: () => call<{ settings: Setting[] }>("GET", "/api/settings").then((r) => (Array.isArray(r.settings) ? r.settings : [])),
  setSetting: (key: string, value: Setting["value"]) =>
    call<{ ok: boolean; settings: Setting[] }>("POST", "/api/settings", { key, value }).then((r) => ({ ...r, settings: Array.isArray(r.settings) ? r.settings : [] })),
  graph: () => call<{ graph: GraphView }>("GET", "/api/graph").then((r) => r.graph),
  graphSignIn: () => call<{ ok: boolean; url?: string; graph: GraphView }>("POST", "/api/graph/signin"),
  graphConsent: () => call<{ ok: boolean; url: string }>("POST", "/api/graph/consent"),
  graphSignOut: () => call<{ ok: boolean; graph: GraphView }>("POST", "/api/graph/signout").then((r) => r.graph),
  graphTest: () => call<{ ok: boolean; checks: GraphCheck[]; graph: GraphView }>("POST", "/api/graph/test").then((r) => ({ ...r, checks: asList(r.checks) })),
  ssoStatus: () => call<{ status: SsoStatus }>("GET", "/api/sso").then((r) => r.status),
  /** The status without opening Edge's settings page (the profile switch stays "unknown"): for the prefetch at start. */
  ssoStatusQuick: () => call<{ status: SsoStatus }>("GET", "/api/sso?quick=1").then((r) => r.status),
  setSso: (on: boolean) => call<{ ok: boolean; result: string; status: SsoStatus }>("POST", "/api/sso", { on }),
  ssoSetup: () => call<{ ok: boolean; result: string; logFile: string; status: SsoStatus }>("POST", "/api/sso/setup"),
  openSsoSettings: () => call<{ ok: boolean }>("POST", "/api/sso/open"),
  setWorkIq: (value: "on" | "off" | "leave") => call<{ ok: boolean }>("POST", "/api/workiq", { value }),
  setLogging: (level: "off" | "info" | "verbose" | "trace") => call<{ ok: boolean; level?: "off" | "info" | "verbose" | "trace" }>("POST", "/api/logging", { level }),
  diagnostics: () => call<{ ok: boolean; path: string; fullPath: string }>("POST", "/api/diagnostics"),
  showDiagnostics: (path: string) => call<{ ok: boolean }>("POST", "/api/diagnostics/show", { path }),
  /** Uploads a file into the project's read-only Source/ folder, reporting progress 0-100. */
  uploadSource: (file: File, onProgress: (percent: number) => void) =>
    new Promise<void>((resolve, reject) => {
      const xhr = new XMLHttpRequest();
      xhr.open("POST", `/api/source?name=${encodeURIComponent(file.name)}`);
      xhr.setRequestHeader("X-CCB-Token", token);
      xhr.setRequestHeader("Content-Type", "application/octet-stream");
      xhr.upload.onprogress = (e) => e.lengthComputable && onProgress((e.loaded / e.total) * 100);
      xhr.onload = () => {
        if (xhr.status === 200) resolve();
        else {
          let msg = `HTTP ${xhr.status}`;
          try {
            msg = JSON.parse(xhr.responseText).error ?? msg;
          } catch {
            // Not JSON: keep "HTTP <status>" as the message.
          }
          reject(new Error(msg));
        }
      };
      xhr.onerror = () => reject(new Error("Upload failed"));
      xhr.send(file);
    }),
};

/** A saved test run (TestRuns/NAME.testrun.md in the library beside the projects). */
export type TestRunItem = { name: string; title: string; steps: number; path: string; lastRun: string };

/** A SharePoint file or list linked for a SharePoint HTML page's LiveData. */
export type SharePointSource = { kind: "file" | "list"; spItemUrl: string; fileName: string; label: string; webUrl?: string; listId?: string };

/** A type of file a person put in a new project, and what it can be used for (StreamHub's FileIntake). */
export type IntakeGroup = {
  kind: string;
  label: string;
  default: string;
  count: number;
  files: string[];
  options: { value: string; label: string; help: string }[];
};

/** A data file the project converted, as the data profile lists it (DataProfile Get-DataProfileSources). */
export type DataProfileSource = { source: string; output: string; rows: number; columns: number; sheets: number; size: number };

/** Theme from your colours: what the person gives (accent required, the others may be ""). */
export type ThemeColours = { accent: string; accent2: string; neutral: string };

/** The tokens StreamHub derived from them (lib/KitTheme.psm1), before anything is written. */
export type ThemePreview = {
  ok: boolean;
  error: string;
  light: Record<string, string>;
  dark: Record<string, string>;
  adjusted: string[];
  notes: string[];
  summary: string;
};

/** One thing the tidy-up list says the project likely no longer uses (lib/TidyUp.psm1). */
export type TidyItem = { id: string; kind: "file" | "css-rule" | "data" | "work"; path: string; selector: string; reason: string; size: number };

/** A SQL Server database a project may query (Windows sign-in, read-only). */
export type DbConnection = { name: string; server: string; database: string; trustCertificate?: boolean };
