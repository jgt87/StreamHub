# Sign-in to Microsoft Graph for the Microsoft 365 Copilot APIs (Chat API, Retrieval API), with an
# app registration the organisation makes in Entra ID (Settings > Copilot APIs).
#
# - Delegated permissions only: the APIs refuse app-only tokens, so a person always signs in.
# - Public client, no client secret: a secret on each user's computer would not stay secret.
# - Sign-in in the browser: authorization code with PKCE and the loopback redirect
#   http://localhost/auth/graph (Entra ignores the port of a localhost redirect, so the moving web
#   app port keeps working). Or the device code flow, for tenants that allow it.
# - The tokens are kept in %LOCALAPPDATA%\StreamHub\graph\token.dat, sealed with DPAPI for the
#   Windows user; never in config, logs or OneDrive. Sign out deletes the file.

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AppPaths.psm1')

$script:RedirectPath = '/auth/graph'
$script:LoginHost = 'https://login.microsoftonline.com'
$script:GraphResource = 'https://graph.microsoft.com/'
# Microsoft's own list (learn.microsoft.com, Copilot Chat API): "You need all of these Microsoft Graph
# permissions to successfully call the Microsoft 365 Copilot Chat API."
$script:ChatScopes = @('Sites.Read.All', 'Mail.Read', 'People.Read.All', 'OnlineMeetingTranscript.Read.All', 'Chat.Read', 'ChannelMessage.Read.All', 'ExternalItem.Read.All')
# Retrieval API: SharePoint and OneDrive need both; Copilot connectors need ExternalItem.Read.All.
$script:RetrievalScopes = @('Files.Read.All', 'Sites.Read.All', 'ExternalItem.Read.All')
$script:GuidPattern = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
$script:DomainPattern = '^(?i)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'
$script:NotSignedIn = 'Not signed in to the Copilot APIs.'

function Get-GraphSettings {
    <# The Copilot API settings from the harness config (copilotApi.*), with defaults. #>
    param($Config)
    $c = if ($Config -and $Config.PSObject.Properties['copilotApi'] -and $Config.copilotApi) { $Config.copilotApi } else { $null }
    $get = { param($n, $d) if ($c -and $c.PSObject.Properties[$n] -and $null -ne $c.$n -and "$($c.$n)" -ne '') { "$($c.$n)".Trim() } else { $d } }
    @{
        route = (& $get 'route' 'browser')
        retrieval = (& $get 'retrieval' 'off')
        tenantId = (& $get 'tenantId' '')
        clientId = (& $get 'clientId' '')
        signInMethod = (& $get 'signInMethod' 'browser')
        timeZone = (& $get 'timeZone' '')
        webGrounding = (& $get 'webGrounding' 'on')
    }
}

function Test-GraphTenantId([string]$Value) {
    <# A directory (tenant) id: a GUID or a verified domain (contoso.onmicrosoft.com). Not common or
       consumers: the APIs take work accounts of one organisation only. #>
    $v = "$Value".Trim()
    ($v -match $script:GuidPattern) -or ($v -match $script:DomainPattern)
}

function Test-GraphClientId([string]$Value) { "$Value".Trim() -match $script:GuidPattern }

function Test-GraphConfigured($Settings) {
    (Test-GraphTenantId $Settings.tenantId) -and (Test-GraphClientId $Settings.clientId)
}

function Test-GraphWanted($Settings) {
    <# Whether the settings use the Copilot APIs at all (the chat route or retrieval). #>
    $Settings.route -eq 'chat-api' -or $Settings.retrieval -eq 'on'
}

function Get-GraphPermissionNames($Settings) {
    <# The delegated Microsoft Graph permissions the settings need, without duplicates, in a fixed order. #>
    $names = New-Object System.Collections.Generic.List[string]
    $want = @()
    if ($Settings.route -eq 'chat-api') { $want += $script:ChatScopes }
    if ($Settings.retrieval -eq 'on') { $want += $script:RetrievalScopes }
    foreach ($n in $want) { if (-not $names.Contains($n)) { $names.Add($n) } }
    $names.ToArray()
}

function Get-GraphScopeString($Settings) {
    <# The scope parameter of a sign-in: every permission as a Graph scope, plus offline_access (a
       refresh token), openid and profile (who signed in). #>
    $s = @(Get-GraphPermissionNames $Settings | ForEach-Object { "$($script:GraphResource)$_" })
    (@($s) + @('offline_access', 'openid', 'profile')) -join ' '
}

function Get-GraphRedirectUri([int]$Port) {
    <# The redirect address the sign-in returns to. Registered without a port; Entra ignores the port
       of a localhost redirect URI. #>
    if ($Port -gt 0) { "http://localhost:$Port$($script:RedirectPath)" } else { "http://localhost$($script:RedirectPath)" }
}

function Get-GraphRegistrationInfo($Settings) {
    <# What the app registration in Entra ID needs, shown in Settings > Copilot APIs for an admin to copy. #>
    [ordered]@{
        supportedAccounts = 'Accounts in this organizational directory only (single tenant)'
        platform = 'Mobile and desktop applications'
        redirectUri = (Get-GraphRedirectUri 0)
        publicClientFlows = 'Yes (Authentication > Advanced settings > Allow public client flows)'
        clientSecret = 'None: StreamHub is a public client and never uses a secret'
        permissionType = 'Microsoft Graph, delegated (application permissions are not supported by these APIs)'
        permissions = @(Get-GraphPermissionNames $Settings)
        adminConsent = 'Most of these permissions need an admin to grant consent for the organisation'
        licence = 'Every user needs a Microsoft 365 Copilot licence'
        cloud = 'Microsoft global cloud only (not US Government clouds or 21Vianet)'
    }
}

function ConvertTo-Base64Url([byte[]]$Bytes) {
    [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

function ConvertFrom-Base64Url([string]$Text) {
    $t = $Text.Replace('-', '+').Replace('_', '/')
    switch ($t.Length % 4) { 2 { $t += '==' } 3 { $t += '=' } }
    [Convert]::FromBase64String($t)
}

function New-GraphPkce {
    <# A PKCE pair (RFC 7636, S256) and a state value, from the system's random number generator. #>
    $rng = New-Object Security.Cryptography.RNGCryptoServiceProvider
    try {
        $b = New-Object byte[] 32; $rng.GetBytes($b); $verifier = ConvertTo-Base64Url $b
        $s = New-Object byte[] 16; $rng.GetBytes($s); $state = ConvertTo-Base64Url $s
    } finally { $rng.Dispose() }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $challenge = ConvertTo-Base64Url ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($verifier))) } finally { $sha.Dispose() }
    @{ verifier = $verifier; challenge = $challenge; state = $state }
}

function Get-GraphAuthorizeUrl {
    <# The address that starts a browser sign-in (authorization code with PKCE). #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)]$Pkce, [Parameter(Mandatory)][string]$RedirectUri, [string]$LoginHint, [string]$Claims)
    $q = [ordered]@{
        client_id = $Settings.clientId; response_type = 'code'; redirect_uri = $RedirectUri; response_mode = 'query'
        scope = (Get-GraphScopeString $Settings); state = $Pkce.state; code_challenge = $Pkce.challenge; code_challenge_method = 'S256'
    }
    # The account signed in before: Microsoft signs it in again without a choice when it can (single
    # sign-on in the browser profile); a first sign-in lets the person pick the work account.
    if ($LoginHint) { $q.login_hint = $LoginHint } else { $q.prompt = 'select_account' }
    # A Conditional Access claims challenge from Microsoft Graph goes along with the sign-in.
    if ($Claims) { $q.claims = $Claims }
    $pairs = foreach ($k in $q.Keys) { "$k=$([Uri]::EscapeDataString([string]$q[$k]))" }
    "$($script:LoginHost)/$([Uri]::EscapeDataString($Settings.tenantId))/oauth2/v2.0/authorize?" + ($pairs -join '&')
}

function Get-GraphAdminConsentUrl {
    <# The address an admin opens to grant consent for the whole organisation (Microsoft identity
       platform v2 admin consent endpoint). It returns to the same redirect URI as the sign-in. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$RedirectUri, [Parameter(Mandatory)][string]$State)
    $scope = (@(Get-GraphPermissionNames $Settings | ForEach-Object { "$($script:GraphResource)$_" }) -join ' ')
    "$($script:LoginHost)/$([Uri]::EscapeDataString($Settings.tenantId))/v2.0/adminconsent?client_id=$([Uri]::EscapeDataString($Settings.clientId))&scope=$([Uri]::EscapeDataString($scope))&redirect_uri=$([Uri]::EscapeDataString($RedirectUri))&state=$([Uri]::EscapeDataString($State))"
}

function Get-ClaimsChallenge {
    <# The claims a Microsoft Graph 401 asks for (Conditional Access, Continuous Access Evaluation):
       the claims="..." of WWW-Authenticate with error="insufficient_claims", decoded from base64, or ''. #>
    param([string]$Header)
    if ("$Header" -notmatch 'insufficient_claims') { return '' }
    $m = [regex]::Match("$Header", 'claims="([^"]+)"')
    if (-not $m.Success) { return '' }
    try { [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($m.Groups[1].Value)) } catch { '' }
}

function Read-JwtClaims([string]$Jwt) {
    <# The claims of a token (not checked: only to show who signed in and what was granted). #>
    $parts = "$Jwt".Split('.')
    if ($parts.Count -lt 2) { return $null }
    try { [Text.Encoding]::UTF8.GetString((ConvertFrom-Base64Url $parts[1])) | ConvertFrom-Json } catch { $null }
}

function Get-GraphErrorText {
    <# A token endpoint error in plain words, with what to change. $Body: the parsed error answer. #>
    param($Body, [int]$Status)
    $code = if ($Body -and $Body.PSObject.Properties['error']) { "$($Body.error)" } else { '' }
    $desc = if ($Body -and $Body.PSObject.Properties['error_description']) { "$($Body.error_description)".Split("`n")[0].Trim() } else { '' }
    $aad = [regex]::Match($desc, 'AADSTS\d+').Value
    $fix = switch -Regex ($aad) {
        '^AADSTS65001$' { 'An admin has not granted consent for the permissions yet (Entra ID > App registrations > API permissions > Grant admin consent).'; break }
        '^AADSTS700016$' { 'The Client ID is not an app registration in this tenant: check the Tenant ID and Client ID in Settings > Copilot APIs.'; break }
        '^AADSTS90002$' { 'The Tenant ID is not known: check it in Settings > Copilot APIs.'; break }
        '^AADSTS50011$' { "The redirect URI is not registered: add $(Get-GraphRedirectUri 0) under Mobile and desktop applications."; break }
        '^AADSTS7000218$' { 'The app registration does not allow public client flows: turn on Authentication > Allow public client flows.'; break }
        '^AADSTS70002$' { 'The app registration does not allow public client flows: turn on Authentication > Allow public client flows.'; break }
        '^AADSTS50076$|^AADSTS50079$' { 'The organisation asks for multi-factor authentication: sign in again.'; break }
        '^AADSTS53003$' { 'A Conditional Access policy of the organisation blocked this sign-in; ask an admin.'; break }
        '^AADSTS700082$|^AADSTS70008$|^AADSTS50173$' { 'The sign-in expired: sign in again.'; break }
        default { '' }
    }
    $text = if ($desc) { $desc } elseif ($code) { $code } else { "HTTP $Status" }
    if ($fix) { "$fix ($text)" } else { $text }
}

function Invoke-GraphHttp {
    <# One HTTPS request. Returns @{ status; body (text); headers }; never throws for an HTTP error
       answer, only when there is no answer at all. Tests replace this function (Mock). #>
    param([Parameter(Mandatory)][string]$Method, [Parameter(Mandatory)][string]$Uri, [string]$Body, [string]$ContentType, [hashtable]$Headers = @{}, [int]$TimeoutSec = 60)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest]::Create($Uri)
    $req.Method = $Method
    $req.Timeout = $TimeoutSec * 1000; $req.ReadWriteTimeout = $TimeoutSec * 1000
    $req.UserAgent = 'StreamHub'
    if ($req.Proxy) { $req.Proxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials }
    foreach ($k in $Headers.Keys) { $req.Headers[$k] = [string]$Headers[$k] }
    if ($null -ne $Body -and $Method -ne 'GET') {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
        $req.ContentType = $ContentType
        $req.ContentLength = $bytes.Length
        $s = $req.GetRequestStream(); try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Dispose() }
    }
    $res = $null
    try { $res = $req.GetResponse() }
    catch [Net.WebException] { if ($_.Exception.Response) { $res = $_.Exception.Response } else { throw } }
    try {
        $reader = New-Object IO.StreamReader($res.GetResponseStream(), [Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $h = @{}; foreach ($k in $res.Headers.AllKeys) { $h[$k] = $res.Headers[$k] }
        @{ status = [int]$res.StatusCode; body = $text; headers = $h }
    } finally { $res.Close() }
}

function ConvertTo-FormBody([hashtable]$Form) {
    (@(foreach ($k in $Form.Keys) { "$k=$([Uri]::EscapeDataString([string]$Form[$k]))" }) -join '&')
}

function Invoke-GraphTokenRequest {
    <# POST to the token endpoint. Returns the parsed answer; throws the error in plain words. -Pending:
       authorization_pending / slow_down come back as @{ pending = $true } (device code polling). #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][hashtable]$Form, [switch]$Pending)
    $uri = "$($script:LoginHost)/$([Uri]::EscapeDataString($Settings.tenantId))/oauth2/v2.0/token"
    $r = Invoke-GraphHttp -Method POST -Uri $uri -Body (ConvertTo-FormBody $Form) -ContentType 'application/x-www-form-urlencoded' -TimeoutSec 30
    $body = try { $r.body | ConvertFrom-Json } catch { $null }
    if ($r.status -ge 200 -and $r.status -lt 300 -and $body -and $body.PSObject.Properties['access_token']) { return $body }
    $code = if ($body -and $body.PSObject.Properties['error']) { "$($body.error)" } else { '' }
    if ($Pending -and $code -in 'authorization_pending', 'slow_down') { return [pscustomobject]@{ pending = $true; slowDown = ($code -eq 'slow_down') } }
    throw "Microsoft sign-in failed: $(Get-GraphErrorText $body $r.status)"
}

function Get-GraphTokenFile { Get-AppDataPath 'graph\token.dat' }   # at call time: the data folder can move at start

function Save-GraphTokenCache {
    <# Writes the cache sealed with DPAPI (CurrentUser), through a temporary file. #>
    param([Parameter(Mandatory)]$Cache, [string]$Path = (Get-GraphTokenFile))
    Add-Type -AssemblyName System.Security
    $json = ConvertTo-Json -InputObject $Cache -Depth 5 -Compress
    $sealed = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($json), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
    $tmp = "$Path.$PID.tmp"
    [IO.File]::WriteAllBytes($tmp, $sealed)
    for ($i = 0; ; $i++) {
        # [NullString]::Value: PowerShell would pass $null as "" (no backup file), which Replace refuses.
        try { if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($tmp, $Path, [NullString]::Value) } else { [IO.File]::Move($tmp, $Path) }; break }
        catch { if ($i -ge 4) { throw }; Start-Sleep -Milliseconds 200 }   # the other process (web app or MCP server) is reading it
    }
}

function Read-GraphTokenCache {
    <# The cache, or $null when there is none or it cannot be opened (another Windows user, damaged). #>
    param([string]$Path = (Get-GraphTokenFile))
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    Add-Type -AssemblyName System.Security
    try {
        $plain = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($Path), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
        [Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json
    } catch { $null }
}

function Clear-GraphTokenCache {
    param([string]$Path = (Get-GraphTokenFile))
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
}

function ConvertTo-GraphTokenCache {
    <# The cache kept from a token answer. A refresh answer without a new id token keeps the account
       of the earlier cache. #>
    param([Parameter(Mandatory)]$Answer, [Parameter(Mandatory)]$Settings, $Previous, [datetime]$Now = (Get-Date))
    $id = if ($Answer.PSObject.Properties['id_token'] -and $Answer.id_token) { Read-JwtClaims $Answer.id_token } else { $null }
    $access = Read-JwtClaims $Answer.access_token
    $account = if ($id -and $id.PSObject.Properties['preferred_username']) { "$($id.preferred_username)" } elseif ($Previous) { "$($Previous.account)" } else { '' }
    $name = if ($id -and $id.PSObject.Properties['name']) { "$($id.name)" } elseif ($Previous) { "$($Previous.name)" } else { '' }
    $granted = if ($access -and $access.PSObject.Properties['scp']) { "$($access.scp)" } elseif ($Answer.PSObject.Properties['scope']) { "$($Answer.scope)" } else { '' }
    $refresh = if ($Answer.PSObject.Properties['refresh_token'] -and $Answer.refresh_token) { "$($Answer.refresh_token)" } elseif ($Previous) { "$($Previous.refreshToken)" } else { '' }
    [pscustomobject]@{
        tenantId = $Settings.tenantId; clientId = $Settings.clientId; account = $account; name = $name
        accessToken = "$($Answer.access_token)"; refreshToken = $refresh
        expiresAt = $Now.AddSeconds([Math]::Max(60, [int]$Answer.expires_in - 120)).ToUniversalTime().ToString('o')
        scopes = $granted; signedInAt = $(if ($Previous -and $Previous.signedInAt) { "$($Previous.signedInAt)" } else { $Now.ToUniversalTime().ToString('o') })
    }
}

function Test-GraphCacheFits($Cache, $Settings) {
    <# The cache belongs to the tenant and app now set (a changed Tenant ID or Client ID needs a new sign-in). #>
    $Cache -and "$($Cache.tenantId)" -eq $Settings.tenantId -and "$($Cache.clientId)" -eq $Settings.clientId
}

function Get-GraphMissingScopes($Cache, $Settings) {
    <# Permissions the settings need that the signed-in token does not carry (not granted, or added
       to the settings after the sign-in). #>
    $have = @("$($Cache.scopes)".Split(' ') | Where-Object { $_ } | ForEach-Object { ($_ -replace '^https://graph\.microsoft\.com/', '').ToLowerInvariant() })
    @(Get-GraphPermissionNames $Settings | Where-Object { $have -notcontains $_.ToLowerInvariant() })
}

function Complete-GraphAuthCode {
    <# Exchanges the code from the browser sign-in for tokens and keeps them. Returns the cache. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][string]$Code, [Parameter(Mandatory)][string]$Verifier, [Parameter(Mandatory)][string]$RedirectUri, [string]$Path = (Get-GraphTokenFile))
    $a = Invoke-GraphTokenRequest $Settings @{ client_id = $Settings.clientId; grant_type = 'authorization_code'; code = $Code; redirect_uri = $RedirectUri; code_verifier = $Verifier; scope = (Get-GraphScopeString $Settings) }
    $cache = ConvertTo-GraphTokenCache $a $Settings
    Save-GraphTokenCache $cache $Path
    $cache
}

function Start-GraphDeviceCode {
    <# Starts a device code sign-in. Returns @{ deviceCode; userCode; verificationUri; expiresAt; interval; nextPoll; message }. #>
    param([Parameter(Mandatory)]$Settings, [datetime]$Now = (Get-Date))
    $uri = "$($script:LoginHost)/$([Uri]::EscapeDataString($Settings.tenantId))/oauth2/v2.0/devicecode"
    $r = Invoke-GraphHttp -Method POST -Uri $uri -Body (ConvertTo-FormBody @{ client_id = $Settings.clientId; scope = (Get-GraphScopeString $Settings) }) -ContentType 'application/x-www-form-urlencoded' -TimeoutSec 30
    $b = try { $r.body | ConvertFrom-Json } catch { $null }
    if ($r.status -ne 200 -or -not $b -or -not $b.PSObject.Properties['device_code']) { throw "Microsoft sign-in failed: $(Get-GraphErrorText $b $r.status)" }
    $interval = [Math]::Max(1, [int]$b.interval)
    @{ deviceCode = "$($b.device_code)"; userCode = "$($b.user_code)"; verificationUri = "$($b.verification_uri)"; interval = $interval
        expiresAt = $Now.AddSeconds([int]$b.expires_in); nextPoll = $Now.AddSeconds($interval); message = "$($b.message)"; tenantId = $Settings.tenantId; clientId = $Settings.clientId }
}

function Step-GraphDeviceCode {
    <# One poll of a device code sign-in, when its interval has passed. Returns 'pending' or 'done'
       (the cache is saved); throws when it was declined, expired or failed. #>
    param([Parameter(Mandatory)]$Settings, [Parameter(Mandatory)][hashtable]$Pending, [datetime]$Now = (Get-Date), [string]$Path = (Get-GraphTokenFile))
    if ($Now -ge [datetime]$Pending.expiresAt) { throw 'The sign-in code expired before the sign-in was completed: start the sign-in again.' }
    if ($Now -lt [datetime]$Pending.nextPoll) { return 'pending' }
    $a = Invoke-GraphTokenRequest $Settings @{ client_id = $Settings.clientId; grant_type = 'urn:ietf:params:oauth:grant-type:device_code'; device_code = $Pending.deviceCode } -Pending
    if ($a.PSObject.Properties['pending'] -and $a.pending) {
        if ($a.slowDown) { $Pending.interval = [int]$Pending.interval + 5 }
        $Pending.nextPoll = $Now.AddSeconds([int]$Pending.interval)
        return 'pending'
    }
    Save-GraphTokenCache (ConvertTo-GraphTokenCache $a $Settings) $Path
    'done'
}

function Get-GraphAccessToken {
    <# A valid access token for the settings now in force, refreshed when it is about to expire.
       Throws "Not signed in to the Copilot APIs." (plus what to do) when there is none. #>
    param([Parameter(Mandatory)]$Settings, [string]$Path = (Get-GraphTokenFile), [datetime]$Now = (Get-Date), [switch]$ForceRefresh, [string]$Claims)
    if ($Claims) { $ForceRefresh = $true }   # a claims challenge: the token in hand no longer counts
    if (-not (Test-GraphConfigured $Settings)) { throw "The Copilot APIs are not set up: enter the Tenant ID and Client ID of the app registration in Settings > Copilot APIs." }
    $cache = Read-GraphTokenCache $Path
    if (-not (Test-GraphCacheFits $cache $Settings)) { throw "$($script:NotSignedIn) Sign in under Settings > Copilot APIs." }
    if (-not $ForceRefresh -and $cache.accessToken -and $Now.ToUniversalTime() -lt ([datetime]::Parse("$($cache.expiresAt)").ToUniversalTime())) { return "$($cache.accessToken)" }
    if (-not $cache.refreshToken) { throw "$($script:NotSignedIn) Sign in under Settings > Copilot APIs." }
    try {
        $form = @{ client_id = $Settings.clientId; grant_type = 'refresh_token'; refresh_token = "$($cache.refreshToken)"; scope = (Get-GraphScopeString $Settings) }
        if ($Claims) { $form.claims = $Claims }
        $a = Invoke-GraphTokenRequest $Settings $form
    } catch {
        # invalid_grant / interaction_required: the refresh token was revoked or expired, or the
        # organisation asks for more (multi-factor, a compliant device): the person signs in again.
        if ("$($_.Exception.Message)" -match 'AADSTS(700082|70008|50173|50076|50079|65001|50158|53000|53001)|invalid_grant|interaction_required') { Clear-GraphTokenCache $Path; throw "$($script:NotSignedIn) $($_.Exception.Message) Sign in again under Settings > Copilot APIs." }
        throw
    }
    $new = ConvertTo-GraphTokenCache $a $Settings -Previous $cache -Now $Now
    Save-GraphTokenCache $new $Path
    "$($new.accessToken)"
}

function Test-GraphNotSignedIn($ErrorRecord) { "$($ErrorRecord.Exception.Message)".StartsWith($script:NotSignedIn) }

function Get-GraphStatus {
    <# What Settings > Copilot APIs shows: set up, signed in as, until when, permissions missing. No network call. #>
    param([Parameter(Mandatory)]$Settings, [string]$Path = (Get-GraphTokenFile))
    $cache = Read-GraphTokenCache $Path
    $fits = Test-GraphCacheFits $cache $Settings
    [ordered]@{
        wanted = [bool](Test-GraphWanted $Settings)
        configured = [bool](Test-GraphConfigured $Settings)
        tenantOk = [bool](Test-GraphTenantId $Settings.tenantId)
        clientOk = [bool](Test-GraphClientId $Settings.clientId)
        signedIn = [bool]($fits -and $cache.refreshToken)
        account = $(if ($fits) { "$($cache.account)" } else { '' })
        name = $(if ($fits) { "$($cache.name)" } else { '' })
        signedInAt = $(if ($fits) { "$($cache.signedInAt)" } else { '' })
        otherApp = [bool]($cache -and -not $fits)
        missing = @(if ($fits) { Get-GraphMissingScopes $cache $Settings })
    }
}

function Get-GraphSignInCheck {
    <# The Sign-in line of Test connection, from Get-GraphStatus: works only when every permission the
       settings need was granted; a sign-in without some of them is incomplete (not "works"), with
       the names and what to do. @{ name; ok; state (works | incomplete); text } #>
    param([Parameter(Mandatory)]$Status)
    $missing = @($Status.missing | Where-Object { $_ })
    if ($missing.Count) {
        return @{ name = 'Sign-in'; ok = $false; state = 'incomplete'; text = "Signed in as $($Status.account), but these permissions are missing: $($missing -join ', '). Ask an admin to grant consent (Grant admin consent below), then sign in again." }
    }
    @{ name = 'Sign-in'; ok = $true; state = 'works'; text = "Signed in as $($Status.account)." }
}

function Read-LoopbackAuthCode {
    <# For a program without the web app (the MCP server): listens once on http://localhost:PORT/auth/graph/
       for the browser's return and answers it with a short page. Returns @{ code } or @{ error }. #>
    param([Parameter(Mandatory)][int]$Port, [Parameter(Mandatory)][string]$State, [int]$TimeoutSec = 300, [scriptblock]$CancelCheck)
    $listener = New-Object Net.HttpListener
    $listener.Prefixes.Add("http://localhost:$Port$($script:RedirectPath)/")
    $listener.Start()
    try {
        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        $pending = $listener.GetContextAsync()
        while ((Get-Date) -lt $deadline) {
            if ($CancelCheck -and (& $CancelCheck)) { return @{ error = 'The sign-in was cancelled.' } }
            if (-not $pending.Wait(500)) { continue }
            $ctx = $pending.Result
            $r = Get-AuthCallbackResult $ctx.Request.Url.Query $State
            $html = Get-AuthCallbackPage $r
            $bytes = [Text.Encoding]::UTF8.GetBytes($html)
            $ctx.Response.ContentType = 'text/html; charset=utf-8'; $ctx.Response.ContentLength64 = $bytes.Length
            $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length); $ctx.Response.Close()
            return $r
        }
        @{ error = "The sign-in was not completed within $([int]($TimeoutSec / 60)) minutes." }
    } finally { $listener.Stop(); $listener.Close() }
}

function Get-QueryState([string]$Query) {
    <# The state parameter of a redirect's query, to tell a sign-in answer from an admin consent answer. #>
    $m = [regex]::Match("$Query", '(?:^|[?&])state=([^&]*)')
    if ($m.Success) { [Uri]::UnescapeDataString($m.Groups[1].Value) } else { '' }
}

function Get-AuthCallbackResult {
    <# The query of the browser's return to the redirect URI: @{ code } when the state matches, else @{ error }. #>
    param([string]$Query, [string]$State)
    $q = @{}
    foreach ($pair in "$Query".TrimStart('?').Split('&')) {
        if (-not $pair) { continue }
        $kv = $pair.Split('=', 2)
        $q[[Uri]::UnescapeDataString($kv[0])] = $(if ($kv.Count -gt 1) { [Uri]::UnescapeDataString($kv[1].Replace('+', ' ')) } else { '' })
    }
    if (-not $State -or $q['state'] -ne $State) { return @{ error = 'This answer does not belong to a sign-in StreamHub started (state mismatch). Start it again.' } }
    if ($q['error']) { return @{ error = "Microsoft sign-in failed: $(Get-GraphErrorText ([pscustomobject]@{ error = $q['error']; error_description = $q['error_description'] }) 400)" } }
    if ("$($q['admin_consent'])" -eq 'True') { return @{ adminConsent = $true } }
    if (-not $q['code']) { return @{ error = 'The sign-in answer carried no code. Start the sign-in again.' } }
    @{ code = $q['code'] }
}

function Get-AuthCallbackPage($Result, [string]$Account) {
    <# The short page the browser shows after the sign-in. #>
    $enc = { param($t) [Net.WebUtility]::HtmlEncode("$t") }
    $msg = if ($Result.error) { "<h1>Sign-in not completed</h1><p>$(& $enc $Result.error)</p>" }
           elseif ($Result.adminConsent) { '<h1>Consent granted</h1><p>The permissions are granted for the organisation. Go back to StreamHub and sign in. You can close this tab.</p>' }
           else { "<h1>Signed in</h1><p>StreamHub can use the Microsoft 365 Copilot APIs$(if ($Account) { " as $(& $enc $Account)" }). You can close this tab.</p>" }
    "<!doctype html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>StreamHub sign-in</title><style>body{font:14px/1.5 'Segoe UI',system-ui,sans-serif;margin:48px;color:#1f1f1f;background:#fff}h1{font-size:18px;font-weight:600}</style></head><body>$msg</body></html>"
}

function Get-FreeLoopbackPort {
    $l = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, 0)
    $l.Start(); try { ([Net.IPEndPoint]$l.LocalEndpoint).Port } finally { $l.Stop() }
}

Export-ModuleMember -Function Get-GraphSignInCheck, Get-GraphAdminConsentUrl, Get-ClaimsChallenge, Get-QueryState, Get-GraphSettings, Test-GraphTenantId, Test-GraphClientId, Test-GraphConfigured, Test-GraphWanted, Get-GraphPermissionNames, Get-GraphScopeString, Get-GraphRedirectUri, Get-GraphRegistrationInfo, ConvertTo-Base64Url, ConvertFrom-Base64Url, New-GraphPkce, Get-GraphAuthorizeUrl, Read-JwtClaims, Get-GraphErrorText, Invoke-GraphHttp, Invoke-GraphTokenRequest, Get-GraphTokenFile, Save-GraphTokenCache, Read-GraphTokenCache, Clear-GraphTokenCache, ConvertTo-GraphTokenCache, Test-GraphCacheFits, Get-GraphMissingScopes, Complete-GraphAuthCode, Start-GraphDeviceCode, Step-GraphDeviceCode, Get-GraphAccessToken, Test-GraphNotSignedIn, Get-GraphStatus, Read-LoopbackAuthCode, Get-AuthCallbackResult, Get-AuthCallbackPage, Get-FreeLoopbackPort
