#!/usr/bin/env bash
# 诊断：Android profile 下 PERF_VIEWPORT 采集通路的完整 logcat。
# 用法：[android] bash tools/android_perf_diag.sh <apk>
set -u
SDK="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
ADB="$SDK/platform-tools/adb.exe"
EMU="$SDK/emulator/emulator.exe"
AVD="${AVD:-cellsim_test}"
PKG="dev.cloudywong.cellsim"
APK="${1:-build/app/outputs/flutter-apk/app-profile.apk}"

"$ADB" start-server >/dev/null 2>&1
if ! "$ADB" devices | tr -d '\r' | grep -q "emulator-.*device"; then
  nohup "$EMU" -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu host -no-snapshot \
        > /tmp/emu-diag.log 2>&1 &
  timeout 300 "$ADB" wait-for-device || { echo "设备没上线"; exit 2; }
  for _ in $(seq 1 60); do
    b=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$b" = "1" ] && break
    sleep 5
  done
fi

"$ADB" install -r "$APK" 2>&1 | tail -1
"$ADB" root >/dev/null 2>&1
sleep 3
"$ADB" wait-for-device

"$ADB" logcat -c >/dev/null 2>&1
"$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
"$ADB" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 45

echo "=== top activity ==="
"$ADB" shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -m1 topResumedActivity
echo "=== App 进程是否存活 ==="
"$ADB" shell pidof "$PKG" 2>/dev/null | tr -d '\r'
echo "=== logcat 全量 flutter 行 ==="
"$ADB" logcat -d 2>/dev/null | tr -d '\r' | grep -iE "flutter|PERF|FATAL|AndroidRuntime" | tail -40
echo "=== App 私有目录 ==="
"$ADB" shell "ls -l /data/data/$PKG/files/" 2>/dev/null | tr -d '\r'
"$ADB" emu kill >/dev/null 2>&1
