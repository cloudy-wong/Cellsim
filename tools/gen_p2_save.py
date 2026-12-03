"""生成 P2 取证用槽位存档：时代 9、1–9 时代节点全解锁。

只改取证存档，不改 assets/content 内容行；输出到 docs/identity/p2-save-slot1.json。
"""
from __future__ import annotations

import json
import time

NODES = "assets/content/nodes.json"
OUT = "docs/p2-save-slot1.json"


def main() -> None:
    ids = []
    for raw in open(NODES, encoding="utf-8"):
        line = raw.strip()
        if not line or line.startswith("//"):
            continue
        node = json.loads(line)
        if int(node.get("era", 0)) <= 9:
            ids.append(node["id"])

    save = {
        "schemaVersion": 1,
        "protoplasm": 9.9e7,
        "symbol": 64.0,
        "core": 0.0,
        "prestigeCount": 0,
        "eraIndex": 9,
        "generatorCounts": {"g.seep": 18, "g.coccus": 12},
        "unlockedNodeIds": sorted(ids),
        "achievementIds": [],
        "lastSeenEpochMs": int(time.time() * 1000),
        "reducedMotion": False,
        "colorBlindMode": False,
        "soundEnabled": True,
        "onboardingDone": True,
        "placed": {},
    }
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(save, f, ensure_ascii=False, indent=2)
    print("wrote %s: era=9 nodes=%d bytes=%d"
          % (OUT, len(ids), len(json.dumps(save, ensure_ascii=False))))


if __name__ == "__main__":
    main()
