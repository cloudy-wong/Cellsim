#!/usr/bin/env bash
# 阶段 6 · T4 复核：把「在线速率」的采样窗口从 6s 拉长到 60s。
#
# 为什么要复核（不是改判据）：
#   tools/android_verify.sh 的 T3 用「读存档两次、间隔 6 秒」算速率，而存档每 1 秒
#   写一次 → 单次采样最多带 ±1s 的滞后，6 秒窗口下相对误差可达 ±16.7%。
#   T4 再拿这个速率乘离场秒数、只留 15% 容差，于是同样的产品行为会随采样相位
#   在 PASS/FAIL 之间摆动（2026-11-28 01:0x 与 02:1x 两轮分别出现 FAIL/FAIL，
#   而离线实得与「生成器标称产出」差不到 3%）。
#   本脚本**不改 android_verify.sh 的任何判定与阈值**（M8），只是另起一条
#   采样更准的独立测量：窗口 60s → 滞后误差 ≤1.7%，同一套 0.85 容差留足余量。
#
# 用法：[android] bash tools/android_t4_recheck.sh [apk]
set -u

SDK="${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}"
ADB="$SDK/platform-tools/adb.exe"
EMU="$SDK/emulator/emulator.exe"
AVD="${AVD:-cellsim_test}"
PKG="dev.cloudywong.cellsim"
ACT="$PKG/.MainActivity"
SAVE="/data/data/$PKG/files/save_v1.json"
APK="${1:-build/app/outputs/flutter-apk/app-debug.apk}"

[ -x "$ADB" ] || { echo "找不到 adb: $ADB"; exit 2; }

"$ADB" start-server >/dev/null 2>&1
if ! "$ADB" devices | tr -d '\r' | grep -q "emulator-.*device"; then
  echo "启动 AVD $AVD（-gpu host）..."
  nohup "$EMU" -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu host -no-snapshot \
        > /tmp/emu-t4.log 2>&1 &
  timeout 300 "$ADB" wait-for-device || { echo "设备没上线"; tail -5 /tmp/emu-t4.log; exit 2; }
  boot=""
  for _ in $(seq 1 60); do
    boot=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
    [ "$boot" = "1" ] && break
    sleep 5
  done
  [ "$boot" = "1" ] || { echo "开机超时"; exit 2; }
fi
echo "设备: $("$ADB" devices | tr -d '\r' | grep emulator | awk '{print $1}')"

"$ADB" install -r "$APK" 2>&1 | tail -1
"$ADB" root >/dev/null 2>&1
sleep 3
"$ADB" wait-for-device

# 存档必须整条命令一个字符串：Git Bash 会把单独传入的 /data/... 改写成 Windows 路径
dev() { "$ADB" shell "$1" 2>/dev/null | tr -d '\r'; }
proto() { dev "cat $SAVE" | tr -d '\n' | grep -o '"protoplasm": *[0-9.eE+-]*' | head -1 | sed 's/.*: *//'; }

now="$(date +%s)000"
echo "== 造档：protoplasm=1e9 · g.seep×100 · lastSeen=当前时刻"
dev "printf '%s' '{\"schemaVersion\":1,\"protoplasm\":1000000000,\"symbol\":0,\"core\":0,\"prestigeCount\":0,\"eraIndex\":1,\"generatorCounts\":{\"g.seep\":100},\"unlockedNodeIds\":[],\"achievementIds\":[],\"lastSeenEpochMs\":$now,\"reducedMotion\":false,\"colorBlindMode\":false,\"onboardingDone\":true,\"placed\":{}}' > $SAVE" >/dev/null 2>&1

dev "am force-stop $PKG" >/dev/null 2>&1
dev "am start -n $ACT" >/dev/null 2>&1
sleep 10

echo "== 速率采样（60 秒窗口，规避 1s 写档滞后）"
p1=$(proto); t1=$(date +%s)
echo "t1=$t1 protoplasm=$p1"
sleep 60
p2=$(proto); t2=$(date +%s)
echo "t2=$t2 protoplasm=$p2"
R=$(awk -v a="$p1" -v b="$p2" -v d="$((t2 - t1))" 'BEGIN{printf "%.3f", (b-a)/d}')
echo "在线速率 = $R/s（$((t2 - t1))s 窗口，滞后误差 ≤1.7%）"

echo "== force-stop → 静置 83s → 重开"
pb=$p2; t0=$(date +%s)
dev "am force-stop $PKG" >/dev/null 2>&1
echo "已 force-stop（t0=$t0），静置 83 秒..."
sleep 83
dev "am start -n $ACT" >/dev/null 2>&1
sleep 12
t3=$(date +%s); pa=$(proto)
away=$((t3 - t0))
echo "离场 ${away}s · protoplasm $pb -> $pa"

want=$(awk -v r="$R" -v t="$away" 'BEGIN{printf "%.1f", r*t*0.85}')
got=$(awk -v a="$pb" -v b="$pa" 'BEGIN{printf "%.1f", b-a}')
ratio=$(awk -v g="$got" -v r="$R" -v t="$away" 'BEGIN{printf "%.3f", g/(r*t)}')
echo "按 0.85 容差应得 ≥ $want，实际 +$got（= 速率的 ${ratio} 倍 × 离场）"

echo "== 离线结算面板（无障碍树）"
dev "uiautomator dump /sdcard/ui.xml" >/dev/null 2>&1
dev "cat /sdcard/ui.xml" | tr '>' '>\n' | grep -oE 'text="[^"]*(离线|离开|原生质|上限)[^"]*"' | head -8

T4=FAIL
awk -v g="$got" -v w="$want" 'BEGIN{exit !(g>=w)}' && T4=PASS
echo "T4 复核: $T4"

"$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
"$ADB" emu kill >/dev/null 2>&1
echo "模拟器已关闭"
[ "$T4" = PASS ] && exit 0 || exit 1
