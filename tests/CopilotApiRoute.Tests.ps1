# Pester 3.4. The Chat API route in the agent (lib/Agent.psm1, Settings > Copilot APIs): messages go to
# the Copilot Chat API without Edge, a new chat is a new conversation, Researcher and Analyst are
# refused, a 401 gets one new token, files go as their synced address, and ACTION retrieve. Plus the
# settings, the prompt module and the action parser. Microsoft is never called: its parts are mocked.
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$env:STREAMHUB_STATE_ROOT = Join-Path $env:TEMP ('ccb-state-' + [guid]::NewGuid().ToString('N'))
Import-Module (Join-Path $root 'lib\Agent.psm1') -Force
Import-Module (Join-Path $root 'lib\Config.psm1') -Force
Import-Module (Join-Path $root 'lib\Prompts.psm1') -Force
Import-Module (Join-Path $root 'lib\Protocol.psm1') -Force

Describe 'Chat API route in the agent' {
    InModuleScope Agent {
        function New-RouteState([string]$Route = 'chat-api', [string]$Retrieval = 'off') {
            $cfg = [pscustomobject]@{ port = 8765; cdpPort = 9333; replyTimeoutSec = 60; agentTimeoutSec = 600; stallSec = 30; messagesPerChat = 30
                copilotApi = [pscustomobject]@{ route = $Route; retrieval = $Retrieval; tenantId = 'contoso.onmicrosoft.com'; clientId = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'; signInMethod = 'browser'; timeZone = 'Europe/Amsterdam'; webGrounding = 'off' } }
            New-AgentState -Config $cfg -AppRoot (Split-Path -Parent $PSScriptRoot)
        }

        It 'follows the setting' {
            Test-ApiRoute (New-RouteState 'chat-api') | Should Be $true
            Test-ApiRoute (New-RouteState 'browser') | Should Be $false
        }

        It 'sends through the Chat API in one conversation, without the Copilot tab' {
            Mock Get-Bridge { throw 'the Copilot tab must not be opened on the Chat API route' }
            Mock Get-GraphAccessToken { 'token-1' }
            Mock New-CopilotConversation { 'conv-1' }
            Mock Send-CopilotApiChat { $Body.locationHint.timeZone | Should Be 'Europe/Amsterdam'; $Body.contextualResources.webContext.isWebEnabled | Should Be $false; New-ApiReply -Text "reply to $($Body.message.text)" -ConversationId $ConversationId }
            $s = New-RouteState
            $r = Send-ToCopilot $s 'first'
            $r.Text | Should Be 'reply to first'
            $r.Source | Should Be 'api'
            $s.ApiConversationId | Should Be 'conv-1'
            $null = Send-ToCopilot $s 'second'
            Assert-MockCalled New-CopilotConversation -Times 1 -Exactly -Scope It
            Assert-MockCalled Send-CopilotApiChat -Times 2 -Exactly -Scope It -ParameterFilter { $ConversationId -eq 'conv-1' }
            Assert-MockCalled Get-Bridge -Times 0 -Exactly -Scope It
            $s.Throttle.used | Should Be 2   # counted here: the API reports no per-chat limit
        }

        It 'starts a new conversation for a new chat, without the Copilot tab' {
            Mock Get-Bridge { throw 'no tab' }
            $s = New-RouteState
            $s.ApiConversationId = 'old'; $s.ChatStarted = $true
            Start-NewChat $s -Force
            $s.ApiConversationId | Should Be $null
            $s.ChatStarted | Should Be $false
        }

        It 'refuses Researcher and Analyst on this route, saying how to use them' {
            Mock Get-GraphAccessToken { 'token-1' }
            { Send-ToCopilotApi (New-RouteState) 'x' -Agent 'Researcher' } | Should Throw 'set Settings > Copilot APIs'
        }

        It 'gets one new token after a 401 (with the claims challenge) and tries once more' {
            $script:calls = 0
            Mock Get-GraphAccessToken { 'token' }
            Mock New-CopilotConversation { 'conv-2' }
            Mock Send-CopilotApiChat {
                $script:calls++
                if ($script:calls -eq 1) { $ex = New-Object Exception 'The Copilot Chat API refused the sign-in (401)'; $ex.Data['status'] = 401; $ex.Data['claims'] = '{"access_token":{}}'; throw $ex }
                New-ApiReply -Text 'ok'
            }
            (Send-ToCopilotApi (New-RouteState) 'x').Text | Should Be 'ok'
            Assert-MockCalled Get-GraphAccessToken -ParameterFilter { $ForceRefresh -and $Claims -eq '{"access_token":{}}' } -Times 1 -Exactly -Scope It
        }

        It 'does not try a third time when the new token is refused too' {
            Mock Get-GraphAccessToken { 'token' }
            Mock New-CopilotConversation { 'conv-3' }
            Mock Send-CopilotApiChat { $ex = New-Object Exception 'refused (401)'; $ex.Data['status'] = 401; throw $ex }
            { Send-ToCopilotApi (New-RouteState) 'x' } | Should Throw 'refused (401)'
            Assert-MockCalled Send-CopilotApiChat -Times 2 -Exactly -Scope It
        }

        It 'attaches synced files as their web address and says which ones could not go' {
            Mock Get-SyncedWebUrl { if ($Path -like '*a.docx') { 'https://contoso.example/a.docx' } else { $null } }
            $a = Get-ApiFileUrls @('C:\x\a.docx', 'C:\y\b.png')
            @($a.urls) -join ',' | Should Be 'https://contoso.example/a.docx'
            @($a.notes)[0] | Should Match '^b\.png is not in a OneDrive or SharePoint folder'
        }

        It 'connects without Edge: ready with a sign-in, a clear message without one' {
            Mock Connect-Copilot { throw 'no Edge on this route' }
            Mock Get-GraphAccessToken { 'token' }
            $s = New-RouteState
            Start-CopilotConnect $s
            $s.Copilot | Should Be 'ready'
            Mock Get-GraphAccessToken { throw 'Not signed in to the Copilot APIs. Sign in under Settings > Copilot APIs.' }
            Start-CopilotConnect $s
            $s.Copilot | Should Be 'error'
            $s.CopilotMessage | Should Match 'Sign in under Settings > Copilot APIs'
            $s.NextConnectAttempt | Should Be $null   # nothing to retry until the person signs in
            Assert-MockCalled Connect-Copilot -Times 0 -Exactly -Scope It
        }

        It 'searches work files with ACTION retrieve only when it is on' {
            $off = Invoke-RetrieveAction (New-RouteState 'browser' 'off') ([pscustomobject]@{ type = 'retrieve'; arg = 'sharepoint'; body = 'travel policy' }) @{ id = 'a1'; action = 'retrieve' }
            $off.ok | Should Be $false
            $off.output | Should Match 'turned off'
            Mock Get-GraphAccessToken { 'token' }
            Mock Invoke-CopilotRetrieval { $Request.filterExpression | Should Be 'FileExtension:docx'; $Request.dataSource | Should Be 'oneDriveBusiness'; @('{"webUrl":"https://contoso.example/T.docx","extracts":[{"text":"Trains first."}]}' | ConvertFrom-Json) }
            $on = Invoke-RetrieveAction (New-RouteState 'browser' 'on') ([pscustomobject]@{ type = 'retrieve'; arg = 'onedrive'; body = "What is the travel policy?`nfilter: FileExtension:docx" }) @{ id = 'a2'; action = 'retrieve' }
            $on.ok | Should Be $true
            $on.output | Should Match 'Trains first\.'
            $bad = Invoke-RetrieveAction (New-RouteState 'browser' 'on') ([pscustomobject]@{ type = 'retrieve'; arg = 'mail'; body = 'x' }) @{ id = 'a3'; action = 'retrieve' }
            $bad.output | Should Match 'Unknown source'
        }
    }
}

Describe 'Copilot API settings, prompt module and action' {
    $app = Join-Path $env:TEMP ('ccb-apiset-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $null = New-Item -ItemType Directory -Force -Path (Join-Path $app 'config')
    Copy-Item (Join-Path $root 'config\harness.json') (Join-Path $app 'config\harness.json')

    It 'checks the ids, keeps them trimmed and resets an emptied field to the default' {
        Set-StreamHubSetting 'copilotApi.tenantId' ' contoso.onmicrosoft.com ' $app | Should Be 'contoso.onmicrosoft.com'
        { Set-StreamHubSetting 'copilotApi.clientId' 'not a guid' $app } | Should Throw 'must be a GUID'
        Set-StreamHubSetting 'copilotApi.clientId' 'AAAAAAAA-bbbb-cccc-dddd-eeeeeeeeeeee' $app | Should Be 'AAAAAAAA-bbbb-cccc-dddd-eeeeeeeeeeee'
        { Set-StreamHubSetting 'copilotApi.timeZone' 'Amsterdam time' $app } | Should Throw 'IANA'
        Set-StreamHubSetting 'copilotApi.timeZone' 'Europe/Amsterdam' $app | Should Be 'Europe/Amsterdam'
        Set-StreamHubSetting 'copilotApi.timeZone' '' $app | Should Be ''
        { Set-StreamHubSetting 'copilotApi.route' 'graph' $app } | Should Throw 'must be one of'
        $null = Set-StreamHubSetting 'copilotApi.route' 'chat-api' $app
        (Get-StreamHubConfig harness $app).copilotApi.route | Should Be 'chat-api'
        (Get-StreamHubConfig harness $app).copilotApi.signInMethod | Should Be 'browser'   # the rest keeps its defaults
        $t = @(Get-StreamHubSettings $app) | Where-Object key -eq 'copilotApi.tenantId'
        $t.type | Should Be 'text'
        $t.group | Should Be 'Copilot APIs'
        $t.placeholder | Should Be 'contoso.onmicrosoft.com'
    }

    It 'sends the retrieve action rules only when searching work files is in use' {
        @(Get-PromptModules 'Fix the bug' @{ Paths = @('a.ps1'); Traits = @(); Retrieval = $true }) -contains 'actions:retrieve' | Should Be $true
        @(Get-PromptModules 'Fix the bug' @{ Paths = @('a.ps1'); Traits = @() }) -contains 'actions:retrieve' | Should Be $false
        $part = Get-PromptPart $root 'actions:retrieve' @{}
        $part | Should Match 'ACTION retrieve sharepoint'
        $part | Should Not Match 'StreamHub'
    }

    It 'parses ACTION retrieve, but not a code block labelled retrieve' {
        $a = @(Get-ActionBlocks "Looking it up.`n`n``````text`nACTION retrieve onedrive`nWhat is the travel policy?`n``````")
        $a.Count | Should Be 1
        $a[0].type | Should Be 'retrieve'
        $a[0].arg | Should Be 'onedrive'
        @(Get-ActionBlocks "``````retrieve`nx`n``````").Count | Should Be 0
    }

    Remove-Item -Recurse -Force $app -ErrorAction SilentlyContinue
}

Remove-Item -Recurse -Force $env:STREAMHUB_STATE_ROOT -ErrorAction SilentlyContinue
