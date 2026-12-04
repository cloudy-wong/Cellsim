"""Extract every tr('...') key from lib/ into a translation template."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PATTERN = re.compile(r"\btr\(\s*'([^']+)'\s*\)")

keys: set[str] = set()
for path in (ROOT / "lib").rglob("*.dart"):
    keys.update(PATTERN.findall(path.read_text(encoding="utf-8")))

out = ROOT / "assets" / "i18n" / "en_keys.json"
out.write_text(
    json.dumps({key: "" for key in sorted(keys)}, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)
print(f"{len(keys)} keys -> {out}")
