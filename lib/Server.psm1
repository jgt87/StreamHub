# Local web server: serves the built UI from ui\ and a small JSON API for it.
# Bound to localhost only; every API call must carry the per-session token that is
# injected into index.html, so other web pages cannot drive StreamHub.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AppPaths.psm1')   # Get-AppDataDir: the data folder (also under its old name until moved)
foreach ($m in 'Log', 'Config', 'Cdp', 'Workspace', 'Executor', 'Prompts', 'Agent', 'Fetch', 'Runbook', 'Schedule', 'Review', 'AppWindow', 'PlanFile', 'Issues', 'Layout', 'Sso', 'Retention', 'Imports', 'Chain', 'Relink', 'EdgeCache', 'Hooks', 'ToolInstall', 'CheckPolicy', 'Packages', 'TestRunner', 'RunWindow', 'ProjectSetup', 'SharePointPage', 'SessionReport', 'TestRuns', 'SharePointLink', 'FileIntake', 'SqlServer', 'Progress', 'WorkStatus', 'DataProfile', 'RunbookFromChat', 'KitTheme', 'Download', 'PptxLayoutMatch', 'PptxRetheme', 'PptxDeck', 'SyncedFiles', 'GraphAuth', 'CopilotApi') { Import-Module (Join-Path $PSScriptRoot "$m.psm1") }

$script:Mime = @{
    '.html' = 'text/html; charset=utf-8'; '.js' = 'text/javascript; charset=utf-8'; '.css' = 'text/css; charset=utf-8'
    '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.ico' = 'image/x-icon'; '.json' = 'application/json'
    '.woff2' = 'font/woff2'; '.woff' = 'font/woff'
}

function Get-QueueView($State, [int]$Max = 40) {
    <# The queue for the app, newest first, as plain objects. #>
    $list = @($State.Queue)
    [array]::Reverse($list)
    foreach ($e in ($list | Select-Object -First $Max)) {
        [pscustomobject]@{ id = $e.id; kind = $e.kind; title = $e.title; source = $e.source; status = $e.status; project = $e.project; projectRoot = $e.projectRoot
            created = $e.created; started = $e.started; finished = $e.finished; messages = [int]$e.messages; summary = $e.summary; error = $e.error
            errId = $e.errId; resultPath = $e.resultPath; changed = @($e.changed | Where-Object { $_ }); jobId = $e.jobId; note = $e.note }
    }
}

function Get-ScheduleView($State) {
    <# Schedules for the app, soonest first; finished one-time schedules last. #>
    $list = foreach ($s in @($State.Schedules)) {
        [pscustomobject]@{ id = $s.id; title = $s.title; kind = $s.kind; name = $s.name; text = "$($s.text)"; repeat = $s.repeat; times = @(Get-ScheduleTimes $s); at = $s.at; days = @($s.days)
            when = (Format-ScheduleWhen $s); enabled = [bool]$s.enabled; nextRun = $s.nextRun; lastRun = $s.lastRun; lastQueueId = $s.lastQueueId
            project = $(if ($s.projectRoot) { Split-Path $s.projectRoot -Leaf } else { $null }); projectRoot = $s.projectRoot }
    }
    @($list | Sort-Object @{ Expression = { if ($_.enabled -and $_.nextRun) { 0 } else { 1 } } }, @{ Expression = { "$($_.nextRun)" } })
}

function ConvertTo-PlainHashtable($Object) {
    $h = @{}
    foreach ($p in $Object.PSObject.Properties) { $h[$p.Name] = $p.Value }
    $h
}

function Get-JobView($State, $Job) {
    $view = @{}
    foreach ($k in @($Job.Keys)) { $view[$k] = $Job[$k] }
    $view
}

$script:LocationCache = @{}
function Get-ProjectLocation([string]$ProjectRoot) {
    <# The folders the project sits in, for the side panel: OneDrive, StreamHub, <project>. Cached:
       the snapshot is built several times a second. #>
    if (-not $script:LocationCache.ContainsKey($ProjectRoot)) {
        $loc = try { Get-OneDriveLocation $ProjectRoot } catch { $null }
        $script:LocationCache[$ProjectRoot] = if ($loc) { @($loc.Display -split ' > ') } else { @($ProjectRoot.TrimEnd('\').Split('\') | Select-Object -Last 3) }
    }
    $script:LocationCache[$ProjectRoot]
}
function Send-Response($Ctx, [int]$Status, [string]$ContentType, [byte[]]$Bytes) {
    $res = $Ctx.Response
    $res.StatusCode = $Status
    $res.ContentType = $ContentType
    $res.Headers['Cache-Control'] = 'no-store'
    $res.ContentLength64 = $Bytes.Length
    $res.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $res.Close()
}

function Test-PageOrigin($Ctx, $State) {
    <# The request comes from the StreamHub page itself (the Origin a browser sets and no page can
       forge). What changes settings or the mode, installs tools, opens links in the work browser,
       undoes work or clears history is for the person at the app, not for another program that
       holds the token (an MCP client, a preview page). #>
    "$($Ctx.Request.Headers['Origin'])" -eq "http://localhost:$($State.Config.port)"
}

function Send-Json($Ctx, $Object, [int]$Status = 200) {
    $json = ConvertTo-Json -InputObject $Object -Depth 10 -Compress
    Send-Response $Ctx $Status 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($json))
}

function Read-JsonBody($Ctx) {
    $reader = New-Object IO.StreamReader($Ctx.Request.InputStream, [Text.Encoding]::UTF8)
    $body = $reader.ReadToEnd()
    if ($body) { $body | ConvertFrom-Json } else { [pscustomobject]@{} }
}

function Get-AppInEdge($State) {
    <# Whether the app is a tab in StreamHub's Edge; asked at most every 30 seconds. #>
    if ($script:AppInEdgeAt -and ((Get-Date) - $script:AppInEdgeAt).TotalSeconds -lt 30) { return $script:AppInEdge }
    $script:AppInEdge = Test-AppTabInEdge ([int]$State.Config.port) ([int]$State.Config.cdpPort)
    $script:AppInEdgeAt = Get-Date
    $script:AppInEdge
}

function Sync-LogLevel($State) {
    <# The level the person chose lives in the shared $State; each server thread has its own copy of
       the log module, so the one that answers a request takes it over here. Returns the level. #>
    $want = "$($State.LogLevel)"
    if ($want -and $want -ne (Get-CCBLogLevel)) { Set-CCBLogLevel $want }
    Get-CCBLogLevel
}

function Test-ClientGone($Exception) {
    <# Whether an error only says the browser closed the connection before the answer was written
       (HttpListener: network name no longer available 64, connection aborted 1229, operation
       aborted 995, or the same words in the message). #>
    for ($e = $Exception; $e; $e = $e.InnerException) {
        if ($e -is [System.Net.HttpListenerException] -and $e.ErrorCode -in 64, 995, 1229, 10053, 10054) { return $true }
        if ("$($e.Message)" -match '(?i)network name is no longer available|connection was aborted|forcibly closed by the remote host|I/O operation has been aborted') { return $true }
    }
    $false
}

function Get-StateSnapshot($State) {
    @{
        project = $(if ($State.ProjectRoot) { @{ name = (Split-Path $State.ProjectRoot -Leaf); path = $State.ProjectRoot; location = @(Get-ProjectLocation $State.ProjectRoot) } } else { $null })
        mode = $State.Mode; busy = $State.Busy; progress = $State.Progress
        copilot = $State.Copilot; copilotMessage = $State.CopilotMessage
        # After a failed connect: when the idle worker tries again ('' when it stopped trying by itself).
        copilotRetryAt = $(if ($State.Copilot -eq 'error' -and $State.NextConnectAttempt) { ([datetime]$State.NextConnectAttempt).ToString('o') } else { '' })
        throttle = $State.Throttle; credits = $State.Credits; todos = @($State.Todos)
        promptLimit = $State.Config.promptCharBudget
        logLevel = (Sync-LogLevel $State)   # the shared level, not this thread's copy: the menu steps from it
        version = [string]$State.Version
        instance = [string]$State.Instance   # changes when the app was restarted: the page starts its events over
        queue = @(Get-QueueView $State 40)
        responseMode = [string]$State.ResponseMode
        responseModeActual = $State.ResponseModeActual
        responseOptions = @($State.ResponseOptions)   # what Copilot's picker offers here (read weekly)
        responseOptionsRead = [string]$State.ResponseOptionsRead
        verify = $(if ($State.ProjectRoot) { Get-ProjectVerify $State.ProjectRoot } else { $null })
        schedules = @(Get-ScheduleView $State)
        pausedUntil = $State.PausedUntil
        release = $(if ($State.Build) { [string]$State.Build.version } else { [string]$State.Version })
        commit = $(if ($State.Build) { [string]$State.Build.commit } else { '' })
        workIq = $State.WorkIq; workIqActual = $State.WorkIqActual
        workIqAvailable = [bool](Get-StreamHubConfig selectors $State.AppRoot).workIq.toggle
        # A chat Copilot was left running in at the time cap (Read the answer); the address stays here.
        pendingChat = $(if ($State.PendingChat) { @{ since = [string]$State.PendingChat.since } } else { $null })
        activity = (Get-ActivityView $State)
        work = (Get-WorkView $State)   # the waiting card: phase, timers, counts, last steps (WorkStatus)
        look = [bool]($State.Busy -and $State.VisualTurn)   # a turn about how something looks: the indicator's art lines
        installProblem = [string]$State.InstallProblem   # files missing or different from the release (streamhub.ps1)
        runLive = $State.RunLive   # the command running now: its last output lines (New-RunWatch)
        runWindows = @(Update-RunWindows $State)   # commands the person opened in a console window
        appWindow = [string]$State.Config.appWindow   # where the app opened (the Split screen hint is for copilot-tab)
        appInEdge = (Get-AppInEdge $State)   # links then open through Edge (Split screen sends them to the other pane)
        hints = (Get-UiHints $State)
        previewBase = "/preview/$($State.PreviewToken)/"   # images in Markdown files (read-only project files)
        issueStamp = $(if ($State.ProjectRoot) { $t = [IO.File]::GetLastWriteTimeUtc((Get-IssueIndexPath $State.ProjectRoot)); if ($t.Year -gt 1601) { $t.Ticks.ToString() } else { '' } } else { '' })   # one call: the file may be replaced in between (1601 = not there)
    }
}

function Get-UiHintsFile { Get-AppDataPath 'ui-hints.json' }   # at call time: the data folder can move at start

function Get-UiHints($State) {
    <# One-time hints already shown (e.g. splitView), kept in the data folder so they stay shown
       after a restart, an update or cleared browser data. Read once, then kept in $State. #>
    if ($null -eq $State.Hints) {
        $h = @{}
        $file = Get-UiHintsFile
        if (Test-Path -LiteralPath $file) {
            try { foreach ($p in @(([IO.File]::ReadAllText($file) | ConvertFrom-Json).PSObject.Properties)) { $h[$p.Name] = "$($p.Value)" } } catch { }
        }
        $State.Hints = $h
    }
    $State.Hints
}

function Set-UiHintShown($State, [string]$Name) {
    if ($Name -notmatch '^[A-Za-z][\w-]{0,40}$') { throw 'Unknown hint.' }
    $h = Get-UiHints $State
    $h[$Name] = (Get-Date).ToString('s')
    $file = Get-UiHintsFile
    $null = New-Item -ItemType Directory -Force -Path (Split-Path $file)
    Write-AtomicText $file (ConvertTo-Json -InputObject $h -Compress) (New-Object Text.UTF8Encoding($false))
}

function Get-WorkerStopReason($Worker) {
    <# Why the worker's runspace ended: its terminating error, else its last error record. #>
    $r = $null
    try { $r = $Worker.InvocationStateInfo.Reason } catch { }
    if ($r) { return "$($r.Message)" }
    $last = try { @($Worker.Streams.Error) | Select-Object -Last 1 } catch { $null }
    if ($last) { return "$($last.Exception.Message)" }
    'it ended without an error message'
}

function Update-RunWindows($State) {
    <# Commands opened in a console window (Open in a window): a finished or closed one gets its
       result on the run card (once), Source/ is put back like after any command, and the ones still
       running are returned for the app (id, elapsed seconds). #>
    if (-not $State.RunWindows) { return @() }
    foreach ($id in @($State.RunWindows.Keys)) {
        $w = $State.RunWindows[$id]
        $st = Get-RunWindowStatus $w
        if ($st.state -eq 'running') { continue }
        $State.RunWindows.Remove($id)
        $code = $st.exitCode
        $ok = ($st.state -eq 'finished' -and $code -eq 0)
        $summary = if ($st.state -eq 'finished') { "finished in the window: exit code $code" } else { 'the window was closed before the command finished' }
        Add-AgentEvent $State 'action-result' @{ id = $id; ok = $ok; status = $(if ($ok) { 'ok' } else { 'failed' }); summary = $summary
            output = "$summary`nThe output stayed in the console window; StreamHub did not read it. To give it to Copilot, copy it from the window into a message. Changes this command made are not in Undo." }
        if ($w.root) { try { $fixed = @(Restore-SourceData $w.root); if ($fixed.Count) { Add-AgentEvent $State 'status' @{ text = "Source/ and protected files are read-only; StreamHub put back what the command in the window changed: $($fixed -join ', ')" } } } catch { Write-CCBLogError server 'restore after window' $_ } }
        Remove-RunWindowFiles $w
        Write-CCBLog info server "Command window $id ended: $summary"
    }
    @($State.RunWindows.Values | ForEach-Object { @{ id = $_.id; elapsed = [int]((Get-Date) - $_.started).TotalSeconds } })
}

function Get-ActivityView($State) {
    <# What StreamHub itself is busy with (indexing, scanning for issues), shown like "waiting for
       Copilot". The worker's step comes first; else the background index run. #>
    $view = $null
    foreach ($a in $State.Activity, $State.Indexing) {
        if ($a -and $a.label -and -not $view) {
            $bg = [bool]($a -eq $State.Indexing)
            $view = @{ label = [string]$a.label; kind = $(if ($bg) { 'index' } else { [string]$a.kind }); done = [int]$a.done; total = [int]$a.total; current = [string]$a.current; background = $bg }
        }
    }
    $view
}

function Invoke-ReviewApi($Ctx, $State, [string]$Op) {
    <# POST /api/reviews/get|fix|ignore: one saved code review, ignoring findings, or queuing fixes. #>
    $b = Read-JsonBody $Ctx
    if ("$($b.id)" -notmatch '^review-[\d-]+$') { throw "Unknown review '$($b.id)'" }
    $jsonPath = Resolve-ProjectPath $State.ProjectRoot (Get-LayoutPath Reviews "$($b.id).json")
    if (-not (Test-Path -LiteralPath $jsonPath)) { throw "Unknown review '$($b.id)'" }
    $rv = [IO.File]::ReadAllText($jsonPath) | ConvertFrom-Json
    if ($Op -eq 'get') { return Send-Json $Ctx @{ review = $rv } }
    $ids = @($b.ids | ForEach-Object { "$_" })
    if ($Op -eq 'ignore') {
        # Not a real problem: hidden here, and a later review leaves the same line out.
        foreach ($f in @($rv.findings | Where-Object { $ids -contains $_.id })) {
            Set-IgnoredFinding $State.ProjectRoot "$($f.file)" "$($f.title)" "$($f.quote)" -Undo:([bool]$b.undo)
            $f | Add-Member -NotePropertyName ignored -NotePropertyValue (-not $b.undo) -Force
        }
        [IO.File]::WriteAllText($jsonPath, (ConvertTo-Json -InputObject $rv -Depth 6), (New-Object Text.UTF8Encoding($false)))
        return Send-Json $Ctx @{ ok = $true }
    }
    $picked = @($rv.findings | Where-Object { $ids -contains $_.id -and -not $_.ignored } | ForEach-Object { ConvertTo-PlainHashtable $_ })
    if (-not $picked.Count) { throw 'Pick at least one finding to fix' }
    $queued = 0
    foreach ($t in @(New-ReviewFixTasks $picked)) {
        $e = Submit-AgentTask $State @{ kind = 'chat'; text = $t.text } 'user' $t.title
        foreach ($f in @($rv.findings | Where-Object { $t.ids -contains $_.id })) { $f | Add-Member -NotePropertyName fixQueueId -NotePropertyValue $e.id -Force }
        $queued++
    }
    [IO.File]::WriteAllText($jsonPath, (ConvertTo-Json -InputObject $rv -Depth 6), (New-Object Text.UTF8Encoding($false)))
    Write-CCBLog info server "Review $($b.id): $($picked.Count) finding(s) queued for fixing in $queued task(s)"
    return Send-Json $Ctx @{ ok = $true; tasks = $queued }
}

function Invoke-JobsApi($Ctx, $State) {
    <# POST /api/jobs: tasks from other programs (the MCP server), queued like everything else and
       visible in the app. #>
    $b = Read-JsonBody $Ctx
    $source = if ($b.source) { [string]$b.source } else { 'api' }
    $id = 'job-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $job = [hashtable]::Synchronized(@{ id = $id; kind = [string]$b.kind; status = 'queued'; created = (Get-Date).ToString('s'); queuedSeq = $State.Seq })
    if ($null -ne $b.workIq) { $State.WorkIq = $(if ([bool]$b.workIq) { 'on' } else { 'off' }); $State.WorkIqWarned = $false }
    $deep = [bool]$b.thinkDeeper
    $task = switch ([string]$b.kind) {
        'ask' {
            if (-not "$($b.text)".Trim()) { throw 'text is required' }
            @{ kind = 'ask'; jobId = $id; text = [string]$b.text; newChat = [bool]$b.newChat; source = $source; responseMode = $(if ($deep) { 'deep' } else { $null }) }
        }
        'task' {
            $p = [string]$b.projectPath
            if (-not $p -or -not (Test-RootedPath $p)) { throw 'projectPath must be an absolute folder path' }
            if (-not "$($b.text)".Trim()) { throw 'text is required' }
            $mode = if ($b.mode) { [string]$b.mode } else { 'auto' }
            if (@('auto', 'plan', 'ask') -notcontains $mode) { throw 'mode must be auto, plan or ask' }
            $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
            if (-not (Test-Path -LiteralPath $full)) { $null = New-Item -ItemType Directory -Path $full }
            $job.project = $full; $job.mode = $mode; $job.allowCommands = [bool]$b.allowCommands; $job.task = [string]$b.text
            @{ kind = 'chat'; jobId = $id; text = [string]$b.text; projectRoot = $full; newChat = [bool]$b.newChat; mode = $mode; noCommands = (-not [bool]$b.allowCommands); source = $source; reviewByCaller = (-not [bool]$b.copilotReview); responseMode = $(if ($deep) { 'deep' } else { $null }) }
        }
        'undo' {
            $p = [string]$b.projectPath
            if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Container)) { throw 'projectPath must be an existing folder' }
            @{ kind = 'undo'; jobId = $id; projectRoot = [IO.Path]::GetFullPath($p).TrimEnd('\'); source = $source }
        }
        'newchat' { @{ kind = 'newchat'; jobId = $id; source = $source } }
        'review' {
            $p = [string]$b.projectPath
            if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Container)) { throw 'projectPath must be an existing folder' }
            $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
            $job.project = $full
            @{ kind = 'review'; jobId = $id; projectRoot = $full; scope = $(if (@($b.paths | Where-Object { $_ }).Count) { 'paths' } else { 'all' }); paths = @($b.paths | Where-Object { $_ }); focus = @($b.focus | Where-Object { $_ }); reviewId = 'review-' + (Get-Date).ToString('yyyyMMdd-HHmmss'); source = $source }
        }
        default { throw "Unknown job kind '$($b.kind)'" }
    }
    $State.Jobs[$id] = $job
    $entry = Submit-AgentTask $State $task $source
    return Send-Json $Ctx @{ ok = $true; job = (Get-JobView $State $job); queueId = $entry.id }
}

function Invoke-ProjectSetupApi($Ctx, $State) {
    <# POST /api/project-setup: the build form, a forgotten setup answer, or the live data file of
       the open project; only from the StreamHub page itself. #>
    if ($Ctx.Request.Headers['Origin'] -ne "http://localhost:$($State.Config.port)") { return Send-Json $Ctx @{ error = 'Only the StreamHub page can change the project setup.' } 403 }
    if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ error = 'Open a project first.' } 400 }
    $b = Read-JsonBody $Ctx
    $changes = @{ chosenBy = 'user' }
    if ($null -ne $b.build) {
        if ("$($b.build)" -notin 'single', 'modular', 'copilot', '') { return Send-Json $Ctx @{ error = 'Unknown build form.' } 400 }
        $changes.build = "$($b.build)"
    }
    # Forget one answered setup question: StreamHub asks it again when a request needs it.
    if ($null -ne $b.forget -and "$($b.forget)" -match '^[a-z0-9]+$') { $changes.answers = @{ "$($b.forget)" = '' } }
    if ($null -ne $b.liveSource) {
        $p = "$($b.liveSource)".Trim().Trim('"')
        if ($p) {
            $why = Test-LiveSourcePath $p $State.ProjectRoot
            if ($why) { return Send-Json $Ctx @{ error = "Not set: $why." } 400 }
            $changes.liveSource = [IO.Path]::GetFullPath($p)
        } else { $changes.liveSource = '' }
        $changes.liveStamp = ''
    }
    $null = Save-ProjectSetup $State.ProjectRoot $changes
    if ($changes.liveSource) {
        try { $null = Write-RefreshScript $State.ProjectRoot $State.AppRoot } catch { Write-CCBLogError server 'refresh script' $_ }
        $State.NextLiveCheck = $null   # the worker copies it in at its next idle moment
    }
    $s = Get-ProjectSetup $State.ProjectRoot
    return Send-Json $Ctx @{ ok = $true; setup = @{ build = $s.build; live = $(if ($s.liveSource) { @{ path = $s.liveSource; copy = (Get-LiveCopyRel $s.liveSource); found = $true } } else { $null }) } }
}

function Invoke-ChatApi($Ctx, $State) {
    <# POST /api/chat: a message from the message box (or an answer to a card under one), queued
       as a task; while Copilot is busy it waits in the queue. #>
    $b = Read-JsonBody $Ctx
    if (-not $b.text -or -not $b.text.Trim()) { throw 'Empty message' }
    $task = @{ kind = 'chat'; text = [string]$b.text }
    # A message to one of Copilot's agents (picked in the message box), or an answer to its plan.
    # Agent: Auto - a fixed rule on the words picks Researcher, Analyst or Copilot itself.
    $autoWhy = ''
    if ("$($b.agent)" -eq 'auto' -and -not $b.agentAnswer -and -not $b.planFirst -and -not $b.approve) {
        $pick = Get-AutoAgent ([string]$b.text)
        if ($pick.agent) { $b.agent = $pick.agent; $autoWhy = $pick.why }
    }
    if ("$($b.agent)" -in 'researcher', 'analyst') {
        $t = @{ kind = 'agent'; agent = [string]$b.agent; text = [string]$b.text; followUp = [bool]$b.agentAnswer; autoWhy = $autoWhy }
        $null = Submit-AgentTask $State $t 'user'
        return Send-Json $Ctx @{ ok = $true }
    }
    $title = ''
    # The request's section in PLAN.md, when this message belongs to a clarify-first flow.
    $planId = if ($b.planId -and (Test-PlanId ([string]$b.planId))) { [string]$b.planId } else { $null }
    if ($planId) { $task.planId = $planId }
    $planNote = {
        param($Heading, $Body, $Status)
        if (-not $planId -or -not $State.ProjectRoot) { return }
        try { Add-PlanSection $State.ProjectRoot $planId $Heading $Body $Status } catch { Write-CCBLogError server 'PLAN.md' $_ }
    }
    if ($b.asCoding) { $task.forceKind = 'coding' }
    # The card after an answer-only turn that refused Copilot's edits (event 'edits-refused'): send the
    # request again as a change, or apply the refused edits as written (the StreamHub page only).
    if ($b.asChange) { $task.forceKind = 'coding'; $task.intent = 'change'; $title = "As a change: $([string]$b.text)" }
    if ($b.replay -and $Ctx.Request.Headers['Origin'] -eq "http://localhost:$($State.Config.port)") {
        $task.forceKind = 'coding'; $task.intent = 'change'; $task.replay = [string]$b.replay; $task.shown = $true
        $title = "Apply Copilot's edits: $([string]$b.text)"
    }
    if ($b.noRunbook) { $task.noRunbook = $true }   # "Send to Copilot" on a runbook choice: no runbook check
    # The answer to the project setup card. Only the StreamHub page itself (its Origin) sets it:
    # a live data file outside the project is the person's choice, never another program's.
    if ($b.setup -and $Ctx.Request.Headers['Origin'] -eq "http://localhost:$($State.Config.port)") {
        $answers = @{}
        if ($b.setup.answers) { foreach ($p in @($b.setup.answers.PSObject.Properties)) { $answers[$p.Name] = [string]$p.Value } }
        $task.setup = @{ build = [string]$b.setup.build; liveSource = [string]$b.setup.liveSource; answers = $answers }
    }
    # An answer to a card under the message (setup, runbook choice): the message is in the chat already.
    if ($task.setup -or $task.noRunbook) { $task.shown = $true }
    if ($b.clarify) { $task.clarify = $true; $task.request = [string]$b.text }
    elseif ($b.planFirst) {
        # Plan first: read-only turn that ends with a plan to approve in the app.
        $task.planFirst = $true; $task.mode = 'plan'; $task.forceKind = 'coding'
        $task.request = if ($b.request) { [string]$b.request } else { [string]$b.text }
        # A plan first that starts here (the setup card's plan-first answer) gets its PLAN.md
        # section now, so the plan, its changes and the approval are recorded there.
        if (-not $planId -and $State.ProjectRoot) {
            try { $planId = New-PlanEntry $State.ProjectRoot $task.request; $task.planId = $planId } catch { Write-CCBLogError server 'PLAN.md' $_ }
        }
        $task.text = (Get-PromptPart $State.AppRoot 'plan-first') + "`n`n" + [string]$b.text
        $title = "Plan: $($task.request)"
        if (@($b.answers).Count) { & $planNote 'Your answers' (Format-PlanAnswers @($b.answers)) 'planning' }
        elseif ($b.skipped) { & $planNote 'Your answers' 'Skipped: Copilot plans with its own assumptions.' 'planning' }
        if ("$($b.feedback)".Trim()) { & $planNote 'Change requested' ([string]$b.feedback) 'planning' }
    }
    # Approve and build: the build itself, never a new big request to plan first (with or without
    # a PLAN.md section for it).
    if ($b.approve) { $task.planBuild = $true }
    if ($b.approve -and $planId) {
        & $planNote 'Approved' "Approved on $((Get-Date).ToString('yyyy-MM-dd HH:mm')); building started." 'building'
        $task.text += "`n`nEvery decision for this task (questions, answers, plan versions) is in .streamhub/PLAN.md, in the section marked plan:$planId. Read it (read .streamhub/PLAN.md) if you need it."
    }
    if ($b.approve) { Set-PlanBuildTask $State $task }   # building an approved plan: out of Plan only mode, and Copilot told so
    if ($b.thinkDeeper) { $task.responseMode = 'deep' }
    $entry = Submit-AgentTask $State $task 'user' $title
    return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
}

function Get-GraphView($State) {
    <# Settings > Copilot APIs: the sign-in status, what the app registration needs, and a device code
       sign-in in progress (each look polls it once when its interval has passed). #>
    $s = Get-GraphSettings $State.Config
    if ($State.GraphDevice) {
        try {
            if ((Step-GraphDeviceCode $s $State.GraphDevice) -eq 'done') {
                $State.GraphDevice = $null; $State.GraphNote = 'Signed in.'
                Write-CCBLog info server 'Copilot APIs: signed in (device code)'
                $State.Tasks.Enqueue(@{ kind = 'connect' })
            }
        } catch { $State.GraphDevice = $null; $State.GraphNote = "$($_.Exception.Message)" }
    }
    $d = $State.GraphDevice
    @{
        status = (Get-GraphStatus $s)
        registration = (Get-GraphRegistrationInfo $s)
        settings = @{ route = $s.route; retrieval = $s.retrieval; signInMethod = $s.signInMethod; timeZone = (Get-IanaTimeZone $s.timeZone) }
        device = $(if ($d) { @{ userCode = $d.userCode; verificationUri = $d.verificationUri; expiresAt = ([datetime]$d.expiresAt).ToString('o') } } else { $null })
        # Pending pages older than 10 minutes no longer count (the page stops asking).
        browserPending = [bool]($State.GraphSignIn -and ((Get-Date) - [datetime]$State.GraphSignIn.started).TotalMinutes -lt 10)
        consentPending = [bool]($State.GraphConsent -and ((Get-Date) - [datetime]$State.GraphConsent.started).TotalMinutes -lt 10)
        note = "$($State.GraphNote)"
    }
}

function Test-GraphConnection($State) {
    <# Test connection: a token (refreshed), then one small call per API in use. Returns @{ name; ok; text } per check. #>
    $s = Get-GraphSettings $State.Config
    $token = $null
    try { $token = Get-GraphAccessToken $s -ForceRefresh; $st = Get-GraphStatus $s; @{ name = 'Sign-in'; ok = $true; text = "Signed in as $($st.account)$(if (@($st.missing).Count) { "; not granted: $(@($st.missing) -join ', ')" })." } }
    catch { @{ name = 'Sign-in'; ok = $false; text = "$($_.Exception.Message)" }; return }
    if ($s.route -eq 'chat-api') {
        # Starting a conversation sends no message and costs no Copilot turn.
        try { $null = New-CopilotConversation $token; @{ name = 'Chat API'; ok = $true; text = 'A conversation could be started (licence and consent are in place).' } }
        catch { @{ name = 'Chat API'; ok = $false; text = "$($_.Exception.Message)" } }
    }
    if ($s.retrieval -eq 'on') {
        try { $hits = @(Invoke-CopilotRetrieval -Token $token -Request (ConvertTo-RetrievalRequest -Query 'What documents describe our organisation?' -Source sharepoint -Max 1)); @{ name = 'Retrieval API'; ok = $true; text = "A search answered ($($hits.Count) result)." } }
        catch { @{ name = 'Retrieval API'; ok = $false; text = "$($_.Exception.Message)" } }
    }
}

function Send-GraphCallback($Ctx, $State) {
    <# GET /auth/graph: Microsoft's return from the browser sign-in. The state must match the sign-in
       this server started (a page elsewhere cannot sign the person in to another app or account). #>
    $query = $Ctx.Request.Url.Query
    $c = $State.GraphConsent
    if ($c -and (Get-QueryState $query) -eq $c.state) {
        # The admin consent answer: nothing to exchange; the person signs in next.
        $State.GraphConsent = $null
        $r = Get-AuthCallbackResult $query $c.state
        $State.GraphNote = $(if ($r.error) { $r.error } elseif ($r.adminConsent) { 'Admin consent granted for the organisation: sign in now.' } else { 'The admin consent answer said nothing about consent.' })
        Write-CCBLog info server "Copilot APIs: admin consent $(if ($r.adminConsent) { 'granted' } else { 'not granted' })"
        $Ctx.Response.Headers['Content-Security-Policy'] = "default-src 'none'; style-src 'unsafe-inline'"
        return Send-Response $Ctx $(if ($r.error) { 400 } else { 200 }) 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes((Get-AuthCallbackPage $r)))
    }
    $p = $State.GraphSignIn
    $r = Get-AuthCallbackResult $query $(if ($p) { $p.state } else { '' })
    $account = ''
    if ($r.code) {
        $State.GraphSignIn = $null
        try {
            $cache = Complete-GraphAuthCode (Get-GraphSettings $State.Config) $r.code $p.verifier $p.redirect
            $account = "$($cache.account)"; $State.GraphNote = 'Signed in.'
            Write-CCBLog info server 'Copilot APIs: signed in (browser)'
            $State.Tasks.Enqueue(@{ kind = 'connect' })
        } catch { $r = @{ error = "$($_.Exception.Message)" } }
    }
    if ($r.error) { $State.GraphNote = $r.error; Write-CCBLog info server "Copilot APIs: sign-in not completed: $($r.error)" }
    $Ctx.Response.Headers['Content-Security-Policy'] = "default-src 'none'; style-src 'unsafe-inline'"
    Send-Response $Ctx $(if ($r.error) { 400 } else { 200 }) 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes((Get-AuthCallbackPage $r $account)))
}

function Invoke-ApiRequest($Ctx, $State) {
    $req = $Ctx.Request
    $path = $req.Url.AbsolutePath
    $method = $req.HttpMethod
    switch -Regex ("$method $path") {
        '^GET /api/poll$' {
            $after = [int]('0' + $req.QueryString['after'])
            return Send-Json $Ctx @{ events = @(Get-AgentEvents $State $after); state = (Get-StateSnapshot $State) }
        }
        '^GET /api/projects$' {
            # Each project with its size and type (file names and sizes only); ?quick=1 only names and
            # times, so the picker can look for folders added outside the app without walking every project.
            if ($req.QueryString['quick'] -eq '1') {
                return Send-Json $Ctx @{ root = (Get-ProjectsRoot $State.Config.projectsFolder); projects = @(Get-StreamHubProjects $State.Config.projectsFolder) }
            }
            $list = @(Get-StreamHubProjects $State.Config.projectsFolder | ForEach-Object {
                $pr = $_; $o = $null
                try { $o = Get-ProjectOverview $pr.path } catch { Write-CCBLogError server "project overview $($pr.name)" $_ }
                [pscustomobject]@{ name = $pr.name; path = $pr.path; modified = $pr.modified; overview = $o }
            })
            return Send-Json $Ctx @{ root = (Get-ProjectsRoot $State.Config.projectsFolder); projects = $list }
        }
        '^POST /api/projects$' {
            $b = Read-JsonBody $Ctx
            $path = New-StreamHubProject -Name $b.name -FolderName $State.Config.projectsFolder
            try { Set-Project $State $path } catch { $busy = Get-ProjectSwitchBusy $State $_ $path; if (-not $busy) { throw }; $busy.path = $path; return Send-Json $Ctx $busy }
            return Send-Json $Ctx @{ ok = $true; path = $path }
        }
        '^POST /api/project/open$' {
            $b = Read-JsonBody $Ctx
            if (-not (Test-Path -LiteralPath $b.path -PathType Container)) { throw "Folder not found: $($b.path)" }
            if (-not (Test-UnderOneDrive $b.path)) { throw 'Projects must be inside your OneDrive folder.' }
            $full = (Resolve-Path -LiteralPath $b.path).Path
            # Refused for now (a task runs, or the open project is still being made ready): an answer, not an error.
            try { Set-Project $State $full } catch { $busy = Get-ProjectSwitchBusy $State $_ $full; if (-not $busy) { throw }; return Send-Json $Ctx $busy }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/files$' {
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ files = @() } }
            # Line counts for the whole session, or only for the last change (setting fileChangeCounts).
            $since = [string]$State.SessionSince
            if ("$($State.Config.fileChangeCounts)" -eq 'last-change') {
                $since = Get-LastChangeStart $State.ProjectRoot ([string]$State.OpenedAt)
                $stats = Get-LastChangeStats $State.ProjectRoot $since   # every change of the last instruction added up
            } else { $stats = Get-SessionChangeStats $State.ProjectRoot $since }
            # The built app (dist/, build/, out/ at the top) shows in the tree, though Copilot's list leaves it out.
            $files = @(Get-ProjectFiles $State.ProjectRoot -BuiltApp | ForEach-Object {
                $s = $stats[$_.path]
                if ($s) { [pscustomobject]@{ path = $_.path; size = $_.size; added = $s.added; removed = $s.removed; created = [bool]$s.created } } else { $_ }
            })
            # StreamHub's own records (.streamhub/) show in the tree too, though Copilot's file list
            # leaves them out: issues, imports, schedules, task reports, reviews, earlier results, plans.
            $own = Join-Path $State.ProjectRoot '.streamhub'
            if (Test-Path -LiteralPath $own -PathType Container) {
                $base = $State.ProjectRoot.TrimEnd('\').Length + 1
                $files += @(Get-ChildItem -LiteralPath $own -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 2000 | ForEach-Object {
                    [pscustomobject]@{ path = $_.FullName.Substring($base).Replace('\', '/'); size = $_.Length; own = $true } })
            }
            return Send-Json $Ctx @{ files = $files }
        }
        '^GET /api/file$' {
            # A file for the viewer; one over 2 MB (a data copy) shows its first part with a note (Get-FileViewText).
            $full = Resolve-ProjectPath $State.ProjectRoot $req.QueryString['path']
            $v = Get-FileViewText $full
            return Send-Json $Ctx @{ path = $req.QueryString['path']; text = $v.text; truncated = $v.truncated; note = $v.note }
        }
        '^GET /api/file-web-url$' {
            # The file's https address in the OneDrive / SharePoint folder that syncs it (SyncedFiles),
            # for the viewer's Copy web address. Read only; the path stays inside the project.
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ url = $null; reason = 'No project is open.' } }
            $full = Resolve-ProjectPath $State.ProjectRoot ([string]$req.QueryString['path'])
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return Send-Json $Ctx @{ url = $null; reason = 'The file does not exist.' } }
            $url = $null
            try { $url = Get-SyncedWebUrl -Path $full } catch { Write-CCBLogError server 'file web address' $_ }
            if ($url) { return Send-Json $Ctx @{ url = $url } }
            return Send-Json $Ctx @{ url = $null; reason = 'The file is not in a folder OneDrive or SharePoint syncs.' }
        }
        '^GET /api/changeset/file$' {
            # History: one file of a change set, before and right after it (Get-ChangeSetFileDiff).
            if (-not $State.ProjectRoot) { throw 'No project is open' }
            return Send-Json $Ctx (Get-ChangeSetFileDiff $State.ProjectRoot ([string]$req.QueryString['id']) ([string]$req.QueryString['path']))
        }
        '^POST /api/open-link$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            # An external link as a real new tab in StreamHub's Edge (see Open-LinkInEdgeTab).
            $b = Read-JsonBody $Ctx
            $r = Open-LinkInEdgeTab ([string]$b.url) ([int]$State.Config.port) ([int]$State.Config.cdpPort) -PreviewPrefix "http://localhost:$([int]$State.Config.port)/preview/$($State.PreviewToken)/"
            return Send-Json $Ctx @{ ok = $true; opened = ($r -eq 'new-tab') }
        }
        '^POST /api/copilot/show$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            # The waiting card's Show Copilot: the Copilot tab to the front (only a tab switch).
            $sel = Get-StreamHubConfig selectors $State.AppRoot
            $hosts = @(@($sel.chatHosts) + (([uri]$sel.chatUrl).Host -replace '^www\.', '') | Where-Object { $_ } | ForEach-Object { "$_".ToLowerInvariant() })
            $r = try { Show-CopilotTab ([int]$State.Config.cdpPort) $hosts } catch { 'not-found' }
            return Send-Json $Ctx @{ ok = ($r -eq 'shown'); shown = ($r -eq 'shown') }
        }
        '^GET /api/queue$' { return Send-Json $Ctx @{ queue = @(Get-QueueView $State 100); pausedUntil = $State.PausedUntil } }
        '^POST /api/copilot-theme$' {
            # The app's theme (per browser): the worker gives the Copilot tab the same (Update-CopilotTheme).
            $b = Read-JsonBody $Ctx
            $v = [string]$b.theme
            if (@('light', 'dark', 'system') -notcontains $v) { throw 'theme must be light, dark or system' }
            $State.CopilotTheme = $v
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/response-mode$' {
            # Saved in harness.local.json like any setting: the StreamHub page only.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $v = [string]$b.value
            # pick:PATH = an entry read from Copilot's picker (Advanced reasoning, GPT > a model).
            if (@('leave', 'auto', 'quick', 'deep') -notcontains $v -and $v -notmatch '^pick:\S.{0,150}$') { throw 'value must be leave, auto, quick, deep or pick:<an option of the picker>' }
            $State.ResponseMode = $v
            $null = Set-StreamHubSetting 'responseMode' $v $State.AppRoot
            $State.Config.responseMode = $v
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/queue/resume$' { Resume-AgentQueue $State 'resumed by you'; return Send-Json $Ctx @{ ok = $true } }
        '^POST /api/reviews/estimate$' {
            $b = Read-JsonBody $Ctx
            $plan = Get-ReviewPlan $State ([string]$b.scope) @($b.paths)
            return Send-Json $Ctx @{ files = @($plan.files).Count; skipped = @($plan.skipped).Count; batches = $plan.batches; messages = $plan.messages; scopeText = $plan.scopeText }
        }
        '^POST /api/reviews/run$' {
            $b = Read-JsonBody $Ctx
            $plan = Get-ReviewPlan $State ([string]$b.scope) @($b.paths)
            if (-not @($plan.files).Count) { throw "Nothing to review in $($plan.scopeText): no code files found." }
            $rid = 'review-' + (Get-Date).ToString('yyyyMMdd-HHmmss')
            $task = @{ kind = 'review'; scope = [string]$b.scope; paths = @($b.paths | Where-Object { $_ }); focus = @($b.focus | Where-Object { $_ }); reviewId = $rid; projectRoot = $State.ProjectRoot }
            $entry = Submit-AgentTask $State $task 'user' "Code review ($($plan.scopeText), $(@($plan.files).Count) files, about $($plan.messages) Copilot messages)"
            return Send-Json $Ctx @{ ok = $true; id = $rid; queued = $entry.id }
        }
        '^GET /api/reviews$' {
            # An empty if-expression would become {} in JSON: assign the list explicitly.
            $list = @()
            if ($State.ProjectRoot) { $list = @(Get-Reviews $State.ProjectRoot) }
            return Send-Json $Ctx @{ reviews = $list }
        }
        '^POST /api/reviews/(get|fix|ignore)$' { return Invoke-ReviewApi $Ctx $State $Matches[1] }
        '^GET /api/schedules$' { return Send-Json $Ctx @{ schedules = @(Get-ScheduleView $State) } }
        '^POST /api/schedules$' {
            $b = Read-JsonBody $Ctx
            $spec = @{ kind = [string]$b.kind; text = [string]$b.text; name = [string]$b.name; title = [string]$b.title; repeat = [string]$b.repeat; times = @($b.times | Where-Object { $_ }); at = [string]$b.at; days = @($b.days) }
            $sch = New-AgentSchedule $State $spec
            return Send-Json $Ctx @{ ok = $true; id = $sch.id }
        }
        '^POST /api/schedules/edit$' {
            $b = Read-JsonBody $Ctx
            $spec = @{ kind = [string]$b.kind; text = [string]$b.text; name = [string]$b.name; title = [string]$b.title; repeat = [string]$b.repeat; times = @($b.times | Where-Object { $_ }); at = [string]$b.at; days = @($b.days) }
            $null = Update-AgentSchedule $State ([string]$b.id) $spec
            return Send-Json $Ctx @{ ok = $true; schedules = @(Get-ScheduleView $State) }
        }
        '^POST /api/schedules/(update|delete|run)$' {
            $op = $Matches[1]
            $b = Read-JsonBody $Ctx
            $sch = @($State.Schedules) | Where-Object { $_.id -eq [string]$b.id } | Select-Object -First 1
            if (-not $sch) { throw "Unknown schedule '$($b.id)'" }
            switch ($op) {
                'update' {
                    if ($null -ne $b.enabled) {
                        $sch.enabled = [bool]$b.enabled
                        # Turned back on: the next run counts from now (no catch-up of the paused time).
                        if ($sch.enabled) { $n = Get-NextRun $sch (Get-Date); $sch.nextRun = if ($n) { $n.ToString('s') } else { $null } }
                    }
                }
                'delete' { $State.Schedules.Remove($sch) }
                'run' { $e = Start-ScheduledItem $State $sch; $sch.lastQueueId = $e.id }
            }
            Save-Schedules $State
            Write-CCBLog info server "Schedule $($b.id) $op"
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/queue/cancel$' {
            $b = Read-JsonBody $Ctx
            $e = Get-QueueEntry $State ([string]$b.id)
            if (-not $e) { throw "Unknown queue entry '$($b.id)'" }
            if ($e.status -eq 'queued') { $e.status = 'cancelled'; $e.finished = (Get-Date).ToString('s') }
            elseif ($e.status -in 'running', 'awaiting') { $e.cancelRequested = $true; $State.Cancel = $true; if ($e.jobId -and $State.Jobs[$e.jobId]) { $State.Jobs[$e.jobId].cancelled = $true } }
            Write-CCBLog info server "Queue $($e.id) cancel requested ($($e.status))"
            Save-AgentQueue $State
            return Send-Json $Ctx @{ ok = $true; status = $e.status }
        }
        '^POST /api/jobs$' { return Invoke-JobsApi $Ctx $State }
        '^GET /api/jobs/(job-[0-9a-f]+)$' {
            $job = $State.Jobs[$Matches[1]]
            if (-not $job) { throw "Unknown job '$($Matches[1])'" }
            $from = if ($null -ne $job.startSeq) { [int]$job.startSeq } else { [int]$job.queuedSeq }
            $events = @(Get-AgentEvents $State $from)
            if ($null -ne $job.endSeq) { $events = @($events | Where-Object { $_.seq -le $job.endSeq }) }
            return Send-Json $Ctx @{ job = (Get-JobView $State $job); events = $events
                info = @{ workIq = $State.WorkIq; workIqActual = $State.WorkIqActual; throttle = $State.Throttle; credits = $State.Credits; seq = $State.Seq; pendingChat = $(if ($State.PendingChat) { [string]$State.PendingChat.since } else { $null }) } }
        }
        '^GET /api/runbooks$' {
            # @(if ...): an if expression would unroll a list of one into a single object.
            $list = @(if ($State.ProjectRoot) { Get-Runbooks $State.ProjectRoot })
            return Send-Json $Ctx @{ runbooks = $list; templates = @(Get-RunbookTemplates $State.AppRoot) }
        }
        '^POST /api/runbooks$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $item = New-RunbookFromTemplate $State.AppRoot $State.ProjectRoot ([string]$b.template) ([string]$b.name)
            Write-CCBLog info server "Runbook created: $($item.name) from $($b.template)"
            return Send-Json $Ctx @{ ok = $true; item = $item }
        }
        '^POST /api/runbooks/run$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $null = Submit-AgentTask $State @{ kind = 'runbook'; name = [string]$b.name } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/chains$' {
            $list = @(if ($State.ProjectRoot) { Get-Chains $State.ProjectRoot })
            return Send-Json $Ctx @{ chains = $list; scripts = @(if ($State.ProjectRoot) { Get-ProjectScripts $State.ProjectRoot }) }
        }
        '^POST /api/chains$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $item = New-ChainFile $State.AppRoot $State.ProjectRoot ([string]$b.name)
            return Send-Json $Ctx @{ ok = $true; item = $item }
        }
        '^POST /api/chains/steps$' {
            # Add a runbook or script step, remove one, or move one up or down (Automation tab).
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $item = Set-ChainSteps $State.ProjectRoot ([string]$b.name) ([string]$b.op) -Kind ([string]$b.kind) -Target ([string]$b.target) -ArgText ([string]$b.args) -Index $(if ($null -ne $b.index) { [int]$b.index } else { -1 })
            return Send-Json $Ctx @{ ok = $true; item = $item }
        }
        '^POST /api/chains/run$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $null = Submit-AgentTask $State @{ kind = 'chain'; name = [string]$b.name } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/checks/ignore$' {
            # A finding of the round's file check that is wrong for this code (the File check card):
            # on the ignore list (also in Code health > Issues) and in the false-alarm log.
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $path = "$($b.path)"; $text = "$($b.text)"
            if (-not $path -or -not $text) { throw 'Which finding?' }
            $line = if ($text -match '^\s*line (\d+):') { [int]$Matches[1] } else { 0 }
            $lineText = ''
            if ($line -gt 0) { try { $lineText = ((Read-TextFile (Resolve-ProjectPath $State.ProjectRoot $path)).Text.Replace("`r`n", "`n").Split("`n"))[$line - 1] } catch { } }
            $category = if ("$($b.source)" -in 'file', 'tool') { 'error' } else { 'check' }
            Set-IgnoredCheck $State.ProjectRoot $path $category $text $lineText -Undo:([bool]$b.undo)
            if (-not $b.undo) { Add-CheckDispute $State.ProjectRoot $path $text 'ignored in the chat' 'user' $lineText }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/tools$' {
            # Optional tools (Python, Node.js...) with what each install did; Settings > This computer.
            return Send-Json $Ctx @{ tools = @(Get-InstallableTools) }
        }
        '^POST /api/tools/install$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $name = "$($b.name)"
            if ($name -notin 'python', 'pytest', 'node', 'dotnet', 'git') { throw "Unknown tool '$name'." }
            $started = Start-ToolInstall $name $State.AppRoot
            return Send-Json $Ctx @{ ok = $true; started = $started }
        }
        '^GET /api/hooks$' {
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ exists = $false; hooks = @(); error = $null } }
            $h = Read-Hooks $State.ProjectRoot
            return Send-Json $Ctx @{ exists = $h.exists; error = $h.error; hooks = @($h.hooks); path = '.streamhub/hooks.json' }
        }
        '^POST /api/hooks/create$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $p = New-HooksFile $State.ProjectRoot
            return Send-Json $Ctx @{ ok = $true; path = $p }
        }
        '^GET /api/project-setup$' {
            # Project setup (ProjectSetup.psm1): the build form and the live data file of the open project.
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ setup = $null } }
            $s = Get-ProjectSetup $State.ProjectRoot
            $live = if ($s.liveSource) { @{ path = $s.liveSource; copy = (Get-LiveCopyRel $s.liveSource); found = (Test-Path -LiteralPath $s.liveSource -PathType Leaf) } } else { $null }
            return Send-Json $Ctx @{ setup = @{ build = $s.build; live = $live; chosenBy = $s.chosenBy; chosenAt = $s.chosenAt; answers = @(Get-SetupAnswerList $State.ProjectRoot) } }
        }
        '^POST /api/project-setup$' { return Invoke-ProjectSetupApi $Ctx $State }
        '^GET /api/packages$' {
            # The project's package.json files and the packages node_modules does not have yet.
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ items = @(); npm = $false } }
            $items = @(Get-PackageState $State.ProjectRoot | ForEach-Object { @{ folder = $_.folder; total = $_.total; missing = @($_.missing); error = $_.error } })
            return Send-Json $Ctx @{ items = $items; npm = [bool](Get-RealCommand 'npm') }
        }
        '^POST /api/packages/install$' {
            # npm install downloads code and runs it: only the StreamHub page itself starts it.
            if ($Ctx.Request.Headers['Origin'] -ne "http://localhost:$($State.Config.port)") { return Send-Json $Ctx @{ error = 'Only the StreamHub page can start npm install.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $task = @{ kind = 'packages' }
            if ($null -ne $b.folder) { $task.folder = [string]$b.folder }
            $null = Submit-AgentTask $State $task 'user' $(if ($b.folder) { "npm install in $($b.folder)" } else { 'npm install' })
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/run/window$' {
            # A command in a real console window, where the person can answer its questions: only the
            # StreamHub page itself starts it (the person clicked Open in a window).
            if ($Ctx.Request.Headers['Origin'] -ne "http://localhost:$($State.Config.port)") { return Send-Json $Ctx @{ error = 'Only the StreamHub page can open a command window.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $cmd = "$($b.command)".Trim()
            $w = Start-RunWindow $State.ProjectRoot $cmd
            $w.root = $State.ProjectRoot
            if (-not $State.RunWindows) { $State.RunWindows = @{} }
            $State.RunWindows[$w.id] = $w
            Add-AgentEvent $State 'action' @{ id = $w.id; action = 'run'; target = $cmd; status = 'running'; by = 'user'; window = $true }
            return Send-Json $Ctx @{ ok = $true; id = $w.id }
        }
        '^POST /api/scripts/run$' {
            # One script from Scripts/ (Automation > Scripts); checked again when it runs.
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $sc = Resolve-ChainScript $State.ProjectRoot ([string]$b.path)
            if ($sc.error) { throw "Cannot run $($b.path): $($sc.error)" }
            $null = Submit-AgentTask $State @{ kind = 'script'; name = $sc.path } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/fetch$' {
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ items = @() } }
            return Send-Json $Ctx @{ items = @(Get-FetchPrompts $State.ProjectRoot) }
        }
        '^POST /api/fetch$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $more = @{}   # agent and files only when the form sends them (else the file's own lines stay)
            if ($null -ne $b.agent) { $more.Agent = [string]$b.agent }
            if ($null -ne $b.files) { $more.Files = [string]$b.files }
            $item = Save-FetchPrompt $State.ProjectRoot ([string]$b.name) ([string]$b.prompt) -Sources ([string]$b.sources) -Sites ([string]$b.sites) -Pages ([string]$b.pages) @more
            Write-CCBLog info server "Fetch prompt saved: $($item.name)" @{ chars = $item.prompt.Length }
            return Send-Json $Ctx @{ ok = $true; item = $item }
        }
        '^POST /api/fetch/run$' {
            if (-not $State.ProjectRoot) { throw 'Open or create a project first' }
            $b = Read-JsonBody $Ctx
            $null = Submit-AgentTask $State @{ kind = 'fetch'; name = [string]$b.name } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/chat$' { return Invoke-ChatApi $Ctx $State }
        '^POST /api/approve$' {
            $b = Read-JsonBody $Ctx
            # Who decided. "user" only for the StreamHub page itself: the browser adds its Origin header,
            # which other programs (the MCP server, scripts) do not send. Microsoft 365 actions and
            # deleting data can only be approved by "user" (Wait-Approval).
            $fromPage = $Ctx.Request.Headers['Origin'] -eq "http://localhost:$($State.Config.port)"
            $by = if ($fromPage -and $b.by -eq 'user') { 'user' } elseif ($b.by -eq 'mcp') { 'mcp' } else { 'api' }
            # skip: the blocks of a change the person left out (Agent Get-LineHunks / Merge-LineHunks).
            $State.Approvals[[string]$b.id] = @{ decision = [string]$b.decision; note = [string]$b.note; by = $by; allow = [string]$b.allow; skip = @(@($b.skip) | Where-Object { "$_" -match '^\d+$' } | ForEach-Object { [int]$_ }) }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/mode$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            if (@('ask', 'auto', 'plan') -notcontains $b.mode) { throw "Unknown mode $($b.mode)" }
            $State.Mode = [string]$b.mode
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/source$' {
            if (-not $State.ProjectRoot) { throw 'Open a project first' }
            if ($req.ContentLength64 -gt 500MB) { throw 'File is larger than 500 MB' }
            $rel = Save-SourceFile $State.ProjectRoot $req.QueryString['name'] $req.InputStream
            Add-AgentEvent $State 'status' @{ text = "Added source data: $rel (read-only for Copilot)" }
            return Send-Json $Ctx @{ ok = $true; path = $rel }
        }
        '^POST /api/workiq$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            if (@('on', 'off', 'leave') -notcontains $b.value) { throw "Work IQ must be on, off or leave" }
            $State.WorkIq = [string]$b.value; $State.WorkIqWarned = $false
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/issues$' {
            $items = @(); $summary = $null
            if ($State.ProjectRoot) { $items = @(Get-IssueReport $State.ProjectRoot) }
            $projects = @(Get-AppIssueIndex -AlsoProjects @($State.ProjectRoot))
            if ($State.ProjectRoot) { $summary = @($projects | Where-Object { $_.root -eq $State.ProjectRoot.TrimEnd('\') }) | Select-Object -First 1 }
            return Send-Json $Ctx @{ items = $items; summary = $summary; projects = $projects; indexing = @{ running = [bool]$State.Indexing.running; last = $State.Indexing.last; error = $State.Indexing.error }; settings = (Get-IssueSettings $State) }
        }
        '^POST /api/issues/reindex$' {
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            # Data copies follow their JSON first, so the index sees them as they will be. Not while a
            # task runs: copies never change under Copilot (they follow after the task anyway).
            if (-not $State.Busy) { Sync-DataMirrors $State }
            $started = Start-IssueIndexer $State $State.ProjectRoot -Force:([bool]$b.force)
            return Send-Json $Ctx @{ ok = $true; started = $started }
        }
        '^POST /api/issues/fix$' {
            # Fix on a file (or all files): one queued task per file, the same cycle as after a task.
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $cats = @($b.categories | Where-Object { $_ }); if (-not $cats.Count) { $cats = @('error', 'secret', 'health') }
            $paths = @($b.paths | Where-Object { $_ })
            $todo = @(Get-IssueReport $State.ProjectRoot | Where-Object { $_.status -in 'open', 'gave up' -and $_.category -in $cats -and (-not $paths.Count -or $_.path -in $paths) })
            $n = 0
            foreach ($g in @($todo | Group-Object path)) { if (Submit-IssueFix $State $g.Name @($g.Group) 1 $cats) { $n++ } }
            return Send-Json $Ctx @{ ok = $true; queued = $n; issues = $todo.Count }
        }
        '^POST /api/issues/ignore$' {
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $ids = @($b.ids | Where-Object { $_ }); if (-not $ids.Count) { throw 'No issues given.' }
            Set-IssueState $State.ProjectRoot $ids $(if ($b.undo) { 'open' } else { 'ignored' }) -Attempts 0
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/settings/reset$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $changed = @(Reset-StreamHubSettings $State.AppRoot)
            $keep = @{ port = $State.Config.port; cdpPort = $State.Config.cdpPort }
            $State.Config = Get-StreamHubConfig harness $State.AppRoot
            $State.Config.port = $keep.port; $State.Config.cdpPort = $keep.cdpPort
            $State.SaveHistory = ($State.Config.chatHistory -ne $false -and "$($State.Config.chatHistory)" -ne 'off')
            Write-CCBLog info server 'Settings reset to the app defaults' @{ changed = $changed -join ', ' }
            return Send-Json $Ctx @{ ok = $true; changed = $changed; settings = @(Get-StreamHubSettings $State.AppRoot) }
        }
        '^GET /api/sso$' {
            # Settings > Sign-in: work account on this PC, the profile switch, the Copilot tab.
            # ?quick=1 (the app's prefetch at start) reads what it can without opening Edge's
            # settings page in a tab; the full status comes when the Sign-in section is open.
            $st = Get-SsoStatus -Port ([int]$State.Config.cdpPort) -NoPage:($req.QueryString['quick'] -eq '1')
            $st.signIn = $(if ("$($State.Config.signIn)" -eq 'private') { 'private' } else { 'single-sign-on' })
            return Send-Json $Ctx @{ status = $st }
        }
        '^POST /api/sso(/setup|/open)?$' {
            # Only the StreamHub page itself (its Origin) changes how Edge signs in.
            if ($Ctx.Request.Headers['Origin'] -ne "http://localhost:$($State.Config.port)") { return Send-Json $Ctx @{ error = 'Only the StreamHub page can change single sign-on.' } 403 }
            $port = [int]$State.Config.cdpPort
            if ($Matches[1] -eq '/open') { $null = Open-SsoSettingsPage $port; return Send-Json $Ctx @{ ok = $true } }
            if ($Matches[1] -eq '/setup') {
                $r = Invoke-SsoSetup -Port $port -On $true
                return Send-Json $Ctx @{ ok = $true; result = $r.Result; logFile = $r.LogFile; status = (Get-SsoStatus -Port $port -NoPage) }
            }
            $b = Read-JsonBody $Ctx
            $result = Set-ProfileSso -Port $port -On ([bool]$b.on)
            return Send-Json $Ctx @{ ok = $true; result = $result; status = (Get-SsoStatus -Port $port) }
        }
        '^POST /api/hints$' {
            # A one-time hint was shown (it is not shown again, also after a restart).
            $b = Read-JsonBody $Ctx
            Set-UiHintShown $State ([string]$b.name)
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/edge-cache$' { return Send-Json $Ctx (Get-EdgeCacheInfo) }
        '^POST /api/edge-cache/clear$' {
            # Settings > Privacy: Edge's caches in StreamHub's profile (never the sign-in).
            if ($Ctx.Request.Headers['Origin'] -ne "http://localhost:$($State.Config.port)") { return Send-Json $Ctx @{ error = 'Only the StreamHub page can clear the cache.' } 403 }
            return Send-Json $Ctx (Request-EdgeCacheClear -Port ([int]$State.Config.cdpPort))
        }
        '^POST /api/history/clear$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            # Settings > Privacy: forget this project's conversation (the chat view empties too).
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $f = Get-ChatHistoryPath $State.ProjectRoot
            if (Test-Path -LiteralPath $f) { [IO.File]::Delete($f) }
            Reset-ChatHistoryCount $f
            # What earlier tasks did (Progress) goes too: it would tell a new chat the same story.
            try { Clear-ProgressEntries (Get-ProjectStateDir $State.ProjectRoot) } catch { Write-CCBLogError server 'progress clear' $_ }
            Add-AgentEvent $State 'history-cleared' @{ text = 'Chat history of this project cleared.' }
            Write-CCBLog info server 'Chat history cleared' @{ project = $State.ProjectRoot }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/graph$' { return Send-Json $Ctx @{ graph = (Get-GraphView $State) } }
        '^POST /api/graph/signin$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $s = Get-GraphSettings $State.Config
            if (-not (Test-GraphConfigured $s)) { throw 'Enter the Tenant ID and Client ID of the app registration first.' }
            if (-not @(Get-GraphPermissionNames $s).Count) { throw 'Choose what to use first: set How StreamHub reaches Copilot to chat-api, or turn on Search work files.' }
            $State.GraphNote = ''
            if ($s.signInMethod -eq 'device-code') {
                $State.GraphSignIn = $null
                $State.GraphDevice = Start-GraphDeviceCode $s
                Write-CCBLog info server 'Copilot APIs: device code sign-in started'
                return Send-Json $Ctx @{ ok = $true; graph = (Get-GraphView $State) }
            }
            # Browser: the page opens the address; Microsoft returns to /auth/graph on this server.
            $State.GraphDevice = $null
            $pkce = New-GraphPkce
            $redirect = Get-GraphRedirectUri ([int]$State.Config.port)
            $State.GraphSignIn = @{ state = $pkce.state; verifier = $pkce.verifier; redirect = $redirect; started = (Get-Date) }
            $prev = Read-GraphTokenCache
            $hint = if (Test-GraphCacheFits $prev $s) { "$($prev.account)" } else { '' }
            Write-CCBLog info server 'Copilot APIs: browser sign-in started'
            return Send-Json $Ctx @{ ok = $true; url = (Get-GraphAuthorizeUrl $s $pkce $redirect -LoginHint $hint); graph = (Get-GraphView $State) }
        }
        '^POST /api/graph/consent$' {
            # An admin grants consent for the organisation; the answer returns to /auth/graph.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $s = Get-GraphSettings $State.Config
            if (-not (Test-GraphConfigured $s)) { throw 'Enter the Tenant ID and Client ID of the app registration first.' }
            if (-not @(Get-GraphPermissionNames $s).Count) { throw 'Choose what to use first: set How StreamHub reaches Copilot to chat-api, or turn on Search work files.' }
            $consentId = (New-GraphPkce).state   # not $state: names ignore case, and $State is the app state
            $State.GraphConsent = @{ state = $consentId; started = (Get-Date) }
            Write-CCBLog info server 'Copilot APIs: admin consent started'
            return Send-Json $Ctx @{ ok = $true; url = (Get-GraphAdminConsentUrl $s (Get-GraphRedirectUri ([int]$State.Config.port)) $consentId) }
        }
        '^POST /api/graph/signout$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            Clear-GraphTokenCache
            $State.GraphSignIn = $null; $State.GraphDevice = $null; $State.GraphNote = 'Signed out: the tokens on this computer were deleted.'
            Write-CCBLog info server 'Copilot APIs: signed out'
            $State.Tasks.Enqueue(@{ kind = 'connect' })
            return Send-Json $Ctx @{ ok = $true; graph = (Get-GraphView $State) }
        }
        '^POST /api/graph/test$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            return Send-Json $Ctx @{ ok = $true; checks = @(Test-GraphConnection $State); graph = (Get-GraphView $State) }
        }
        '^GET /api/settings$' { return Send-Json $Ctx @{ settings = @(Get-StreamHubSettings $State.AppRoot) } }
        '^POST /api/settings$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $value = Set-StreamHubSetting ([string]$b.key) $b.value $State.AppRoot
            # In effect right away: the worker reads $State.Config on every turn.
            $keep = @{ port = $State.Config.port; cdpPort = $State.Config.cdpPort }   # ports in use stay (also -Port)
            $State.Config = Get-StreamHubConfig harness $State.AppRoot
            $State.Config.port = $keep.port; $State.Config.cdpPort = $keep.cdpPort
            $State.SaveHistory = ($State.Config.chatHistory -ne $false -and "$($State.Config.chatHistory)" -ne 'off')
            Write-CCBLog info server "Setting $($b.key) = $(if ($null -eq $b.value) { '(default)' } else { $b.value })"
            # The Copilot API settings: the next message starts a new chat on the route now in force, and
            # the connection is checked again (Edge, or the sign-in to the Chat API).
            if ("$($b.key)" -like 'copilotApi.*') { $State.NeedNewChat = $true; $State.Tasks.Enqueue(@{ kind = 'connect' }) }
            return Send-Json $Ctx @{ ok = $true; value = $value; settings = @(Get-StreamHubSettings $State.AppRoot) }
        }
        '^POST /api/logging$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            if (@('info', 'verbose', 'trace', 'off') -notcontains $b.level) { throw 'level must be off, info, verbose or trace' }
            Set-CCBLogLevel $b.level
            $State.LogLevel = [string]$b.level   # the worker runspace follows
            Set-StreamHubLocalSetting harness logLevel ([string]$b.level) $State.AppRoot
            $now = Sync-LogLevel $State
            Write-CCBLog info server "Log level set to $now from the web app"
            return Send-Json $Ctx @{ ok = $true; level = $now }   # the level now in force: the page shows and steps from it
        }
        '^POST /api/diagnostics$' {
            $zip = & (Join-Path $State.AppRoot 'tools\collect-diagnostics.ps1') -NoOpen
            return Send-Json $Ctx @{ ok = $true; path = (Protect-LogText $zip); fullPath = $zip }
        }
        '^POST /api/session-report$' {
            # This run of the app, from its own log (SessionReport.psm1).
            $path = New-SessionReportFile -ProcessId $PID
            return Send-Json $Ctx @{ ok = $true; path = (Protect-LogText $path); fullPath = $path }
        }
        '^GET /api/web-allow$' {
            return Send-Json $Ctx @{ ok = $true; items = @(if ($State.ProjectRoot) { Read-WebAllow $State.ProjectRoot }) }
        }
        '^POST /api/web-allow$' {
            # Removing a site the person allowed (adding happens when approving a read). The StreamHub page only.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            if ($State.ProjectRoot) { Remove-WebAllow $State.ProjectRoot ([string]$b.remove) }
            return Send-Json $Ctx @{ ok = $true; items = @(if ($State.ProjectRoot) { Read-WebAllow $State.ProjectRoot }) }
        }
        '^GET /api/databases$' {
            $list = if ($State.ProjectRoot) { @(Get-DbConnections $State.ProjectRoot) } else { @() }
            return Send-Json $Ctx @{ ok = $true; items = $list }
        }
        '^POST /api/databases$' {
            # Add, remove or test a SQL Server connection (Windows sign-in only). The StreamHub page only.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            switch ("$($b.op)") {
                'remove' { return Send-Json $Ctx @{ ok = $true; items = @(Remove-DbConnection $State.ProjectRoot ([string]$b.name)) } }
                'test' {
                    $c = @(Get-DbConnections $State.ProjectRoot | Where-Object { $_.name -eq [string]$b.name }) | Select-Object -First 1
                    if (-not $c) { throw "No connection named $($b.name)." }
                    $r = Invoke-DbQuery $c 'SELECT 1 AS ok' -MaxRows 1 -TimeoutSec 20
                    return Send-Json $Ctx @{ ok = [bool]$r.ok; error = "$($r.error)" }
                }
                default {
                    $items = @(Save-DbConnection $State.ProjectRoot ([string]$b.name) ([string]$b.server) ([string]$b.database) ([bool]$b.trustCertificate))
                    return Send-Json $Ctx @{ ok = $true; items = $items }
                }
            }
        }
        '^POST /api/export$' {
            # A page as a PDF or PowerPoint deck: a queued task (it takes a few seconds in Edge).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $fmt = if ("$($b.format)" -eq 'pptx') { 'pptx' } else { 'pdf' }
            $entry = Submit-AgentTask $State @{ kind = 'export'; format = $fmt; page = [string]$b.page } 'user' "Export $([string]$b.page) as $fmt"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^GET /api/pptx/decks$' {
            # The project's PowerPoint files for the template card (names only).
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ templates = @(); contents = @(); template = ''; content = '' } }
            $d = Get-PptxDecks $State.ProjectRoot
            return Send-Json $Ctx @{ templates = @($d.templates); contents = @($d.contents); template = $d.template; content = $d.content }
        }
        '^POST /api/pptx/(plan|ask|ask-element|apply)$' {
            # Apply a PowerPoint template (on request only): propose layouts and choices, ask Copilot for
            # the layouts or one element's look, or write the new deck. Only from the StreamHub page
            # itself; the decks must be in the project.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $step = ([regex]::Match($Ctx.Request.Url.AbsolutePath, '[^/]+$')).Value
            $task = @{ kind = "pptx-$step"; template = [string]$b.template; content = [string]$b.content }
            $title = switch ($step) { 'plan' { 'Apply a PowerPoint template: propose layouts' } 'ask' { 'Apply a PowerPoint template: ask Copilot' } 'ask-element' { 'Apply a PowerPoint template: ask Copilot about one element' } default { "Apply a PowerPoint template to $([string]$b.content)" } }
            $path = ''
            if ($step -eq 'ask-element') {
                if ([string]$b.element -notmatch '^\d+:\d+$') { return Send-Json $Ctx @{ error = 'Not an element of the deck.' } 400 }
                $task.element = [string]$b.element
            }
            if ($step -eq 'apply') {
                $path = Get-PptxBrandedName ([string]$b.content) -ProjectRoot $State.ProjectRoot
                $task.out = $path; $task.choices = $b.choices
            }
            $entry = Submit-AgentTask $State $task 'user' $title
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id; path = $path }
        }
        '^POST /api/pptx/outline$' {
            # Build a deck from an outline (command menu): the card with the project's outlines and templates.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            Publish-DeckOutlineCard $State
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/pptx/build$' {
            # The card's Build button: a queued task (the deck goes to Runbooks/Exports, named here so the card can say where).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $outline = ([string]$b.outline).Replace('\', '/').Trim()
            if ($outline -notmatch '(?i)\.deck\.json$') { return Send-Json $Ctx @{ error = 'Choose a deck outline (a .deck.json file).' } 400 }
            $path = Get-PptxDeckName $outline -ProjectRoot $State.ProjectRoot
            $entry = Submit-AgentTask $State @{ kind = 'pptx-build'; outline = $outline; template = [string]$b.template; out = $path } 'user' "Build $outline as a deck"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id; path = $path }
        }
        '^POST /api/sandbox/save$' {
            # A reply named a file in Copilot's own workspace: ask Copilot (in the same chat, as typed) to
            # save it to the person's OneDrive and give the link. Copilot asking for a confirmation stays
            # with the person (human-required); StreamHub never confirms it.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $name = ([string]$b.name).Trim()
            if (-not (Test-SandboxFileName $name)) { return Send-Json $Ctx @{ error = 'Not a file name.' } 400 }
            $entry = Submit-AgentTask $State @{ kind = 'chat'; text = (Get-SandboxSaveRequest $name); forceKind = 'chat'; noRunbook = $true; sandboxFile = $name } 'user' "Ask Copilot to save $name to OneDrive"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/sandbox/fetch$' {
            # Fetch the file Copilot saved (a OneDrive or SharePoint link) into Downloads/: a queued task
            # whose download a person approves in the app every time.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $url = ([string]$b.url).Trim()
            $bad = Test-DownloadAddress $url
            if ($bad) { return Send-Json $Ctx @{ error = "This link cannot be fetched: $bad." } 400 }
            $entry = Submit-AgentTask $State @{ kind = 'sandbox-fetch'; url = $url; file = ([string]$b.file).Trim() } 'user' 'Fetch a file from OneDrive'
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/page-report$' {
            # Check this page in full (PageReport.psm1): a queued task, only on the person's request.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $page = [string]$b.page
            $entry = Submit-AgentTask $State @{ kind = 'page-report'; page = $page } 'user' "Check $(if ($page) { $page } else { 'the app page' }) in full"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/page-compare$' {
            # A page before a change set next to now (PageCompare.psm1): a queued task from History.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $cs = [string]$b.changeSet
            if ($cs -notmatch '^\d{8}-\d{6}-\d{3}$') { return Send-Json $Ctx @{ error = 'Not a change set.' } 400 }
            $page = [string]$b.page
            $entry = Submit-AgentTask $State @{ kind = 'page-compare'; changeSet = $cs; page = $page } 'user' "Compare $(if ($page) { $page } else { 'the app page' }) with before change set $cs"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^GET /api/data-profile/sources$' {
            # The data files a profile can be made of: the sources DataImport converted (DataProfile.psm1).
            $items = if ($State.ProjectRoot) { @(Get-DataProfileSources $State.ProjectRoot) } else { @() }
            return Send-Json $Ctx @{ ok = $true; items = $items }
        }
        '^POST /api/data-profile$' {
            # The data profile report of one data file: a queued task (a large file takes several seconds).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $src = ([string]$b.source).Trim().Replace('\', '/')
            if (-not @(Get-DataProfileSources $State.ProjectRoot | Where-Object { $_.source -ieq $src }).Count) { throw "$src is not one of the project's converted data files." }
            $entry = Submit-AgentTask $State @{ kind = 'data-profile'; source = $src } 'user' "Data profile of $src"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/runbook-from-chat$' {
            # The chat's last request as a runbook (RunbookFromChat.psm1): a fixed request that asks
            # Copilot to write Runbooks/NAME.runbook.md, sent as a coding task so the runbook rules go
            # with it and it is never taken as running a runbook. intent change: the quoted request's
            # own "do not change" must not keep Copilot from writing the runbook. Refused with the reason otherwise.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $events = if ($State.SaveHistory) { @(Read-ChatHistory $State.ProjectRoot) } else { @(Get-AgentEvents $State 0) }
            $req = Get-LastChatRequest $events
            $paths = @(Get-ProjectFiles $State.ProjectRoot | ForEach-Object { $_.path })
            $check = Test-RunbookFromChatAllowed $req @(Get-ProjectTraits $paths) $paths
            if (-not $check.ok) { return Send-Json $Ctx @{ ok = $false; reason = $check.reason; error = $check.message } }
            $name = Get-RunbookFromChatName $req.text @(Get-Runbooks $State.ProjectRoot | ForEach-Object { $_.name })
            $text = Get-RunbookFromChatRequest $req.text -Name $name
            $entry = Submit-AgentTask $State @{ kind = 'chat'; text = $text; forceKind = 'coding'; intent = 'change' } 'user' 'Save as a runbook'
            Write-CCBLog info server 'Last request queued to be saved as a runbook' @{ name = $name }
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id; name = $name }
        }
        '^POST /api/overview$' {
            # The project overview for a colleague (ProjectOverview.psm1): a queued task that writes the
            # facts and then asks Copilot for the explanation. Only from the StreamHub page itself.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $entry = Submit-AgentTask $State @{ kind = 'overview' } 'user' 'Write a project overview'
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/share-package$' {
            # The project as a zip for a colleague (ProjectPackage.psm1), with Source/ only when asked:
            # a queued task, so it shows under Runs. Only from the StreamHub page itself.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $withSource = [bool]$b.includeSource
            $entry = Submit-AgentTask $State @{ kind = 'share-package'; includeSource = $withSource } 'user' $(if ($withSource) { 'Package for sharing, with Source data' } else { 'Package for sharing' })
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/kit-theme/card$' {
            # Theme from your colours (KitTheme.psm1), opened from the command menu: a card in the chat
            # with the colours to start from (the last ones applied, else the project's own accent).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $in = Get-ProjectThemeInputs $State.ProjectRoot
            Add-AgentEvent $State 'theme-card' @{ text = 'Theme from your colours'; colours = @{ accent = "$($in.accent)"; accent2 = "$($in.accent2)"; neutral = "$($in.neutral)" }; hasKit = [bool]$in.hasKit; dark = [bool]$in.dark }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/kit-theme/preview$' {
            # The tokens derived from the colours on the card, with what was adjusted to read; nothing is written.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            return Send-Json $Ctx (Get-ThemePreview -ProjectRoot $State.ProjectRoot -Accent "$($b.accent)" -Accent2 "$($b.accent2)" -Neutral "$($b.neutral)")
        }
        '^POST /api/kit-theme/apply$' {
            # Apply: a queued task (one change set, a change card in the chat; Undo brings the old colours back).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $entry = Submit-AgentTask $State @{ kind = 'theme'; accent = "$($b.accent)"; accent2 = "$($b.accent2)"; neutral = "$($b.neutral)" } 'user' 'Theme from your colours'
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/tidy/list$' {
            # The tidy-up list (TidyUp.psm1): a queued task, since looking through a project takes a moment; the card comes as a tidy-list event.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $entry = Submit-AgentTask $State @{ kind = 'tidy-list' } 'user' 'Tidy-up list'
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/tidy/apply$' {
            # Remove the ticked items (each checked again by the task before it goes).
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $ids = @(@($b.ids) | ForEach-Object { "$_" } | Where-Object { $_ })
            if (-not $ids.Count) { return Send-Json $Ctx @{ ok = $true; queued = $null } }
            $entry = Submit-AgentTask $State @{ kind = 'tidy'; ids = $ids } 'user' "Tidy up: remove $($ids.Count) item(s)"
            return Send-Json $Ctx @{ ok = $true; queued = $entry.id }
        }
        '^POST /api/intake$' {
            # The person's choice per type for the files they put in the project (FileIntake.psm1):
            # moves into Source/ as own-change cards, the roles recorded, and what is to be done now
            # sent to Copilot as one request. Only from the StreamHub page itself.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $choices = @{}
            if ($b.choices) { foreach ($p in $b.choices.PSObject.Properties) { $choices[$p.Name] = [string]$p.Value } }
            $r = Save-IntakeChoices $State.ProjectRoot $choices
            if (@($r.moved).Count) { Add-OwnChangeEvent $State 'move' "$(@($r.moved).Count) data file(s) to Source/" 'StreamHub moved the data files for the app into Source/, where they stay read-only.' -Output (@($r.moved) -join "`n") }
            $queued = $null
            if ($r.request) { $queued = (Submit-AgentTask $State @{ kind = 'chat'; text = $r.request; forceKind = 'coding' } 'user' 'Files added to the project').id }
            return Send-Json $Ctx @{ ok = $true; moved = @($r.moved); queued = $queued }
        }
        '^GET /api/sharepoint$' {
            if (-not $State.ProjectRoot) { return Send-Json $Ctx @{ ok = $true; sources = @(); site = ''; page = ''; pages = @() } }
            $l = Get-SharePointLinks $State.ProjectRoot
            $pages = @(Get-ChildItem -LiteralPath $State.ProjectRoot -Filter '*.htm*' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
            return Send-Json $Ctx @{ ok = $true; sources = @($l.sources); site = $l.site; page = $l.page; pages = $pages }
        }
        '^POST /api/sharepoint/link$' {
            # A SharePoint file or list the person links for the page's LiveData, resolved with their
            # own sign-in in StreamHub's Edge. Only from the StreamHub page itself.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $src = Resolve-SharePointSource ([string]$b.url) -Port ([int]$State.Config.cdpPort)
            $l = Add-SharePointLink $State.ProjectRoot $src
            Write-CCBLog info server 'SharePoint source linked' @{ kind = $src.kind; name = "$($src.label)" }
            return Send-Json $Ctx @{ ok = $true; source = $src; sources = @($l.sources) }
        }
        '^POST /api/sharepoint/unlink$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $l = Remove-SharePointLink $State.ProjectRoot ([string]$b.spItemUrl)
            return Send-Json $Ctx @{ ok = $true; sources = @($l.sources) }
        }
        '^POST /api/sharepoint/publish$' {
            # Publishing is the person's own action: first a look (where it goes, whether it is there),
            # then the upload only with confirm, and replacing only with replace. Never from Copilot,
            # MCP, a chain or a schedule: the StreamHub page's Origin only.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $file = [IO.Path]::GetFileName([string]$b.file)
            $full = Resolve-ProjectPath $State.ProjectRoot $file
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "The project has no page named $file." }
            $l = Get-SharePointLinks $State.ProjectRoot; $l.site = [string]$b.site; $l.page = $file; Save-SharePointLinks $State.ProjectRoot $l
            if (-not $b.confirm) {
                $look = Publish-SharePointPage -Site ([string]$b.site) -FileName $file -WhatIf -Port ([int]$State.Config.cdpPort)
                $issues = @(Get-SharePointPageFindings ([IO.File]::ReadAllText($full)))
                return Send-Json $Ctx @{ ok = $true; target = $look.target; exists = $look.exists; findings = $issues }
            }
            $r = Publish-SharePointPage -Site ([string]$b.site) -FileName $file -Html ([IO.File]::ReadAllText($full)) -Replace:([bool]$b.replace) -Port ([int]$State.Config.cdpPort)
            Write-CCBLog info server 'Page published to SharePoint' @{ page = $file; replaced = $r.replaced }
            Add-AgentEvent $State 'status' @{ text = "$file published to SharePoint$(if ($r.replaced) { ', replacing the page there' }): $($r.target)" }
            return Send-Json $Ctx @{ ok = $true; target = $r.target; replaced = $r.replaced }
        }
        '^GET /api/testruns$' {
            $pr = Get-ProjectsRoot $State.Config.projectsFolder
            return Send-Json $Ctx @{ ok = $true; items = @(Get-TestRuns $pr); dir = (Get-TestRunsDir $pr) }
        }
        '^POST /api/testruns/save$' {
            # The requests of the open project's chat (since the history was last cleared), without the
            # texts the plan cards make, as a test run with the project's data files and setup.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if (-not $State.ProjectRoot) { throw 'Open a project first.' }
            $b = Read-JsonBody $Ctx
            $events = @(Read-ChatHistory $State.ProjectRoot)
            $cut = -1; for ($i = 0; $i -lt $events.Count; $i++) { if ($events[$i].type -eq 'history-cleared') { $cut = $i } }
            $reqs = @(for ($i = $cut + 1; $i -lt $events.Count; $i++) {
                $t = "$($events[$i].text)"
                if ($events[$i].type -eq 'user' -and $t.Trim() -and $t -notmatch '^(Build this now|Continue and make the change now|Change the plan|You stopped before|Continue with the items still open)') { $t }
            })
            $path = Save-TestRun (Get-ProjectsRoot $State.Config.projectsFolder) ([string]$b.name) $reqs $State.ProjectRoot (Get-ProjectSetup $State.ProjectRoot) ([string]$b.title)
            return Send-Json $Ctx @{ ok = $true; path = (Protect-LogText $path); fullPath = $path; steps = $reqs.Count }
        }
        '^POST /api/testruns/run$' {
            # A fresh project with the test's files and setup, one task per step, then the report.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            $pr = Get-ProjectsRoot $State.Config.projectsFolder
            if (-not (Test-TestRunName ([string]$b.name))) { throw 'Unknown test run.' }
            $file = Join-Path (Get-TestRunsDir $pr) "$([string]$b.name).testrun.md"
            if (-not (Test-Path -LiteralPath $file)) { throw "No test run named $($b.name)." }
            $run = Read-TestRun $file
            if (-not @($run.steps).Count) { throw 'The test run has no steps.' }
            $proj = New-TestRunProject $pr $run
            Set-Project $State $proj
            $started = (Get-Date).ToString('s')
            $info = @{ name = $run.name; title = $run.title; steps = @($run.steps).Count; started = $started; project = $proj; projectsRoot = $pr; expectations = @($run.expectations); off = @($run.off) }
            for ($i = 0; $i -lt @($run.steps).Count; $i++) {
                $null = Submit-AgentTask $State @{ kind = 'chat'; text = [string]$run.steps[$i]; mode = $run.mode; testRun = $info } 'testrun' "Test run $($run.name) $($i + 1)/$(@($run.steps).Count): $([string]$run.steps[$i])"
            }
            $null = Submit-AgentTask $State @{ kind = 'testrun-report'; testRun = $info } 'testrun' "Test run $($run.name): report"
            return Send-Json $Ctx @{ ok = $true; project = $proj; steps = @($run.steps).Count }
        }
        '^POST /api/project/show$' {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            if ($State.ProjectRoot -and (Test-Path -LiteralPath $State.ProjectRoot)) { Start-Process explorer.exe "`"$($State.ProjectRoot)`"" }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/diagnostics/show$' {
            # Opens Explorer on a path the caller names: the StreamHub page only.
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            $b = Read-JsonBody $Ctx
            if ($b.path -and (Test-Path -LiteralPath $b.path)) { Start-Process explorer.exe "/select,`"$($b.path)`"" }
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/clientlog$' {
            $b = Read-JsonBody $Ctx
            $detail = @{}
            foreach ($p in $b.PSObject.Properties) { if ($p.Name -ne 'message') { $detail[$p.Name] = $p.Value } }
            Write-CCBLog info ui ([string]$b.message) $detail
            return Send-Json $Ctx @{ ok = $true }
        }
        '^GET /api/response-options$' { return Send-Json $Ctx @{ read = [string]$State.ResponseOptionsRead; options = @($State.ResponseOptions); days = $State.Config.responseOptionsDays } }
        '^POST /api/read-answer$' {
            # Read the answer: the worker opens the chat Copilot was left running in and reads its answer.
            $entry = Submit-AgentTask $State @{ kind = 'read-answer' } 'user' 'Read Copilot''s answer'
            return Send-Json $Ctx @{ ok = $true; queueId = $entry.id }
        }
        '^POST /api/response-options/refresh$' {
            # Settings > Copilot > Read now: the worker opens the picker when it is free.
            $null = Submit-AgentTask $State @{ kind = 'response-options' } 'user' 'Read Copilot''s response options'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/newchat$' {
            if ($State.Busy) { $State.Cancel = $true }   # stop the current step now; the new chat follows
            # The chat view starts over at once (the landing page); Copilot's new chat opens in the
            # background, and the next message starts one anyway if that has not happened yet.
            $State.Todos = @(); $State.Summary = $null; $State.NeedNewChat = $true
            Add-AgentEvent $State 'newchat' @{ text = 'New chat.' }
            $null = Submit-AgentTask $State @{ kind = 'newchat'; background = $true } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/undo$'    {
            if (-not (Test-PageOrigin $Ctx $State)) { return Send-Json $Ctx @{ error = 'Only the StreamHub page itself may do this.' } 403 }
            # Without "to": the newest change set. With "to": that one and every newer one (History > Undo to here).
            $b = Read-JsonBody $Ctx
            $to = "$($b.to)"
            if ($to -and $to -notmatch '^[\w.-]+$') { throw "Unknown change set '$to'" }
            $null = Submit-AgentTask $State @{ kind = 'undo'; upTo = $to } 'user'
            return Send-Json $Ctx @{ ok = $true }
        }
        '^POST /api/stop$'    { $State.Cancel = $true; return Send-Json $Ctx @{ ok = $true } }
        '^POST /api/connect$' { $State.Tasks.Enqueue(@{ kind = 'connect' }); return Send-Json $Ctx @{ ok = $true } }
    }
    Send-Json $Ctx @{ error = "Unknown API $method $path" } 404
}

# The two reasons a project cannot be opened right now start with these words (Get-ProjectSwitchBusy).
$script:SwitchTaskText = 'A task is still running in'
$script:SwitchPrepText = 'StreamHub is still getting'

function Get-ProjectSwitchBusy($State, $ErrorRecord, [string]$Path) {
    <# A refused project switch (Set-Project) as an answer for the page instead of an error:
       @{ ok = $false; busy = 'task' | 'preparing'; retry; message }, or $null for any other error.
       'preparing' ends by itself (the page tries again); 'task' waits for the person. #>
    $msg = "$($ErrorRecord.Exception.Message)"
    $to = if ($Path) { Split-Path $Path -Leaf } else { 'the project' }
    if ($msg.StartsWith($script:SwitchTaskText)) { return @{ ok = $false; busy = 'task'; retry = $false; message = $msg } }
    if ($msg.StartsWith($script:SwitchPrepText)) { return @{ ok = $false; busy = 'preparing'; retry = $true; message = "Opening $to as soon as StreamHub has finished getting $($msg.Substring($script:SwitchPrepText.Length).Trim())" } }
    $null
}

function Set-Project($State, [string]$Path) {
    $current = if ($State.ProjectRoot) { Split-Path $State.ProjectRoot -Leaf } else { 'the project' }
    if ($State.Busy) { throw "$($script:SwitchTaskText) $current. Wait for it to finish or press Stop, then open the project again." }
    # Briefly held by the worker's own steps; while it gets the open project ready (data copies, the
    # UI kit, one-file pages), SwitchWanted makes it stop at its next step so the switch comes soon.
    if (-not [Threading.Monitor]::TryEnter($State.ProjectGate, 1500)) {
        $State.SwitchWanted = $true
        if ($State.Busy) { throw "$($script:SwitchTaskText) $current. Wait for it to finish or press Stop, then open the project again." }
        throw "$($script:SwitchPrepText) $current ready (its data copies, UI kit and pages are brought up to date after it opens)."
    }
    try {
    if ($State.Busy) { throw "$($script:SwitchTaskText) $current. Wait for it to finish or press Stop, then open the project again." }
    $State.SwitchWanted = $false
    # The long, full form (Get-FullRoot): paths under it are compared and cut in that form everywhere.
    $State.ProjectRoot = Get-FullRoot $Path
    $State.SessionSince = (Get-Date).ToString('yyyyMMdd-HHmmss-fff')   # line-change counts start here
    $State.OpenedAt = $State.SessionSince   # "last change" counts only changes made after this open
    $State.Todos = @()
    $State.NeedNewChat = $State.NeedNewChat -or $State.ChatStarted   # a new project starts a fresh Copilot chat
    Add-AgentEvent $State 'project' @{ name = (Split-Path $Path -Leaf); path = $Path }
    # Older projects move to the current layout once (Runbooks/, StreamHub's records in .streamhub/,
    # capitalised folders); then the project's own code and documents follow the moves.
    # What these change is shown as action cards after the earlier conversation is back (below).
    $moved = @(); $re = $null
    try {
        $moves = New-Object System.Collections.ArrayList
        $moved = @(Move-ProjectLayout $State.ProjectRoot -Moves $moves)
        if ($moves.Count) { $re = Update-MovedReferences $State.ProjectRoot $moves }
    } catch { Write-CCBLogError server 'project layout' $_ }
    try { $null = Invoke-ProjectRetention $State.ProjectRoot $State.Config } catch { Write-CCBLogError server 'retention' $_ }
    $mark = $State.Seq
    if ($State.SaveHistory) { try { $null = Restore-ChatHistory $State $State.ProjectRoot } catch { Write-CCBLogError server 'chat history' $_ } }   # the earlier conversation, back in the chat
    # A new instance of the app starts on a new chat (the earlier one stays in the history file and
    # Arrow Up still recalls its messages); switching projects later shows each project's conversation.
    if (-not $State.FirstProjectOpened) { $State.FirstProjectOpened = $true; Add-AgentEvent $State 'newchat' @{ text = 'New chat: StreamHub started.' } }
    if ($moved.Count) { Add-OwnChangeEvent $State 'move' "$($moved.Count) item(s) to the current folder layout" "Project folders tidied to the current layout: fetch prompts and runbooks in Runbooks/, their data in Runbooks/Exports/, StreamHub's own records (evidence, reviews, plans, earlier data versions) in .streamhub/, folder names with a capital." -Output ($moved -join "`n") }
    foreach ($f in @(if ($re) { $re.files })) {
        # Each file whose links now point at the moved folders: an edit card with its diff.
        $old = try { (Read-TextFile (Join-Path $re.backup $f.path.Replace('/', '\'))).Text } catch { $null }
        $new = try { (Read-TextFile (Join-Path $State.ProjectRoot $f.path.Replace('/', '\'))).Text } catch { $null }
        Add-OwnChangeEvent $State 'edit' $f.path "$($f.count) link(s) or reference(s) now point at the new folders. The earlier version is kept in $($re.backup)." @{ path = $f.path; exists = $true; old = $old; new = $new }
    }
    # A project that has had no request yet, with files the person put in it: what are they for?
    try {
        $asked = @(Read-ChatHistory $State.ProjectRoot | Where-Object { $_.type -eq 'user' }).Count
        if (-not $asked) {
            $groups = @(Get-IntakeGroups $State.ProjectRoot)
            if ($groups.Count) { Add-AgentEvent $State 'files-intake' @{ groups = $groups; text = "This project already has $((@($groups | ForEach-Object { $_.count }) | Measure-Object -Sum).Sum) file(s) of yours. What are they for?" } }
        }
    } catch { Write-CCBLogError server 'file intake' $_ }
    # Data files converted and data copies following their JSON: by the worker at its next idle
    # moment, since a large data file takes a minute and the open must answer at once.
    $State.OpenSync = $State.ProjectRoot
    Publish-PackagesNeeded $State   # a card when package.json lists packages that are not installed
    # Line counts and "new" marks in the Files tab cover the change sets in the restored chat too.
    try { $State.SessionSince = Get-ChangeCountStart $State $mark ([string]$State.SessionSince) } catch { Write-CCBLogError server 'change counts' $_ }
    try { $null = Reset-StaleIssueFixes $State $State.ProjectRoot } catch { Write-CCBLogError server 'issue fix reset' $_ }
    try { $null = Sync-ProjectSchedules $State -Roots @($State.ProjectRoot) -Force } catch { Write-CCBLogError server 'schedule import' $_ }
    $indexing = $false
    try { $indexing = Start-IssueIndexer $State $State.ProjectRoot } catch { Write-CCBLogError server 'issue index' $_ }   # step 1 of the issue cycle, in the background (with the import index)
    if (-not $indexing) { try { $null = Update-ImportIndex $State.ProjectRoot } catch { Write-CCBLogError server 'import index' $_ } }   # issues off: the import index alone
    try { [IO.File]::WriteAllText((Get-AppDataPath 'last-project.txt'), $State.ProjectRoot) } catch { }
    } finally { [Threading.Monitor]::Exit($State.ProjectGate) }
}

$script:PreviewTypes = @{ '.html' = 'text/html; charset=utf-8'; '.htm' = 'text/html; charset=utf-8'; '.css' = 'text/css; charset=utf-8'; '.js' = 'text/javascript; charset=utf-8'; '.mjs' = 'text/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'; '.svg' = 'image/svg+xml'; '.png' = 'image/png'; '.jpg' = 'image/jpeg'; '.jpeg' = 'image/jpeg'; '.gif' = 'image/gif'; '.webp' = 'image/webp'
    '.ico' = 'image/x-icon'; '.woff' = 'font/woff'; '.woff2' = 'font/woff2'; '.txt' = 'text/plain; charset=utf-8'; '.csv' = 'text/csv; charset=utf-8'; '.xml' = 'application/xml'
    # Built apps (Vite, webpack): WebAssembly, source maps, other fonts, the web app manifest.
    '.wasm' = 'application/wasm'; '.map' = 'application/json; charset=utf-8'; '.ttf' = 'font/ttf'; '.otf' = 'font/otf'; '.webmanifest' = 'application/manifest+json' }

# Project pages: an opaque origin (no allow-same-origin), scripts, forms, dialogs and downloads allowed.
$script:PreviewPolicy = 'sandbox allow-scripts allow-forms allow-modals allow-popups allow-downloads'
# The app's own page: everything from itself; inline styles for the components; data and blob images.
$script:AppPolicy = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; frame-src 'none'; object-src 'none'; base-uri 'self'; form-action 'self'"

function Send-PreviewFile($Ctx, $State, [string]$RelPath) {
    <# The project's files, read-only, for the page check (GET only, confined to the project). #>
    $res = $Ctx.Response
    try {
        if ($Ctx.Request.HttpMethod -ne 'GET' -or -not $State.ProjectRoot) { $res.StatusCode = 404; return }
        $rel = [Uri]::UnescapeDataString($RelPath); if (-not $rel) { $rel = 'index.html' }
        # Live data (project setup): a served page that loads the copy of the outside file gets it as
        # the file is now, so opening or reloading the page shows the current data.
        if ($rel -match '(?i)^Source/Live/') { try { $null = Sync-LiveSource $State.ProjectRoot } catch { Write-CCBLogError server 'live data' $_ } }
        $full = Resolve-ProjectPath $State.ProjectRoot $rel
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { $res.StatusCode = 404; return }
        $bytes = [IO.File]::ReadAllBytes($full)
        $ext = [IO.Path]::GetExtension($full).ToLowerInvariant()
        $res.ContentType = if ($script:PreviewTypes[$ext]) { $script:PreviewTypes[$ext] } else { 'application/octet-stream' }
        $res.Headers['Cache-Control'] = 'no-store'
        # A project page runs code Copilot wrote. It must never be the StreamHub page: the sandbox gives
        # it an opaque origin (its requests carry "Origin: null", which the API refuses, and the app's
        # page with the session token is unreadable to it), while the page's own files stay readable.
        $res.Headers['Content-Security-Policy'] = $script:PreviewPolicy
        # A SharePoint HTML page (the project's setup): SharePoint's own policy on top, so the page
        # check sees what SharePoint blocks, and its LiveData from the project's copies of the files.
        if ($ext -in '.html', '.htm' -and (Test-SharePointPageProject $State.ProjectRoot)) {
            $res.Headers['Content-Security-Policy'] = "$($script:PreviewPolicy); $(Get-SharePointPolicy)"
            try {
                $html = (New-Object Text.UTF8Encoding($false)).GetString($bytes)
                $stand = Get-LiveDataStandIn $State.ProjectRoot $html
                if ($stand) { $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes((Add-LiveDataStandIn $html $stand)) }
            } catch { Write-CCBLogError server 'LiveData stand-in' $_ }
        }
        $res.Headers['Access-Control-Allow-Origin'] = '*'
        $res.ContentLength64 = $bytes.Length
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch { try { $res.StatusCode = 404 } catch { } }
    finally { try { $res.Close() } catch { } }
}

function Send-StaticFile($Ctx, [string]$UiDir, [string]$Token) {
    $rel = [Uri]::UnescapeDataString($Ctx.Request.Url.AbsolutePath).TrimStart('/')
    if (-not $rel) { $rel = 'index.html' }
    $full = [IO.Path]::GetFullPath((Join-Path $UiDir $rel.Replace('/', '\')))
    if (-not $full.StartsWith($UiDir + '\', [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) {
        $full = Join-Path $UiDir 'index.html'   # single-page app fallback
    }
    $ext = [IO.Path]::GetExtension($full).ToLowerInvariant()
    $type = if ($script:Mime.ContainsKey($ext)) { $script:Mime[$ext] } else { 'application/octet-stream' }
    if ($ext -eq '.html') {
        # The app's page loads nothing from elsewhere: a reply or file it shows cannot fetch a remote
        # image (a way to carry data out) or frame another site.
        $Ctx.Response.Headers['Content-Security-Policy'] = $script:AppPolicy
        $html = [IO.File]::ReadAllText($full).Replace('</head>', "<meta name=`"ccb-token`" content=`"$Token`"></head>")
        return Send-Response $Ctx 200 $type ([Text.Encoding]::UTF8.GetBytes($html))
    }
    Send-Response $Ctx 200 $type ([IO.File]::ReadAllBytes($full))
}

function Start-StreamHubServer {
    <# Serves until Ctrl+C. The agent worker runs in its own runspace. #>
    param([Parameter(Mandatory)]$State, [switch]$NoBrowser)
    $appRoot = $State.AppRoot
    $uiDir = (Join-Path $appRoot 'ui').TrimEnd('\')
    if (-not (Test-Path (Join-Path $uiDir 'index.html'))) { throw "UI not built: $uiDir\index.html is missing" }
    # The token survives restarts, so an open browser tab keeps working after StreamHub restarts.
    $tokenFile = Get-AppDataPath 'session-token.txt'
    $token = if (Test-Path $tokenFile) { [IO.File]::ReadAllText($tokenFile).Trim() } else { '' }
    if ($token -notmatch '^[0-9a-f]{32}$') {
        $token = [guid]::NewGuid().ToString('N')
        $null = New-Item -ItemType Directory -Force -Path (Split-Path $tokenFile)
        [IO.File]::WriteAllText($tokenFile, $token)
    }
    $port = $State.Config.port

    # The task worker in its own runspace. When it stops unexpectedly it is started again (at most
    # $maxRestarts times in 10 minutes), so one bad moment does not end StreamHub.
    $startWorker = {
        $rsNew = [runspacefactory]::CreateRunspace()
        $rsNew.ApartmentState = 'STA'   # clipboard access needs STA
        $rsNew.Open()
        $rsNew.SessionStateProxy.SetVariable('State', $State)
        $ps = [powershell]::Create()
        $ps.Runspace = $rsNew
        [void]$ps.AddScript("`$ErrorActionPreference = 'Stop'; Import-Module '$(Join-Path $appRoot 'lib\Agent.psm1')'; Start-AgentWorker -State `$State")
        @{ ps = $ps; rs = $rsNew; handle = $ps.BeginInvoke() }
    }
    $w = & $startWorker
    $worker = $w.ps; $rs = $w.rs; $handle = $w.handle
    $restarts = New-Object Collections.Generic.List[datetime]; $maxRestarts = 5
    $State.Tasks.Enqueue(@{ kind = 'connect' })
    # Instance start: undo backups and chat history of every project get the retention limits.
    try { $null = Invoke-StateRetention $State.Config } catch { Write-CCBLogError server 'state retention' $_ }
    $last = Get-AppDataPath 'last-project.txt'
    if (Test-Path $last) {
        $lp = [IO.File]::ReadAllText($last).Trim()
        if ($lp -and (Test-Path -LiteralPath $lp -PathType Container) -and (Test-UnderOneDrive $lp)) { Set-Project $State $lp }
    }

    $listener = New-Object Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$port/")
    $listener.Start()
    $url = "http://localhost:$port/"
    Write-Host "StreamHub is running at $url  (Ctrl+C to stop)"
    Write-Host "Log: $(Get-CCBLogDir) (level $(Get-CCBLogLevel))"
    Write-CCBLog info server "Web app started on $url" (Get-StreamHubEnvironment $appRoot)
    $State.PreviewPort = $port   # the page check can open project pages through this server
    if (-not $NoBrowser) {
        # In the Copilot window (default), side by side with it, or in the default browser.
        $mode = if ($State.Config.appWindow) { "$($State.Config.appWindow)" } else { 'copilot-tab' }
        $edgePath = try { Get-EdgePath } catch { $null }
        try { Start-AppWindow -Url $url -Mode $mode -AppPort ([int]$State.Config.port) -CdpPort ([int]$State.Config.cdpPort) -EdgePath $edgePath }
        catch { Write-CCBLogError server 'Opening the app window' $_; Start-Process $url }
    }

    try {
        $pending = $listener.GetContextAsync()
        while ($listener.IsListening) {
            # Checked every pass (the app polls all the time, so not only when it is quiet).
            if ($handle.IsCompleted -and -not $State.Stop) {
                $why = Get-WorkerStopReason $worker
                Write-CCBLog info server "Task worker stopped: $why"
                $recent = @($restarts | Where-Object { $_ -gt (Get-Date).AddMinutes(-10) })
                if ($recent.Count -ge $maxRestarts) { Write-Warning "Agent worker stopped $($recent.Count + 1) times in 10 minutes: $why"; break }
                try { $worker.Dispose(); $rs.Dispose() } catch { }
                $null = Reset-AfterWorkerStop $State $why
                $w = & $startWorker
                $worker = $w.ps; $rs = $w.rs; $handle = $w.handle
                $restarts.Add((Get-Date))
                $State.Tasks.Enqueue(@{ kind = 'connect' })
                Write-CCBLog info server 'Task worker restarted'
            }
            if (-not $pending.Wait(250)) { continue }
            $ctx = $pending.Result
            $pending = $listener.GetContextAsync()
            $reqWatch = [Diagnostics.Stopwatch]::StartNew()
            $reqPath = $ctx.Request.Url.AbsolutePath
            try {
                $previewPrefix = "/preview/$($State.PreviewToken)/"
                if ($ctx.Request.Url.AbsolutePath.StartsWith($previewPrefix)) {
                    Send-PreviewFile $ctx $State $ctx.Request.Url.AbsolutePath.Substring($previewPrefix.Length)
                } elseif ($ctx.Request.Url.AbsolutePath.StartsWith('/api/')) {
                    $origin = $ctx.Request.Headers['Origin']
                    if (($origin -and $origin -ne "http://localhost:$port") -or $ctx.Request.Headers['X-CCB-Token'] -ne $token) {
                        Send-Json $ctx @{ error = 'forbidden' } 403
                        continue
                    }
                    Invoke-ApiRequest $ctx $State
                } elseif ($ctx.Request.HttpMethod -eq 'GET' -and $ctx.Request.Url.AbsolutePath -eq '/auth/graph') {
                    Send-GraphCallback $ctx $State   # the browser's return from the Copilot API sign-in
                } else {
                    Send-StaticFile $ctx $uiDir $token
                }
            } catch {
                if (Test-ClientGone $_.Exception) {
                    # The page went away before its answer was written (a reload, a closed or sleeping tab): nothing to report.
                    Write-CCBLog verbose server "$($ctx.Request.HttpMethod) $reqPath`: the page closed the connection before the answer was sent"
                    try { $ctx.Response.Abort() } catch { }
                    continue
                }
                $errId = New-CCBErrorId
                $help = Get-CCBErrorHelp $_.Exception.Message
                Write-CCBLogError server "$errId [$($help.code)] $($ctx.Request.HttpMethod) $reqPath" $_
                try { Send-Json $ctx @{ error = $_.Exception.Message; errId = $errId; code = $help.code; hint = $help.hint } 400 } catch { }
            }
            if ($reqPath -ne '/api/poll' -and $reqPath.StartsWith('/api/')) { Write-CCBLog verbose server "$($ctx.Request.HttpMethod) $reqPath ($($reqWatch.ElapsedMilliseconds) ms)" }
        }
    } finally {
        $State.Stop = $true
        $listener.Stop()
        if ($handle.AsyncWaitHandle.WaitOne(5000)) { $worker.EndInvoke($handle) | Out-Null }
        $worker.Dispose(); $rs.Dispose()
        Write-Host 'StreamHub stopped.'
    }
}

# The name from before the rename, for one start only: the start script of an older release keeps
# running right after it updated itself and starts the server under this name (see Config.psm1).
Set-Alias -Name Start-CCBridgeServer -Value Start-StreamHubServer   # pre-rename name

Export-ModuleMember -Function Start-StreamHubServer, Test-ClientGone -Alias Start-CCBridgeServer   # pre-rename name
