#!/usr/bin/env bash
# 阶段 6 · 手机侧帧时间记录（阶段 6 验收要求「Windows 与手机各一次帧时间记录」）。
#
# 做法：装 profile APK（PERF_VIEWPORT=1 通路直接测真实主界面 S1），
#      跑 45 秒让 _PerfViewportHost 采集完，再从 App 私有目录把结果读回来。
#
# 为什么结果从 App 私有目录读而不是 logcat：
#   PERF_OUT 指向的路径必须在 App 自己的权限内。
#   /data/local/tmp 归 shell 用户，App 进程（普通 uid）没有写权限，
#   结果会丢；profile 模式下 Dart stdout 也未必进 logcat。
#   App 私有目录 /data/data/<pkg>/files/ 一定可写，且 adb root 后可读。
#
# 为什么必须一脚本跑完：
#   本机 adb server 在两次独立 shell 调用之间会被回收，拆开必然拿不到设备。
#
# 为什么用 profile APK 而不是 debug：
#   debug 是 JIT，帧时间不代表发布表现（U8 条款同样要求 profile）。
#
# 用法：[android] bash tools/android_perf.sh <apk>
set -u

SDK="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
ADB="$SDK/platform-tools/adb.exe"
EMU="$SDK/emulator/emulator.exe"
AVD="${AVD:-cellsim_test}"
PKG="dev.cloudywong.cellsim"
APK="${1:-build/app/outputs/flutter-apk/app-profile.apk}"
DEV_OUT="/data/data/$PKG/files/perf_android.txt"
LOCAL_OUT="docs/u4/android_perf_stage6.txt"

[ -x "$ADB" ] || { echo "找不到 adb: $ADB"; exit 2; }
[ -f "$APK" ] || { echo "找不到 APK: $APK"; exit 2; }

"$ADB" start-server >/dev/null 2>&1
if ! "$ADB" devices | tr -d '\r' | grep -q "emulator-.*device"; then
  echo "启动 AVD $AVD（-gpu host）..."
  nohup "$EMU" -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu host -no-snapshot \
        > /tmp/emu-s6-perf.log 2>&1 &
  timeout 300 "$ADB" wait-for-device || { echo "设备没上线"; exit 2; }
  boot=""
  for _ in $(seq 1 60); do
    boot=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$boot" = "1" ] && break
    sleep 5
  done
  [ "$boot" = "1" ] || { echo "开机超时"; exit 2; }
fi

echo "安装 $APK"
"$ADB" install -r "$APK" 2>&1 | tail -1

"$ADB" root >/dev/null 2>&1
sleep 3
"$ADB" wait-for-device

"$ADB" shell rm -f "$DEV_OUT" >/dev/null 2>&1
"$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
"$ADB" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
echo "采集 45 秒（_PerfViewportHost 30 秒出结果，留 15 秒余量）..."
sleep 45

echo "---- App 私有目录里的采集结果 ----"
res=$("$ADB" shell "cat $DEV_OUT" 2>/dev/null | tr -d '\r')
if [ -z "$res" ]; then
  echo "!! 没读到 $DEV_OUT —— App 没走到采集通路或写盘失败"
  echo "--- 目录内容 ---"
  "$ADB" shell "ls -l /data/data/$PKG/files/" 2>/dev/null | tr -d '\r'
  "$ADB" emu kill >/dev/null 2>&1
  exit 1
fi
printf '%s\n' "$res"

mkdir -p "$(dirname "$LOCAL_OUT")"
printf '%s\n' "$res" > "$LOCAL_OUT"
echo "已落盘: $LOCAL_OUT"

"$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
"$ADB" emu kill >/dev/null 2>&1
echo "模拟器已关闭"
