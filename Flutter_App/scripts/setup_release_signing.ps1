<#
.SYNOPSIS
  Generate a permanent Android release keystore outside git and configure
  gitignored Flutter_App\android\key.properties securely.

.DESCRIPTION
  - Stores the .jks keystore OUTSIDE the workspace (default: E:\AKKI-Release-Keys\smart-waste-to-wealth-release.jks).
  - Prompts interactively for passwords via Read-Host -AsSecureString (never printed, never logged).
  - Writes gitignored Flutter_App\android\key.properties (consumed automatically by android/app/build.gradle.kts).
  - Prints the Base64 secret command for GitHub Actions ANDROID_KEYSTORE_BASE64 (does not print secrets).

  NEVER commit .jks, .keystore, or key.properties to Git.
#>
[CmdletBinding()]
param(
  [string]$KeystorePath = 'E:\AKKI-Release-Keys\smart-waste-to-wealth-release.jks',
  [string]$KeyAlias = 'w2w-release',
  [string]$KeytoolPath = 'E:\AndroidDev\jdk-21\bin\keytool.exe'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Test-Path $KeytoolPath)) {
  throw "keytool not found at $KeytoolPath"
}

$ksDir = Split-Path -Parent $KeystorePath
if (-not (Test-Path $ksDir)) {
  New-Item -ItemType Directory -Force -Path $ksDir | Out-Null
}

function ConvertFrom-SecureToPlain([Security.SecureString]$sec) {
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

if (Test-Path $KeystorePath) {
  Write-Host "Keystore already exists at $KeystorePath — reusing it (will not overwrite)." -ForegroundColor Yellow
  $storePwSec = Read-Host 'Enter existing keystore password (hidden)' -AsSecureString
  $keyPwSec = Read-Host 'Enter key password (hidden, press Enter if same as keystore)' -AsSecureString
  $storePw = ConvertFrom-SecureToPlain $storePwSec
  $keyPw = ConvertFrom-SecureToPlain $keyPwSec
  if ([string]::IsNullOrEmpty($keyPw)) { $keyPw = $storePw }
} else {
  $storePwSec = Read-Host 'Create NEW keystore password (min 6 chars, hidden)' -AsSecureString
  $storePwConfirmSec = Read-Host 'Confirm keystore password (hidden)' -AsSecureString
  $storePw = ConvertFrom-SecureToPlain $storePwSec
  $storePwConfirm = ConvertFrom-SecureToPlain $storePwConfirmSec
  if ($storePw.Length -lt 6 -or $storePw -ne $storePwConfirm) {
    throw 'Passwords do not match or are shorter than 6 characters.'
  }
  $keyPw = $storePw

  $env:W2W_KS_PW = $storePw
  try {
    & $KeytoolPath -genkeypair -v `
      -keystore $KeystorePath `
      -storetype JKS `
      -keyalg RSA -keysize 2048 -validity 10000 `
      -alias $KeyAlias `
      -storepass:env W2W_KS_PW `
      -keypass:env W2W_KS_PW `
      -dname 'CN=Code with Akki, OU=Department of Chemistry, O=LCIT College of Commerce and Science, L=Bilaspur, S=Chhattisgarh, C=IN'
    if ($LASTEXITCODE -ne 0) { throw "keytool failed with exit code $LASTEXITCODE" }
  } finally {
    Remove-Item Env:\W2W_KS_PW -ErrorAction SilentlyContinue
  }
  Write-Host "Created permanent release keystore: $KeystorePath" -ForegroundColor Green
}

$keyPropsPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'android\key.properties'
$escapedKsPath = $KeystorePath.Replace('\', '/')
$propsContent = @"
storePassword=$storePw
keyPassword=$keyPw
keyAlias=$KeyAlias
storeFile=$escapedKsPath
"@
[System.IO.File]::WriteAllText($keyPropsPath, $propsContent, (New-Object System.Text.UTF8Encoding($false)))
$storePw = $null; $keyPw = $null; $propsContent = $null

Write-Host "`nWrote gitignored: $keyPropsPath" -ForegroundColor Green
Write-Host "Next steps:" -ForegroundColor Cyan
Write-Host "  1. Back up $KeystorePath + its password offline (if lost, in-place Android upgrades break)."
Write-Host "  2. Copy Base64 to clipboard for GitHub Secret ANDROID_KEYSTORE_BASE64:"
Write-Host "     [Convert]::ToBase64String([IO.File]::ReadAllBytes('$KeystorePath')) | Set-Clipboard"
Write-Host "  3. Add GitHub Secrets: ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_PASSWORD, ANDROID_KEY_ALIAS=$KeyAlias"
Write-Host "  4. Rebuild signed APK: flutter build apk --release --dart-define-from-file=dart_defines.json"
