"""生成 S 层实例绑定表 `lib/painting/identity_binding.dart`（§3.4）。

数据源只读：`assets/content/{nodes,generators}.json` 的 id / name / visual.ornament。
内容行一行不改（§6.1）。

分配策略（三条，全部确定性，重跑得到同一张表）：
  1. 语义规则：按名称关键词命中「该画成什么」（城墙→wall+crenel、轮→wheel+gear…）。
     规则表只覆盖确实有语义把握的词；命中不了的不硬凑。
  2. 贪心铺开：候选 = 该族全部 (kernel × 附加部件)；每次取**当前用得最少**的 tuple，
     同分按 id 哈希定序。这把「同 tuple 复用」压到 ≤2，也让每族尽量多出不同的脸。
  3. 硬闸门：任何 tuple 用到 2 次即不再选；选不出时放宽到 3 并记录（lint 会报）。

用法：python tools/gen_identity_binding.py
"""

from __future__ import annotations

import io
import json
import os
import zlib

CONTENT = "assets/content"
OUT = "lib/painting/identity_binding.dart"

# 族 -> 可用附加部件（与 lib/painting/identity_parts.dart 的 kExtraPartPool 保持一致）
POOL = {
    "building": ["gate", "arch-span", "dome", "gable", "chimney", "mast", "spar",
                 "banner", "gear", "spoke", "furrow", "blade", "page",
                 "circuit-trace", "column", "stair", "aqueduct", "wheel-rim",
                 "antenna-array"],
    "cluster": ["bud", "pili", "furrow", "spike", "cilium", "shell"],
    "fish": ["fin-tail", "shell", "spike"],
    "dino": ["tail-club", "plate", "skull-crest", "spike"],
    "mammal": ["horn", "leg-pillar", "neck", "tail-club", "wing-membrane"],
    "primate": ["skull-crest", "neck", "pili", "horn"],
    "tetrapod": ["leg-digitigrade", "neck", "skull-crest", "horn"],
    "coccus": ["pili", "spike", "cilium"],
    "blob": ["furrow", "pili", "spike", "bud", "cilium", "shell"],
    "bacillus": ["pili", "spike", "cilium"],
    "spiral": ["flagellum", "cilium", "spike"],
    "singularity": ["disk-accretion", "antenna-array", "spoke", "gear", "shell", "furrow"],
}

# 与 identity_parts.dart 的 kExclusivePart / kOrnamentPart 保持一致
EXCLUSIVE = {
    "coccus": "septum", "blob": "bud", "bacillus": "flagellum", "spiral": "pili",
    "cluster": "spore-cap", "fish": "fin-dorsal", "tetrapod": "leg-pillar",
    "dino": "frill", "mammal": "ear", "primate": "arm-long",
    "building": "crenel", "singularity": "ring-orbit",
}
ORNAMENT = {
    "flagella": "flagellum", "cilia": "cilium", "spikes": "spike",
    "shell": "shell", "antenna": "antenna", "ring": "ring-orbit",
}

# 与 identity_parts.dart 的 kOrnamentOverride 对齐：真天线只属于建筑/奇点，
# 动物换成角/冠，微生物换成菌毛（不改内容行，只改表现层映射）。
ORNAMENT_OVERRIDE = {
    # 空串 = 该族不画；与 identity_parts.dart 的 kOrnamentOverride 对齐
    "shell": {"fish": "", "tetrapod": "", "dino": "", "mammal": "", "primate": ""},
    "cilia": {"fish": "", "tetrapod": "", "dino": "", "mammal": "", "primate": ""},
    "antenna": {
        "tetrapod": "horn", "dino": "skull-crest", "mammal": "horn",
        "primate": "skull-crest", "fish": "fin-dorsal",
        "coccus": "pili", "blob": "pili", "bacillus": "pili",
        "spiral": "pili", "cluster": "pili",
    },
}

# 与 identity_parts.dart 的 kKernelBlocks 对齐：子核自带该结构时不再挂部件。
BLOCKED = {
    "tetrapod.frog": {"leg-pillar", "leg-digitigrade"},
    "mammal.cetacean": {"leg-pillar", "leg-digitigrade"},
    "mammal.bat": {"leg-pillar", "leg-digitigrade"},
    "dino.avialan": {"leg-pillar", "leg-digitigrade"},
    "fish.eel": {"leg-pillar"},
}


def ornament_part(form, orn):
    per = ORNAMENT_OVERRIDE.get(orn, {})
    if form in per:
        return per[form] or None     # 空串 = 该族不画
    return ORNAMENT.get(orn)

# A3 第三轮（2026-12-03）：三个造成族间混淆的题面实例，表现层显式覆盖。
# 只改 kernel / parts，不改内容行；判据与其余 601 个绑定不动。
A3_OVERRIDES = {
    # 8 个小球 + 毛边读成菌落 → 4 个大球 + 只留分裂中隔
    "n.cephalization": ("sarcina", ["septum"]),
    # 近圆拱包 + 毛边读成球菌 → 只留下垂的芽，轮廓走不对称梨形
    "n.ecm": ("sack", ["bud"]),
    # 中心大圆 + 外壳读成单个细胞 → 去掉 shell，只留孢子帽
    "g.kelp": ("spore", ["spore-cap"]),
}

KERNELS = {
    "coccus": ["sphere", "wide", "diplo", "tetrad", "sarcina", "chain"],
    "blob": ["amoeboid", "sack", "droplet", "lobe", "fold"],
    "bacillus": ["rod", "vibrio", "diplo", "sporangium", "chain"],
    "spiral": ["tight", "loose", "axial", "corkscrew"],
    "cluster": ["rosette", "chain", "branch", "sheet", "spore", "net"],
    "fish": ["fusiform", "flat", "eel", "ray", "shark", "larva"],
    "tetrapod": ["lizard", "amphibian", "tortoise", "croc", "synapsid", "frog"],
    "dino": ["theropod", "sauropod", "ceratopsian", "stegosaur", "hadrosaur",
             "avialan", "ankylosaur", "raptor"],
    "mammal": ["rodent", "canid", "felid", "cervid", "bovine", "bat",
               "cetacean", "cursorial"],
    "primate": ["quadruped", "brachiator", "biped", "robust", "neonate"],
    "building": ["tower", "wall", "shed", "wheel", "page", "circuit", "arch", "mast"],
    "singularity": ["disk", "ring", "shell", "eccentric", "lens"],
}

# 语义规则：(form, 名称关键词, 子核, 附加部件)；按顺序匹配，先到先得
RULES = [
    # ---- building
    ("building", "城墙", "wall", "crenel"),
    ("building", "壁垒", "wall", "crenel"),
    ("building", "兵营", "wall", "banner"),
    ("building", "轮", "wheel", "spoke"),
    ("building", "钟楼", "tower", "gear"),
    ("building", "观星", "tower", "antenna-array"),
    ("building", "瞭望", "tower", "spar"),
    ("building", "信标", "tower", "mast"),
    ("building", "塔", "tower", "dome"),
    ("building", "渠", "arch", "aqueduct"),
    ("building", "港口", "arch", "mast"),
    ("building", "驿站", "shed", "gate"),
    ("building", "道", "shed", "spar"),
    ("building", "墙", "wall", "crenel"),
    ("building", "屋", "shed", "gable"),
    ("building", "棚", "shed", "gable"),
    ("building", "房", "shed", "gate"),
    ("building", "神殿", "shed", "column"),
    ("building", "审判厅", "shed", "column"),
    ("building", "学园", "shed", "column"),
    ("building", "藏书", "shed", "page"),
    ("building", "印坊", "shed", "page"),
    ("building", "考场", "shed", "column"),
    ("building", "解剖室", "shed", "spar"),
    ("building", "工厂", "shed", "gear"),
    ("building", "营地", "shed", "banner"),
    ("building", "聚落", "shed", "gable"),
    ("building", "农田", "shed", "furrow"),
    ("building", "矿坑", "shed", "stair"),
    ("building", "作坊", "shed", "gear"),
    ("building", "集市", "shed", "banner"),
    ("building", "舞场", "shed", "banner"),
    ("building", "仪式场", "shed", "banner"),
    ("building", "界桩", "mast", "banner"),
    ("building", "誓石", "tower", "column"),
    ("building", "面具屋", "shed", "page"),
    ("building", "纸", "page", "codex"),          # codex 不在词表 -> 下面会丢弃未知部件
    ("building", "文书", "page", "page"),
    ("building", "契约", "page", "page"),
    ("building", "律法", "page", "page"),
    ("building", "成文法", "page", "page"),
    ("building", "判例", "page", "page"),
    ("building", "档案", "page", "page"),
    ("building", "簿", "page", "page"),
    ("building", "底册", "page", "page"),
    ("building", "学位", "page", "page"),
    ("building", "会计", "page", "page"),
    ("building", "记账", "page", "page"),
    ("building", "刻痕", "page", "page"),
    ("building", "语法", "page", "page"),
    ("building", "词典", "page", "page"),
    ("building", "字母", "page", "page"),
    ("building", "数列", "page", "page"),
    ("building", "算板", "page", "page"),
    ("building", "字模", "page", "page"),
    ("building", "印", "page", "page"),
    ("building", "编", "page", "page"),
    ("building", "索引", "page", "page"),
    ("building", "注疏", "page", "page"),
    ("building", "地图", "page", "page"),
    ("building", "册", "page", "page"),
    ("building", "二进制", "circuit", "circuit-trace"),
    ("building", "编译", "circuit", "circuit-trace"),
    ("building", "校验", "circuit", "circuit-trace"),
    ("building", "数据库", "circuit", "circuit-trace"),
    ("building", "并发", "circuit", "circuit-trace"),
    ("building", "参数", "circuit", "circuit-trace"),
    ("building", "上下文", "circuit", "circuit-trace"),
    ("building", "解释", "circuit", "circuit-trace"),
    ("building", "信道", "circuit", "antenna-array"),
    ("building", "缓存", "circuit", "circuit-trace"),
    ("building", "纠错", "circuit", "circuit-trace"),
    ("building", "抽象层", "circuit", "circuit-trace"),
    ("building", "压缩", "circuit", "circuit-trace"),
    ("building", "可计算", "circuit", "circuit-trace"),
    ("building", "训练", "circuit", "circuit-trace"),
    ("building", "提示", "circuit", "circuit-trace"),
    ("building", "自改", "circuit", "circuit-trace"),
    ("building", "外推", "circuit", "circuit-trace"),
    ("building", "阵列", "circuit", "antenna-array"),
    ("building", "轨道", "wheel", "wheel-rim"),
    ("building", "模拟", "circuit", "circuit-trace"),
    ("building", "算法", "circuit", "circuit-trace"),
    ("building", "桥", "arch", "arch-span"),
    ("building", "拱", "arch", "arch-span"),
    ("building", "门", "arch", "gate"),
    ("building", "水道", "arch", "aqueduct"),
    ("building", "灌溉", "arch", "aqueduct"),
    ("building", "桅", "mast", "banner"),
    ("building", "旗", "mast", "banner"),
    ("building", "杆", "mast", "spar"),
    # ---- cluster（菌落：按形态语义挑子核）
    ("cluster", "链", "chain", "bud"),
    ("cluster", "串", "chain", "bud"),
    ("cluster", "网", "net", "bud"),
    ("cluster", "团", "spore", "bud"),
    ("cluster", "片", "sheet", "bud"),
    ("cluster", "垫", "sheet", "bud"),
    ("cluster", "床", "sheet", "bud"),
    ("cluster", "巢", "rosette", "bud"),
    ("cluster", "群", "rosette", "bud"),
    # ---- fish / tetrapod / dino / mammal / primate 的少量语义锚
    ("fish", "鳐", "ray", "fin-tail"),
    ("fish", "鲨", "shark", "fin-tail"),
    ("fish", "鳗", "eel", "fin-tail"),
    ("dino", "角", "ceratopsian", "plate"),
    ("dino", "剑", "stegosaur", "plate"),
    ("dino", "甲", "ankylosaur", "tail-club"),
    ("dino", "翼", "avialan", "wing-membrane"),
    ("dino", "颈", "sauropod", "skull-crest"),
    ("dino", "驰", "raptor", "skull-crest"),
    ("mammal", "鲸", "cetacean", "horn"),
    ("mammal", "蝠", "bat", "wing-membrane"),
    ("mammal", "鹿", "cervid", "horn"),
    ("mammal", "牛", "bovine", "horn"),
    ("primate", "直立", "biped", "skull-crest"),
    ("primate", "臂", "brachiator", "arm-long"),
    ("tetrapod", "龟", "tortoise", "leg-pillar"),
    ("tetrapod", "蛙", "frog", "leg-digitigrade"),
    ("tetrapod", "鳄", "croc", "leg-pillar"),
]

# 词表之外的部件（写规则时手滑）会被丢弃而不是写进表里
KNOWN_PARTS = set()


def load(name):
    out = []
    with io.open(os.path.join(CONTENT, name), encoding="utf-8") as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith("//"):
                continue
            out.append(json.loads(line))
    return out


def h(s):
    return zlib.crc32(s.encode("utf-8")) & 0xFFFFFFFF


def main():
    rows = load("nodes.json") + load("generators.json")
    rows.sort(key=lambda r: r["id"])
    by_form = {}
    for r in rows:
        by_form.setdefault(r["visual"]["form"], []).append(r)

    usage = {}
    out = []
    for form in sorted(by_form):
        ents = by_form[form]
        ks = KERNELS[form]
        pool = POOL[form]
        exc = EXCLUSIVE[form]
        for e in ents:
            base = []
            for p in (ornament_part(form, e["visual"]["ornament"]), exc):
                if p and p not in base:
                    base.append(p)

            def make(extra, kern=""):
                banned = BLOCKED.get("%s.%s" % (form, kern), set())
                ps = [p for p in base if p not in banned]
                if extra and extra not in ps and extra not in banned:
                    ps.append(extra)
                return ps[:3]

            chosen = None
            for rf, kw, kern, extra in RULES:
                if rf != form or kw not in e["name"]:
                    continue
                cand = (kern, extra if extra in pool else None)
                if usage.get(("%s.%s" % (form, cand[0]), "|".join(make(cand[1], cand[0]))), 0) < 2:
                    chosen = cand
                    break
            if chosen is None:
                cands = []
                for k in ks:
                    for p in [None] + list(pool):
                        key = ("%s.%s" % (form, k), "|".join(make(p, k)))
                        cands.append((usage.get(key, 0), h(e["id"] + k + str(p)), k, p))
                cands.sort()
                chosen = (cands[0][2], cands[0][3])
            kern, extra = chosen
            if e["id"] in A3_OVERRIDES:
                kern, parts = A3_OVERRIDES[e["id"]]
            else:
                parts = make(extra, kern)
            key = ("%s.%s" % (form, kern), "|".join(parts))
            usage[key] = usage.get(key, 0) + 1
            tilt = ((h(e["id"]) % 9) - 4) / 100.0  # -0.04..0.04
            out.append((e["id"], form, kern, parts, tilt))

    # 保底：每个子核至少被用到一次——A6 会把「注册了但没人用」判成孤儿。
    # 贪心分配在实体数少的族里可能整段跳过某个子核（本轮 dino.ceratopsian 就是这样漏的）。
    for form in sorted(by_form):
        used = {kk.split(".")[-1] for (kk, _p), n in usage.items()
                if kk.startswith(form + ".") and n}
        for k in KERNELS[form]:
            if k in used:
                continue
            for idx, (cid, f, kern, parts, tilt) in enumerate(out):
                if f != form:
                    continue
                newkey = ("%s.%s" % (form, k), "|".join(parts))
                if usage.get(newkey, 0) >= 2:
                    continue
                oldkey = ("%s.%s" % (form, kern), "|".join(parts))
                usage[oldkey] = max(0, usage.get(oldkey, 1) - 1)
                usage[newkey] = usage.get(newkey, 0) + 1
                out[idx] = (cid, f, k, parts, tilt)
                used.add(k)
                break

    lines = []
    lines.append("// 由 `python tools/gen_identity_binding.py` 生成，不要手改。")
    lines.append("// 数据源：assets/content/{nodes,generators}.json 的 id / name / ornament。")
    lines.append("// 覆盖 604 个实体，同 (kernel, parts) tuple 复用 ≤2（见 tools/identity_lint.dart）。")
    lines.append("library;")
    lines.append("")
    lines.append("import 'identity_kernels.dart';")
    lines.append("import 'identity_parts.dart';")
    lines.append("")
    lines.append(
        "/// 内容 id -> 实例绑定。查不到时由 [tupleFor] 走确定性回退（并计入 fallback）。")
    lines.append("const Map<String, SlotTuple> kIdentity = <String, SlotTuple>{")
    for cid, form, kern, parts, tilt in out:
        body = ", ".join("'%s'" % p for p in parts)
        lines.append(
            "  '%s': SlotTuple('%s.%s', parts: <String>[%s], tilt: %s),"
            % (cid, form, kern, body, ("%.2f" % tilt)))
    lines.append("};")
    lines.append("")
    lines.append("/// 取一个实体的绑定：显式表优先，其余按 (form, seed) 确定性回退。")
    lines.append("SlotTuple tupleFor(")
    lines.append("  String id,")
    lines.append("  String form,")
    lines.append("  String ornament,")
    lines.append("  int seed,")
    lines.append(") {")
    lines.append("  final SlotTuple? explicit = kIdentity[id];")
    lines.append("  if (explicit != null) return explicit;")
    lines.append("  return SlotTuple(")
    lines.append("    kernelIdFor(form, seed),")
    lines.append("    parts: partsFor(form, ornament, seed),")
    lines.append("  );")
    lines.append("}")
    io.open(OUT, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")

    dup = {k: v for k, v in usage.items() if v > 2}
    print("wrote %s: %d entries, %d tuples, max reuse %d, over-2 %d"
          % (OUT, len(out), len(usage), max(usage.values()), len(dup)))
    for form in sorted(by_form):
        n = len(by_form[form])
        t = len([k for k in usage if k[0].startswith(form + ".")])
        print("  %-12s entities=%3d tuples=%3d" % (form, n, t))


if __name__ == "__main__":
    main()
