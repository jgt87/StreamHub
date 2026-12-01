# Microsoft 365 Copilot APIs through an Entra ID app registration (agreed 2026-12-01: 1b, 2a, 3a, 4b; D-013)

Built 2026-12-01, not committed. Added on request: admin consent, Conditional Access claims challenges,
login_hint reuse. Open: live test on a tenant (operator, agreed 1a). The two gate failures from before
this work are fixed (2a): kit-history.json updated after 5830a2c, and `kit-ui.test.ts` now pins the
drawn touch targets of c8bc5a7 instead of the removed ::after reach.

Source: operator request "add support for the Copilot APIs; connect to an Entra ID app registration;
all its requirements and input fields in the settings". Facts from learn.microsoft.com (2026-12-01):
- Chat API: PREVIEW, beta only ("not supported in production"). `POST /beta/copilot/conversations`
  (create; body shape still to check), then `POST /beta/copilot/conversations/{id}/chat` or
  `.../chatOverStream` (text/event-stream). Body: message.text, locationHint.timeZone (required),
  additionalContext[], contextualResources.files[].uri (OneDrive/SharePoint), webContext.isWebEnabled.
  Text replies only; no agents, no files out; long tasks may hit gateway timeouts.
- Retrieval API: `POST /v1.0/copilot/retrieval` (queryString <= 1500 chars, dataSource sharePoint |
  oneDriveBusiness | externalItem, KQL filter, <= 25 hits); 200 requests per user per hour.
- Delegated permissions only (no app-only, no personal accounts). Chat needs ALL of: Sites.Read.All,
  Mail.Read, People.Read.All, OnlineMeetingTranscript.Read.All, Chat.Read, ChannelMessage.Read.All,
  ExternalItem.Read.All. Retrieval: Files.Read.All, Sites.Read.All (+ ExternalItem.Read.All).
  Several need admin consent in most tenants.
- Each user needs a Microsoft 365 Copilot add-on licence (Chat API: no other option).

## Design (to agree)
- Sign-in: authorization code + PKCE, public client, no client secret. Redirect
  `http://localhost/auth/graph` on the "Mobile and desktop applications" platform (Entra accepts any
  port on loopback, so the moving web app port keeps working). The sign-in page opens in StreamHub's
  Edge profile (single sign-on). Fallback: device code, when the tenant allows it.
- Token cache: refresh token sealed with DPAPI (CurrentUser) in `%LOCALAPPDATA%\StreamHub\graph\`;
  never in config, logs or OneDrive. Sign out deletes it.
- Settings > Copilot APIs (new group, own section like Sign-in): Tenant ID (GUID or domain), Client ID
  (GUID), sign-in method (browser | device-code), route (browser | chat-api), time zone (default:
  Windows), web grounding (on | off); shown read-only to copy into the app registration: redirect URI,
  platform, the scope list, "Allow public client flows" for device code. Buttons: Sign in, Sign out,
  Test connection (who is signed in, which scopes were granted, licence check by one small call).
  New setting types `text` (with a pattern) and `info-copy`.
- Route `chat-api`: `Send-ToCopilot` (Agent.psm1) calls a new `Send-CopilotApiPrompt` that returns the
  same reply object as `Send-CopilotPrompt` (Text, Source = 'api', no Throttling/Metering). New chat =
  new conversation id. Attached files go as their web address (`lib/SyncedFiles.psm1`); a file
  without one is refused with a reason. Researcher/Analyst, Work IQ and response mode are not offered
  on this route (the UI says why). The browser route stays the default and is unchanged.
- Retrieval: later step, as an action Copilot can ask for (read-only); not in the first release.
- Human in the loop: both APIs are read-only; no new auto-approve path.

## Steps
(As built: Retrieval is in this release (1b) as ACTION retrieve; no `info-copy` setting type, the
registration values are shown by the section itself; a file without a synced address is left out
with a note, as on the browser route.)
- [x] `lib/GraphAuth.psm1`: PKCE, auth URL, code exchange, refresh, DPAPI cache, device code, admin
      consent, claims challenge. Tested with fake token answers; no real tenant in tests.
- [x] `lib/CopilotApi.psm1`: create conversation, chat, chatOverStream (HttpWebRequest, SSE parser),
      error mapping (401/403/429/504), Retrieval API. Synthetic events in Microsoft's documented shape.
- [x] Config: setting group, type `text`, validation (GUID, tenant domain, IANA zone).
- [x] Server: `/auth/graph` callback (state check), `/api/graph`, `/api/graph/signin|signout|test|consent`.
- [x] Agent: route switch in `Send-ToCopilot`, new chat, connect, ACTION retrieve; MCP tools unchanged (D-009).
- [x] UI: Settings > Copilot APIs section with the fields, copy buttons, status and the buttons.
- [x] Docs: `docs/architecture.md` rows, AGENTS.md index row, README section, CHANGELOG, D-013.
- [x] Gate: run-tests 2005 passed / 0 failed, tsc -b, lint 0 errors, vitest 488/488, build,
      check:design, smoke, 0x08 check.
- [ ] (open) Live test on a tenant with an app registration and a Copilot licence: needs the operator.

# Microsoft 365 items from ObsidiNote (2026-11-17)

Source: a read-only survey of ObsidiNote; the operator asked for all five ("do all 5").

## 1. Work IQ switch: make it settable, and honest until it is (me)
- [x] `Get-WorkIqToggleCandidates` (CopilotBridge): from the capture's two control snapshots (Work IQ
      on / off), the controls whose checked/pressed/selected state flipped, each with a selector,
      `stateAttribute` and `onValue`. Pure, tested.
- [x] `tools/capture-copilot.ps1` prints the proposal and, on a yes, writes it to
      `config/selectors.local.json` (merged over selectors.json).
- [x] MCP `work_iq` descriptions and instructions: only when the switch is set up on the machine;
      otherwise the result says "unavailable" and Copilot keeps its own setting.
- [ ] (open) Live capture on a licensed tenant: needs the operator (not possible from here).

## 2. Summarise a Microsoft 365 or web link (me)
- [x] Runbook template `link-summary.runbook.md`: header `link:`; checked JSON with readable,
      problem (no-access | not-found | other), title, where, kind, summary, keyFacts, useFor,
      sensitivity; read-only, with the person's own access.

## 3. Copilot still working at the time cap: leave it running, read the answer later (me)
- [x] Bridge: at the cap, when the page still shows Copilot at work, do not press Stop; keep the
      chat's address (https, Copilot host, path only) and end with a distinct "still working" result.
- [x] Agent: the task ends saying so and keeps the address; a "Read the answer" task reopens that
      chat, waits until Copilot is idle and reads its last reply into the transcript.
- [x] Web app: the button on that message; MCP: the status says so.

## 4. Web address of a synced OneDrive / SharePoint file (helper A)
- [x] `lib/SyncedFiles.psm1`: sync roots from `HKCU\Software\SyncEngines\Providers\OneDrive`
      (MountPoint, UrlNamespace), a project file's https address; tests with registry stand-ins.
- [x] API route and a "Copy web address" control where a file opens in the app.

## 5. Edge with forced sign-in (BrowserSignin = 2) on locked-down tenants (helper B)
- [x] Policy check, profile account type from Local State, profile already open without the debug
      port; a Microsoft login tab is never sent back to Copilot. Port from ObsidiNote with tests.

## After all
- [x] Combined checks: Pester for the changed areas, tsc -b, lint, vitest, `npm run build`, 0x08.
- [x] CHANGELOG, docs/architecture.md rows, AGENTS.md rows and quirks (prompt budget untouched).

Released in v0.1.167; CI fixes in v0.1.168 (main run green, 2026-11-17).

# Operator decisions (2026-11-24)

Done now: muted text contrast (light Pencil 0.535, dark Dust 0.765), neutral MCP client wording, unused
brand icon components removed, dialogs named by their visible title, one global keyboard focus ring,
mode menu rows and kit spec differences recorded as deliberate, "Undo to here" (was Restore), console
view colours marked, `npm run smoke` (also in CI), kit.js kept as one file, React rule line for the new
kit parts, Stop-Process kept, strict mode in RepoMap, ChatScope and SecretFiles. Not committed yet.

## Later
- [ ] Tab panels always rendered (decision 6).
- [ ] Motion and wording pass over the app (decision 7).
- [ ] Kit vs spec pass: align or keep each difference listed in the header of `templates/ui-kit/kit.js`.
- [ ] React versions of the 15 kit form and touch parts (listbox, number field, typed fields, password,
      code boxes, address, period, sheet, carousel, reorder, swipe, split panes, disclosure, overflow
      toolbar, breadcrumbs); then drop the React line in `prompts/rules/uikit.md`.
- [ ] `Set-StrictMode -Version 2.0`, one module at a time where tests cover it, fixing what it exposes.
      Not yet: Agent, AppWindow, AutoFix, Cdp, Chain, CheckPolicy, Config, Contrast, CopilotBridge,
      DataImport, DataMirror, DataProfile, DataQuery, Download, EdgeCache, Executor, Fetch, FileActions,
      FileIntake, FixCases, Guardrails, GuiTest, Handoff, Health, Hooks, Imports, Issues, KitTheme,
      Layout, Lint, Log, LoopGuard, Office, OneFile, Packages, PageCompare, PageExport, PageReport,
      PlanFile, PptxChoices, PptxDeck, PptxLayoutMatch, PptxRetheme, Prereq, Progress, ProjectOverview,
      ProjectPackage, ProjectSetup, Prompts, Protocol, Relink, Retention, Review, Runbook,
      RunbookFromChat, RunWindow, Schedule, Server, SessionReport, SharePointLink, SharePointPage,
      ShotDiff, SqlServer, Sso, TaskGuidance, TaskNotes, TestRunner, TestRuns, TidyUp, ToolChecks,
      ToolInstall, UiKit, Update, WebBuild, WebFetch, Workspace, WorkStatus.
- [ ] Keep the stored token with DPAPI (protected for the user) instead of plain text.
- [ ] Document the SharePoint page CSP (what a published page may load).
- [ ] A gzip size budget for the built UI.
- [ ] Schedule form: ask first before it creates a schedule.
