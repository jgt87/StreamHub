# The Microsoft 365 Copilot APIs on Microsoft Graph, with the person's own sign-in (GraphAuth.psm1):
# - Chat API (preview, beta only): a conversation per Copilot chat, replies streamed as server-sent
#   events (chatOverStream). Text replies only: no agents, no files out, no Work IQ switch.
# - Retrieval API (v1.0): text extracts from SharePoint, OneDrive or Copilot connectors, for
#   ACTION retrieve. Read-only; at most 200 requests per user per hour (Microsoft's limit).
# Replies come back in the shape of Send-CopilotPrompt (CopilotBridge), with Source = 'api'.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'GraphAuth.psm1')

$script:GraphBase = 'https://graph.microsoft.com'

# Windows time zone ids to IANA names (Unicode CLDR windowsZones, territory 001), for the required
# locationHint.timeZone. A zone not listed here falls back to Etc/UTC; Settings > Copilot APIs > Time zone
# sets any IANA name.
$script:IanaZones = @{
    'Dateline Standard Time' = 'Etc/GMT+12'; 'UTC-11' = 'Etc/GMT+11'; 'Hawaiian Standard Time' = 'Pacific/Honolulu'; 'Alaskan Standard Time' = 'America/Anchorage'
    'Pacific Standard Time (Mexico)' = 'America/Tijuana'; 'Pacific Standard Time' = 'America/Los_Angeles'; 'US Mountain Standard Time' = 'America/Phoenix'
    'Mountain Standard Time (Mexico)' = 'America/Mazatlan'; 'Mountain Standard Time' = 'America/Denver'; 'Central America Standard Time' = 'America/Guatemala'
    'Central Standard Time' = 'America/Chicago'; 'Central Standard Time (Mexico)' = 'America/Mexico_City'; 'Canada Central Standard Time' = 'America/Regina'
    'SA Pacific Standard Time' = 'America/Bogota'; 'Eastern Standard Time (Mexico)' = 'America/Cancun'; 'Eastern Standard Time' = 'America/New_York'
    'US Eastern Standard Time' = 'America/Indianapolis'; 'Venezuela Standard Time' = 'America/Caracas'; 'Atlantic Standard Time' = 'America/Halifax'
    'SA Western Standard Time' = 'America/La_Paz'; 'Pacific SA Standard Time' = 'America/Santiago'; 'Newfoundland Standard Time' = 'America/St_Johns'
    'E. South America Standard Time' = 'America/Sao_Paulo'; 'Argentina Standard Time' = 'America/Buenos_Aires'; 'SA Eastern Standard Time' = 'America/Cayenne'
    'Greenland Standard Time' = 'America/Godthab'; 'Montevideo Standard Time' = 'America/Montevideo'; 'UTC-02' = 'Etc/GMT+2'; 'Azores Standard Time' = 'Atlantic/Azores'
    'Cape Verde Standard Time' = 'Atlantic/Cape_Verde'; 'UTC' = 'Etc/UTC'; 'GMT Standard Time' = 'Europe/London'; 'Greenwich Standard Time' = 'Atlantic/Reykjavik'
    'Morocco Standard Time' = 'Africa/Casablanca'; 'W. Europe Standard Time' = 'Europe/Berlin'; 'Central Europe Standard Time' = 'Europe/Budapest'
    'Romance Standard Time' = 'Europe/Paris'; 'Central European Standard Time' = 'Europe/Warsaw'; 'W. Central Africa Standard Time' = 'Africa/Lagos'
    'GTB Standard Time' = 'Europe/Bucharest'; 'Middle East Standard Time' = 'Asia/Beirut'; 'Egypt Standard Time' = 'Africa/Cairo'; 'E. Europe Standard Time' = 'Europe/Chisinau'
    'South Africa Standard Time' = 'Africa/Johannesburg'; 'FLE Standard Time' = 'Europe/Kiev'; 'Israel Standard Time' = 'Asia/Jerusalem'; 'Kaliningrad Standard Time' = 'Europe/Kaliningrad'
    'Jordan Standard Time' = 'Asia/Amman'; 'Arabic Standard Time' = 'Asia/Baghdad'; 'Turkey Standard Time' = 'Europe/Istanbul'; 'Arab Standard Time' = 'Asia/Riyadh'
    'Belarus Standard Time' = 'Europe/Minsk'; 'Russian Standard Time' = 'Europe/Moscow'; 'E. Africa Standard Time' = 'Africa/Nairobi'; 'Iran Standard Time' = 'Asia/Tehran'
    'Arabian Standard Time' = 'Asia/Dubai'; 'Azerbaijan Standard Time' = 'Asia/Baku'; 'Georgian Standard Time' = 'Asia/Tbilisi'; 'Caucasus Standard Time' = 'Asia/Yerevan'
    'Afghanistan Standard Time' = 'Asia/Kabul'; 'West Asia Standard Time' = 'Asia/Tashkent'; 'Ekaterinburg Standard Time' = 'Asia/Yekaterinburg'; 'Pakistan Standard Time' = 'Asia/Karachi'
    'India Standard Time' = 'Asia/Calcutta'; 'Sri Lanka Standard Time' = 'Asia/Colombo'; 'Nepal Standard Time' = 'Asia/Katmandu'; 'Central Asia Standard Time' = 'Asia/Almaty'
    'Bangladesh Standard Time' = 'Asia/Dhaka'; 'Myanmar Standard Time' = 'Asia/Rangoon'; 'SE Asia Standard Time' = 'Asia/Bangkok'; 'N. Central Asia Standard Time' = 'Asia/Novosibirsk'
    'China Standard Time' = 'Asia/Shanghai'; 'North Asia Standard Time' = 'Asia/Krasnoyarsk'; 'Singapore Standard Time' = 'Asia/Singapore'; 'W. Australia Standard Time' = 'Australia/Perth'
    'Taipei Standard Time' = 'Asia/Taipei'; 'Ulaanbaatar Standard Time' = 'Asia/Ulaanbaatar'; 'Tokyo Standard Time' = 'Asia/Tokyo'; 'Korea Standard Time' = 'Asia/Seoul'
    'Cen. Australia Standard Time' = 'Australia/Adelaide'; 'AUS Central Standard Time' = 'Australia/Darwin'; 'E. Australia Standard Time' = 'Australia/Brisbane'
    'AUS Eastern Standard Time' = 'Australia/Sydney'; 'West Pacific Standard Time' = 'Pacific/Port_Moresby'; 'Tasmania Standard Time' = 'Australia/Hobart'
    'Vladivostok Standard Time' = 'Asia/Vladivostok'; 'Central Pacific Standard Time' = 'Pacific/Guadalcanal'; 'New Zealand Standard Time' = 'Pacific/Auckland'
    'Fiji Standard Time' = 'Pacific/Fiji'; 'Tonga Standard Time' = 'Pacific/Tongatapu'; 'Samoa Standard Time' = 'Pacific/Apia'; 'Line Islands Standard Time' = 'Pacific/Kiritimati'
}

function Get-IanaTimeZone {
    <# The IANA time zone for the chat's location hint: the setting when it holds one, else Windows' zone. #>
    param([string]$Setting, [string]$WindowsId = ([TimeZoneInfo]::Local.Id))
    if ("$Setting".Trim() -match '^[A-Za-z_]+(/[A-Za-z0-9_+-]+){0,2}$' -and "$Setting".Contains('/')) { return "$Setting".Trim() }
    if ("$Setting".Trim() -eq 'UTC') { return 'Etc/UTC' }
    if ($script:IanaZones.ContainsKey($WindowsId)) { return $script:IanaZones[$WindowsId] }
    'Etc/UTC'
}

function Get-GraphApiError {
    <# A Microsoft Graph error answer in plain words, with what to do. #>
    param([int]$Status, [string]$Body, [hashtable]$Headers = @{}, [string]$What = 'The Copilot API')
    $msg = ''; $code = ''
    try { $e = ($Body | ConvertFrom-Json).error; $msg = "$($e.message)"; $code = "$($e.code)" } catch { }
    $said = if ($msg) { " Microsoft Graph said: $msg$(if ($code) { " ($code)" })" } else { '' }
    switch ($Status) {
        401 { return "$What refused the sign-in (401): sign in again under Settings > Copilot APIs.$said" }
        403 { return "$What refused the request (403). The account needs a Microsoft 365 Copilot licence, and an admin must grant consent for every permission listed under Settings > Copilot APIs.$said" }
        404 { return "$What was not found (404); the preview API may have changed or is not available in this tenant.$said" }
        429 {
            $after = if ($Headers['Retry-After']) { " Try again in $($Headers['Retry-After']) seconds." } else { '' }
            return "$What is throttled (429: too many requests).$after$said"
        }
        { $_ -in 502, 503, 504 } { return "$What did not answer in time ($Status). Long requests are prone to gateway timeouts: split the request, or use the browser route for long work.$said" }
    }
    "$What failed (HTTP $Status).$said"
}

function New-GraphApiException {
    <# The error of a Graph answer; a 401 with a Conditional Access claims challenge carries it in Data['claims']. #>
    param([int]$Status, [string]$Body, [hashtable]$Headers = @{}, [string]$What)
    $ex = New-Object Exception (Get-GraphApiError $Status $Body $Headers $What)
    $ex.Data['status'] = $Status
    $ex.Data['claims'] = Get-ClaimsChallenge "$($Headers['WWW-Authenticate'])"
    $ex
}

function Invoke-GraphJson {
    <# A JSON request to Microsoft Graph with the access token. Returns the parsed answer; throws in plain words. #>
    param([Parameter(Mandatory)][string]$Method, [Parameter(Mandatory)][string]$Path, $Body, [Parameter(Mandatory)][string]$Token, [string]$What = 'The Copilot API', [int]$TimeoutSec = 60)
    $json = if ($null -ne $Body) { ConvertTo-Json -InputObject $Body -Depth 10 -Compress } else { $null }
    $r = Invoke-GraphHttp -Method $Method -Uri "$($script:GraphBase)$Path" -Body $json -ContentType 'application/json' -Headers @{ Authorization = "Bearer $Token" } -TimeoutSec $TimeoutSec
    if ($r.status -lt 200 -or $r.status -ge 300) { throw (New-GraphApiException $r.status $r.body $r.headers $What) }
    if ("$($r.body)".Trim()) { $r.body | ConvertFrom-Json } else { $null }
}

function New-CopilotConversation {
    <# Starts a Copilot conversation (POST /beta/copilot/conversations with an empty body). Returns its id. #>
    param([Parameter(Mandatory)][string]$Token)
    $c = Invoke-GraphJson POST '/beta/copilot/conversations' @{} $Token 'The Copilot Chat API'
    if (-not $c -or -not $c.id) { throw 'The Copilot Chat API started no conversation (no id in its answer).' }
    "$($c.id)"
}

function New-CopilotChatBody {
    <# The body of one chat message: the text, the required location hint, files as context, web grounding. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text, [Parameter(Mandatory)][string]$TimeZone, [string[]]$FileUrls = @(), [bool]$Web = $true)
    $body = @{ message = @{ text = $Text }; locationHint = @{ timeZone = $TimeZone } }
    $res = @{}
    $urls = @($FileUrls | Where-Object { $_ })
    if ($urls.Count) { $res.files = @($urls | ForEach-Object { @{ uri = "$_" } }) }
    # Web grounding is on by default on Microsoft's side; off has to be said with every message.
    if (-not $Web) { $res.webContext = @{ isWebEnabled = $false } }
    if ($res.Count) { $body.contextualResources = $res }
    $body
}

function Get-ConversationReply {
    <# The assistant's reply in a conversation snapshot (an event of chatOverStream, or the /chat answer):
       the last message with text that is not the prompt sent. @{ text; message; state } #>
    param($Conversation, [string]$SentText)
    $sent = "$SentText".Trim()
    $msg = $null
    foreach ($m in @($Conversation.messages)) {
        if (-not $m -or -not $m.PSObject.Properties['text']) { continue }
        $t = "$($m.text)"
        if (-not $t.Trim()) { continue }
        $type = if ($m.PSObject.Properties['@odata.type']) { "$($m.'@odata.type')" } else { '' }
        if ($type -match 'RequestMessage$') { continue }
        if ($t.Trim() -eq $sent) { continue }
        $msg = $m
    }
    @{ text = $(if ($msg) { "$($msg.text)" } else { '' }); message = $msg; state = $(if ($Conversation.PSObject.Properties['state']) { "$($Conversation.state)" } else { '' }) }
}

function Get-ApiReferences($Message) {
    <# Sources the reply cites (attributions), as Get-ReplyReferences gives them: title, url, kind. #>
    if (-not $Message -or -not $Message.PSObject.Properties['attributions']) { return }
    $seen = @{}
    foreach ($a in @($Message.attributions)) {
        if (-not $a) { continue }
        $title = $null; $url = $null; $kind = $null
        foreach ($n in 'providerDisplayName', 'title', 'displayName') { if (-not $title -and $a.PSObject.Properties[$n] -and $a.$n) { $title = [string]$a.$n } }
        foreach ($n in 'seeMoreWebUrl', 'webUrl', 'url') { if (-not $url -and $a.PSObject.Properties[$n] -and $a.$n) { $url = [string]$a.$n } }
        foreach ($n in 'attributionSource', 'attributionType') { if (-not $kind -and $a.PSObject.Properties[$n] -and $a.$n) { $kind = [string]$a.$n } }
        if (-not $title -and -not $url) { continue }
        if ($seen.ContainsKey("$title|$url")) { continue }
        $seen["$title|$url"] = $true
        [pscustomobject]@{ title = $title; url = $url; kind = $kind }
    }
}

function Read-SseData {
    <# Adds one line of a server-sent event stream to $Acc (@{ data = list }); returns the event's data
       text when the line ends an event (an empty line), else $null. Lines "id:" and comments are skipped. #>
    param([AllowEmptyString()][string]$Line, [Parameter(Mandatory)][hashtable]$Acc)
    if ($null -eq $Acc.data) { $Acc.data = New-Object System.Collections.Generic.List[string] }
    if ($Line -eq '') {
        if (-not $Acc.data.Count) { return $null }
        $out = $Acc.data -join "`n"; $Acc.data.Clear(); return $out
    }
    if ($Line.StartsWith(':')) { return $null }
    if ($Line.StartsWith('data:')) { $v = $Line.Substring(5); if ($v.StartsWith(' ')) { $v = $v.Substring(1) }; $Acc.data.Add($v) }
    $null
}

function New-ApiReply {
    <# A reply object with every field Send-CopilotPrompt gives (the agent loop reads them all). #>
    param([string]$Text = '', [string]$SentText = '', [string]$Result = 'Success', [string]$ResultMessage = '', [string]$ConversationId, [switch]$Cancelled, $References = @(), [string[]]$ActionClaims = @())
    [pscustomobject]@{ Cancelled = [bool]$Cancelled; Text = $Text; ServerText = $Text; Uncertain = 0; SentText = $SentText; SentMatches = $true
        Result = $Result; ResultMessage = $ResultMessage; ConversationId = $ConversationId; Throttling = $null; Metering = $null
        References = @($References | Where-Object { $_ }); ProposedActions = @(); ActionClaims = @($ActionClaims | Where-Object { $_ }); Source = 'api' }
}

function Send-CopilotApiChat {
    <# Sends one message in a conversation and reads the streamed reply (chatOverStream). -OnProgress gets
       the reply text so far as it grows (as Send-CopilotPrompt does); -CancelCheck ends the wait (the reply so far comes back, Cancelled);
       -StallSec ends a stream that stays silent; -TimeoutSec caps the whole reply. #>
    param([Parameter(Mandatory)][string]$Token, [Parameter(Mandatory)][string]$ConversationId, [Parameter(Mandatory)]$Body,
        [int]$TimeoutSec = 300, [int]$StallSec = 90, [scriptblock]$OnProgress, [scriptblock]$CancelCheck)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $sentText = "$($Body.message.text)"
    $req = [Net.HttpWebRequest]::Create("$($script:GraphBase)/beta/copilot/conversations/$([Uri]::EscapeDataString($ConversationId))/chatOverStream")
    $req.Method = 'POST'; $req.ContentType = 'application/json'; $req.Accept = 'text/event-stream'; $req.UserAgent = 'StreamHub'
    $req.Headers['Authorization'] = "Bearer $Token"
    $req.Timeout = 60000; $req.ReadWriteTimeout = [Math]::Max(30, $TimeoutSec) * 1000
    $req.AllowReadStreamBuffering = $false
    if ($req.Proxy) { $req.Proxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials }
    $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Body -Depth 10 -Compress))
    $req.ContentLength = $bytes.Length
    $s = $req.GetRequestStream(); try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Dispose() }
    $res = $null
    try { $res = $req.GetResponse() }
    catch [Net.WebException] {
        if (-not $_.Exception.Response) { throw "The Copilot Chat API could not be reached: $($_.Exception.Message)" }
        $er = $_.Exception.Response
        try {
            $txt = (New-Object IO.StreamReader($er.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd()
            $h = @{}; foreach ($k in $er.Headers.AllKeys) { $h[$k] = $er.Headers[$k] }
            throw (New-GraphApiException ([int]$er.StatusCode) $txt $h 'The Copilot Chat API')
        } finally { $er.Close() }
    }
    $reply = @{ text = ''; message = $null; state = '' }
    $acc = @{}
    $started = Get-Date; $lastData = Get-Date; $cancelled = $false
    try {
        $reader = New-Object IO.StreamReader($res.GetResponseStream(), [Text.Encoding]::UTF8)
        while ($true) {
            $task = $reader.ReadLineAsync()
            while (-not $task.Wait(500)) {
                if ($CancelCheck -and (& $CancelCheck)) { $cancelled = $true; break }
                $now = Get-Date
                if (($now - $lastData).TotalSeconds -gt $StallSec) { throw "The Copilot Chat API sent nothing for $StallSec seconds; the reply was stopped." }
                if (($now - $started).TotalSeconds -gt $TimeoutSec) { throw "The Copilot Chat API reply took longer than $TimeoutSec seconds; it was stopped." }
            }
            if ($cancelled) { break }
            $line = $task.Result
            if ($null -eq $line) { $null = Read-SseData '' $acc; break }   # the stream ended
            $lastData = Get-Date
            $data = Read-SseData $line.TrimEnd("`r") $acc
            if ($null -eq $data) { continue }
            $conv = try { $data | ConvertFrom-Json } catch { $null }
            if (-not $conv) { continue }
            $r = Get-ConversationReply $conv $sentText
            if ($r.text) { $grew = $r.text.Length -ne $reply.text.Length; $reply = $r; if ($OnProgress -and $grew) { & $OnProgress $r.text } }
            elseif ($r.state) { $reply.state = $r.state }
        }
    } finally { try { $req.Abort() } catch { }; try { $res.Close() } catch { } }
    if ($reply.state -eq 'disengagedForRai') {
        return New-ApiReply -Text $reply.text -SentText $sentText -Result 'Disengaged' -ResultMessage 'Copilot ended this conversation (responsible AI). Start a new chat.' -ConversationId $ConversationId
    }
    New-ApiReply -Text $reply.text -SentText $sentText -ConversationId $ConversationId -Cancelled:$cancelled -References @(Get-ApiReferences $reply.message)
}

# --- Retrieval API ------------------------------------------------------------------------------

$script:RetrievalSources = @{ sharepoint = 'sharePoint'; onedrive = 'oneDriveBusiness'; connectors = 'externalItem' }

function ConvertTo-RetrievalRequest {
    <# The body of one retrieval: a question of at most 1500 characters, one data source, an optional
       KQL filter, at most 25 results. Throws on what Microsoft would refuse. #>
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Query, [string]$Source = 'sharepoint', [string]$Filter, [int]$Max = 10)
    $q = ($Query -replace '\s+', ' ').Trim()
    if (-not $q) { throw 'retrieve needs a question on the line after ACTION retrieve.' }
    if ($q.Length -gt 1500) { throw "The question is $($q.Length) characters; retrieve takes at most 1500 (one sentence)." }
    $key = "$Source".Trim().ToLowerInvariant()
    if (-not $key) { $key = 'sharepoint' }
    if (-not $script:RetrievalSources.ContainsKey($key)) { throw "Unknown source '$Source': use sharepoint, onedrive or connectors." }
    $b = @{ queryString = $q; dataSource = $script:RetrievalSources[$key]; maximumNumberOfResults = [Math]::Min(25, [Math]::Max(1, $Max)) }
    if ("$Filter".Trim()) { $b.filterExpression = "$Filter".Trim() }
    $b
}

function Invoke-CopilotRetrieval {
    <# One retrieval (POST /v1.0/copilot/retrieval). Returns the hits. #>
    param([Parameter(Mandatory)][string]$Token, [Parameter(Mandatory)][hashtable]$Request)
    $r = Invoke-GraphJson POST '/v1.0/copilot/retrieval' $Request $Token 'The Copilot Retrieval API'
    @($r.retrievalHits | Where-Object { $_ })
}

function Format-RetrievalResult {
    <# The hits as text for Copilot: address, sensitivity label and the extracts, within $MaxChars. #>
    param($Hits, [Parameter(Mandatory)][hashtable]$Request, [int]$MaxChars = 20000)
    $hits = @($Hits | Where-Object { $_ })
    $src = "$($Request.dataSource)"
    if (-not $hits.Count) { return "No results in $src for: $($Request.queryString)$(if ($Request.filterExpression) { " (filter: $($Request.filterExpression); a filter Microsoft cannot read is ignored)" }). Ask the user where the information is, or try other words." }
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine("$($hits.Count) result(s) from $src for: $($Request.queryString)")
    $n = 0
    foreach ($h in $hits) {
        $n++
        $label = if ($h.PSObject.Properties['sensitivityLabel'] -and $h.sensitivityLabel -and $h.sensitivityLabel.PSObject.Properties['displayName']) { " [label: $($h.sensitivityLabel.displayName)]" } else { '' }
        $part = "`n$n. $($h.webUrl)$label`n"
        foreach ($x in @($h.extracts | Where-Object { $_ })) {
            $t = ("$($x.text)" -replace '\s+', ' ').Trim()
            if ($t.Length -gt 2000) { $t = $t.Substring(0, 2000) + ' ...' }
            if ($t) { $part += "   > $t`n" }
        }
        if ($sb.Length + $part.Length -gt $MaxChars) { [void]$sb.AppendLine("`n(The other $($hits.Count - $n + 1) result(s) did not fit; ask a narrower question.)"); break }
        [void]$sb.Append($part)
    }
    [void]$sb.AppendLine("`nThese are extracts with the user's own access, not whole files. Cite the address of what you use.")
    $sb.ToString().TrimEnd()
}

Export-ModuleMember -Function New-GraphApiException, Get-IanaTimeZone, Get-GraphApiError, Invoke-GraphJson, New-CopilotConversation, New-CopilotChatBody, Get-ConversationReply, Get-ApiReferences, Read-SseData, New-ApiReply, Send-CopilotApiChat, ConvertTo-RetrievalRequest, Invoke-CopilotRetrieval, Format-RetrievalResult
