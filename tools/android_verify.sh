#!/usr/bin/env bash
# Cellsim Android 装机验收 —— 一把跑完四点（T1 启动 / T2 收割 / T3 产出 / T4 离线结算）
#
# 用法：
#   bash tools/android_verify.sh                   # 验 dist/cellsim-1.0.0-release.apk
#   bash tools/android_verify.sh dist/xxx.apk      # 指定 APK
#   AVD=别的名字 bash tools/android_verify.sh
#
# ！！必须以「非沙箱」方式执行，否则会出现
#    Unable to open AEHD device: ERROR_ACCESS_DENIED / no devices found
#
# ！！显卡参数只能这样写：-gpu host
#    -gpu swiftshader_indirect → emulator 进程自身 SIGSEGV（exit 139），看起来像 App 崩，其实不是
#    -gpu off                  → 卡在启动画面
#
# 退出码：0 全过；1 有 FAIL；2 环境/参数问题
set -u

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
[ -n "$SDK" ] || { echo "请先设置 ANDROID_SDK_ROOT（或 ANDROID_HOME）"; exit 2; }
ADB="$SDK/platform-tools/adb.exe"
# DEVICE=emulator-5554 可指定设备；生产构建真机不能 adb root，存档类检查只能跑模拟器。
DEVICE="${DEVICE:-}"
[ -z "$DEVICE" ] || ADB="$ADB -s $DEVICE"
EMU="$SDK/emulator/emulator.exe"
AVD="${AVD:-cellsim_test}"
PKG="dev.cloudywong.cellsim"
ACT="$PKG/.MainActivity"
SAVE="/data/data/$PKG/files/save_v1.json"
APK="${1:-dist/cellsim-1.0.0-release.apk}"
SHOTS="docs/shots"

[ -x "$ADB" ] || { echo "找不到 adb: $ADB"; exit 2; }
[ -f "$APK" ] || { echo "找不到 APK: $APK"; exit 2; }
mkdir -p "$SHOTS"

say()  { printf '\n== %s\n' "$*"; }
shot() { "$ADB" exec-out screencap -p > "$SHOTS/$1" 2>/dev/null; }
# ！！注意：Git Bash 会把单独的 /data/... 参数改写成 Windows 路径，
#   所以凡是要传设备端绝对路径的地方，必须整条命令作为一个字符串传（"cat $SAVE"），不能拆成两个参数。
dev()  { "$ADB" shell "$1" 2>/dev/null | tr -d '\r'; }
# 存档里的 protoplasm 是数值真相（画面上是插值显示，存档有落盘延迟）
hud() {
  for _ in 1 2 3 4 5; do
    v=$(dev "cat $SAVE" | grep -o '"protoplasm": *[0-9.]*' | grep -o '[0-9][0-9.]*' | head -1)
    [ -n "${v:-}" ] && { echo "$v"; return; }
    sleep 2
  done
}
# 2026-11-29 用户批准改判据：存档每 1s 写一次，旧 6s 两拍会让速率最多虚高
# 16.7%，T4 再乘离场秒数只留 15% 容差，出现随采样相位摆动的误判。
# 窗口拉到 ≥60s 后采样误差 ≤1.67%，15% 容差才是真容差。
# 可用 RATE_WINDOW 覆盖，但强制下限 60s。
RATE_WINDOW="${RATE_WINDOW:-60}"
case "$RATE_WINDOW" in
  ''|*[!0-9]*) RATE_WINDOW=60 ;;
esac
[ "$RATE_WINDOW" -ge 60 ] || RATE_WINDOW=60

rate() { # 每 RATE_WINDOW（≥60）秒采两拍算速率
  local a b
  a=$(hud); sleep "$RATE_WINDOW"; b=$(hud)
  [ -n "${a:-}" ] && [ -n "${b:-}" ] && awk -v a="$a" -v b="$b" -v w="$RATE_WINDOW" 'BEGIN{printf "%.3f", (b-a)/w}'
}
# U5 造档：确定性地给一份「已拥有 g.seep + 足够原生质」的存档，
# 避免 T5/T6 依赖前面几步恰好买到东西。lastSeenEpochMs 用当前时间，
# 所以重开不会弹离线结算遮挡点击。
seed_save() {
  local proto="$1" placed="$2" gens="${3:-3}" now
  [ -n "$placed" ] || placed='{}'
  now="$(date +%s)000"
  "$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
  sleep 2
  "$ADB" shell "printf '%s' '{\"schemaVersion\":1,\"protoplasm\":$proto,\"symbol\":0,\"core\":0,\"prestigeCount\":0,\"eraIndex\":1,\"generatorCounts\":{\"g.seep\":$gens},\"unlockedNodeIds\":[],\"achievementIds\":[],\"lastSeenEpochMs\":$now,\"reducedMotion\":false,\"colorBlindMode\":false,\"onboardingDone\":true,\"placed\":$placed}' > $SAVE" >/dev/null 2>&1
  "$ADB" shell am start -n "$ACT" >/dev/null 2>&1
  sleep 10
}
ui_text() {
  "$ADB" shell "uiautomator dump /sdcard/ui.xml" >/dev/null 2>&1
  dev "cat /sdcard/ui.xml"
}

say "0. 环境"
# adb server 脏状态会让模拟器启动后静默僵死（见 s6 脚本同款注释）。
"$ADB" kill-server >/dev/null 2>&1
"$ADB" start-server >/dev/null 2>&1
# 既接受模拟器也接受真机（USB / 无线调试）；旧版只认 emulator-*，真机在线时会误起模拟器。
if ! "$ADB" devices | tr -d '\r' | awk 'NR>1 && $2=="device" {found=1} END{exit !found}'; then
  echo "无在线设备，用 -gpu host 启动 AVD $AVD（nohup 起，脚本退出后不会被回收）..."
  nohup "$EMU" -avd "$AVD" -no-window -no-audio -no-boot-anim -gpu host -no-snapshot \
        > /tmp/emu-verify.log 2>&1 &
fi
echo "等待设备上线与开机（最多 5 分钟，日志 /tmp/emu-verify.log）..."
timeout 300 "$ADB" wait-for-device || { echo "设备没上线"; tail -5 /tmp/emu-verify.log 2>/dev/null; exit 2; }
boot=""
for _ in $(seq 1 60); do
  boot=$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
  [ "$boot" = "1" ] && break
  sleep 5
done
[ "$boot" = "1" ] || { echo "开机超时"; exit 2; }
echo "设备 $("$ADB" devices | tr -d '\r' | awk 'NR>1 && $2=="device" {print $1; exit}') · Android $("$ADB" shell getprop ro.build.version.release | tr -d '\r') · $("$ADB" shell wm size | tr -d '\r' | sed 's/Physical size: //')"

say "1. 安装 $APK"
inst=$("$ADB" install -r "$APK" 2>&1)
echo "$inst" | tail -2

# 模拟器上常残留早期 `flutter run` 装进去的 debug 签名包，覆盖安装必然报
# INSTALL_FAILED_UPDATE_INCOMPATIBLE。此时如果继续往下跑，全套断言都会落在
# **旧包**上，得到一堆看起来像产品缺陷的假 FAIL（2026-11-28 实测踩到：
# T2/T3/T5/T6 全 FAIL，实际是 1.0.0 的包还在跑）。
if echo "$inst" | grep -q "INSTALL_FAILED_UPDATE_INCOMPATIBLE"; then
  echo "签名不一致 → 卸载旧包后重装（会清掉应用数据，本脚本随后会重新造档）"
  "$ADB" uninstall "$PKG" >/dev/null 2>&1
  inst=$("$ADB" install "$APK" 2>&1)
  echo "$inst" | tail -2
fi

case "$inst" in
  *Success*) echo "安装成功" ;;
  *)
    echo "安装失败 —— 后续断言不成立，直接退出（绝不拿旧包跑出假 PASS/FAIL）"
    exit 2
    ;;
esac

# 把"到底在测哪个版本"写进日志：避免拿着旧 APK 跑出结论却没人发现
echo "已安装版本: $("$ADB" shell dumpsys package "$PKG" 2>/dev/null | tr -d '\r' | grep -m1 versionName | sed 's/^ *//')"

# 安装后必须自己造档：① 上面可能要卸载旧包（连同旧存档一起没了）；
# ② 外部预置的存档会被这次卸载抹掉，不能依赖。
# T2 用 **0 个生成器** 的档：否则产出会把"点击带来的增量"淹掉，T2 变成假 PASS。
say "1.5 造档：protoplasm=0 / 无生成器（专供 T2 点击取证）"
seed_save 0 '{}' 0

say "2. T1 冷启动 + 崩溃检查"
"$ADB" root >/dev/null 2>&1
sleep 3; "$ADB" wait-for-device          # root 会重启 adbd，必须等它回来
"$ADB" logcat -c
"$ADB" shell am start -n "$ACT" >/dev/null 2>&1
sleep 10
top=$("$ADB" shell dumpsys activity activities 2>/dev/null | tr -d '\r' | grep -m1 topResumedActivity)
errs=$("$ADB" logcat -d 2>/dev/null | grep -c -E "E/flutter|FATAL EXCEPTION")
shot android-01-boot.png
echo "topActivity : ${top:-<空>}"
echo "崩溃计数    : $errs（E/flutter + FATAL，期望 0）"
T1=FAIL; [ "$errs" -eq 0 ] && [ -n "${top:-}" ] && T1=PASS

say "3. T2 点击收割（视口 5 次）"
p0=$(hud); echo "点击前 protoplasm = ${p0:-<读不到>}"
for _ in 1 2 3 4 5; do "$ADB" shell input tap 540 900; sleep 0.4; done
sleep 3; p1=$(hud); shot android-02-tap.png
echo "点击后 protoplasm = ${p1:-<读不到>}"
T2=MANUAL
if [ -n "${p0:-}" ] && [ -n "${p1:-}" ]; then
  T2=FAIL; awk -v a="$p0" -v b="$p1" 'BEGIN{exit !(b>a)}' && T2=PASS
fi

say "4. T3 生成器持续产出"
# T3 需要"有生成器 + 有余额"的档：这里重新造一次（100 个渗口，速率可测）
say "3.5 造档：protoplasm=1e9 / g.seep×100（供 T3 速率与 T4 离线对账）"
seed_save 1000000000 '{}' 100
gens=$(dev "cat $SAVE" | tr -d '\n' | grep -o '"generatorCounts": *{[^}]*}')
echo "generatorCounts = ${gens:-<空>}"
R=0
if [ -n "${gens:-}" ] && echo "$gens" | grep -q ': *[1-9]'; then
  R=$(rate); echo "实测速率 = ${R:-?}/s（${RATE_WINDOW} 秒两拍）"
  T3=FAIL
  awk -v r="${R:-0}" 'BEGIN{exit !(r>0)}' && T3=PASS
else
  echo "还没有生成器：先在路上点视口攒钱、点一次 ×1，再重跑"
  T3=MANUAL
fi

say "5. T4 杀进程 → 静置 70s → 重开 → 离线结算"
pb=$(hud); t0=$(date +%s)
"$ADB" shell am force-stop "$PKG"
echo "已 force-stop，静置 70 秒..."
sleep 70
"$ADB" shell am start -n "$ACT" >/dev/null 2>&1
sleep 12
t1=$(date +%s); pa=$(hud); shot android-06-offline.png
away=$((t1 - t0))
echo "离场 ${away}s · protoplasm ${pb:-?} -> ${pa:-?}"
T4=UNKNOWN
if [ -n "${pb:-}" ] && [ -n "${pa:-}" ] && awk -v r="$R" 'BEGIN{exit !(r>0)}'; then
  # 离线收益 ≈ 速率 × 离场秒数（封顶 8h）；给 15% 容差
  want=$(awk -v r="$R" -v t="$away" 'BEGIN{printf "%.1f", r*t*0.85}')
  got=$(awk -v a="$pb" -v b="$pa" 'BEGIN{printf "%.1f", b-a}')
  echo "离线应得 ≈ $want 以上，实际 +$got"
  T4=FAIL; awk -v g="$got" -v w="$want" 'BEGIN{exit !(g>=w)}' && T4=PASS
fi
"$ADB" shell "uiautomator dump /sdcard/ui.xml" >/dev/null 2>&1
"$ADB" shell "cat /sdcard/ui.xml" 2>/dev/null | tr -d '\r' | grep -q "离线结算" \
  && echo "无障碍树里也确认到「离线结算」面板"

say "10. T5 培养皿拖拽放置（阶段 4 · L6）"
# 1080x2340 竖屏：第一行缩略图中心约 (130,1620)，视口中心约 (540,900)。
# 慢速 swipe 才能触发 Draggable 的长按抬起阈值。
seed_save 100000 '{}'
shot android-09-before-drag.png
"$ADB" shell input swipe 130 1620 540 900 1200
sleep 3
placed=$(dev "cat $SAVE" | tr -d '\n' | grep -o '"placed": *{[^}]*}')
echo "placed = ${placed:-<空>}"
T5=FAIL
case "$placed" in *g.seep*) T5=PASS ;; esac
shot android-10-after-drag.png

say "11. T6 奇点双击确认（阶段 4 · S5）"
seed_save 1000000000 '{}'
"$ADB" shell input tap 972 2192   # 底部导航「奇点」
sleep 2
shot android-11-prestige.png
ui_text | grep -q "重置并结核" && echo "面板已打开：看到「重置并结核」"
T6=FAIL
T6_DONE=MANUAL
"$ADB" shell input tap 736 1640   # 第一次：只应 armed，不应执行重置
sleep 1
# armed 只有 3 秒自动回退窗口；uiautomator dump 可能吃满 2-3 秒，
# 必须先截图再 dump，否则截图上按钮已经退回「重置并结核」。
shot android-12-prestige-armed.png
ui=$(ui_text)
if echo "$ui" | grep -q "再点一次确认"; then
  T6=PASS
  echo "第一次点击后按钮变为「再点一次确认」→ armed 分支已命中"
  "$ADB" shell input tap 736 1640
  sleep 3
  after=$(hud)
  echo "第二次点击后 protoplasm = ${after:-<读不到>}"
  shot android-13-prestige-done.png
  T6_DONE=PASS
else
  echo "第一次点击后未出现「再点一次确认」——armed 分支未取证到"
fi

say "汇总"
printf 'T1 冷启动/无崩溃 : %s\n' "$T1"
printf 'T2 点击收割      : %s\n' "$T2"
printf 'T3 持续产出      : %s\n' "$T3"
printf 'T4 离线结算      : %s\n' "$T4"
printf 'T5 拖拽放置      : %s\n' "$T5"
printf 'T6 双击确认      : %s（第二次执行：%s）\n' "$T6" "$T6_DONE"
printf '截图             : %s/android-*.png\n' "$SHOTS"
echo "模拟器不自动关；要关：\"$ADB\" emu kill"

case "$T1$T2$T3$T4$T5$T6" in
  *FAIL*) exit 1 ;;
  *) exit 0 ;;
esac
