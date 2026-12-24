<#
.SYNOPSIS
  Regenerate, verify, and deploy Firebase Realtime Database security rules.

.DESCRIPTION
  Runs `node tools/build_rules.js` to ensure database.rules.json is in sync with
  tools/build_rules.js, optionally checks that database.rules.json matches the
  generator output, and deploys ONLY database rules (no Functions, no Hosting).

  Contains NO secrets. Do NOT run against placeholder project IDs.

.EXAMPLE
  .\scripts\deploy_rules.ps1 -ProjectId "my-w2w-project" -DryRun

.EXAMPLE
  .\scripts\deploy_rules.ps1 -ProjectId "my-w2w-project"
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [ValidateNotNullOrEmpty()]
  [string]$ProjectId,

  [Parameter(Mandatory = $false)]
  [string]$DatabaseInstance,

  [Parameter(Mandatory = $false)]
  [switch]$RunTests,

  [Parameter(Mandatory = $false)]
  [string]$JavaHome,

  [Parameter(Mandatory = $false)]
  [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($ProjectId -eq 'your-firebase-project-id') {
  throw 'Replace placeholder ProjectId with your real Firebase project ID.'
}

$firebaseDir = Split-Path -Parent $PSScriptRoot
Push-Location $firebaseDir
try {
  if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    throw 'Node.js (`node`) not found in PATH.'
  }

  Write-Host 'Regenerating database.rules.json from tools/build_rules.js...'
  & node 'tools/build_rules.js'
  if ($LASTEXITCODE -ne 0) {
    throw "build_rules.js failed with exit code $LASTEXITCODE."
  }

  if (-not (Test-Path 'database.rules.json')) {
    throw 'database.rules.json was not generated.'
  }

  if ($RunTests) {
    if (-not [string]::IsNullOrWhiteSpace($JavaHome)) {
      $env:JAVA_HOME = $JavaHome
      $env:PATH = "$JavaHome\bin;$env:PATH"
    }
    Write-Host 'Running RTDB rules emulator test suite...'
    & firebase emulators:exec --only database --project demo-w2w 'npm --prefix tests test'
    if ($LASTEXITCODE -ne 0) {
      throw "Emulator tests failed with exit code $LASTEXITCODE."
    }
  }

  if ($DryRun) {
    Write-Host "DryRun set: database.rules.json regenerated; skipping deploy to '$ProjectId'."
    exit 0
  }

  if (-not (Get-Command firebase -ErrorAction SilentlyContinue)) {
    throw 'Firebase CLI (`firebase`) not found in PATH.'
  }

  $fbArgs = @('deploy', '--only', 'database', '--project', $ProjectId, '--non-interactive')
  if (-not [string]::IsNullOrWhiteSpace($DatabaseInstance)) {
    # Multi-instance projects select targets via .firebaserc/firebase.json; inform the user.
    Write-Warning "DatabaseInstance '$DatabaseInstance' supplied; ensure firebase.json targets it if using multiple RTDB instances."
  }

  Write-Host "Running: firebase $($fbArgs -join ' ')"
  & firebase @fbArgs
  if ($LASTEXITCODE -ne 0) {
    throw "firebase deploy failed with exit code $LASTEXITCODE."
  }
  Write-Host 'RTDB security rules deployed successfully.'
}
finally {
  Pop-Location
}
