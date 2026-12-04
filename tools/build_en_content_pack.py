"""Merge and validate the English content language pack.

Source of truth for ids is the Chinese JSONL under assets/content/. The English
pack is a set of id -> {name, desc} maps under assets/content/en/. This script
merges the three node chunks and checks that every source id has a translation.
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "content"
OUT = SRC / "en"


def source_ids(name: str) -> list[str]:
    ids: list[str] = []
    for line in (SRC / f"{name}.json").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        row = json.loads(line)
        if "id" in row:
            ids.append(str(row["id"]))
        elif "page" in row and "order" in row:
            ids.append(f"p{row['page']}_{row['order']}")
    return ids


def load_json(name: str) -> dict:
    path = OUT / name
    return json.loads(path.read_text(encoding="utf-8"))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)

    nodes: dict = {}
    for chunk in ("nodes_1.json", "nodes_2.json", "nodes_3.json"):
        nodes.update(load_json(chunk))
    (OUT / "nodes.json").write_text(
        json.dumps(nodes, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )

    expected = {
        "eras": source_ids("eras"),
        "generators": source_ids("generators"),
        "nodes": source_ids("nodes"),
        "achievements": source_ids("achievements"),
        "logs": source_ids("logs"),
    }
    failed = False
    for name, ids in expected.items():
        pack = load_json(f"{name}.json")
        missing = [i for i in ids if i not in pack]
        empty = [
            i
            for i, v in pack.items()
            if not isinstance(v, dict) or not all(str(v.get(k, "")).strip() for k in v)
        ]
        if missing or empty:
            failed = True
            print(f"{name}: FAIL missing={len(missing)} empty={len(empty)}")
            if missing:
                print("  missing:", ", ".join(missing[:10]))
            if empty:
                print("  empty:", ", ".join(empty[:10]))
        else:
            print(f"{name}: OK {len(ids)} entries")
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
