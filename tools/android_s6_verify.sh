#!/usr/bin/env bash
# 阶段 6 · U5 取证：起模拟器 → 造确定性存档 → 跑验收脚本 → 关模拟器。
#
# 为什么必须一脚本跑完：
#   本机 adb server 在两次独立的 shell 调用之间会被回收
#   （"daemon not running; starting now" 后紧跟 SIGTERM），
#   拆成两次调用必然第二步拿不到设备。所以启动 / 造档 / 验收 / 收尾放在同一进程内。
#
# 为什么必须造档：
#   android_verify.sh 的 T3/T4 依赖存档里已有生成器与足够余额；
#   且上一轮遗留存档的 lastSeenEpochMs 很旧，冷启动弹「离线结算」面板
#   正好盖住视口，点击全落在弹窗上，T2 读到的 protoplasm 前后都是 0.0
#   （是弹窗遮挡，不是点击失效）。
#
# 用法：[android] bash tools/android_s6_verify.sh <apk>
set -u

SDK="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
ADB="$SDK/platform-tools/adb.exe"
EMU="$SDK/emulator/emulator.exe"
AVD="${AVD:-cellsim_test}"
PKG="dev.cloudywong.cellsim"
SAVE="/data/data/$PKG/files/save_v1.json"
APK="${1:-build/app/outputs/flutter-apk/app-debug.apk}"

[ -x "$ADB" ] || { echo "找不到 adb: $ADB"; exit 2; }

# adb server 脏状态会让模拟器启动后静默僵死（2026-11-28 实测：模拟器主进程
# 在 netsimd 启动后卡住，设备偶尔能到 `device` 又消失，日志停在 netsimd.rs:555）。
# 完整重置序列（kill → start）能显著提高冷启动成功率，成本仅几秒。
"$ADB" kill-server >/dev/null 2>&1
"$ADB" start-server >/dev/null 2>&1

if ! "$ADB" devices | tr -d '\r' | grep -q "emulator-.*device"; then
  echo "启动 AVD $AVD（-gpu host）..."
  nohup "$EMU" -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu host -no-snapshot \
        > /tmp/emu-s6-verify.log 2>&1 &
  timeout 300 "$ADB" wait-for-device || { echo "设备没上线"; tail -5 /tmp/emu-s6-verify.log; exit 2; }
  boot=""
  for _ in $(seq 1 60); do
    boot=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$boot" = "1" ] && break
    sleep 5
  done
  [ "$boot" = "1" ] || { echo "开机超时"; exit 2; }
fi
echo "设备: $("$ADB" devices | tr -d '\r' | grep emulator | awk '{print $1}')"

"$ADB" root >/dev/null 2>&1
sleep 3
"$ADB" wait-for-device

now="$(date +%s)000"
"$ADB" shell "printf '%s' '{\"schemaVersion\":1,\"protoplasm\":1000000000,\"symbol\":0,\"core\":0,\"prestigeCount\":0,\"eraIndex\":1,\"generatorCounts\":{\"g.seep\":100},\"unlockedNodeIds\":[],\"achievementIds\":[],\"lastSeenEpochMs\":$now,\"reducedMotion\":false,\"colorBlindMode\":false,\"onboardingDone\":true,\"placed\":{}}' > $SAVE" >/dev/null 2>&1
echo "已造档: lastSeen=当前时刻 / protoplasm=1e9 / g.seep×100"

bash tools/android_verify.sh "$APK"
rc=$?

echo "---- 存档终态 ----"
"$ADB" shell "cat $SAVE" 2>/dev/null | tr -d '\r' | tr -d '\n'
echo
"$ADB" emu kill >/dev/null 2>&1
echo "模拟器已关闭；验收脚本退出码 = $rc"
exit $rc
