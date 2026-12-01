# Pester 3.4. The Microsoft 365 Copilot APIs (lib/CopilotApi.psm1): the chat message body, the streamed
# reply (server-sent events, from a local stand-in server), errors in plain words, the time zone and the
# Retrieval API request and result. The event shapes follow Microsoft's documented examples (ids invented).
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'lib\GraphAuth.psm1') -Force
Import-Module (Join-Path $root 'lib\CopilotApi.psm1') -Force

function New-ConversationEvent([string]$Reply, [int]$Turns = 0, [string]$State = 'active') {
    $msgs = @(@{ '@odata.type' = '#microsoft.graph.copilotConversationResponseMessage'; id = 'm1'; text = 'What is new?' })
    if ($Reply) { $msgs += @{ '@odata.type' = '#microsoft.graph.copilotConversationResponseMessage'; id = 'm2'; text = $Reply; attributions = @(@{ attributionType = 'citation'; providerDisplayName = 'Plan.docx'; seeMoreWebUrl = 'https://contoso.example/Plan.docx' }) } }
    ConvertTo-Json -Compress -Depth 6 -InputObject @{ id = 'conv-1'; displayName = 'Intermediate Conversation Update'; state = $State; turnCount = $Turns; messages = $msgs }
}

Describe 'Chat API message and reply parts' {
    It 'builds the body with the time zone, files as addresses and web search off when asked' {
        $b = New-CopilotChatBody 'Hi' 'Europe/Amsterdam' @('https://contoso.example/a.docx', '') $false
        $b.message.text | Should Be 'Hi'
        $b.locationHint.timeZone | Should Be 'Europe/Amsterdam'
        @($b.contextualResources.files).Count | Should Be 1
        $b.contextualResources.webContext.isWebEnabled | Should Be $false
        (New-CopilotChatBody 'Hi' 'Etc/UTC').ContainsKey('contextualResources') | Should Be $false
    }
    It 'takes the reply, not the prompt, from a conversation snapshot, with its sources' {
        $c = (New-ConversationEvent 'Three things changed.' 1) | ConvertFrom-Json
        $r = Get-ConversationReply $c 'What is new?'
        $r.text | Should Be 'Three things changed.'
        $refs = @(Get-ApiReferences $r.message)
        $refs[0].title | Should Be 'Plan.docx'
        $refs[0].url | Should Be 'https://contoso.example/Plan.docx'
        (Get-ConversationReply ((New-ConversationEvent '') | ConvertFrom-Json) 'What is new?').text | Should Be ''
    }
    It 'joins server-sent event lines into one data text per event' {
        $acc = @{}
        Read-SseData 'id:1' $acc | Should Be $null
        Read-SseData 'data: {"a":' $acc | Should Be $null
        Read-SseData 'data: 1}' $acc | Should Be $null
        Read-SseData '' $acc | Should BeExactly "{`"a`":`n1}"
        Read-SseData '' $acc | Should Be $null
        Read-SseData ': keep-alive' $acc | Should Be $null
    }
    It 'gives the reply every field the agent loop reads' {
        $r = New-ApiReply -Text 'x'
        foreach ($f in 'Cancelled', 'Text', 'Uncertain', 'Result', 'References', 'ProposedActions', 'ActionClaims', 'Throttling', 'Metering', 'Source') { $r.PSObject.Properties[$f] | Should Not Be $null }
        @($r.ProposedActions).Count | Should Be 0
        $r.Source | Should Be 'api'
    }
    It 'maps Windows time zones to IANA names and keeps a name set by hand' {
        Get-IanaTimeZone '' 'W. Europe Standard Time' | Should Be 'Europe/Berlin'
        Get-IanaTimeZone 'Europe/Amsterdam' 'Tokyo Standard Time' | Should Be 'Europe/Amsterdam'
        Get-IanaTimeZone 'America/Argentina/Buenos_Aires' 'UTC' | Should Be 'America/Argentina/Buenos_Aires'
        Get-IanaTimeZone '' 'Some Unknown Zone' | Should Be 'Etc/UTC'
    }
    It 'says what to do for a refused, throttled or timed-out request, and keeps a claims challenge' {
        Get-GraphApiError 403 '{"error":{"code":"Forbidden","message":"No license"}}' | Should Match 'Copilot licence'
        Get-GraphApiError 403 '{"error":{"code":"Forbidden","message":"No license"}}' | Should Match 'No license \(Forbidden\)'
        Get-GraphApiError 429 '' @{ 'Retry-After' = '30' } | Should Match 'in 30 seconds'
        Get-GraphApiError 504 '' | Should Match 'gateway timeouts'
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"access_token":{}}'))
        $ex = New-GraphApiException 401 '' @{ 'WWW-Authenticate' = "Bearer error=`"insufficient_claims`", claims=`"$b64`"" } 'The Copilot Chat API'
        $ex.Data['status'] | Should Be 401
        $ex.Data['claims'] | Should Be '{"access_token":{}}'
    }
}

Describe 'Chat API streamed reply (local stand-in server)' {
    $port = Get-FreeLoopbackPort
    $events = @((New-ConversationEvent '' 0), (New-ConversationEvent 'Three' 0), (New-ConversationEvent 'Three things changed.' 1))
    $sse = (@(for ($i = 0; $i -lt $events.Count; $i++) { "id:$i`ndata: $($events[$i])`n`n" }) -join '')
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript({
        param($Port, $Body)
        $l = New-Object Net.HttpListener; $l.Prefixes.Add("http://localhost:$Port/"); $l.Start()
        try {
            $ctx = $l.GetContext()
            $in = (New-Object IO.StreamReader($ctx.Request.InputStream)).ReadToEnd()
            $ctx.Response.ContentType = 'text/event-stream'
            $b = [Text.Encoding]::UTF8.GetBytes($(if ($ctx.Request.Url.AbsolutePath -like '*/chatOverStream' -and $in -match '"timeZone"') { $Body } else { '' }))
            # A pause before Stop: Stop right after Close resets the connection before the client read the end.
            $ctx.Response.OutputStream.Write($b, 0, $b.Length); $ctx.Response.Close(); Start-Sleep -Milliseconds 1500
        } finally { $l.Stop() }
    }).AddArgument($port).AddArgument($sse)
    $handle = $ps.BeginInvoke()
    Start-Sleep -Milliseconds 300
    & (Get-Module CopilotApi) { param($b) $script:GraphBase = $b } "http://localhost:$port"

    It 'reads the events to the end and returns the last full reply, reporting progress' {
        $script:seen = New-Object System.Collections.Generic.List[int]
        $progress = { param($t) $script:seen.Add($t.Length) }
        $r = Send-CopilotApiChat -Token 't' -ConversationId 'conv-1' -Body (New-CopilotChatBody 'What is new?' 'Etc/UTC') -TimeoutSec 20 -StallSec 10 -OnProgress $progress
        $r.Text | Should Be 'Three things changed.'
        $r.Result | Should Be 'Success'
        $r.Cancelled | Should Be $false
        @($r.References).Count | Should Be 1
        @($script:seen) -join ',' | Should Be '5,21'
    }

    & (Get-Module CopilotApi) { $script:GraphBase = 'https://graph.microsoft.com' }
    try { $null = $handle.AsyncWaitHandle.WaitOne(3000); $ps.Dispose(); $rs.Dispose() } catch { }
}

Describe 'Retrieval API' {
    It 'builds a request within Microsoft''s limits' {
        $r = ConvertTo-RetrievalRequest -Query "  What is   the travel policy? " -Source onedrive -Filter 'FileExtension:docx' -Max 50
        $r.queryString | Should BeExactly 'What is the travel policy?'
        $r.dataSource | Should Be 'oneDriveBusiness'
        $r.filterExpression | Should Be 'FileExtension:docx'
        $r.maximumNumberOfResults | Should Be 25
        (ConvertTo-RetrievalRequest -Query 'x').dataSource | Should Be 'sharePoint'
        { ConvertTo-RetrievalRequest -Query ('a' * 1501) } | Should Throw 'at most 1500'
        { ConvertTo-RetrievalRequest -Query 'x' -Source 'mail' } | Should Throw 'Unknown source'
        { ConvertTo-RetrievalRequest -Query '  ' } | Should Throw 'needs a question'
    }
    It 'formats the hits with their address, label and extracts, and says so when there are none' {
        $hits = @('{"webUrl":"https://contoso.example/sites/HR/Travel.docx","resourceType":"listItem","sensitivityLabel":{"displayName":"General"},"extracts":[{"text":"Trains  are  preferred.","relevanceScore":0.9}]}' | ConvertFrom-Json)
        $req = ConvertTo-RetrievalRequest -Query 'travel policy'
        $t = Format-RetrievalResult $hits $req
        $t | Should Match '1 result\(s\) from sharePoint'
        $t | Should Match 'Travel\.docx \[label: General\]'
        $t | Should Match '> Trains are preferred\.'
        Format-RetrievalResult @() $req | Should Match '^No results'
    }
}
