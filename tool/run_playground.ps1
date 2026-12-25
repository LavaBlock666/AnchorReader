# AnchorReader local inference playground launcher (Windows).
# Locates llamadart's native ggml runtime DLLs in Pub Cache and runs
# tool/inference_playground.dart directly against local GGUF models.
$ErrorActionPreference = "Stop"

$dart = if (Test-Path "D:\dev\flutter\bin\dart.bat") {
  "D:\dev\flutter\bin\dart.bat"
} else {
  "dart"
}

$cpuDll = Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache" -Recurse -Filter "ggml-cpu.dll" -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $cpuDll) {
  throw "ggml-cpu.dll not found. Run 'flutter pub get' first so llamadart can fetch its native runtime."
}
$env:LLAMADART_BACKEND_MODULE_DIR = $cpuDll.Directory.FullName

Set-Location (Split-Path $PSScriptRoot -Parent)
$forwardArgs = if ($args.Count -eq 0) { @("--serve") } else { $args }
& $dart run tool\inference_playground.dart @forwardArgs
exit $LASTEXITCODE
