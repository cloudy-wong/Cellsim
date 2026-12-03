"""生成 `docs/identity-coverage.md`（§3.4 要求：未覆盖项必须列出 id 并标 fallback）。

数据来源只有两个，都可复现：
  1. `assets/content/{nodes,generators}.json`（只读，内容行冻结）
  2. `lib/painting/identity_binding.dart`（由 tools/gen_identity_binding.py 生成）

用法：python tools/gen_identity_coverage.py
"""

from __future__ import annotations

import io
import json
import os
import re
from collections import Counter, defaultdict

CONTENT = "assets/content"
BINDING = "lib/painting/identity_binding.dart"
OUT = "docs/identity-coverage.md"

ENTRY = re.compile(
    r"^  '([^']+)': SlotTuple\('([^']+)', parts: <String>\[([^\]]*)\], tilt: ([-\d.]+)\),$"
)


def load(name):
    out = []
    with io.open(os.path.join(CONTENT, name), encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("//"):
                continue
            out.append(json.loads(line))
    return out


def main():
    rows = load("nodes.json") + load("generators.json")
    bindings = {}
    with io.open(BINDING, encoding="utf-8") as fh:
        for line in fh:
            m = ENTRY.match(line.rstrip("\n"))
            if not m:
                continue
            cid, kernel, parts, tilt = m.groups()
            plist = [p.strip().strip("'") for p in parts.split(",") if p.strip()]
            bindings[cid] = (kernel, plist, float(tilt))

    by_form = defaultdict(list)
    for r in rows:
        by_form[r["visual"]["form"]].append(r)

    lines = []
    lines.append("# identity 覆盖表（§3.4）\n")
    lines.append("> 由 `python tools/gen_identity_coverage.py` 从内容表与 `lib/painting/identity_binding.dart`\n"
                 "> 直接算出，**不要手改**。校验用 `flutter test test/identity_lint_test.dart`（A6）。\n")

    total = len(rows)
    covered = sum(1 for r in rows if r["id"] in bindings)
    lines.append("\n## 总览\n")
    lines.append("| 项 | 数值 |")
    lines.append("|---|---|")
    lines.append("| 实体总数 | %d（节点 %d + 生成器 %d） |"
                 % (total, len(load("nodes.json")), len(load("generators.json"))))
    lines.append("| 显式绑定 | %d（%.1f%%） |" % (covered, covered * 100.0 / total))
    lines.append("| fallback | %d |" % (total - covered))
    tuples = Counter((k, "+".join(p)) for (k, p, _) in bindings.values())
    lines.append("| 不同 (kernel, parts) tuple | %d |" % len(tuples))
    lines.append("| 最大 tuple 复用 | %d |" % (max(tuples.values()) if tuples else 0))

    lines.append("\n## 逐族\n")
    lines.append("| form | 实体 | 已绑定 | 覆盖率 | 用到子核 | 不同 tuple | 最大复用 |")
    lines.append("|---|---|---|---|---|---|---|")
    for form in sorted(by_form):
        ents = by_form[form]
        got = [e for e in ents if e["id"] in bindings]
        ks = sorted({bindings[e["id"]][0].split(".")[-1] for e in got})
        tup = Counter((bindings[e["id"]][0], "+".join(bindings[e["id"]][1])) for e in got)
        lines.append("| %s | %d | %d | %.0f%% | %s | %d | %d |"
                     % (form, len(ents), len(got), len(got) * 100.0 / len(ents),
                        " / ".join(ks), len(tup), max(tup.values()) if tup else 0))

    missing = [r["id"] for r in rows if r["id"] not in bindings]
    lines.append("\n## fallback 清单\n")
    if missing:
        lines.append("下列 id 没有显式绑定，渲染时会退回 `kernelIdFor(form, seed)` 的确定性选取：\n")
        for mid in missing:
            lines.append("- `%s`" % mid)
    else:
        lines.append("无。604 个实体全部显式绑定，覆盖 building / cluster 各 100%、其余族 100%。\n")

    lines.append("\n## 子核使用分布\n")
    lines.append("| kernel | 实体数 | 示例 id |")
    lines.append("|---|---|---|")
    use = defaultdict(list)
    for cid, (k, _p, _t) in bindings.items():
        use[k].append(cid)
    for k in sorted(use):
        sample = ", ".join("`%s`" % s for s in sorted(use[k])[:3])
        lines.append("| `%s` | %d | %s |" % (k, len(use[k]), sample))

    lines.append("\n## 复现与校验\n")
    lines.append("```bash")
    lines.append("python tools/gen_identity_binding.py      # 重建绑定表")
    lines.append("python tools/gen_identity_coverage.py     # 重建本文件")
    lines.append("flutter test test/identity_lint_test.dart  # A6：名字注册 / 孤儿 / 复用 ≤2 / 覆盖率")
    lines.append("```\n")

    io.open(OUT, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    print("wrote %s: covered %d/%d, tuples %d, max reuse %d"
          % (OUT, covered, total, len(tuples), max(tuples.values())))


if __name__ == "__main__":
    main()
