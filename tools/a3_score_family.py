"""A3 族间计分：把用户作答与 quiz-family-answers.json 对照，输出命中数和混淆对。"""
import json

KEY_PATH = 'docs/identity/quiz-family.json'  # 几何清单里有 form；-answers.json 只有 id

# 用户 2026-12-03 01:34 的第三轮作答（带图例；原样抄录，不改写）
# 前两轮 4/12、9/12 的记录保留在 docs/identity-a3-blind.md
ANSWER = {
    1: 'coccus', 2: 'blob', 3: 'building', 4: 'tetrapod',
    5: 'cluster', 6: 'mammal', 7: 'spiral', 8: 'bacillus',
    9: 'fish', 10: 'dino', 11: 'primate', 12: 'singularity',
}

CN = {
    'coccus': '球状单细胞', 'blob': '脂质无定形', 'bacillus': '杆菌', 'spiral': '螺旋菌',
    'cluster': '菌落/多体聚集', 'fish': '水生脊椎', 'tetrapod': '四足', 'dino': '主龙/恐龙',
    'mammal': '哺乳', 'primate': '灵长', 'building': '人造结构', 'singularity': '吸积盘',
}


def main():
    key = {}
    doc = json.load(open(KEY_PATH, encoding='utf-8'))
    for cell in doc['cells']:
        key[int(cell['slot']) + 1] = cell['form']  # slot 从 0 起，题面编号从 1 起

    hit = 0
    rows = []
    for i in range(1, 13):
        k = key[i]
        a = ANSWER[i]
        ok = (k == a)
        hit += 1 if ok else 0
        rows.append((i, k, a, ok))
    rows.sort(key=lambda r: (not r[3], r[0]))

    print('命中 %d/12（判据 ≥11/12）→ %s' % (hit, 'PASS' if hit >= 11 else 'FAIL'))
    print()
    print('| 格 | 实际 | 作答 | 结果 |')
    print('|---|---|---|---|')
    for i, k, a, ok in sorted(rows, key=lambda r: r[0]):
        print('| %d | %s（%s） | %s（%s） | %s |'
              % (i, k, CN[k], a, CN[a], '○' if ok else '×'))

    print()
    print('混淆对（实际 ← 被答成）：')
    pairs = sorted({(k, a) for i, k, a, ok in rows if not ok})
    for k, a in pairs:
        print('  %-12s ← %-12s' % (k, a))
    print()
    print('按族统计被认错的次数：')
    miss = {}
    for i, k, a, ok in rows:
        if not ok:
            miss[k] = miss.get(k, 0) + 1
    for k, n in sorted(miss.items(), key=lambda kv: -kv[1]):
        print('  %-12s 错 %d' % (k, n))


if __name__ == '__main__':
    main()
