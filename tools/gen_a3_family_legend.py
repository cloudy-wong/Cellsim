"""生成 A3 族内题面的「候选名 → 白话提示」学习页。

只读取 lib/painting/identity_kernels.dart 的注释与 docs/identity/quiz-<form>.json
的候选列表；不读 quiz-<form>-answers.json，不泄露题面格与候选的对应关系。
"""
from __future__ import annotations

import json
import os
import re

KERN = "lib/painting/identity_kernels.dart"
QUIZ_DIR = "docs/identity"
OUT = "docs/identity/A3-FAMILY-LEGEND.md"

FORMS = [
    "coccus", "blob", "bacillus", "spiral", "cluster", "fish",
    "tetrapod", "dino", "mammal", "primate", "building", "singularity",
]

FALLBACK = {
    # 同名不同族时以 `<form>.<suffix>` 为准
    "bacillus.diplo": "两根错开的胶囊",
    "coccus.diplo": "两个圆球",
    "cluster.chain": "珠链状小球",
    "coccus.sphere": "单个正圆球",
    "blob.amoeboid": "不规则变形虫状",
    "spiral.tight": "紧密旋臂",
    "cluster.rosette": "放射花瓣状小球团",
    "blob.sack": "偏心梨形囊袋",
    "coccus.sarcina": "2×2 紧贴四球",
    "cluster.spore": "离散小孢子团",
    "blob.fold": "内凹月牙褶片",
    "sphere": "单个圆球", "wide": "扁圆", "diplo": "两个圆球",
    "tetrad": "四个圆球方阵", "chain": "短链状球串", "sarcina": "2×2 紧贴四球",
    "amoeboid": "不规则变形虫状", "sack": "偏心梨形囊袋",
    "droplet": "水滴：下圆上尖", "lobe": "双叶团", "fold": "内凹月牙褶片",
    "rod": "单根胶囊", "vibrio": "弯杆", "sporangium": "一端鼓成鼓槌",
    "tight": "紧密旋臂", "loose": "宽松旋臂", "axial": "轴向螺旋",
    "corkscrew": "锥形螺旋",
    "rosette": "放射花瓣状小球团", "sheet": "片层铺开", "net": "网格点阵",
    "branch": "分枝状", "spore": "离散小孢子团",
    "flat": "侧扁鱼", "ray": "鳐鱼：宽扁带尾", "shark": "鲨鱼：尖背鳍",
    "larva": "幼鱼：小尾", "eel": "鳗鱼：细长", "fusiform": "标准梭形鱼",
    "croc": "鳄：长吻低身", "tortoise": "龟：圆壳", "lizard": "蜥蜴：细长身与尾",
    "frog": "蛙：蹲姿", "synapsid": "背帆四足", "amphibian": "两栖：矮胖四足",
    "raptor": "迅猛龙：小两足长尾", "ceratopsian": "三角龙：头盾",
    "theropod": "兽脚类：大两足", "sauropod": "蜥脚类：长颈长尾",
    "hadrosaur": "鸭嘴龙：扁头", "stegosaur": "剑龙：背板",
    "bovine": "牛：宽头带角", "felid": "猫：尖耳", "cervid": "鹿：分叉角",
    "cetacean": "鲸：流线无腿", "bat": "蝙蝠：翼膜", "canid": "犬：尖吻竖耳",
    "neonate": "幼体：大头", "quadruped": "四足姿态", "robust": "粗壮体型",
    "biped": "两足直立", "brachiator": "长臂悬垂",
    "circuit": "电路板", "arch": "拱门", "shed": "棚屋", "mast": "桅杆",
    "wheel": "轮子", "page": "书页",
    "eccentric": "偏心盘", "shell": "壳层", "ring": "环",
    "disk": "同心圆盘", "lens": "透镜：双弧",
}

SKIP = ("修法", "A3", "旧版", "根因", "判据", "实测", "现在", "已改", "被答成", "---")


def kernel_comments() -> dict[str, str]:
    lines = open(KERN, encoding="utf-8").read().splitlines()
    out: dict[str, str] = {}
    for i, line in enumerate(lines):
        m = re.match(r"^\s*'([a-z]+\.[a-z]+)':", line)
        if not m:
            continue
        block: list[str] = []
        j = i - 1
        while j >= 0 and lines[j].lstrip().startswith("//"):
            block.append(lines[j].lstrip()[2:].strip())
            j -= 1
        block.reverse()
        cue = ""
        for text in block:
            if any(s in text for s in SKIP):
                continue
            if len(text) < 4 or text.startswith("//"):
                continue
            cue = text.rstrip("，。；、 ")
            break
        out[m.group(1)] = cue
    return out


def main() -> None:
    comments = kernel_comments()
    lines = [
        "# A3 族内盲测 · 候选名白话对照",
        "",
        "用途：把「认不认得子核名词」这道门槛去掉，只考同族内部的形状差异。",
        "**判据不变：每族 ≥5/6（5 格族 ≥4/5、4 格族 ≥3/4）。**",
        "",
        "用法：先看 `docs/identity/quiz-<form>.png`（3×2，编号即格序），",
        "再从下表给每个编号选一个候选名。作答前不要打开 `quiz-<form>-answers.json`。",
        "下表只教「名字对应什么形状」，**不含题面格与候选的对应关系**。",
        "",
    ]
    for form in FORMS:
        quiz = os.path.join(QUIZ_DIR, "quiz-%s.json" % form)
        if not os.path.exists(quiz):
            continue
        doc = json.load(open(quiz, encoding="utf-8"))
        cells = sorted(doc["cells"], key=lambda c: int(c["slot"]))
        lines.append("## %s" % form)
        lines.append("")
        lines.append("| 候选名 | 白话提示 |")
        lines.append("|---|---|")
        for cell in cells:
            kernel = cell["kernel"]
            suffix = kernel.split(".", 1)[-1]
            cue = (FALLBACK.get(kernel) or FALLBACK.get(suffix)
                   or comments.get(kernel, "") or suffix)
            lines.append("| `%s` | %s |" % (suffix, cue))
        lines.append("")

    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s (%d forms)" % (OUT, len(FORMS)))


if __name__ == "__main__":
    main()
