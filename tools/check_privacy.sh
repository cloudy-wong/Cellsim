#!/usr/bin/env bash
# 隐私与凭据门禁：提交前 / CI 中运行。
# 检查 tracked 文件与提交历史，发现真实凭据、非 noreply 邮箱或已脱敏信息回流即失败。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

fail=0

secrets="$(git grep -I -n -E 'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,}|BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY' -- . 2>/dev/null || true)"
if [[ -n "$secrets" ]]; then
  echo "隐私扫描 FAIL：发现疑似凭据"
  echo "$secrets" | head -n 10
  fail=1
fi

emails="$(git grep -IhoE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' -- . 2>/dev/null | grep -v 'users\.noreply\.github\.com' | head -n 5 || true)"
if [[ -n "$emails" ]]; then
  echo "隐私扫描 FAIL：tracked 文件出现非 noreply 邮箱"
  echo "$emails"
  fail=1
fi

history="$(git log --all --format='%ae|%ce' 2>/dev/null | grep -v 'cloudy-wong@users\.noreply\.github\.com' | head -n 5 || true)"
if [[ -n "$history" ]]; then
  echo "隐私扫描 FAIL：提交历史出现非 noreply 邮箱"
  echo "$history"
  fail=1
fi

# 注意：这里不要写死任何隐私字面量，否则脚本自己会被扫描命中。
leaks="$(git grep -I -n -E '192\.168\.[0-9]+\.[0-9]+' -- . 2>/dev/null || true)"
if [[ -n "$leaks" ]]; then
  echo "隐私扫描 FAIL：已脱敏的设备/本机信息回流"
  echo "$leaks" | head -n 10
  fail=1
fi

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi
echo "隐私扫描 PASS"
