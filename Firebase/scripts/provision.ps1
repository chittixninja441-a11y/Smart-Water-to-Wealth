<#
.SYNOPSIS
  Provision roles and deviceAccounts in Firebase Realtime Database without overwriting
  other nodes (/devices, existing roles, etc.).

.DESCRIPTION
  Writes only /roles/<uid> and /deviceAccounts/<deviceId> via multi-path RTDB PATCH
  (`firebase database:update / <tempJson>`). Contains NO secrets; pass UIDs obtained
  from Firebase Console > Authentication > Users.

  Requires Firebase CLI (`firebase`) logged in as a project owner/editor.
  This script is NOT executed automatically during setup/testing.

.EXAMPLE
  .\scripts\provision.ps1 `
    -ProjectId "my-w2w-project" `
    -AdminUid "uidAdmin123" `
    -OperatorUid "uidOp123" `
    -ViewerUid "uidViewer123" `
    -DeviceId "w2w-esp32-01" `
    -DeviceUid "uidEsp32123" `
    -DryRun

.EXAMPLE
  .\scripts\provision.ps1 `
    -ProjectId "my-w2w-project" `
    -AdminUid "uidAdmin123" `
    -OperatorUid "uidOp1","uidOp2" `
    -DeviceId "w2w-esp32-01" `
    -DeviceUid "uidEsp32123"
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [ValidateNotNullOrEmpty()]
  [string]$ProjectId,

  [Parameter(Mandatory = $false)]
  [string]$AdminUid,

  [Parameter(Mandatory = $false)]
  [string[]]$OperatorUid = @(),

  [Parameter(Mandatory = $false)]
  [string[]]$ViewerUid = @(),

  [Parameter(Mandatory = $false)]
  [ValidatePattern('^[a-z0-9-]{3,32}$')]
  [string]$DeviceId = 'w2w-esp32-01',

  [Parameter(Mandatory = $false)]
  [string]$DeviceUid,

  [Parameter(Mandatory = $false)]
  [string]$DatabaseInstance,

  [Parameter(Mandatory = $false)]
  [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($ProjectId -eq 'your-firebase-project-id') {
  throw 'Replace placeholder ProjectId with your real Firebase project ID.'
}

$patch = [ordered]@{}
$roleAssignments = @{}

function Add-RoleEntry {
  param(
    [string]$Uid,
    [string]$Role
  )
  $trimmed = $Uid.Trim()
  if ([string]::IsNullOrWhiteSpace($trimmed)) {
    throw "Empty UID supplied for role '$Role'."
  }
  if ($trimmed -match '^REPLACE_WITH_') {
    throw "Placeholder UID '$trimmed' supplied for role '$Role'. Use the real Auth UID."
  }
  if ($trimmed -match '[.#$\[\]/]') {
    throw "UID '$trimmed' contains invalid RTDB key characters."
  }
  if ($roleAssignments.ContainsKey($trimmed)) {
    throw "UID '$trimmed' was assigned multiple roles ('$($roleAssignments[$trimmed])' and '$Role')."
  }
  $roleAssignments[$trimmed] = $Role
  $patch["roles/$trimmed"] = $Role
}

if (-not [string]::IsNullOrWhiteSpace($AdminUid)) {
  Add-RoleEntry -Uid $AdminUid -Role 'admin'
}
foreach ($u in $OperatorUid) {
  Add-RoleEntry -Uid $u -Role 'operator'
}
foreach ($u in $ViewerUid) {
  Add-RoleEntry -Uid $u -Role 'viewer'
}

if (-not [string]::IsNullOrWhiteSpace($DeviceUid)) {
  $trimmedDev = $DeviceUid.Trim()
  if ($trimmedDev -match '^REPLACE_WITH_') {
    throw "Placeholder DeviceUid '$trimmedDev' supplied. Use the real ESP32 Auth UID."
  }
  if ($trimmedDev -match '[.#$\[\]/]') {
    throw "DeviceUid '$trimmedDev' contains invalid RTDB key characters."
  }
  if ($roleAssignments.ContainsKey($trimmedDev)) {
    throw "Security error: DeviceUid '$trimmedDev' must NOT also have a human role in /roles."
  }
  $patch["deviceAccounts/$DeviceId"] = $trimmedDev
}

if ($patch.Count -eq 0) {
  throw 'No entries to write. Provide at least one of -AdminUid, -OperatorUid, -ViewerUid, or -DeviceUid.'
}

$json = ($patch | ConvertTo-Json -Depth 4)
Write-Host "Planned RTDB patch for project '$ProjectId':"
Write-Host $json

if ($DryRun) {
  Write-Host 'DryRun set: no changes written to Firebase.'
  exit 0
}

if (-not (Get-Command firebase -ErrorAction SilentlyContinue)) {
  throw 'Firebase CLI (`firebase`) not found in PATH.'
}

$tempFile = Join-Path ([System.IO.Path]::GetTempPath()) ("w2w-provision-" + [Guid]::NewGuid().ToString('N') + '.json')
try {
  [System.IO.File]::WriteAllText($tempFile, $json, (New-Object System.Text.UTF8Encoding($false)))

  $fbArgs = @('database:update', '/', $tempFile, '--project', $ProjectId, '--force', '--non-interactive')
  if (-not [string]::IsNullOrWhiteSpace($DatabaseInstance)) {
    $fbArgs += @('--instance', $DatabaseInstance)
  }

  Write-Host "Running: firebase $($fbArgs -join ' ')"
  & firebase @fbArgs
  if ($LASTEXITCODE -ne 0) {
    throw "firebase database:update failed with exit code $LASTEXITCODE."
  }
  Write-Host 'Provisioning complete.'
}
finally {
  if (Test-Path $tempFile) {
    Remove-Item -Path $tempFile -Force -ErrorAction SilentlyContinue
  }
}
