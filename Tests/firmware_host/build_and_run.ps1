$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = (Resolve-Path (Join-Path $here "..\..")).Path
$fwInc = Join-Path $root "ESP32_Firmware\include"
$fwLogic = Join-Path $root "ESP32_Firmware\src\protocol_logic.cpp"
$testSrc = Join-Path $here "test_main.cpp"
$outDir = Join-Path $here "build"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$exe = Join-Path $outDir "w2w_host_tests.exe"

$vcvars = "E:\VSBuildTools\VC\Auxiliary\Build\vcvars64.bat"
if (!(Test-Path $vcvars)) {
  throw "vcvars64.bat not found at $vcvars"
}

$cmd = "`"$vcvars`" && cl /nologo /std:c++17 /W4 /EHsc /I`"$fwInc`" `"$testSrc`" `"$fwLogic`" /Fo:`"$outDir\\`" /Fe:`"$exe`" bcrypt.lib && `"$exe`""
cmd.exe /c $cmd
if ($LASTEXITCODE -ne 0) {
  exit $LASTEXITCODE
}
