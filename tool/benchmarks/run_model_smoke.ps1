# P0.0 model smoke helper for Windows.
# The Dart CLI does not bundle the llama.cpp backend modules the way a Flutter
# build does, so point llamadart at the native bundle extracted by its hook.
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

Set-Location (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent)
& $dart run tool\benchmarks\model_smoke.dart --model "models\Hy-MT3-1.8B-Q8_0.gguf" --ctx 4096 @args
exit $LASTEXITCODE
