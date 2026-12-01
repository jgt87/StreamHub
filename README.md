# StreamHub

_Formerly CCBridge (pre-rename name). Since the rename everything is called StreamHub: the scripts (`start.cmd`, `streamhub.ps1`), the data folder `%LOCALAPPDATA%\StreamHub`, the projects folder `OneDrive\StreamHub`, the MCP server id `streamhub` and the repository. An install from before the rename moves its folders by itself at a start (see [Updating](#updating)), and keeps its install folder; register the MCP server again as `streamhub` (see [MCP server](#mcp-server))._

A local coding harness that uses **Microsoft 365 Copilot Chat** (in Microsoft Edge) as its model, with **zero installation**: it runs on Windows PowerShell 5.1 and the Edge browser that ship with Windows. No admin rights, no Node, no Python on the target machine.

You describe what you want in a web interface on `http://localhost:8765` (or from an MCP client, such as a coding agent). StreamHub types the request into Copilot Chat, reads the reply, and carries out the actions Copilot asks for (read and search files, write and edit files, run commands) inside a project folder, with your approval.

```
 you ──► StreamHub web app / MCP client
            │  prompt + project context          ▲  actions, diffs, approvals, results
            ▼                                     │
         Copilot Chat in Edge (your sign-in) ─────┘
```

Automating Copilot Chat may be subject to your organisation's policies; check before use.

---

## Contents

- [Quick start](#quick-start)
- [Features](#features)
- [Limitations](#limitations)
- [Agentic coding harness: what is covered](#agentic-coding-harness-what-is-covered)
- [Using the web app](#using-the-web-app)
- [MCP server](#mcp-server)
- [Microsoft 365 data (Work IQ) and human in the loop](#microsoft-365-data-work-iq-and-human-in-the-loop)
- [Install and updates](#install-and-updates)
  - [Updating](#updating)
  - [Staying signed in (single sign-on)](#staying-signed-in-single-sign-on)
  - [Microsoft 365 Copilot APIs (optional)](#microsoft-365-copilot-apis-optional)
- [Configuration](#configuration)
- [Logging and diagnostics](#logging-and-diagnostics)
- [Troubleshooting](#troubleshooting)
- [How it works](#how-it-works) (diagrams)
  - [How a prompt is typed and sent](#how-a-prompt-is-typed-and-sent)
  - [How a reply is read](#how-a-reply-is-read)
- [Project folders](#project-folders)
- [Where StreamHub keeps its data](#where-streamhub-keeps-its-data)
- [Tech stack](#tech-stack)
- [Development](#development)

---

## Quick start

1. Install (PowerShell, no admin rights):
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/jgt87/StreamHub/main/install.ps1 | iex"
   ```
2. Start **StreamHub** from the desktop or Start menu. An Edge window opens Copilot Chat in a separate profile: sign in once with your Microsoft 365 account. The interface opens at `http://localhost:8765`.
3. Create a project (it lives in `OneDrive\StreamHub\<name>`), type what to build, and approve the changes Copilot proposes.
4. To update later: just restart StreamHub (it updates itself at every start), or double-click `update.cmd`. See [Updating](#updating).

Requirements: Windows 10/11, Windows PowerShell 5.1 in FullLanguage mode, Microsoft Edge, a Microsoft 365 Copilot Chat account, OneDrive for the web app. `test-tools\probe.cmd` checks a machine and writes `probe-report.txt`.

---

## Features

### Web app
- Chat with Copilot about a project; replies render as markdown, with Copilot's actions shown as cards.
- **Three modes** (chat box, bottom left): *Ask before changes* (approve every file change and command), *Auto-accept edits* (file changes apply directly, commands still need approval), *Plan only* (Copilot can read and discuss, nothing is changed or run).
- **Approvals**: file changes show a diff with *Apply change* / *Reject* (optionally with a note for Copilot); commands need a press-and-hold on *Hold to run*. A command's card shows the whole command and the whole text of every project script it starts (and the scripts those start), so you see exactly what you approve. An action approved by another program (the local API or MCP) is marked *via API* / *via MCP* on its card and in the log, so you can always tell who approved what.
- **Scripts that reach beyond the project** always need a person's *Hold to run*, also in auto mode and for allow-listed commands, and are refused over MCP: writing or copying outside the project, code built or downloaded while running (`Invoke-Expression`, `Add-Type`, `eval`), administrator rights, the registry, scheduled tasks, the execution policy, installing software, stopping programs, user or machine environment variables, services, network or protection settings, restarts and data sent to a web address. The card names each reason and the script it is in.
- **What StreamHub is doing**: while Copilot works, the waiting card keeps its rotating line and shows the actual status underneath: the current step and how long it has taken, the task's time, round, actions and changed files, and when it was last updated (or when Copilot last wrote). After three minutes without an update, a warning says what StreamHub is waiting for, with *Show Copilot* (brings Copilot's tab to the front) and *Stop*; *Details* lists the last steps with their times. The browser tab's title shows the step and its time, and a long silence sends one desktop notification while the tab is in the background.
- **Timestamps**: every chat item shows its time in a column on the right (with the day for earlier days), and a finished command or change shows how long it took.
- **Stop** (square button while Copilot works) acts immediately: it presses Copilot's own Stop while it is writing, kills a running command with everything it started, or rejects a pending approval. Changes made so far stay undoable.
- **The chat is kept**: after a restart, an update or opening the project again, its earlier conversation is back in the chat: at most 1500 events are kept per project (older ones are removed as new ones come), and the chat shows the newest 30 items, with 30 more each time you scroll up to the oldest one shown. It stays on this computer, not in OneDrive, because replies can contain Microsoft 365 data. Copilot itself starts a new chat, which the app says; an approval that was still open then shows as interrupted.
- **New chat** starts a fresh Copilot conversation and a clean chat view (stopping the current step first if needed); the History tab keeps the undo history.
- **Issues, found and fixed in cycles** (beta): every project file is indexed for problems without a language model: errors (broken syntax per file type, unclosed blocks and strings, missing local files, unknown commands), secrets in code, and code health (functions that are very complex, deeply nested or long). The cycle: *index* (in the background when a project opens) -> *change* -> *scan the changed files* -> *queue a fix task per file* for problems the change added -> *apply* -> *scan again*; a problem still there gets another attempt (2 by default), then it is marked *gave up*. Code health > Issues lists every issue by file, with *Fix*, *Fix all* (pick errors, secrets, code health), *Ignore* and *Re-index*, for the open project only. While StreamHub indexes or scans, it says so in the chat as it does while waiting for Copilot, and a bar on the Files tab runs from left to right; files with open issues show a count in the tree. Settings > Issues: on/off, what is fixed automatically (errors by default), attempts per file.
- **Code review** (beta, Code health tab): Copilot reviews the whole project, the changes since you opened it, or chosen files, read-only, for bugs, security, performance, structure, readability or tests. Every finding is checked against the file (its quoted lines must be there), the report is saved in `.streamhub/Reviews/`, and you pick the findings to fix; each becomes a task in the queue.
- **File viewer**: click a file to view it. Markdown is rendered as on GitHub (tables, task lists, footnotes, callouts such as `> [!NOTE]`, HTML such as `<details>`, cleaned of scripts), with Mermaid diagrams, math (`$...$`, `$$...$$`), code blocks with syntax colors and a copy button, front matter as a small table, links that open other project files and images from the project; *Source* shows the text. Code files show line numbers and syntax colors. Chat replies use the same rendering, and so do Copilot's actions in the chat: changes show as a diff with syntax colors (a Markdown file also as *Rendered*), and file contents in read and edit results show with colors and their real line numbers. Everything is bundled: nothing is loaded from the internet.
- **Settings** (Menu > Settings) are kept per computer; *Reset all to defaults* puts every setting back to the app default. Under *This browser*: the **theme** (System, Light or Dark; System follows Windows, also when it switches) and desktop notifications. Also: **Mode at start** (ask, auto or plan); **Commands that run without asking** (one per line, for example `npm test`; deleting or Microsoft 365 commands always ask, and a second command chained on with `;` does not ride along); **Privacy**: keep chat history on or off, keep raw Copilot replies on or off, *Clear chat history* for the open project, and *Clear Edge's cache* (the caches in StreamHub's own Edge profile: stored web files, compiled code, graphics caches and downloaded updates; the Copilot sign-in, cookies and settings stay. The web cache is cleared at once; folders Edge keeps locked while it runs are removed the next time StreamHub starts Edge); **Ports**: shown only, since the system check moves them when another program uses them.
- **Side panel** (left; always shown on a wide window, on a narrow one a button opens it over the chat). Everything in it belongs to the open project: switching projects switches every tab, the queue and the schedules included (schedules of other projects keep running in the background). Each tab has sections that fold away (remembered in the browser), and the panel reopens on the last tab: *Files* (Source data, Index, Files: the project tree; folders you close stay closed, also across tabs, reloads and projects; click to view a file; changed files show `+added -removed` line counts, folders their totals, and files and folders a step created a NEW tag (also when there are no lines to count); the counts cover the change sets still in the chat, also after a restart; the tree refreshes after every change, with a thin bar under the FILES header while it does, files with open issues a count), *Actions* (Checklist: Copilot's to-do list for the current task; Runs: every task waiting, running and done, with its source, status and timing; a task's "N file(s) changed" opens its change set), *History* (the change sets, newest first, each with what asked for it and `+added -removed` per file, and *Undo last change set*: it also restores what run commands changed, created or deleted, and shows per file the lines that came back and went), *Code health* (Issues, Code review), *Automation* (Scheduled: the schedules with Edit, Run now, Pause and Delete, and *New schedule*; Runbooks; Chains).
- **Menu** (top right, or Ctrl+K): new Copilot chat, undo, switch project, attach a file, change mode, open any file, logging level (one click per step: info, verbose, trace), export diagnostics.
- Attach files to a message with `@path` (or the @ button) so Copilot gets their full content.
- Monochrome, flat interface built with [Kokonut UI](https://kokonutui.com) components; served from prebuilt files, so the target machine never needs Node.

### Agent and actions
Copilot works through *action blocks* that StreamHub executes and answers with results, in rounds, until Copilot reports `done`. Each is a `text` code block whose first line is `ACTION` and the action (`ACTION read`, `ACTION edit PATH`, ...); write and edit blocks use four backticks so they can hold code blocks themselves. The label stays `text` because Copilot's page draws code blocks with an unknown label as charts on some tenants; blocks with the action as the label (the older form) are still understood:

| Action | What StreamHub does | Approval |
|---|---|---|
| `read` | Returns full file contents | automatic |
| `glob` | Lists files matching a pattern | automatic |
| `grep` | Searches file contents (regex, optional file filter) | automatic |
| `write` | Creates or replaces a file | per mode |
| `edit` | Applies SEARCH/REPLACE pairs to a file (all or nothing) | per mode |
| `run` | Runs a command with cmd.exe in the project folder (output trimmed) | always, unless allow-listed |
| `todo` | Updates the task checklist | automatic |
| `done` | Ends the task with a summary | automatic |

- **Minimal prompts**: what StreamHub sends follows your request. A greeting or general question goes to Copilot exactly as typed. Email, calendar, meeting and chat questions get a short personal-assistant role, the read-only rule for Microsoft 365 data and how to save a file. Project and coding work gets a short role, a compact description of the actions (with placeholders, no example files) and the project context: its **OneDrive location** (as a web link for OneDrive for Business), so Copilot can open the files there, the file list and `AGENTS.md` if you filled it in. Later messages in the same chat only add what is still missing.
- Project instructions in `AGENTS.md` (created with each project) are sent to Copilot at the start of every chat, together with the file list.
- Paths are confined to the project folder; existing line endings and byte-order marks are preserved.

### Safety
- **Undo**: every message is one change set; the previous versions of changed files are kept outside OneDrive and *Undo last change set* restores them (and removes files the task created).
- **Read-only source data**: files you add with *Add source data* go to the project's `Source/` folder. Copilot may read them but never change, move or delete them: writes there are refused, and after every command StreamHub restores anything that was changed or deleted from a backup copy (files dropped into `Source/` are moved to `Work/`).
- **Human in the loop for Microsoft 365** (see [below](#microsoft-365-data-work-iq-and-human-in-the-loop)).
- The web API only accepts requests from the StreamHub page itself (per-installation token, localhost only).
- **Coding guardrails**: fixed rules that only look at what a change adds.

  | What the change adds | What happens |
  |---|---|
  | A write into generated folders (`node_modules/`, `dist/`, `.git/`, `__pycache__`, and in projects with a build tool also `build/`, `out/`, `bin/`, `obj/`) or a lock file (`package-lock.json`, `poetry.lock`, ...) | Refused, with the reason |
  | A new dependency: a package in `package.json`, `requirements*.txt`, `pyproject.toml` or a `.csproj`, or a script, stylesheet or module from another site | You approve it first, also in auto mode |
  | Risky code: `eval` / `new Function`, `innerHTML` from a variable, `document.write`, `dangerouslySetInnerHTML`, `Invoke-Expression`, `shell=True`, `os.system`, `pickle`, `yaml.load` without `SafeLoader`, SQL built from strings | You approve it first, also in auto mode |
  | Debug leftovers (`debugger`, `alert`, `.only` / `fit` in tests, `breakpoint()`) and swallowed errors (an empty `catch`, `except: pass`, a bare `except:`) | Copilot is asked to fix them in the next round |
  | A new `.env` file that `.gitignore` does not exclude, in a project that uses git | Copilot is asked to add it to `.gitignore` |
  | Non-ASCII text in a PowerShell file without a BOM | The file is saved with a BOM, so Windows PowerShell 5.1 reads it correctly |
  | An absolute path into a user's folder (`C:\Users\NAME`, `/home/NAME`, `/Users/NAME`) in code or config | Copilot is asked to use a relative path, an environment variable or a setting |
  | A code file pushed over 400 lines, or a block of more than 120 lines of inline data | Copilot is asked to split the file, or to move the data to `data/` |
  | An image without `alt`, a button without text or label, a form field without a label | Copilot is asked to add them |
  | A new helper script in `Scripts/` without a short header, or that does not stop on errors (`$ErrorActionPreference = 'Stop'`, `set -e`) | Copilot is asked to add them |
  | "done" after code changed without a test, in a project that has tests; or a new part in `src/` or `Scripts/` without a README line | One reminder per task. Copilot adds the test or line, or says why it is not needed |

### Copilot handling
- **Reply repair**: Copilot's own link/citation filter deletes code such as `[name]:` or `[guid]::NewGuid()` from its final text. StreamHub rebuilds replies from the raw stream and flags the rare cases where it had to guess.
- Copilot's page turns `<` and `>` in prompts into `&lt;`/`&gt;`; StreamHub matches and repairs that in code (not in HTML/XML/Markdown).
- **Limits**: shows the messages used in the current Copilot chat and starts a fresh chat with a summary before the per-chat limit; warns when daily Copilot credits run low and stops cleanly when they run out.
- Prompts up to the configured budget (default 75,000 characters); Copilot's page accepts up to 128,000.

### MCP server
The same bridge and agent loop for MCP clients (a coding agent, an editor, ...), in any project folder, with background jobs, approvals and undo. See [MCP server](#mcp-server).

### Install, updates and diagnostics
- One-line install, automatic updates from GitHub Releases at every start, machine settings kept in `*.local.json` files.
- Diagnostic log with masking of personal data and a one-click diagnostics bundle for hand-off.

---

## Limitations

The start screen lists these as well, once Copilot is connected (`ui-src/src/lib/limitations.ts`):

- **No Git integration**: StreamHub has no Git features: it does not commit, branch or push. Use your own Git tools for that.
- **No MCP support**: MCP servers cannot be connected to StreamHub, so their tools are not available in a task. (Other programs can still use StreamHub itself as an MCP server; see [MCP server](#mcp-server).)
- **No skill support**: there are no reusable skill packages. Project notes (`AGENTS.md`) and runbooks carry instructions instead.
- **No artifact generator**: StreamHub does not generate documents or slides; Copilot writes text and code files. Charts in Analyst answers are saved as images.

## Agentic coding harness: what is covered

The parts a coding harness (an agent that reads, changes and runs a project for you) is usually made of, and how StreamHub covers each. StreamHub has no language model of its own: Copilot does the thinking, and everything StreamHub decides is a fixed, tested rule.

| Aspect | What it means | How StreamHub covers it |
|---|---|---|
| Model | The language model that plans and writes the code | Microsoft 365 Copilot Chat in Edge, driven through the DevTools protocol; Copilot's response mode (Auto, Quick, Think deeper) and its agents Researcher and Analyst can be chosen per message. Or, with an app registration, the Microsoft 365 Copilot Chat API (preview) on Microsoft Graph |
| Instructions (system prompt) | What the model is told about its job, tools and rules | Small prompt parts in `prompts/`, put together per request by task kind (chat, assistant, project, coding, mixed); each part is sent once per chat, with a short recap on follow-ups |
| Tools and actions | How the model asks the harness to do something | `ACTION` blocks in Copilot's reply: `read`, `glob`, `grep`, `find`, `web`, `write`, `edit`, `run`, `remember`, `todo`, `done`; each shows as a card in the chat |
| Reading and searching code | Getting the right code in front of the model | Reads (whole files or line ranges widened to whole blocks), file lists, text search, symbol lookup, `@path` to attach a file, "Used by" lines from the import index, and a code map (functions and ids with line numbers, within a size budget) with the first message of a chat |
| Editing files | Applying the model's changes safely | Whole-file writes and SEARCH/REPLACE edits with indentation repair, `&lt;`/`&gt;` repair, a half-block guard, refusal of placeholder lines ("rest of the code unchanged") and of writes that shrink a file below 40% without approval |
| Documents (Word, PowerPoint, Excel) | Working with office files, not only code | .docx, .pptx and .xlsx are read as Markdown text without Office installed; Word documents are written from Markdown and can be changed later with the same edits as code (a document made in Word is never overwritten); old .doc, .ppt and .xls files, PDFs and images are handed to Copilot as an attachment |
| Running commands | Builds, tests and scripts | The `run` action in the project folder, with a timeout and stop; commands that start with an allowed prefix run without asking |
| Permissions | Who approves what | Modes Ask, Auto-accept edits and Plan only; commands need approval (hold to run); deleting data and Microsoft 365 access always need a person, never an automatic approval, and so do scripts that reach beyond the project (writes outside it, the registry, installs, administrator rights, data sent to a web address...); a command's card shows the full text of every script it starts; scripts and the hooks file are approved once per version |
| Boundaries (sandbox) | What the agent may never touch | Secret files (.env, .npmrc, keys...) show Copilot only which keys are set, also in searches and command output, and are never changed or attached by it; Paths stay inside the project (also through links and junctions); deleting or moving outside it is refused, with scripts read the way they run (paths built from the script's own folder, folder changes, the scripts it starts, three levels deep) and a target that cannot be worked out, such as one from a variable, sent to a person's Hold to run; `Source/` and the files you list as protected are read-only and put back after every command; `.streamhub/`, build output and lock files are not written |
| Checkpoints and undo | Taking a change back | Every message is one change set, also covering what commands changed, created or deleted; History lists them; *Undo last change set* takes back the latest and *Undo to here* goes back to before any earlier one, with per-file details |
| Checking its own work | Catching mistakes before "done" | After every round: syntax and file checks per file type, missing local files, imports of moved or deleted files, secrets, debug leftovers; "done" is refused while a changed file is broken; at "done" the project's tests for the changed files (or a `verify:` command from AGENTS.md), compared with a run before the change so tests that were already failing are not blamed on Copilot; the task's Done when checks about files (a file exists, contains a text) are checked by StreamHub itself, not by Copilot; changed web pages are opened to catch script errors, and a screenshot goes to Copilot to compare with the request |
| Planning | Thinking before building | Copilot's checklist (Actions > Checklist); Clarify first: questions, then a plan to approve, then the build, all kept in `.streamhub/PLAN.md` |
| Context management | Keeping the model's context useful | A new Copilot chat with a summary before Copilot's message limit, a new chat when a message is about another part of the project than the chat so far, New chat by hand, recaps instead of repeating all instructions, and a code map sized to a budget |
| Memory and project notes | What the agent knows about the project across chats | `AGENTS.md` in the project, sent at the start of each chat; the `remember` action adds learned facts to it (with approval); a short log of earlier tasks (what was asked, what changed, what is still open), kept on this computer and sent with the first message of every new chat (Settings > Remember earlier work) |
| Codebase index | Knowing how the code fits together | An import index (imports, ids, functions, hooks and who uses them) and an issue index of every file, both updated only for files that changed |
| Code review | A second look at the code | Code health > Code review: Copilot reviews the code in parts; a finding counts only when the lines it quotes are really in the file; findings can be fixed as tasks or ignored. Optionally, after each task a fresh Copilot chat that did not make the change reviews it (Settings > Review in a fresh chat) |
| Finding and fixing problems | Keeping the project healthy | Code health > Issues: errors, secrets and overly complex functions per file; problems a change adds go back to Copilot to fix, a few attempts per file |
| Sub-agents and parallel work | Delegating work to other agents | Copilot's Researcher and Analyst agents for research and data, picked automatically by fixed words (Agent: Auto) or by hand; StreamHub itself runs one task at a time (Copilot has one chat window), queued under Actions > Runs |
| Task queue and background work | Work that waits or runs unattended | A queue that survives restarts, pauses at Copilot's daily limit and continues after it; schedules, runbooks, chains and scripts in Automation |
| Hooks | Your own commands at fixed moments | `.streamhub/hooks.json`: before or after every Copilot action (optionally matched by action name), after Copilot edits a matching file, before a task counts as done (a failure goes back to Copilot), after a task; approved once per version, paused with a setting |
| Web access | Reading pages from the internet | The `web` action: public pages only, sites the message names are read at once, other sites need approval |
| Other programs | Using the harness from another tool | An MCP server (`mcp/streamhub-mcp.ps1`) and a local HTTP API; tasks from other programs show in the same queue |
| Records and logs | Seeing what happened | Chat history per project, a task report per task that changed files (`.streamhub/Evidence/`, with the checks Copilot set for the task at its start and answered at the end), Copilot's notes on the project's data (`.streamhub/data-notes.json`, sent with every task), a log with levels, and Export diagnostics |
| Reliability | Coping with a flaky model page | Replies rebuilt from the raw stream (Copilot's link filter damages code), a lost request is sent again, a cut-off last block is not applied, and the same failing step stops after three tries |
| Settings | Adjusting how it works | Settings in the app (saved per computer, kept across updates) |
| Version control | Commits, branches, pull requests | Not covered: StreamHub has no Git features (see [Limitations](#limitations)) |
| Outside tools in a task | Connecting MCP servers so the agent can use their tools | Not covered: StreamHub cannot connect to MCP servers (see [Limitations](#limitations)) |
| Skills and plugins | Reusable instruction or tool packages | Not covered as such; runbooks, chains and `AGENTS.md` carry reusable instructions |

---

## Using the web app

1. **Projects**: on first start choose or create a project. Projects are folders in `OneDrive\StreamHub`; StreamHub reopens the last one next time. Switch with *Switch project* in the header or in Menu after the current task finishes or stops. Queued tasks keep the project they were submitted for, including undo requests from MCP clients. Each project in the list shows when it last changed and its size and type, for example `42 files · 1.2 MB · HTML, JavaScript, CSS · source data` (from file names and sizes only, so OneDrive downloads nothing).
2. **Ask**: type in the chat box and press Enter. Add files with `@path`, or only some lines with `@path:120-180`. Pick the mode in the chat box. Arrow Up in the box brings back your previous messages (Arrow Down goes forward again, back to what you were typing). All reading happens locally in PowerShell; Copilot gets the contents in the prompt. It reads parts of large files itself (`read index.html:181-420`, usually after a `grep` that returns `PATH:LINE` hits), and a file that does not fit is cut at a whole line with a note on how to read the rest.
3. **Watch and approve**: while Copilot works you see its text, its actions as cards and its checklist under *Actions*; the waiting card says what StreamHub is doing and when it was last updated (*Show Copilot* brings its tab to the front when it has been quiet for a while). Approve or reject changes; hold to run commands, after reading the full command and scripts on the card.
4. **Review**: the *History* tab lists change sets; *Undo last change set* reverts the newest one. Click any file to view it.
5. **Source data**: drop files on *Add source data* (Files tab). They are read-only for Copilot; ask it to produce outputs from them (it writes to other folders).
6. **Stop**: the square button stops right away, also in the middle of Copilot's reply or a running command.
7. **New chat**: *New chat* in the chat box header starts a fresh Copilot conversation with an empty chat view (the project stays open). The counter next to it shows messages used in the current chat.
8. **Review after big changes**: when a task changed at least 40 lines, or moved code out of a file into a new one, StreamHub checks the changed files locally (JSON and PowerShell syntax, and that files referenced from HTML, JavaScript and CSS exist) and then asks Copilot once to review them for leftovers, dead code and broken references, fixing real problems through the usual approvals. Costs at least one Copilot message; `reviewAfterChanges` (`big`, `always`, `off`) and `reviewMinLines` in `config\harness.local.json` change it.
9. **Page check**: after a task changed web files (HTML, CSS, JavaScript, JSON), StreamHub opens the changed page (or `index.html`) in a hidden Edge tab, served read-only from the project, and collects JavaScript errors, console errors and files that fail to load (a missing `styles.css`, a `fetch()` of a JSON file that is not there). Problems go to Copilot in the review after the task. `pageCheck` (`on`/`off`) in Settings.
10. **Settings**: the gear next to Menu (or Menu > Settings) shows pacing, waiting, retries, checks, timeouts and sizes for this computer; changes apply right away and are kept across updates (in `config\harness.local.json`).
11. **Suggested next steps**: when Copilot's reply lists "Next steps" (or says "the next step is to ..."), they appear under the reply; click one to put it in the message box, adjust it if needed and send it.
12. **Runbooks** (Automation tab): repeatable prompts that each run in a fresh Copilot chat and save their result in `Runbooks/Exports/` (earlier results in `.streamhub/History/`). There are two kinds in one list, with the same buttons (*Run*, *Schedule*, *View* the runbook, *Result*, *Attach*): a **text answer**, saved as Markdown (see 13), and **checked JSON**, read-only exports of Microsoft 365 data (via Work IQ) to JSON. *New runbook* asks which kind; for checked JSON it copies one of the templates (meetings in a period, emails waiting for my reply, decisions and action items from Teams, recently shared or changed documents, a topic digest, or a blank one) to `Runbooks/<name>.runbook.md`. Each runbook states its purpose, sources, period, what to include, the exact JSON shape with an example, field rules (dates with time-zone offset, `null` for unknown, never invent) and quality rules (every item, no summarising, deduplicate, `truncated` instead of silently cutting, read-only). Its header (`title`, `output`, `itemsKey`, `required`, `requiredItemFields`, and own values such as `topic:`) is used by StreamHub; placeholders such as `{{today}}`, `{{weekStart}}`, `{{today-7d}}`, `{{timezone}}` are filled in at run time. *Run* asks Copilot in a fresh chat, takes the JSON from its reply and checks it against the header; when it does not match, Copilot gets the problems and one retry. A valid result is saved to the output file (for example `Runbooks/Exports/meetings.json`) plus a dated copy in `.streamhub/History/`; a failed run keeps the previous file.
13. **Runbooks with a text answer** (once called fetch prompts): prompts that get current data, such as "List my meetings for today with times, attendees and the agenda". *New runbook* > *Text answer* saves one as `Runbooks/<name>.prompt.md` (with optional sources, sites, pages, agent and files); *Run* asks Copilot in a fresh chat and writes its answer to `Runbooks/Exports/<name>.md` (the answer it replaces goes to `.streamhub/History/`; with when it was fetched and the sources Copilot cited). *Attach* adds `@Runbooks/Exports/<name>.md` to your message; the @ menu shows how old each fetched file is. Copilot only answers in a fetch: action blocks are not carried out, the Microsoft 365 read-only rule applies, and a failed fetch leaves the previous answer file in place. The prompt files are plain text, so you can also edit them in the folder.
14. **Chains** (Automation tab): runbooks and scripts that run one after another, for example a runbook that exports this week's meetings, a script that converts the JSON, then a runbook that summarises it. In the Fetch tab, *New chain* writes `Runbooks/<name>.chain.md` with one step per numbered line: `runbook: NAME`, `fetch: NAME`, `script: Scripts/NAME. Add steps in the app: each chain has *Add a step...* (any runbook, or a script from `Scripts/` with optional arguments) and, per step, buttons to move it up or down or remove it; StreamHub writes and renumbers the step lines in the file, and checks a new step first (the runbook exists; the script is in `Scripts/` with plain arguments).ps1 WORDS` (a `.ps1`, `.cmd`, `.bat` or `.py` file in the project's `Scripts/` folder, with plain arguments only) and `runbook: NAME with Runbooks/Exports/FILE.json` (the runbook also gets those files from earlier steps, as data). `stopOnError: no` in the header carries on after a failing step; by default the chain stops there. *Run* puts the chain in the queue and *Schedule* runs it on set days and times; the chat shows each step and a summary of what was done or failed. Scripts use the same safety rules as Copilot's commands: deleting or moving outside the project is never allowed, a script that deletes data or uses Microsoft 365 needs a person in the StreamHub window every time, and `Source/` is put back if a script changes it. Settings > Chains > *Scripts in chains*: *approve-once* (default; a person approves a script the first time and again after it changed, after which it also runs from a schedule without asking), *always-ask* or *off*. What the scripts change is one change set, so *Undo last change set* restores it.
15. **Researcher and Analyst** (Microsoft 365 Copilot agents, where your licence has them): the *Agent* menu next to *Response* in the message box picks who answers the next message: *Auto* (the default: StreamHub picks by fixed words: Analyst when you ask for analysis, a chart or a trend of a data file you attach or name; Researcher when you ask to research or investigate, about competitors or the market, or for sources; Copilot itself for everything else, including all work on code, and the chat says which it picked and why), *none* (Copilot, with StreamHub's instructions, as always), *Researcher* or *Analyst*. An agent gets your message in a new Copilot chat, with one line added that states the expected output so the answer can be reused (Markdown with a short summary, tables, a link per source, the data in one JSON block at the end; `prompts/agent-output.md`), unless your message already says how the answer should look (table, JSON, CSV, format, ...), mentioned the way a person does it (picked from Copilot's `@` list). Agents work for minutes, so StreamHub waits up to 30 minutes for them (Settings > Waiting for Copilot > Agent timeout); meanwhile the waiting indicator shows the agent's own progress lines ("Researcher: Searching for release details"), and while Copilot's message box asks for instructions for the ongoing research report, StreamHub never takes the agent for finished or stuck. Researcher often answers first with a research plan and questions: a card below the plan lets you answer them or let it go ahead with its own assumptions; StreamHub never answers for you. Each answer shows which agent gave it, read from Copilot's reply; when Copilot answered itself instead, the chat says so. Microsoft 365 actions an agent proposes are never confirmed by StreamHub. If an agent is not in your `@` list, nothing is sent and the chat says so.
    - **Files for an agent**: write `@` and a project file in the message (the @ button picks one), for example `@Source/sales.csv`. StreamHub attaches the file to the message the way Copilot's own + button does (Copilot keeps a copy in your OneDrive), and the text names it as `sales.csv` (attached). At most 10 files of up to 50 MB; StreamHub's own records in `.streamhub/` are never attached.
    - **Charts**: charts in an agent's answer (Analyst draws them in the page) are saved as PNG files in `Runbooks/Exports/` (on a white background), with an *Open* link in the chat; the file viewer shows images.
    - **In runbooks, fetch prompts and chains**: the header lines `agent: researcher` or `agent: analyst`, and `files: Source/sales.csv, data/costs.csv`, let an agent answer a runbook or fetch prompt with those files attached (the text runbook form has *Agent* and *Files* fields). A chain runs them as any other step. A runbook runs unattended, so when Researcher answers with a research plan, StreamHub tells it to go ahead with its plan and its own assumptions: the runbook's instructions are your answer. The JSON check and its correction round work as usual.
16. **Data from the web**: Copilot searches the web itself; StreamHub makes that dependable.
    - A request that asks for online information, or names a website or an address, gets short instructions: use only the sites you named and say when they do not have it, give each fact with its link and date, copy numbers exactly, never guess.
    - For the exact text of a page, Copilot asks for it with a `web` block; StreamHub reads the page and hands Copilot the text, as data and never as instructions. Pages on sites your message names are read at once; any other site needs your approval first, so no project data can leave through an address Copilot made up. Only public `http(s)` addresses are read: never `localhost`, intranet names or private network addresses, also not after a redirect. Settings > Web > *Read web pages*: `named-sites` (default), `always-ask` or `off`.
    - Fetch prompts and runbooks take three optional header fields: `sources: web | work | both` (which data Copilot may use; when StreamHub manages the Work/Web switch it is set for the run), `sites: a.com, b.org` (the only websites to use; sources Copilot cites outside them are noted in the result) and `pages: https://...` (pages StreamHub reads itself before sending and adds as data, for exact figures). The *New fetch prompt* form has fields for them, and the runbook template *Data from web pages* uses all three.

Command line, one prompt without the interface:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File streamhub.ps1 -Ping "say hi" -NewChat
```

`start.cmd` / `streamhub.ps1` options: `-Port <n>`, `-NoBrowser`, `-NoUpdate` (skip the update check once and run the installed version as it is; to go back to an earlier release, see [Staying on a version](#staying-on-a-version-or-going-back-to-an-earlier-one)), `-LogLevel off|info|verbose|trace`. If StreamHub is already running, `start.cmd` stops that instance first (it would keep serving its old version after an update) and starts the current one; the open browser tab reconnects by itself. The MCP server and `-Ping` runs are left alone.

---

## MCP server

`mcp/streamhub-mcp.ps1` exposes the bridge and agent loop to MCP clients over stdio, without the web interface, in **any** project folder.

Register it with your MCP client's add command (server name `streamhub`, the command and arguments below), or put it in the client's JSON config (with optional verbose logging):

```json
{ "mcpServers": { "streamhub": {
  "command": "powershell.exe",
  "args": ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "C:\\Users\\<you>\\AppData\\Local\\Programs\\StreamHub\\mcp\\streamhub-mcp.ps1"],
  "env": { "STREAMHUB_LOG": "verbose" } } } }
```

The server is written for a calling model that may be small: its instructions and tool descriptions tell it, in plain words, to do only small and clear edits itself and to hand everything that needs reasoning to Copilot, preferably with the single-call `copilot_run_task`.

| Tool | What it does |
|---|---|
| `copilot_run_task` | **One call for a whole task**: Copilot does the task in `project_path` and the call returns the full report when it is done (waits up to `wait_sec`, default 600); same options as `copilot_start_task` |
| `copilot_ask` | One prompt to Copilot for anything that needs reasoning (explain, root cause, review, plan, longer text); returns the repaired reply and cited sources; `new_chat`, `work_iq`, `timeout_sec` |
| `copilot_start_task` | Same as `copilot_run_task` but returns at once with a job id, for callers that poll; `mode` `auto` / `plan` / `ask`, `allow_commands`, `new_chat`, `work_iq` |
| `copilot_review` | Read-only code review of `project_path` (or chosen `paths`) in batches; every finding must quote real lines; saved as a review report in the project (waits up to `wait_sec`, then `copilot_task_result`) |
| `copilot_task_status` | Long-polls (up to `wait_sec`) progress, plan, actions, pending approvals with unified diffs, sources, human-required notices |
| `copilot_approve` | Approves or rejects a pending action in `ask` mode, with an optional note for Copilot |
| `copilot_task_result` | Full report: every action with its output, files changed, done summary, Copilot's last reply |
| `copilot_cancel_task` | Stops a job immediately (Copilot's reply or a running command); changes made so far stay undoable |
| `copilot_new_chat` | Starts a fresh Copilot conversation |
| `copilot_undo` | Reverts the last change set in a project folder |

- Commands only run when the task allows them (`allow_commands`); commands that touch Microsoft 365 or delete data are always refused over MCP.
- The web app and the MCP server can run at the same time: a machine-wide lock makes them take turns with Copilot, and each starts a fresh chat when the other one used Copilot last.

---

## Microsoft 365 data (Work IQ) and human in the loop

With a Microsoft 365 Copilot licence and **Work IQ** on, Copilot can use your Outlook mail, Teams chats and meetings, calendar, OneDrive/SharePoint files and people in your organisation. StreamHub tells Copilot it may use that data when a task needs it, to name its sources, and to write extracted information into project files. **Sources** Copilot cited are listed under each answer (web app) and in MCP results.

- **Work IQ switch**: StreamHub can set the Work IQ toggle per task (chat box header in the web app, `work_iq` in MCP). Because the toggle differs per tenant, run `test-tools\capture.cmd` once on a licensed machine: it records the toggle's controls (labels and states only, no content) in `capture-report.json`, from which the selector goes into `config\selectors.local.json`. Until then StreamHub leaves the toggle as it is and says so.
- **Human in the loop, always**:
  - Copilot is instructed to use Microsoft 365 data **read-only**: no sending or forwarding mail, no creating, changing or cancelling meetings, no posting in Teams, no sharing or deleting data. When a task needs such an action it prepares it (for example an email draft in `drafts/`) for you to do yourself.
  - StreamHub never clicks anything in Copilot's replies. If Copilot proposes a Microsoft 365 action (a confirmation card or action message), the task **stops** and you are asked to review and confirm or cancel it yourself in the Copilot window.
  - If Copilot's text claims it sent, cancelled or deleted something, StreamHub flags it so you can check Outlook/Teams.
  - Commands that would send mail or reach Outlook, Teams, Exchange, SharePoint or Microsoft Graph, and commands that delete data, always need your explicit approval in the web app (even in auto mode, with a warning) and are refused over MCP. This also applies to what is inside the project scripts a command starts (and the scripts those start), not only to the command line.

---

## Install and updates

Installing, every start and `check.cmd` show a **system check**: the StreamHub version and commit, Windows PowerShell 5.1 and its language mode, the execution policy, .NET Framework, Microsoft Edge and its policies, the local web server, the ports, OneDrive, the data folder and the UI kit (on or off, its revision and StreamHub version, the parts that are on, the colours and the shared catalogue) (`check.cmd` and the installer also test GitHub and Copilot's site). Each line reads [OK], [WARN] or [FAIL] with what to do; a FAIL stops the start with the reason. When something is missing, the line also gives Microsoft's download page (Edge, .NET Framework 4.8, OneDrive, Windows Management Framework 5.1). What is safe to fix without admin rights is fixed right away: a port in use by another program moves to a free one (saved in `config\harness.local.json`), and OneDrive opens so you can sign in. Company policies (language mode, execution policy, Edge's remote debugging) are never changed: those lines say to ask IT. `check.cmd -NoFix` only reports.

**Install** (no admin rights; into `%LOCALAPPDATA%\Programs\StreamHub`, with desktop and Start menu shortcuts):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/jgt87/StreamHub/main/install.ps1 | iex"
```

Set `$env:STREAMHUB_DIR` first to install elsewhere. Alternatively download `StreamHub-<version>.zip` from [Releases](https://github.com/jgt87/StreamHub/releases), unzip it anywhere and run `start.cmd`.

### Updating

New versions are published as [GitHub Releases](https://github.com/jgt87/StreamHub/releases). The easiest ways to get one, from least to most effort:

1. **Restart StreamHub.** Every start of StreamHub (and of its MCP server) checks GitHub and installs the newest release before it opens; this takes a few seconds. Offline, or if anything goes wrong, it simply starts the version you have. So normally you do nothing: close the StreamHub window and start it again from the shortcut.
2. **Double-click `update.cmd`** in the StreamHub folder (`%LOCALAPPDATA%\Programs\StreamHub`). It updates right away and tells you the result, for example `updated v0.1.0 -> v0.1.1` or `Already up to date (v0.1.1)`. If StreamHub was running, close and start it again afterwards.
3. **Run the install command again** (see above). It updates the existing installation in place.

Your settings in `config\harness.local.json` and `config\selectors.local.json` are kept by every update. The installed version is in `version.txt` (also shown in `environment.json` of a diagnostics export).

- Turn automatic updates off with Settings > App > *Update automatically*, or `"autoUpdate": false` in `config\harness.local.json` (`update.cmd` still works); for the MCP server alone set the environment variable `STREAMHUB_NO_UPDATE=1`.
- A git clone updates with `git pull --ff-only` instead (skipped when it has local changes or is on another branch).
- MCP clients start the MCP server when they launch, so restarting the MCP client (for example a new session of your coding agent) also picks up a new version.

#### Coming from the old name

Releases before the rename were called CCBridge (pre-rename name). Updating from one needs nothing extra, but some things follow at a later start:

- **Data and projects folders.** At a start, StreamHub moves `%LOCALAPPDATA%\CCBridge` to `%LOCALAPPDATA%\StreamHub` (with the Edge profile, so Copilot stays signed in) and `OneDrive\CCBridge` to `OneDrive\StreamHub` (one rename, which OneDrive syncs as such), and points the saved paths (last project, queue, chat history) at the new places (pre-rename folders). While a folder is in use (the Edge window StreamHub opened, another StreamHub, a file open in a project) it keeps its old name and StreamHub uses it as before; the start says so, and the move is tried again at the next start. Close the StreamHub Edge window and start StreamHub again to finish it. When both folders exist, the new one is used and the old one is left as it is.
- **Install folder.** An install in `%LOCALAPPDATA%\Programs\CCBridge` stays there (pre-rename folder name; StreamHub cannot move the folder it runs from, and MCP clients point at it). New installs go to `Programs\StreamHub`.
- **MCP server.** The server id is now `streamhub` and the script `mcp\streamhub-mcp.ps1`; a client registered with the old id and `mcp\ccbridge-mcp.ps1` keeps working (that file starts the new one; pre-rename name), until you register it again. `tools\rebrand-check.ps1` shows where everything is and prints the commands (see `docs/runbooks/rebrand-check.md`).

### Staying on a version, or going back to an earlier one

If a new release breaks something for you:

- **Start without updating, once:** `start.cmd -NoUpdate` runs the version you have as it is, even when a newer one is out. The shortcut still updates at its next start.
- **Go back to an earlier release:** in a Command Prompt in the StreamHub folder, run `update.cmd -To v0.1.149` (any version from the [Releases](https://github.com/jgt87/StreamHub/releases) page). It installs that release in place, the same safe way as an update (your settings are kept, and the old files are put back if anything fails), and then:
  - automatic updates **skip** the release you went back from (and every one before it) and update again as soon as a **newer** release is out, which is normally the fix. Settings > App > *Skip releases up to* shows the skipped release; empty it to take the newest release again. It clears itself once a newer release is installed;
  - a release from before this feature (v0.1.150 and older) does not know how to skip, and would update straight back at its next start. Going back to one of those turns **automatic updates off** instead, and says so: turn them on again in Settings > App once a fixed release is out.
- **Unzipped an older release by hand?** Run `update.cmd -To` with that same version once: it installs nothing, only keeps the newer releases away.
- `update.cmd` without `-To` always installs the newest release, skipped or not.

---

### Staying signed in (single sign-on)

StreamHub's Edge profile (`%LOCALAPPDATA%\StreamHub\edge-profile`) keeps your Copilot sign-in between restarts. Edge stores the sign-in itself and encrypts its cookies with a key that Windows protects for your account (DPAPI); StreamHub stores no password or token. The sign-in can still be lost when:
- you answered "Stay signed in?" with No (the cookies then end when Edge closes);
- your organisation requires a new sign-in after a set time, or after every browser start (Conditional Access). Nothing on this PC can or should get around that;
- Edge is set to clear cookies when it closes.

On a PC joined to Microsoft Entra ID, Copilot can instead sign in by itself with the work account Windows already holds. Use **Settings > Sign-in**:

| Item | What it does |
|---|---|
| Status | Whether this PC has a work account to sign in with, whether single sign-on is on in StreamHub's Edge profile, and whether the Copilot tab is signed in |
| Sign in with your Windows account | Turns Edge's "Allow single sign-on for work or school sites using this profile" on or off, in StreamHub's own Edge profile only. Your normal Edge profile and Edge policies are never touched. It applies after StreamHub restarts. When your organisation sets this through a policy, the switch shows as managed |
| Run setup | The full check, then turns single sign-on on, with a log in `C:\temp\StreamHub-sso-<date>.txt` (names and yes/no values only) |
| Open Edge's profile settings | Opens Edge's own page in StreamHub's Edge window, to check or change it by hand |

`sso-setup.cmd` does the same from a command window (`-Yes` skips the question, `-Off` turns it off). The system check at start shows whether this PC can use single sign-on. It reads only the yes/no fields of `dsregcmd /status`, never account names or ids.

### Microsoft 365 Copilot APIs (optional)

StreamHub can also reach Copilot through the [Microsoft 365 Copilot APIs](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/copilot-apis-overview) on Microsoft Graph, with an app registration your organisation makes in Microsoft Entra ID. Everything is set in **Settings > Copilot APIs**.

Requirements: a Microsoft 365 Copilot licence for every user, the Microsoft global cloud, and an admin who creates the app registration and grants consent. The Chat API is a preview (beta): Microsoft may change it.

The app registration:

| Item | Value |
|---|---|
| Supported account types | Accounts in this organizational directory only (single tenant) |
| Platform | Mobile and desktop applications |
| Redirect URI | `http://localhost/auth/graph` (Entra ignores the port of a localhost address) |
| Allow public client flows | Yes (needed for the device code sign-in) |
| Client secret or certificate | None: StreamHub is a public client |
| API permissions | Microsoft Graph, delegated. Chat API: Sites.Read.All, Mail.Read, People.Read.All, OnlineMeetingTranscript.Read.All, Chat.Read, ChannelMessage.Read.All, ExternalItem.Read.All (all are needed). Retrieval API: Files.Read.All, Sites.Read.All, ExternalItem.Read.All |
| Admin consent | Granted for the organisation (an admin can use Grant admin consent in the same Settings section) |

Then, in Settings > Copilot APIs:
1. Enter the Tenant ID and the Client ID.
2. Set How StreamHub reaches Copilot to chat-api, or turn on Search work files, or both.
3. Choose the sign-in method: browser (OAuth 2.0 authorization code with PKCE) or device code.
4. Press Sign in, then Test connection.

On the chat-api route, StreamHub sends messages to the Chat API instead of to Copilot in Edge. A new chat starts a new conversation, and attached files go as their OneDrive or SharePoint address. Researcher, Analyst, Work IQ and the response picker work only on the browser route. With Search work files on, Copilot can ask for text extracts from SharePoint, OneDrive or Copilot connectors (`ACTION retrieve`), with your own access. Microsoft allows 200 searches per user per hour.

The tokens are kept in `%LOCALAPPDATA%\StreamHub\graph\token.dat`, sealed with DPAPI for your Windows account, and renewed by themselves. Sign out deletes them. The MCP server uses the same route. Without the web app, it signs in by itself: it opens the browser, or its error message gives the device code.

Not offered, and why: a client secret or certificate (a secret on each PC does not stay secret), app-only access (the APIs accept delegated permissions only), a username and password sign-in (it fails with multi-factor authentication, and StreamHub never stores a password), and Windows' own account broker (it needs a library that Windows PowerShell 5.1 does not ship).

## Configuration

Settings live in `config\harness.json` and `config\selectors.json`. Put your own values in **`config\harness.local.json`** / **`config\selectors.local.json`** (same keys, only the ones you change): updates never overwrite these files.

| `harness` key | Default | Meaning |
|---|---|---|
| `port` | 8765 | Web app port |
| `cdpPort` | 9333 | Edge debug port used to drive Copilot |
| `projectsFolder` | `StreamHub` | Folder under OneDrive for web-app projects |
| `maxRounds` | 12 | Copilot rounds per message before StreamHub pauses |
| `promptCharBudget` | 75000 | Maximum characters sent to Copilot per prompt |
| `resultCharBudget` | 40000 | Maximum characters of action results per round |
| `replyTimeoutSec` | 300 | Wait for one Copilot reply |
| `stallSec` | 90 | Copilot sent nothing for this long: it hangs, so StreamHub presses Stop and reports "stopped without answering" |
| `commandTimeoutSec` | 180 | Maximum run time of a command |
| `rolloverMargin` | 2 | Start a fresh chat this many messages before Copilot's per-chat limit |
| `autoApproveCommands` | `[]` | Regular expressions of commands that run without approval (never applies to risky commands) |
| `workIq` | `leave` | `on`, `off` or `leave` (do not touch the toggle) |
| `saveReplyFrames` | `true` | Keep the raw data of the last 30 Copilot replies for diagnosis |
| `autoUpdate` | on | Settings > App. Installs a new release only when a new instance of the app starts; the running app is never updated. `false` turns it off |
| `skipUpdates` | empty | Settings > App > *Skip releases up to*. Automatic updates leave these releases (and older ones) alone; `update.cmd -To` adds the release you went back from, and it clears itself once a newer release is installed |
| `logLevel` | `info` | `off`, `info`, `verbose`, `trace` |

`selectors.json` holds the Copilot address, `chatUrl` (default `https://www.microsoft365.com/chat`, opened at start and when a new chat needs a page reload; it signs in without an extra prompt and may redirect to `m365.cloud.microsoft/chat`), `chatHosts` (the hosts on which StreamHub recognises the Copilot tab), and the CSS selectors for Copilot's message box, Send button and (via `test-tools\capture.cmd`) the Work IQ toggle. If Microsoft changes the Copilot page, a selector fix in `selectors.local.json` is usually all that is needed.

---

## Logging and diagnostics

### Where and what
- Log files: **`%LOCALAPPDATA%\StreamHub\logs\streamhub-yyyyMMdd.log`**, one per day, kept 14 days. The web app, the MCP server, the updater and the diagnostics tool all write to the same file.
- One line per event: time, process id, level, component, message, optional correlation id and JSON data. A `cid` ties all lines from one queued task or user turn together, even when several tasks share the process:
  ```
  2026-10-02 01:33:30.746 [33720] INFO    server   Web app started on http://localhost:8765/ {"streamhub":"v0.1.0","powershell":"5.1.26100.9444",...}
  2026-10-02 02:04:12.118 [33720] VERBOSE bridge   Reply received {"ms":7412,"frames":38,"chars":1620,"uncertain":0,"result":"Success","chat":"3/30","credits":"41/50",...}
  ```
- Components: `server` (web app), `mcp`, `agent` (turns, rounds, actions, approvals), `bridge` (message box, sending, replies), `cdp` (Edge connection), `exec` (commands, risk checks), `source` (source-data protection), `update`, `diag`.
- **Masking**: in every line your Windows user name, profile path, OneDrive path, computer name, email addresses, GUIDs (conversation, message and user IDs), and common bearer/API-key/password/token values are replaced (`%USERPROFILE%`, `%OneDrive%`, `<email>`, `<id>`, `<secret>`). Logs can still contain other sensitive text when trace is enabled, so inspect them before sharing.

### Levels

| Level | What it records |
|---|---|
| `off` | Nothing |
| `info` (default) | Startup with an environment summary (versions, PowerShell mode, Edge, settings), Edge start, Copilot connect, turn start/finish with duration, chat rollover, human-required notices, risky commands, source-data restores, updates, and every error with its PowerShell stack |
| `verbose` | Everything in `info` plus every step with timings: Edge debug-port reuse, page target, message box typing (lengths), Send, each reply (duration, frames, length, repair, result code, chat messages used, credits left, sources, proposed actions, **message types StreamHub does not know yet**), parsed actions per round, each action and its result, approval waits, command exit codes, Work IQ toggle results, web API and MCP calls with durations. **No message content.** |
| `trace` | Everything in `verbose` plus the full prompt and reply text and MCP tool arguments. Replies can contain Microsoft 365 data: use only when asked, and check before sharing. |

### Turning verbose logging on
- **Web app**: Menu (top right) → **Logging**. Each click moves one step: info, verbose, trace, back to info. It takes effect immediately and stays after restarts (stored as `logLevel` in `config\harness.local.json`). Use trace only for a short test: it logs the prompt and reply text.
- **For one session**: `start.cmd -LogLevel verbose` (or `trace`).
- **Permanently**: `config\harness.local.json` containing `{ "logLevel": "verbose" }`.
- **MCP server**: add `"env": { "STREAMHUB_LOG": "verbose" }` to the server entry in your MCP client's config (environment variable `STREAMHUB_LOG`), or use `harness.local.json`.

Precedence: `-LogLevel` parameter, then `STREAMHUB_LOG`, then `logLevel` in the settings, then `info`.

### Handing diagnostics to someone
1. Turn verbose logging on and reproduce the problem.
2. Run **`diagnostics.cmd`** (in the StreamHub folder) or Menu → **Export diagnostics**.
3. Send the `StreamHub-diagnostics-yyyyMMdd-HHmm.zip` that appears on your desktop.

The zip contains:

| File | Content |
|---|---|
| `environment.json` | StreamHub version and install kind, PowerShell version and language mode, Windows, Edge version, OneDrive present, settings, whether the Work IQ toggle is configured, whether Edge's debug port is open |
| `config-*.json` | The settings files, including your `*.local.json` overrides (masked) |
| `page-check.json` | Whether StreamHub's selectors still find Copilot's message box, Send button, Stop button and Work IQ toggle (only when Edge with Copilot is open) |
| `logs\` | The last 2 days of logs (`diagnostics.cmd -Days 7` for more) |
| `replies\` | Only with `diagnostics.cmd -IncludeReplies`: raw Copilot replies, **full text, may contain Microsoft 365 data** |

---

### Finding Copilot's limits and speed: `test-tools\complexity-test.cmd`

Double-click `test-tools\complexity-test.cmd` to send 19 prompts, from simple to complex, each in a new Copilot chat, and see where (if anywhere) Copilot starts to fail or refuse. Each step costs one Copilot message; it stops by itself when the daily credits run out.

| Steps | What they test |
|---|---|
| 1-4 | Plain prompts: one word, a short question, a small function, code with constraints |
| 5-6 | StreamHub's full instructions (role, action blocks, rules) with a tiny and a medium task |
| 7-9 | Instructions plus about 10,000, 30,000 and 60,000 characters of code |
| 10 | A long answer: a design and several files |
| 11-12 | Microsoft 365: a calendar/email question (assistant role) and a mixed task that writes a file |
| 13-14 | Instructions plus about 100,000 and 125,000 characters of code (the page accepts at most 128,000) |
| 15 | A long answer: one large file with 24 documented functions |
| 16 | Coordinated edits across five attached files (a rename with 80+ call sites) |
| 17 | Reasoning: an expression parser with precedence and error positions, plus 15 tests |
| 18 | An agent loop of four turns in one chat (a failing test, a fix, a new feature); costs four messages |
| 19 | Microsoft 365: a four-week synthesis of email, meetings and chats into a file |

Run only the new steps with `test-tools\complexity-test.cmd -From 13`.

Per step the report records the result (`Success`, `NoAnswer`, `OutOfCredits`, `Error`, ...), the time, when the first text arrived, the reply length, the action blocks found, Copilot's message types and filter markers, and (not for the Microsoft 365 steps) the first words of the reply, so refusals stand out. Each run creates its own folder `C:\temp\StreamHub-test-<date>` with `StreamHub-complexity-<date>.txt` and `.json`, masked like the logs (`-OutRoot D:\somewhere` picks another parent folder). Run part of the ladder with `test-tools\complexity-test.cmd -From 5 -To 9`.

The same run measures speed. For every step it records the exact time (`HH:mm:ss.fff`, plus milliseconds after Send) of what the page shows (Stop button, reply text, Copy button), every connection and request the page uses (first and last data, record types such as the end of a reply), and when StreamHub had the reply and by which route (StreamHub, Chathub or the page). Network times are Edge's own. The TIMING table shows per step how long StreamHub waited after Copilot finished; the full timeline of each step follows below it. Only names, sizes and times are recorded, never prompt or reply text.

`test-tools\reply-timing.cmd` is a quick speed check: steps 1-3 only (three short prompts).

## Troubleshooting

**Large files.** When a file does not fit in one message, it is cut at a whole line and followed by its outline (style and script blocks, functions, elements with an id, headings, with line numbers), so Copilot reads just the part it needs. Copilot can also ask for `read PATH:outline`.

**Copilot page check.** After connecting, StreamHub checks that the parts of Copilot's page it relies on (message box, Send and New chat buttons, replies and their Copy button) are where `config\selectors.json` says. If Microsoft changed the page, a message names the selector to fix; run `test-tools\capture.cmd` and send the report.

**Message limit per chat.** When Copilot reports no message count (replies read from the page), StreamHub counts messages itself against `messagesPerChat` (30) and continues in a new chat with a summary before the limit.

**Reply format of your tenant (`test-tools\stream-shape.cmd`).** Writes the structure of Copilot's recent replies (field names, types, lengths and status words; no answer text) to `C:\temp\StreamHub-stream-shape-<date>.txt`. Sending that file lets StreamHub support your tenant's reply format (for example StreamHub) directly, which is faster and gives back the chat message count and remaining credits.

**Microsoft 365 fields test (`test-tools\m365-fields-test.cmd`).** Asks Copilot, with Work IQ on and strictly read-only, which fields and filters it can use for a Teams channel message, a Teams group chat message, a Teams 1:1 chat message, an email and a calendar item: per topic the field names, types, a description and a placeholder example, the filters you can ask for, and the limits. It asks for no item content and keeps none (only the kinds of sources Copilot cited, never titles or addresses), and if Copilot proposes any action the topic is skipped without touching it. Needs a Microsoft 365 Copilot licence; uses one Copilot message per topic (`test-tools\m365-fields-test.cmd -Topics email,calendar` for some). Report: `C:\temp\StreamHub-m365-fields-<time>.md` and `.json`; review it before sharing.

**Researcher and Analyst test (`test-tools\agent-test.cmd`).** Runs Copilot's Researcher and then its Analyst agent the way StreamHub will invoke them:
- a new chat, with the agent picked from the `@` list after typing `@Researcher` or `@Analyst`, so Copilot inserts a real mention (`-TypeOnly` leaves it as plain text, which does not invoke the agent);
- a fixed, harmless test prompt (web sources only for Researcher; for Analyst, a made-up `sample-sales.csv` is attached);
- one automatic answer if the agent first asks questions or shows a plan;
- a stop once the run has finished, or after 40 minutes;
- a check whether the agent really answered: words in the reply stream that name it, and its name shown with the reply (
un.log, "agent check").

This uses up to 2 runs of your monthly agent allowance. Each run writes a folder in `C:\temp` with a zip to send: `run.log` (every step), `summary.txt`, `timeline.txt`, `page.txt` and `shape.txt`, which hold steps, timings and structure but no reply text. `frames.jsonl` next to the zip holds the full replies; share it only if you are fine with its content.

To test one agent: `test-tools\agent-test.cmd Researcher`. If the agent has another name in your language: `test-tools\agent-test.cmd Researcher -AgentName "NAME"`. To record a run you do by hand: `test-tools\agent-capture.cmd -Label researcher`.

**How Copilot's page shows code blocks (`test-tools\render-test.cmd`).** Copilot's page shows a code block by its label. A label it does not know, such as `read`, gets a note ("read isn't fully supported") or, on some tenants, is drawn as a Chart.js chart with "Invalid JSON". That is only the page's display: StreamHub reads the raw reply text, so the actions still work. Because of this, action blocks are `text` blocks with an `ACTION` first line: on every tenant tested, `text`, `plaintext` and no label show as plain code, while `read` and even `text read` can turn into a chart. `test-tools\render-test.cmd` sends one short message per label (`read`, `text read`, `plaintext read`, `text`, `plaintext`, no label) and saves to `C:\temp\StreamHub-render-test-<time>.txt` how the page showed each one. Other labels: `test-tools\render-test.cmd -Labels "read,json"`.

**Reading an error.** Every error in the chat shows a category (for example `EDGE-LOST`, `SIGN-IN`, `NO-ANSWER`, `TIMEOUT`, `CREDITS`, `EDIT`), what to do, an error id and **Copy details** (id, time, version, category and the technical detail, ready to send). The same id is in the log, next to the full detail, so `diagnostics.cmd` plus the id leads straight to it. A failed step (read, grep, edit, write, run) shows its own category on its card (for example `EDIT-NOT-FOUND`, `EDIT-AMBIGUOUS`, `EDIT-HALF-BLOCK`, `EDIT-MOVE-ORDER`, `RUN-FAILED`), the possible reasons and what happens next; failed steps are always logged, also without verbose logging.

**Pacing.** StreamHub deliberately takes its time, because completing a task matters more than speed: after a new chat is ready it waits 3 s, after typing a prompt 1 s before pressing Send, and it leaves at least 5 s after the previous reply. Change these in `config\harness.local.json`, for example `{ "pacing": { "newChatSettleSec": 5, "beforeSendSec": 2, "betweenPromptsSec": 10 } }`. If no part of a reply arrives within 25 s of sending, StreamHub stops that request and sends the prompt once more in the same chat. If the page loses its message box, StreamHub reloads it; if that does not help, the error says what the page shows and a screenshot is saved in `%LOCALAPPDATA%\StreamHub\screens`.

**Copilot answers in the browser but StreamHub keeps waiting.** StreamHub reads replies from the page's connection to Copilot: Copilot's stream connection (`substrate.svc.cloud.microsoft/m365Copilot/StreamHub`) where the tenant uses it, otherwise Chathub. With verbose logging, "Reply received over StreamHub" lists the field names its messages carried (names only). If neither route delivers the reply, StreamHub notices on the page itself that Copilot has finished (Stop gone, a new reply with its Copy button) and reads the reply's markdown from the page; the log then says "Reply read from the page". With verbose logging, the line "Network after sending" lists which addresses the page used (no content), which shows how replies travel on that tenant.


| Symptom | What to do |
|---|---|
| `start.cmd` says the port is used by another program | Start with `start.cmd -Port 8766` |
| Edge opens but StreamHub waits for the message box | Sign in to Copilot in the Edge window StreamHub opened (it uses its own profile) |
| "Out of Copilot credits until …" | Copilot's daily limit; it resets at the time shown |
| "message box holds N characters, expected M" or "Send button never became clickable" | Copilot's page changed: export diagnostics (`page-check.json` shows which selector fails) |
| A reply is marked as repaired / "check this change carefully" | Copilot's filter removed text and StreamHub had to guess part of it; review the diff before approving |
| "Work IQ could not be switched" | Run `test-tools\capture.cmd` on a licensed machine and configure the toggle selector |
| A fix is announced but you still see the old behaviour | Close StreamHub and start it again (or run `update.cmd`), then reload the browser tab (F5) |
| Something missing on this computer? | Run `check.cmd`: every part StreamHub needs, with [OK] / [WARN] / [FAIL] and what to do (also shown at every start and after installing) |
| Anything else | Turn on verbose logging, reproduce, run `diagnostics.cmd` |

---

## How it works

StreamHub has no language model of its own: Copilot is the only intelligence. Everything StreamHub decides (what kind of task a message is, which instructions to send, whether an edit is safe, when a task is done) is a fixed, tested rule. The diagrams show the current flows.

### The big picture

```mermaid
flowchart LR
    U["You<br/>(web app on localhost:8765)"] --> Q
    M["MCP client<br/>(e.g. a coding agent)"] -->|tasks, through the app| Q
    S["Schedules"] --> Q
    Q["Queue<br/>(one task at a time,<br/>saved across restarts)"] --> W["Worker<br/>(agent loop)"]
    W -->|"prompt: request + instructions<br/>+ project context"| B["Copilot bridge<br/>(Edge DevTools)"]
    B -->|types and sends| C["Microsoft 365 Copilot Chat<br/>(Edge, your sign-in)"]
    C -->|"reply stream<br/>(Chathub / Copilot stream connection,<br/>or the page itself)"| B
    B -->|"reply text, repaired"| W
    W -->|"action blocks:<br/>read, grep, find, edit,<br/>write, run, remember"| X["Executor"]
    X <-->|"files"| P[("Project folder<br/>OneDrive\StreamHub\project")]
    X -->|"backups before each change"| L[("%LOCALAPPDATA%\StreamHub<br/>undo, queue, logs")]
    W -->|"events: replies, actions,<br/>approvals, results"| U
```

### One task, from request to result

```mermaid
sequenceDiagram
    autonumber
    actor You
    participant App as StreamHub
    participant Cop as Copilot Chat
    participant Files as Project folder
    You->>App: "Make the header sticky"
    App->>App: task kind (fixed rules: words, project files)
    App->>Cop: request + instructions + file list (only parts this chat has not had)
    Cop-->>App: read blocks
    App->>Files: read (ranges widened to whole blocks)
    App->>Cop: results
    Cop-->>App: edit / write blocks
    App->>App: checks (see "How files change")
    opt ask mode, or a risky change
        App->>You: approval card with the diff
        You-->>App: approve
    end
    App->>Files: back up, then apply
    App->>App: syntax check of changed files
    App->>Cop: results, with the changed lines as they are now
    Cop-->>App: done block
    App->>App: page check, consistency review (big change), your verify command
    App->>Files: .streamhub/Evidence/task-date.md
    App-->>You: result, changed files, next steps
```

### How a prompt is typed and sent

StreamHub uses no Copilot API. It drives the normal Copilot web page in Edge, the way a person would, through Edge's DevTools connection: the same channel the browser's developer tools use. At start it opens Edge with its own profile (`%LOCALAPPDATA%\StreamHub\edge-profile`, where you signed in once) and a debug port (`cdpPort`, default 9333). Over that port it can run JavaScript in the page, press keys, and see the page's network traffic. It never takes its own app tab for the Copilot tab.

```mermaid
flowchart TD
    Build["Prompt text: your request, plus only the instructions<br/>this chat has not had yet (plain chat: your text as typed)"] --> Lock["Machine-wide lock:<br/>one sender at a time (web app and MCP server)"]
    Lock --> Find["Find the message box and wait until it stays put<br/>(the page rebuilds it about 3 times after loading)"]
    Find --> Clear["Clear it with real key presses: Ctrl+A, Backspace<br/>(the box is a Lexical editor and ignores edit commands)"]
    Clear --> Mention{"Agent run?<br/>(Researcher, Analyst)"}
    Mention -->|yes| At["Type @ + agent name, pick it from the list,<br/>check that a real mention was inserted;<br/>not offered: clear the box, send nothing"]
    Mention -->|no| Type
    At --> Type["Insert the prompt in one go (insertText, line breaks as \n only)"]
    Type --> Check{"Box holds exactly<br/>the prompt?"}
    Check -->|"empty: the box was rebuilt"| Type
    Check -->|"daily limit banner"| Limit["Reported as the daily limit"]
    Check -->|yes| Pace["Short pause (pacing settings)"]
    Pace --> Send["Click Send once it is clickable"]
    Send --> Wait{"Any part of the reply<br/>within 25 s?"}
    Wait -->|no| Resend["Send once more in the same chat<br/>(some pages open their reply connection at the first send)"]
    Wait -->|yes| Read["Read the reply (next section)"]
    Resend --> Read
```

- **Typing.** The prompt goes in with `Input.insertText`, which the page treats like keyboard input, not pasted HTML. A `\r` would show up as extra characters, so line breaks are sent as `\n` only. The page escapes `<` and `>` in prompts, so Copilot sometimes copies `&lt;`/`&gt;` back into code; StreamHub repairs that in code files, not in markup files.
- **Checking.** After typing, StreamHub counts the characters in the box. Too few means the page swapped the box while it was typing, so it types again. An empty box with Copilot's limit banner means the daily limit is reached.
- **Pacing.** Short pauses around each send (`pacing` in the settings: after a new chat, before Send, between replies) keep the page from being rushed.
- **Agent mentions.** Researcher and Analyst are invoked by mentioning them in the message box. Typing `@Researcher` as plain text does nothing; the agent has to be picked from the list that opens after `@`. StreamHub types `@` and the name, finds the entry by its visible name and clicks it with the mouse, then types the message behind the mention. The reply says which agent answered (`compliantAgentName` in Copilot's completion record), and Researcher's first reply is recognised as its plan (`researcher-planning`).
- **Selectors.** Where the message box, Send and Stop buttons and the reply are on the page is set in `config\selectors.json`. When Microsoft changes the page, that file is usually the fix.

### How a reply is read

```mermaid
flowchart TD
    Send["Prompt typed into Copilot's message box<br/>and sent (one sender at a time)"] --> Which{Which connection<br/>carries the reply?}
    Which -->|Chathub| H["SignalR records<br/>writeAtCursor chunks + snapshots"]
    Which -->|StreamHub| SH["Stream items<br/>chunks, snapshots, end marker"]
    Which -->|"neither (some tenants)"| PG["The page itself:<br/>Stop gone, Copy button shown,<br/>text from the page's state"]
    H --> R["Rebuild the reply from the raw chunks<br/>(Copilot's link filter removes text like [name]: from its final text)"]
    SH --> R
    PG --> T
    R --> T["Reply text"]
    T --> Lim{Daily limit?}
    Lim -->|yes| Pause["Queue pauses until the reset time,<br/>the task waits and runs first after it"]
    Lim -->|no| Parse["Parse action blocks<br/>(tolerant: missing markers, HTML entities, bare fences)"]
    Parse --> Cut{Last block cut off?}
    Cut -->|yes| Ask["Not applied: Copilot is asked<br/>to send that block again"]
    Cut -->|no| Act["Carry out the actions"]
```

### How files are created, edited and merged

Copilot never touches files itself. It writes `write` blocks (a whole file) and `edit` blocks (SEARCH/REPLACE pairs); StreamHub checks each one and applies it, or refuses it with a reason Copilot can act on.

```mermaid
flowchart TD
    A["write block (whole file)<br/>edit block (SEARCH / REPLACE pairs)<br/>remember block (note for AGENTS.md)"] --> P1{"Path inside the project?<br/>not Source/? no link outside?"}
    P1 -->|no| X1["Refused"]
    P1 -->|yes| E{Edit?}
    E -->|yes| F["Find each SEARCH in the file, in order:<br/>exact, then ignoring indentation (re-indented),<br/>or a shortened SEARCH with ...<br/>several matches: the next one after the previous change"]
    F --> NF{Found?}
    NF -->|no| AA{"Already in the file?"}
    AA -->|yes| OK1["Reported as already applied (with evidence)"]
    AA -->|no| X2["Refused: the closest lines are shown<br/>(same failure 3 times: the message stops)"]
    NF -->|yes| M["Merge all pairs in memory:<br/>all pairs apply, or nothing is written"]
    E -->|no| C
    M --> C
    C{"Checks on the new text"}
    C -->|"placeholder for left-out code<br/>(// rest unchanged, ...)"| X3["Refused"]
    C -->|"a { } or style/script block<br/>left half open"| X4["Refused, with the line and<br/>the whole block shown"]
    C -->|"runbook in the wrong place<br/>or without a header"| X5["Refused, with the right path"]
    C -->|"moved code removed before<br/>the new file exists"| X6["Refused"]
    C -->|passed| AP{"Needs approval?<br/>ask mode, repaired reply,<br/>file shrinks a lot, remember"}
    AP -->|yes| You["Approval card with the diff"]
    AP -->|no| W
    You -->|approve| W["Back up the old file (change set),<br/>write, keeping BOM and line endings"]
    You -->|reject| X7["Not written; Copilot is told why"]
    W --> V["Copilot gets the changed lines as they are now;<br/>JSON / PowerShell / JavaScript syntax check"]
```

### Change sets, undo and read-only source data

```mermaid
flowchart LR
    T["One message<br/>= one change set"] --> B["Before the first change to a file,<br/>its old content is copied to<br/>%LOCALAPPDATA%\StreamHub\projects\...\backups"]
    B --> CH["Changes are written<br/>to the project"]
    CH --> U{Undo?}
    U -->|yes| R["Edited files restored,<br/>files the task created removed<br/>(inside the project only)"]
    SRC["Source/ (your data)"] -.->|"a copy is kept"| V[("vault in %LOCALAPPDATA%")]
    CMD["Every command"] -->|"afterwards"| CHK["Source/ compared with the vault<br/>and restored if anything changed"]
```

### Clarify first, plan, then build

```mermaid
stateDiagram-v2
    [*] --> Questions: message with Clarify first
    Questions --> Answers: Copilot asks (at most 5)
    Questions --> Planning: no questions needed
    Answers --> Planning: you answer, or skip
    Planning --> Approval: plan (read-only turn)
    Approval --> Planning: change the plan
    Approval --> Building: approve and build
    Building --> Done: done, checks passed
    Building --> Building: syntax or verify failure goes back to Copilot
    Done --> [*]
    note right of Approval
        Every step is written to .streamhub/PLAN.md:
        questions, answers, each plan version,
        changes asked for, approval, result
    end note
```

---

## Project folders

StreamHub gives Copilot the same folder rules with every coding or project task (`prompts/rules/folders.md`), and uses them itself:

| Folder | What goes there | Written by |
|---|---|---|
| `src/` | The project's own source code, for new projects. Files a tool needs at the root (`index.html`, `package.json`, `README.md`, `AGENTS.md`) stay at the root; an existing project keeps its layout unless you ask to move it | Copilot |
| `Scripts/` | Helper scripts: setup, checks, data conversion, one-off tools | Copilot |
| `Runbooks/` | Everything that gets data from Microsoft 365 or Work IQ: runbooks (checked JSON and text answers) and chains | You, Copilot |
| `Runbooks/Exports/` | The data they produce (runbook JSON, fetch answers) | StreamHub |
| `Logs/` | Log files the project's own scripts write (StreamHub's own log stays in `%LOCALAPPDATA%\StreamHub`) | The project's scripts |
| `Source/` | Your source data, read-only | You |
| `.streamhub/` | StreamHub's own records, which are not part of the project's code: `Evidence/`, `Reviews/`, `History/` (earlier versions of runbook and fetch data), `PLAN.md`, schedules, issues, the import index. Copilot's writes there are refused and Copilot's file list leaves it out; the Files tree shows it (closed at first, with a cog icon), and the chat (*Open* next to *Task report saved*), the plan cards and the Code review section open its files too | StreamHub |
| `tests/`, `docs/`, `data/` | Tests; documentation; data files the code reads (conventional code folders keep their lowercase names, like `src/`, because tools expect them) | Copilot |
| `dist/`, `build/`, `out/`, `node_modules/` | Generated by builds and package managers: never edited by hand | Build tools |

Web projects also get the usual web folders (unless the project already uses others): `public/` for files served as they are (favicon, `robots.txt`, images linked by URL), `src/components/`, `src/pages/` (pages or routes), `src/styles/`, `src/assets/` (images and fonts the code imports), `src/lib/` (shared helpers) and `src/data/`. A plain site without a build step keeps `index.html` at the root with `css/`, `js/` and `images/` next to it.

Projects from before v0.1.50 are moved once when they open: `fetch/*.prompt.md` and `runbooks/` to `Runbooks/`, fetch answers and `exports/` to `Runbooks/Exports/`, `exports/history/` to `.streamhub/History/`, and runbook `output:` lines are updated. Since v0.1.60 StreamHub's own records move into `.streamhub/` too (`evidence/` to `.streamhub/Evidence/`, `reviews/` to `.streamhub/Reviews/`, `History/` to `.streamhub/History/`, `PLAN.md` to `.streamhub/PLAN.md`; only files StreamHub made, so a project's own `evidence/` or `reviews/` files stay), and StreamHub's folders get a capital first letter (`Source/`, `Scripts/`, `Logs/`, `Work/`). Nothing is overwritten: a clash keeps both files.

**The project's code follows the move.** Right after it, StreamHub looks for paths in the project's own files (pages, scripts, styles, code, JSON, YAML, Markdown and other text files) and rewrites every path that points into a moved file or folder: `<script src="scripts/app.js">` becomes `Scripts/app.js`, `fetch('../exports/meetings.json')` becomes `../Runbooks/Exports/meetings.json`, and `Import-Csv source\data.csv` becomes `Source\data.csv`. Each path is resolved the way the code would (from the file's folder, or from the project folder for scripts), and its style is kept (`./`, `../`, a leading `/`, backslashes). A case-only rename matters too: Windows ignores it, but a web server, Git or another system does not. Web addresses, `Source/` itself and StreamHub's own records are left alone. The chat lists the files that changed; their earlier versions are kept in StreamHub's local data folder (`relink-<time>` in the project's state folder), not as an Undo step, because undoing only the links would break them again. The import index is rebuilt afterwards, so imports and hooks point at the new places too.

### Imports and hooks

StreamHub keeps an index of which project file uses which, and on which line (`.streamhub\imports.json`):
- **Imports:** JavaScript/TypeScript imports, HTML `<script>`/`<link>` tags, CSS `@import`, Python imports, and PowerShell `Import-Module` and dot-sourcing.
- **Hooks:** element ids used from scripts, functions called from inline handlers such as `onclick="save()"`, and custom `useX` hooks.

The index catches up at the start of every task, and the changed files are indexed again after every round, so the line numbers follow the edits. When Copilot reads a file, it also gets "Used by" with file and line. When a round deletes or moves a file that is still imported, or removes an id, function or hook that other files use, StreamHub names each affected line and asks Copilot to fix it in the next round.

### Pages opened from disk

Edge and Chrome block some things on a page opened straight from disk (`file://`): `fetch()` of local files, importing JSON, and `<script type="module">`. In a project without a build tool or web server (no `package.json`, bundler config or server script), StreamHub reports each of these after a change, together with the replacement: a `.js` file that sets a global (`window.expensesData = ...;`), plus the `<script src>` tag to add to the page that uses it. Copilot is given the same rule up front.

**Data copies follow their JSON.** A `.js` file that only wraps JSON data (`window.calendarData = {...};`, or `const`/`var`) and has a JSON file of the same name in the project is a data copy; the JSON is the one source. Whenever the JSON changes (after a task, a runbook or chain run, when the project opens, or at Re-index), StreamHub rewrites the copy from it, with a first line `// Generated from data/calendar-data.json by the helper program. Do not edit...`. A rewrite is a change set (Undo takes it back), and the chat says when a copy differed from its JSON. Copilot's edits to a copy are refused with "change the JSON instead", code review skips copies, and a copy whose JSON is missing or invalid is left alone and reported. JS files with any other code are never touched. So a wrong value is fixed where it comes from: in the JSON, or in the runbook or script that writes it. Each rewrite shows in the chat as a Write card "by StreamHub" with its diff, like Copilot's own changes. Turn it off under Settings > Changes and commands > *Data copies follow their JSON*.

**Data files ready for Copilot.** CSV, TSV and Excel files in a project (and JSON files in `Source/`) are converted by StreamHub to `data/NAME.json` before Copilot starts, with typed values: numbers (also with decimal commas), true/false, dates as `yyyy-MM-dd`, empty cells as null; codes like `007` stay text. Each also gets `data/NAME.js` (`window.NAMEData`) for a web app to load with a script tag, and the project gets `data/data-tools.js` with helpers for filtering, totals, grouping and dates. Copilot is told each file's columns and builds on these, instead of writing its own parser. A changed source is converted again; a converted file someone edited is left alone. Turn it off under Settings > Changes and commands > *Prepare data files for Copilot*. For files a person picks in the finished app, the UI kit has file readers (`kit-data.js`: CSV, Excel, JSON, Word, PowerPoint, and PDF through pdf.js).

## Where StreamHub keeps its data

| Location | Content |
|---|---|
| `OneDrive\StreamHub\<project>` | Web-app projects (your files; `Source/` = read-only source data) |
| `<project>\AGENTS.md` | Project notes sent to Copilot with each new chat; `verify:` line; "## Learned" notes |
| `<project>\.streamhub\PLAN.md` | Every decision of Clarify-first requests: questions, answers, plan versions, approval, result |
| `<project>\.streamhub\Evidence\` | Per task: what was asked, what changed, which checks passed |
| `<project>\.streamhub\Reviews\` | Code review reports (`.md`) and their findings (`.json`) |
| `<project>\.streamhub\schedules.json` | The project's schedules (what runs, when, last and next run); read at every start, and changes made outside the app (by hand, or synced by OneDrive) are picked up within a minute |
| `<project>\.streamhub\imports.json` | The import index: which file imports or uses which (ids, inline handlers, hooks), with line numbers |
| `<project>\.streamhub\issues.json` | The project's issue details: every problem found per file, with its status (open, fixing, gave up, ignored) |
| `<project>\Runbooks\` | Everything that gets data from Microsoft 365 / Work IQ: runbooks with checked JSON (`NAME.runbook.md`), runbooks with a text answer (`NAME.prompt.md`) and chains (`NAME.chain.md`) |
| `<project>\Runbooks\Exports\` | Their latest data: runbook JSON and fetch answers |
| `<project>\History\` | Earlier versions of that data (dated copies) |
| `%LOCALAPPDATA%\Programs\StreamHub` | The installed application |
| `%LOCALAPPDATA%\StreamHub\edge-profile` | The Edge profile StreamHub uses for Copilot (your sign-in) |
| `%LOCALAPPDATA%\StreamHub\projects\…` | Per project: undo backups, the source-data copy, the chat history (`chat-history.jsonl`), the log of earlier tasks (`progress.jsonl`) and the last test run (`test-baseline.json`); kept on this computer, not synced |
| `%LOCALAPPDATA%\StreamHub\logs` | Diagnostic logs (14 days) |
| `%LOCALAPPDATA%\StreamHub\replies` | Raw data of the last 30 Copilot replies (`saveReplyFrames`) |
| `%LOCALAPPDATA%\StreamHub\session-token.txt` | Token that protects the local web API |
| `%LOCALAPPDATA%\StreamHub\issue-index.json` | The app-wide issue index: one summary per project, imported from each project's `.streamhub\issues.json` |
| `%LOCALAPPDATA%\StreamHub\ui-hints.json` | One-time hints already shown (such as how to use Edge's Split screen), so they do not come back |
| `%LOCALAPPDATA%\StreamHub\queue.json`, `queue-pause.json` | The queue and the daily-limit pause, kept across restarts |

---

How long generated items are kept is set in **Settings > Retention**: earlier versions in `.streamhub/History/`, evidence, code review reports, charts saved from agent answers (per runbook, fetch prompt or agent; only files named `NAME-chart-<date>-<time>.png`, never other exports), undo change sets and chat history, each with a number to keep and a number of days (0 = no limit). StreamHub cleans up when a project opens, after each task and, for undo and chat history of all projects, at every start. It never removes `Source/`, `Logs/` or other project files.

## Tech stack

| Part | Built with |
|---|---|
| Runtime on the target PC | What ships with Windows only: **Windows PowerShell 5.1** on **.NET Framework 4.x** (`HttpListener` for the web server, `ClientWebSocket` for Edge), and **Microsoft Edge**. No installs, no admin rights |
| The model | **Microsoft 365 Copilot Chat** in Edge, with your own sign-in. StreamHub has no language model of its own |
| Driving Copilot | The **Chrome DevTools Protocol** (Edge's remote debugging port), with a separate Edge profile: typing into the page, clicking Send, reading the reply stream (SignalR WebSocket frames) and the page's own state |
| Backend | PowerShell modules (`lib/*.psm1`): bridge, agent loop, executor, file checks, issues, imports, schedules, runbooks, review, web server and JSON API |
| MCP server | `mcp/streamhub-mcp.ps1`, JSON-RPC over stdio in Windows PowerShell |
| Web interface | **React 19** and **TypeScript**, built with **Vite**; **Tailwind CSS 4**; **Kokonut UI** components with **Motion** and **lucide-react** icons. File views use **react-markdown**, **highlight.js** (code), **KaTeX** (math) and **Mermaid** (diagrams). Prebuilt into `ui/`, so the target PC needs no Node |
| UI kit for projects | Kept in one central catalogue beside the projects (`OneDrive\StreamHub\.streamhub\ui-kit\`, shared by every project in that folder and read by Copilot as `shared/ui-kit/`; a project elsewhere gets its own `.streamhub/ui-kit/`), with only what its pages use in `styles/kit/`. Every control and content element has a kit form (fields of every type, radios and check boxes, lists, trees, popovers, confirm and alert boxes, code, captions, status dots), so a page never falls back to the browser's own look. The same `.streamhub` folder beside the projects holds what every project shares: an `AGENTS.md` with instructions for all of them, `Runbooks/` and `Scripts/` that any project can run, and a `data/data-tools.js` of your own; a kit file you change there stays yours through updates and reaches every project whose copy was still the kit's. Any kit file that is a version a StreamHub release shipped counts as StreamHub's and is brought up to date when a project opens, so an update never leaves the catalogue on an older kit. Parts: parts adapted from **kokonutui** (MIT), chart design from **bklit-ui** (MIT), **Lucide** icons (ISC), and **pdf.js** 3.11 by Mozilla (Apache 2.0) for reading PDF files in a page; each with its licence in the kit |
| Storage | Projects in **OneDrive** (`OneDrive\StreamHub`); StreamHub's own data (undo backups, queue, chat history, logs) in `%LOCALAPPDATA%\StreamHub`, never synced |
| Tests | **Pester 3.4** (ships with Windows) for the backend; **Vitest** for the interface |
| Build and release | Node and npm on a development PC only (to build `ui/`); `tools\build-release.ps1` with Git and the **GitHub CLI** (`gh`) for tags and releases |

## Development

- Backend: `lib/*.psm1` (Cdp, CopilotBridge, Workspace, Protocol, Executor, Agent, Server, Config, Log, Prompts, Fetch, Runbook, Schedule, Review, PlanFile, AppWindow) and `mcp/streamhub-mcp.ps1`; the diagrams in [How it works](#how-it-works) show how they connect. The running web app keeps modules in memory: restart it after backend changes.
- Interface: React + Vite + Tailwind with Kokonut UI components (adapted in `ui-src/src/components/kokonutui`); `npm run build` in `ui-src` writes the committed `ui/` folder.
- Tests: `powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Pester .\tests"` (Pester 3.4, ships with Windows; run under Windows PowerShell 5.1).
- Release: `tools\build-release.ps1 -Version vX.Y.Z [-NotesFile NOTES.md]` builds `dist\StreamHub-vX.Y.Z.zip`, tags the current commit `vX.Y.Z` (locally and on GitHub) and publishes the GitHub Release with the zip and its `SHA256SUMS`. Every version has its tag and its release; `-NoPublish` only builds the zip.
- Contributor notes, PowerShell 5.1 pitfalls and Copilot quirks: [AGENTS.md](AGENTS.md).
