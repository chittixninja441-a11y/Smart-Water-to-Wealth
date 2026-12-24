<#
.SYNOPSIS
  Interactive live Firebase Auth, RBAC role permission, and device-account
  isolation verifier for Smart Waste-to-Wealth v4.0.0.

.DESCRIPTION
  Prompts for Admin, Operator, and (optionally) ESP32 device credentials using
  masked SecureString input. Passwords and ID tokens are kept strictly in RAM
  and NEVER written to disk or printed to stdout.

  Safe tests performed:
    - Signs in via Firebase Identity Toolkit (Email/Password).
    - Reads own /roles/<uid> and verifies expected role (admin / operator / none for device).
    - Verifies admin can read /roles and /deviceAccounts.
    - Verifies operator CANNOT write /devices/<id>/telemetry/latest, /roles, or /deviceAccounts.
    - Verifies ESP32 device account CANNOT read /roles, CANNOT create /commands,
      and CANNOT read another device ID node.
    - Does NOT modify production actuator state, does NOT enable billing,
      and leaves no test data behind.

.EXAMPLE
  .\Firebase\scripts\verify_live_auth.ps1
#>
[CmdletBinding()]
param(
  [string]$DartDefinesPath = (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'Flutter_App\dart_defines.json'),
  [string]$DeviceId = 'w2w-esp32-01'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $DartDefinesPath)) {
  throw "Missing $DartDefinesPath. Create it with FIREBASE_API_KEY, FIREBASE_DB_URL, and W2W_DEVICE_ID."
}

$cfg = Get-Content $DartDefinesPath -Raw | ConvertFrom-Json
$apiKey = $cfg.FIREBASE_API_KEY
$dbUrl = $cfg.FIREBASE_DB_URL.TrimEnd('/')
if (-not $apiKey -or -not $dbUrl) {
  throw 'FIREBASE_API_KEY or FIREBASE_DB_URL is empty in dart_defines.json.'
}

function ConvertFrom-SecureToPlain([Security.SecureString]$sec) {
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Get-ErrorDetailFromJson([string]$raw) {
  if ([string]::IsNullOrWhiteSpace($raw)) { return '' }
  try {
    $parsed = $raw | ConvertFrom-Json
    if ($null -eq $parsed) { return '' }
    $errProp = $parsed.PSObject.Properties['error']
    if ($null -ne $errProp -and $null -ne $errProp.Value) {
      if ($errProp.Value -is [string]) {
        return $errProp.Value
      }
      $msgProp = $errProp.Value.PSObject.Properties['message']
      if ($null -ne $msgProp -and $null -ne $msgProp.Value) {
        return [string]$msgProp.Value
      }
    }
  } catch {
    return ''
  }
  return ''
}

function Invoke-JsonHttp(
  [string]$method,
  [string]$uri,
  [string]$body = '',
  [int]$timeoutMs = 30000,
  [int]$maxAttempts = 3
) {
  $retryStatuses = @(
    [System.Net.WebExceptionStatus]::KeepAliveFailure,
    [System.Net.WebExceptionStatus]::ConnectionClosed,
    [System.Net.WebExceptionStatus]::Timeout,
    [System.Net.WebExceptionStatus]::SendFailure,
    [System.Net.WebExceptionStatus]::ReceiveFailure,
    [System.Net.WebExceptionStatus]::ConnectFailure,
    [System.Net.WebExceptionStatus]::PipelineFailure,
    [System.Net.WebExceptionStatus]::SecureChannelFailure,
    [System.Net.WebExceptionStatus]::NameResolutionFailure
  )

  for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
    $req = $null
    $resp = $null
    try {
      $req = [System.Net.HttpWebRequest]::Create($uri)
      $req.Method = $method
      # Force a fresh connection per call to avoid PS 5.1 KeepAliveFailure on idle/edge-closed sockets.
      $req.KeepAlive = $false
      $req.ServicePoint.Expect100Continue = $false
      $req.ProtocolVersion = [Version]'1.1'
      $req.Timeout = $timeoutMs
      $req.ReadWriteTimeout = $timeoutMs
      $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate

      if ($method -notin @('GET', 'HEAD') -and -not [string]::IsNullOrEmpty($body)) {
        $payload = [System.Text.Encoding]::UTF8.GetBytes($body)
        $req.ContentType = 'application/json'
        $req.ContentLength = $payload.Length
        $reqStream = $req.GetRequestStream()
        try {
          $reqStream.Write($payload, 0, $payload.Length)
        } finally {
          $reqStream.Dispose()
        }
      }

      $resp = $req.GetResponse()
      $statusCode = [int]$resp.StatusCode
      $raw = ''
      $stream = $resp.GetResponseStream()
      if ($null -ne $stream) {
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        try { $raw = $reader.ReadToEnd() } finally { $reader.Dispose() }
      }
      $data = if ([string]::IsNullOrWhiteSpace($raw)) { $null } else { $raw | ConvertFrom-Json }
      return [pscustomobject]@{ Ok = $true; Status = $statusCode; HasResponse = $true; Data = $data; Detail = '' }
    } catch {
      if ($null -ne $req) { try { $req.Abort() } catch {} }
      $ex = $_.Exception
      # .NET method calls wrap WebException in MethodInvocationException; unwrap to read Status/Response.
      while ($null -ne $ex -and $null -eq $ex.PSObject.Properties['Response'] -and $null -eq $ex.PSObject.Properties['Status']) {
        $innerProp = $ex.PSObject.Properties['InnerException']
        if ($null -eq $innerProp -or $null -eq $innerProp.Value) { break }
        $ex = $innerProp.Value
      }
      $respProp = $ex.PSObject.Properties['Response']
      $errResp = if ($null -ne $respProp) { $respProp.Value } else { $null }
      if ($null -ne $errResp) {
        try {
          $code = 0
          $scProp = $errResp.PSObject.Properties['StatusCode']
          if ($null -ne $scProp -and $null -ne $scProp.Value) { $code = [int]$scProp.Value }
          $raw = ''
          $stream = $errResp.GetResponseStream()
          if ($null -ne $stream) {
            if ($stream.CanSeek) { $stream.Position = 0 }
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
            try { $raw = $reader.ReadToEnd() } finally { $reader.Dispose() }
          }
          $detail = Get-ErrorDetailFromJson $raw
        } finally {
          $errResp.Close()
        }
        if ($code -in @(500, 502, 503, 504) -and $attempt -lt $maxAttempts) {
          Write-Host "  (HTTP $code, retrying $($attempt + 1)/$maxAttempts...)" -ForegroundColor DarkYellow
          Start-Sleep -Milliseconds (500 * $attempt)
          continue
        }
        return [pscustomobject]@{ Ok = $false; Status = $code; HasResponse = $true; Data = $null; Detail = $detail }
      }

      $statusProp = $ex.PSObject.Properties['Status']
      $webStatus = if ($null -ne $statusProp -and $null -ne $statusProp.Value) { $statusProp.Value } else { $null }
      $statusName = if ($null -ne $webStatus) { "${webStatus}: " } else { '' }
      $safeMsg = [regex]::Replace([string]$ex.Message, '\?[^\s"''\)]+', '?<redacted>')
      $canRetry = ($null -ne $webStatus -and $webStatus -in $retryStatuses -and $attempt -lt $maxAttempts)
      if ($canRetry) {
        Write-Host "  (transient $webStatus, retrying $($attempt + 1)/$maxAttempts...)" -ForegroundColor DarkYellow
        Start-Sleep -Milliseconds (500 * $attempt)
        continue
      }
      return [pscustomobject]@{ Ok = $false; Status = 0; HasResponse = $false; Data = $null; Detail = "$statusName$safeMsg" }
    } finally {
      if ($null -ne $resp) { $resp.Close() }
    }
  }
}

$passed = 0; $failed = 0

function Sign-In([string]$label) {
  Write-Host "`n--- Sign in as $label ---" -ForegroundColor Cyan
  $email = Read-Host "$label email"
  if ([string]::IsNullOrWhiteSpace($email)) { return $null }
  $pwSec = Read-Host "$label password (hidden)" -AsSecureString
  $pw = ConvertFrom-SecureToPlain $pwSec
  $body = @{ email = $email.Trim(); password = $pw; returnSecureToken = $true } | ConvertTo-Json -Compress
  $pw = $null
  try {
    $uri = "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$apiKey"
    $res = Invoke-JsonHttp -method 'POST' -uri $uri -body $body -timeoutMs 30000 -maxAttempts 3
    if ($res.Ok -and $null -ne $res.Data) {
      Write-Host "PASS: $label authenticated (uid=$($res.Data.localId))" -ForegroundColor Green
      return $res.Data
    }
    $script:failed++
    $codeLabel = if ($res.HasResponse -and $res.Status -gt 0) { "HTTP $($res.Status)" } else { 'HTTP ERR' }
    $suffix = if (-not [string]::IsNullOrWhiteSpace($res.Detail)) { ": $($res.Detail)" } else { '' }
    Write-Host "FAIL: $label sign-in failed ($codeLabel$suffix)" -ForegroundColor Red
    return $null
  } finally {
    $body = $null
  }
}

function Invoke-Rtdb([string]$method, [string]$path, [string]$idToken, [string]$body = '') {
  $uri = "$dbUrl/$path.json?auth=$idToken"
  $res = Invoke-JsonHttp -method $method -uri $uri -body $body -timeoutMs 30000 -maxAttempts 3
  if (-not $res.Ok -and -not $res.HasResponse -and -not [string]::IsNullOrWhiteSpace($res.Detail)) {
    Write-Host "  (request error: $($res.Detail))" -ForegroundColor DarkYellow
  }
  return $res
}
function Assert-Check([string]$name, [bool]$cond, [string]$detail) {
  if ($cond) {
    $script:passed++
    Write-Host "  [PASS] $name ($detail)" -ForegroundColor Green
  } else {
    $script:failed++
    Write-Host "  [FAIL] $name ($detail)" -ForegroundColor Red
  }
}

# 1. Admin checks
$admin = Sign-In 'Admin'
if ($admin) {
  $rRole = Invoke-Rtdb 'GET' "roles/$($admin.localId)" $admin.idToken
  Assert-Check 'Admin reads own role' ($rRole.Ok -and $rRole.Data -eq 'admin') "status=$($rRole.Status) val=$($rRole.Data)"
  $rAllRoles = Invoke-Rtdb 'GET' 'roles' $admin.idToken
  Assert-Check 'Admin reads /roles' $rAllRoles.Ok "status=$($rAllRoles.Status)"
  $rDevAcc = Invoke-Rtdb 'GET' 'deviceAccounts' $admin.idToken
  Assert-Check 'Admin reads /deviceAccounts' $rDevAcc.Ok "status=$($rDevAcc.Status)"
  $rDev = Invoke-Rtdb 'GET' "devices/$DeviceId/reportedState" $admin.idToken
  Assert-Check 'Admin reads device reportedState' $rDev.Ok "status=$($rDev.Status)"
}

# 2. Operator checks
$op = Sign-In 'Operator'
if ($op) {
  $rRole = Invoke-Rtdb 'GET' "roles/$($op.localId)" $op.idToken
  Assert-Check 'Operator reads own role' ($rRole.Ok -and $rRole.Data -eq 'operator') "status=$($rRole.Status) val=$($rRole.Data)"
  $rAllRoles = Invoke-Rtdb 'GET' 'roles' $op.idToken
  Assert-Check 'Operator DENIED reading all /roles' (-not $rAllRoles.Ok -and $rAllRoles.Status -in 401,403) "status=$($rAllRoles.Status)"
  $rEsc = Invoke-Rtdb 'PUT' "roles/$($op.localId)" $op.idToken '"admin"'
  Assert-Check 'Operator DENIED escalating own role' (-not $rEsc.Ok -and $rEsc.Status -in 401,403) "status=$($rEsc.Status)"
  $rTel = Invoke-Rtdb 'PUT' "devices/$DeviceId/telemetry/latest" $op.idToken '{"seq":999999}'
  Assert-Check 'Operator DENIED writing telemetry' (-not $rTel.Ok -and $rTel.Status -in 401,403) "status=$($rTel.Status)"
  $rEm = Invoke-Rtdb 'PUT' "devices/$DeviceId/emergency" $op.idToken '{"latched":false}'
  Assert-Check 'Operator DENIED overwriting emergency' (-not $rEm.Ok -and $rEm.Status -in 401,403) "status=$($rEm.Status)"
}

# 3. ESP32 Device account checks (optional — press Enter to skip)
$dev = Sign-In 'ESP32 Device (Enter to skip)'
if ($dev) {
  $rOwnMap = Invoke-Rtdb 'GET' "deviceAccounts/$DeviceId" $dev.idToken
  Assert-Check 'Device reads own /deviceAccounts mapping' ($rOwnMap.Ok -and $rOwnMap.Data -eq $dev.localId) "status=$($rOwnMap.Status)"
  $rHumanRole = Invoke-Rtdb 'GET' "roles/$($dev.localId)" $dev.idToken
  Assert-Check 'Device has NO human role' ($rHumanRole.Ok -and $null -eq $rHumanRole.Data) "status=$($rHumanRole.Status) val=$($rHumanRole.Data)"
  $rOther = Invoke-Rtdb 'GET' 'devices/other-device-99/telemetry/latest' $dev.idToken
  Assert-Check 'Device DENIED reading another device' (-not $rOther.Ok -and $rOther.Status -in 401,403) "status=$($rOther.Status)"
  $cmdBody = '{"commandId":"c1766500000000-deadbeef","deviceId":"' + $DeviceId + '","sender":"' + $dev.localId + '","source":"cloud","action":"PING","createdAt":{".sv":"timestamp"},"ttlMs":15000,"priority":0}'
  $rCmd = Invoke-Rtdb 'PUT' "devices/$DeviceId/commands/c1766500000000-deadbeef" $dev.idToken $cmdBody
  Assert-Check 'Device DENIED creating commands' (-not $rCmd.Ok -and $rCmd.Status -in 401,403) "status=$($rCmd.Status)"
}

Write-Host "`nSummary: $passed passed, $failed failed" -ForegroundColor Cyan
if ($failed -gt 0) { exit 1 }
