"""Merge per-file UI translation fragments into the runtime language pack.

Each agent writes a fragment named assets/i18n/en_ui_*.json. This script merges
them into assets/i18n/en.json and reports duplicate Chinese keys with different
translations.
"""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
I18N = ROOT / "assets" / "i18n"


def main() -> None:
    merged: dict[str, str] = {}
    conflicts: list[str] = []
    for path in sorted(I18N.glob("en_ui_*.json")):
        data = json.loads(path.read_text(encoding="utf-8"))
        for key, value in data.items():
            text = str(value)
            if key in merged and merged[key] != text:
                conflicts.append(f"{key}: {merged[key]!r} vs {text!r}")
            merged[key] = text
        print(f"{path.name}: {len(data)} entries")

    if conflicts:
        print("Conflicts:")
        for line in conflicts[:20]:
            print("  " + line)
        raise SystemExit(1)

    out = I18N / "en.json"
    out.write_text(
        json.dumps(merged, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(f"merged: {len(merged)} entries -> {out}")

    pattern = re.compile(r"\btr\(\s*'([^']+)'\s*\)")
    used: set[str] = set()
    for path in (ROOT / "lib").rglob("*.dart"):
        used.update(pattern.findall(path.read_text(encoding="utf-8")))
    missing = sorted(k for k in used if k not in merged)
    if missing:
        print(f"WARNING: {len(missing)} tr() keys have no English mapping")
        for key in missing[:20]:
            print("  " + key)


if __name__ == "__main__":
    main()
