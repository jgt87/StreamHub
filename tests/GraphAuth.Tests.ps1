# Pester 3.4. Sign-in to the Microsoft 365 Copilot APIs (lib/GraphAuth.psm1): settings checks, the
# permissions per use, PKCE, the browser and admin consent answers, the DPAPI token cache, refresh,
# device code polling and claims challenges. No network: Invoke-GraphHttp is replaced.
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $root 'lib\GraphAuth.psm1') -Force

$script:Tenant = '11111111-2222-3333-4444-555555555555'
$script:Client = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'

# Global: a Mock body runs in the module's scope and sees only global functions.
function global:New-TestJwt([hashtable]$Claims) {
    $enc = { param($o) ConvertTo-Base64Url ([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $o -Compress))) }
    "$(& $enc @{ alg = 'none' }).$(& $enc $Claims).sig"
}

function New-TestSettings([string]$Route = 'chat-api', [string]$Retrieval = 'off', [string]$Method = 'browser') {
    @{ route = $Route; retrieval = $Retrieval; tenantId = $script:Tenant; clientId = $script:Client; signInMethod = $Method; timeZone = ''; webGrounding = 'on' }
}

function global:New-TokenAnswer([string]$Access = 'access-1', [string]$Refresh = 'refresh-1', [int]$ExpiresIn = 3600, [string]$Scp = 'Sites.Read.All Mail.Read People.Read.All OnlineMeetingTranscript.Read.All Chat.Read ChannelMessage.Read.All ExternalItem.Read.All') {
    $at = New-TestJwt @{ scp = $Scp; tag = $Access }
    $idt = New-TestJwt @{ preferred_username = 'ada@contoso.example'; name = 'Ada Example' }
    @{ status = 200; headers = @{}; body = (ConvertTo-Json -Compress -InputObject @{ token_type = 'Bearer'; access_token = $at; refresh_token = $Refresh; id_token = $idt; expires_in = $ExpiresIn; scope = $Scp }) }
}

Describe 'Copilot API settings and the app registration' {
    It 'accepts a tenant GUID or domain and a client GUID, and nothing else' {
        Test-GraphTenantId $script:Tenant | Should Be $true
        Test-GraphTenantId 'contoso.onmicrosoft.com' | Should Be $true
        Test-GraphTenantId 'common words' | Should Be $false
        Test-GraphTenantId '' | Should Be $false
        Test-GraphClientId $script:Client | Should Be $true
        Test-GraphClientId 'not-a-guid' | Should Be $false
    }
    It 'reads the settings with defaults, so an empty config uses the browser route' {
        $s = Get-GraphSettings ([pscustomobject]@{})
        $s.route | Should Be 'browser'; $s.retrieval | Should Be 'off'; $s.signInMethod | Should Be 'browser'; $s.webGrounding | Should Be 'on'
        $c = [pscustomobject]@{ copilotApi = [pscustomobject]@{ route = 'chat-api'; tenantId = " $($script:Tenant) " } }
        (Get-GraphSettings $c).tenantId | Should Be $script:Tenant
        Test-GraphWanted (Get-GraphSettings $c) | Should Be $true
    }
    It 'asks for all seven Chat API permissions, and the retrieval ones only when retrieval is on' {
        $chat = @(Get-GraphPermissionNames (New-TestSettings 'chat-api' 'off'))
        $chat.Count | Should Be 7
        $chat -contains 'OnlineMeetingTranscript.Read.All' | Should Be $true
        $chat -contains 'Files.Read.All' | Should Be $false
        $both = @(Get-GraphPermissionNames (New-TestSettings 'chat-api' 'on'))
        $both.Count | Should Be 8   # Sites.Read.All and ExternalItem.Read.All are in both lists once
        @(Get-GraphPermissionNames (New-TestSettings 'browser' 'on')) -join ' ' | Should Be 'Files.Read.All Sites.Read.All ExternalItem.Read.All'
        @(Get-GraphPermissionNames (New-TestSettings 'browser' 'off')).Count | Should Be 0
        $scope = Get-GraphScopeString (New-TestSettings 'browser' 'on')
        $scope | Should Match '^https://graph\.microsoft\.com/Files\.Read\.All '
        $scope | Should Match 'offline_access openid profile$'
    }
    It 'describes the registration: public client, loopback redirect without a port, delegated, no secret' {
        $r = Get-GraphRegistrationInfo (New-TestSettings)
        $r.redirectUri | Should BeExactly 'http://localhost/auth/graph'
        $r.platform | Should Be 'Mobile and desktop applications'
        $r.clientSecret | Should Match '^None'
        $r.permissionType | Should Match 'delegated'
        @($r.permissions).Count | Should Be 7
        Get-GraphRedirectUri 8765 | Should BeExactly 'http://localhost:8765/auth/graph'
    }
}

Describe 'Browser sign-in: PKCE, the authorize address and the answer' {
    It 'makes an S256 challenge of the verifier' {
        $p = New-GraphPkce
        $p.verifier.Length | Should Be 43
        $sha = [Security.Cryptography.SHA256]::Create()
        $p.challenge | Should BeExactly (ConvertTo-Base64Url ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($p.verifier))))
        $p.state | Should Not Be (New-GraphPkce).state
    }
    It 'builds the authorize address; a known account signs in again without the account picker' {
        $p = @{ verifier = 'v'; challenge = 'c'; state = 's1' }
        $u = Get-GraphAuthorizeUrl (New-TestSettings) $p 'http://localhost:8765/auth/graph'
        $u | Should Match "^https://login\.microsoftonline\.com/$($script:Tenant)/oauth2/v2\.0/authorize\?"
        $u | Should Match 'code_challenge_method=S256'
        $u | Should Match 'redirect_uri=http%3A%2F%2Flocalhost%3A8765%2Fauth%2Fgraph'
        $u | Should Match 'prompt=select_account'
        $h = Get-GraphAuthorizeUrl (New-TestSettings) $p 'http://localhost:8765/auth/graph' -LoginHint 'ada@contoso.example' -Claims '{"access_token":{}}'
        $h | Should Match 'login_hint=ada%40contoso\.example'
        $h | Should Not Match 'prompt='
        $h | Should Match 'claims=%7B'
    }
    It 'takes the code only when the state matches, and reports errors and admin consent' {
        (Get-AuthCallbackResult '?code=abc&state=s1' 's1').code | Should Be 'abc'
        (Get-AuthCallbackResult '?code=abc&state=other' 's1').error | Should Match 'state mismatch'
        (Get-AuthCallbackResult '?code=abc&state=s1' '').error | Should Match 'state mismatch'
        (Get-AuthCallbackResult '?error=access_denied&error_description=AADSTS65001%3A+no+consent&state=s1' 's1').error | Should Match 'granted consent'
        (Get-AuthCallbackResult '?admin_consent=True&tenant=t&state=s1' 's1').adminConsent | Should Be $true
        Get-QueryState '?a=1&state=x%2By' | Should BeExactly 'x+y'
    }
    It 'builds the admin consent address for the permissions in use' {
        $u = Get-GraphAdminConsentUrl (New-TestSettings 'browser' 'on') 'http://localhost:8765/auth/graph' 'st'
        $u | Should Match "/$($script:Tenant)/v2\.0/adminconsent\?client_id=$($script:Client)"
        $u | Should Match 'Files\.Read\.All'
        $u | Should Match 'state=st$'
    }
    It 'escapes text in the page the browser shows after the sign-in' {
        Get-AuthCallbackPage @{ error = '<script>x</script>' } | Should Not Match '<script>x'
        Get-AuthCallbackPage @{ code = 'c' } 'ada@contoso.example' | Should Match 'as ada@contoso\.example'
    }
}

Describe 'Token cache, refresh and device code' {
    $dir = Join-Path $env:TEMP ('ccb-graph-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $file = Join-Path $dir 'token.dat'

    It 'seals the cache for the Windows user: the token is not in the file as text' {
        $cache = ConvertTo-GraphTokenCache (((New-TokenAnswer 'secret-access').body) | ConvertFrom-Json) (New-TestSettings)
        $cache.account | Should Be 'ada@contoso.example'
        Save-GraphTokenCache $cache $file
        [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($file)) | Should Not Match 'refresh-1'
        (Read-GraphTokenCache $file).refreshToken | Should Be 'refresh-1'
        (Get-GraphStatus (New-TestSettings) $file).signedIn | Should Be $true
        @((Get-GraphStatus (New-TestSettings 'chat-api' 'on') $file).missing) -join ',' | Should Be 'Files.Read.All'
    }
    It 'gives the cached token while it is valid, without asking Microsoft' {
        Mock -ModuleName GraphAuth Invoke-GraphHttp { throw 'no network in tests' }
        $t = Get-GraphAccessToken (New-TestSettings) $file
        (Read-JwtClaims $t).tag | Should Be 'secret-access'
    }
    It 'refreshes an expired token and keeps the account; a claims challenge goes along' {
        Mock -ModuleName GraphAuth Invoke-GraphHttp {
            $Body | Should Match 'grant_type=refresh_token'
            $Body | Should Match 'claims=%7B%22access_token'
            $a = New-TokenAnswer 'access-2' 'refresh-2'
            $b = $a.body | ConvertFrom-Json; $b.PSObject.Properties.Remove('id_token')
            @{ status = 200; headers = @{}; body = ($b | ConvertTo-Json -Compress) }
        }
        $t = Get-GraphAccessToken (New-TestSettings) $file -Now (Get-Date).AddHours(3) -Claims '{"access_token":{"nbf":{"essential":true}}}'
        (Read-JwtClaims $t).tag | Should Be 'access-2'
        $c = Read-GraphTokenCache $file
        $c.refreshToken | Should Be 'refresh-2'
        $c.account | Should Be 'ada@contoso.example'
    }
    It 'deletes a revoked sign-in and says to sign in again' {
        Mock -ModuleName GraphAuth Invoke-GraphHttp { @{ status = 400; headers = @{}; body = '{"error":"invalid_grant","error_description":"AADSTS700082: The refresh token has expired."}' } }
        { Get-GraphAccessToken (New-TestSettings) $file -ForceRefresh } | Should Throw 'Not signed in to the Copilot APIs.'
        Test-Path $file | Should Be $false
    }
    It 'does not use a sign-in of another app registration' {
        Save-GraphTokenCache (ConvertTo-GraphTokenCache (((New-TokenAnswer).body) | ConvertFrom-Json) (New-TestSettings)) $file
        $other = New-TestSettings; $other.clientId = 'ffffffff-bbbb-cccc-dddd-eeeeeeeeeeee'
        { Get-GraphAccessToken $other $file } | Should Throw 'Not signed in'
        (Get-GraphStatus $other $file).otherApp | Should Be $true
        { Get-GraphAccessToken @{ tenantId = ''; clientId = '' } $file } | Should Throw 'not set up'
    }
    It 'polls a device code at its interval until the sign-in is done' {
        Mock -ModuleName GraphAuth Invoke-GraphHttp {
            if ($Uri -like '*/devicecode') { return @{ status = 200; headers = @{}; body = '{"device_code":"dc","user_code":"ABCD-EFGH","verification_uri":"https://microsoft.com/devicelogin","expires_in":900,"interval":5,"message":"m"}' } }
            if ($Body -match 'device_code=dc' -and $script:Polls -lt 1) { $script:Polls++; return @{ status = 400; headers = @{}; body = '{"error":"authorization_pending"}' } }
            New-TokenAnswer 'access-dc'
        }
        $script:Polls = 0
        $now = Get-Date
        $p = Start-GraphDeviceCode (New-TestSettings 'chat-api' 'off' 'device-code') -Now $now
        $p.userCode | Should Be 'ABCD-EFGH'
        Step-GraphDeviceCode (New-TestSettings) $p -Now $now -Path $file | Should Be 'pending'   # before the interval: no poll
        Step-GraphDeviceCode (New-TestSettings) $p -Now $now.AddSeconds(6) -Path $file | Should Be 'pending'
        Step-GraphDeviceCode (New-TestSettings) $p -Now $now.AddSeconds(12) -Path $file | Should Be 'done'
        (Read-JwtClaims (Read-GraphTokenCache $file).accessToken).tag | Should Be 'access-dc'
        { Step-GraphDeviceCode (New-TestSettings) $p -Now $now.AddMinutes(20) -Path $file } | Should Throw 'expired'
    }
    It 'reports a sign-in without every permission as incomplete, never as works' {
        $c = Get-GraphSignInCheck @{ account = 'ada@contoso.example'; missing = @('Mail.Read', 'Chat.Read') }
        $c.ok | Should Be $false
        $c.state | Should Be 'incomplete'
        $c.text | Should Match 'permissions are missing: Mail\.Read, Chat\.Read'
        $all = Get-GraphSignInCheck @{ account = 'ada@contoso.example'; missing = @() }
        $all.state | Should Be 'works'
        $all.text | Should Be 'Signed in as ada@contoso.example.'
    }
    It 'turns Microsoft error codes into what to change' {
        Get-GraphErrorText ([pscustomobject]@{ error = 'invalid_client'; error_description = 'AADSTS7000218: needs client_assertion' }) 400 | Should Match 'Allow public client flows'
        Get-GraphErrorText ([pscustomobject]@{ error = 'invalid_request'; error_description = 'AADSTS50011: redirect' }) 400 | Should Match 'http://localhost/auth/graph'
        Get-GraphErrorText $null 500 | Should Be 'HTTP 500'
    }
    It 'reads a claims challenge from WWW-Authenticate' {
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('{"access_token":{"nbf":{"essential":true}}}'))
        Get-ClaimsChallenge "Bearer realm=`"`", error=`"insufficient_claims`", claims=`"$b64`"" | Should Match '"nbf"'
        Get-ClaimsChallenge 'Bearer realm=""' | Should Be ''
    }

    Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue
}

Remove-Item function:global:New-TestJwt, function:global:New-TokenAnswer -ErrorAction SilentlyContinue
