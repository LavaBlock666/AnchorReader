#!/usr/bin/env bash
# Fast build -> install -> launch cycle for one connected device.
# Usage: tool/scripts/fast_cycle.sh [debug|release] [serial]
set -euo pipefail

MODE="${1:-debug}"
SERIAL="${2:-}"
ADB="${ADB:-/d/Android/Sdk/platform-tools/adb.exe}"
FLUTTER="${FLUTTER:-/d/dev/flutter/bin/flutter.bat}"
export JAVA_HOME="${JAVA_HOME:-D:/Java/JDK21}"
export ANDROID_HOME="${ANDROID_HOME:-D:/Android/Sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-D:/Android/Sdk}"

TARGET=()
if [[ -n "$SERIAL" ]]; then TARGET=(-s "$SERIAL"); fi

"$FLUTTER" build apk "--$MODE" --target-platform android-arm64 --no-pub
"$ADB" "${TARGET[@]}" install -r "build/app/outputs/flutter-apk/app-$MODE.apk"
"$ADB" "${TARGET[@]}" shell am force-stop com.anchorreader.app
"$ADB" "${TARGET[@]}" shell am start -n com.anchorreader.app/.MainActivity
