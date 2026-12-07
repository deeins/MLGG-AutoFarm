"""Extract combat-power (战力) data from captured 关卡准备 screens and link to route types."""
import glob
import io
import os
import re
import statistics
from collections import Counter

ROOT = 'bot/dist'
CAP = os.path.join(ROOT, 'capture_*.txt')

prep_re = re.compile(r'QuestPreparation')
pow_re = re.compile(r'^(?P<label>[^\d]*?)\s*(?P<num>[\d,]+(?:\.\d+)?[KMB]?)\s*$')
slot_re = re.compile(r'PartyOrganization/Slots/(\d)/PartyIconBase[^/]*/Container/Parts/BottomRight/Text')


def parse_prep(path):
    txt = io.open(path, encoding='utf-8', errors='replace').read().splitlines()
    if not any(prep_re.search(l) for l in txt):
        return None
    d = {'file': os.path.basename(path), 'player_slots': {}, 'enemy_slots': {},
         'player_total': None, 'enemy_total': None}
    for line in txt:
        if line.startswith('----'):
            continue
        idx = line.rfind(' | ')
        if idx < 0:
            continue
        text, node = line[:idx], line[idx + 3:]

        if node.endswith('/VsBack/Player/PlayerPower'):
            d['player_total'] = text.strip()
        elif node.endswith('/VsBack/PveBack/Enemy/EnemyPower'):
            d['enemy_total'] = text.strip()

        m = slot_re.search(node)
        if m:
            slot = int(m.group(1))
            clean = re.sub(r'<[^>]*>', ' ', text.replace('\\n', ' '))
            nums = re.findall(r'[\d,]{2,}', clean)
            num = None
            if nums:
                class _M:
                    def __init__(self, v): self._v = v
                    def group(self, i=0): return self._v
                num = _M(nums[-1])
            if num:
                val = int(num.group(1).replace(',', ''))
                if 'PlayerPartyOrganization' in node:
                    d['player_slots'][slot] = val
                elif 'EnemyPartyOrganization' in node:
                    d['enemy_slots'][slot] = val
    return d


def parse_power(s):
    if not s:
        return None
    s = s.strip().replace(',', '')
    mult = 1
    if s.endswith('K'):
        mult, s = 1000, s[:-1]
    elif s.endswith('M'):
        mult, s = 1000000, s[:-1]
    try:
        return int(float(s) * mult)
    except ValueError:
        return None


def classify(path):
    txt = io.open(path, encoding='utf-8', errors='replace').read()
    if 'MazeRouteSelection' in txt:
        return 'route'
    if 'MazeRelicSelection' in txt:
        return 'relic'
    if 'QuestPreparation' in txt:
        return 'prep'
    if 'Battle Component' in txt:
        return 'battle'
    if 'MazeSearchResult' in txt:
        return 'result'
    if 'MazeHelperSelection' in txt:
        return 'helper'
    if 'MazeShop' in txt:
        return 'maze_shop'
    if 'MazeEvent' in txt:
        return 'event'
    if 'TuneUpStore' in txt:
        return 'tuneup'
    if 'MazeTop' in txt:
        return 'mazetop'
    return 'other'


def main():
    files = sorted(glob.glob(CAP), key=os.path.getmtime)
    kinds = [(f, classify(f)) for f in files]
    preps = []
    last_route = None
    for f, k in kinds:
        if k == 'route':
            last_route = f
        elif k == 'prep':
            d = parse_prep(f)
            if d:
                d['maybe_route'] = last_route
                preps.append(d)

    out = io.open('.tmp/power_report.txt', 'w', encoding='utf-8')

    def w(s=''):
        out.write(s + '\n')

    w(f'关卡准备截图：{len(preps)}')
    ratios = []
    for d in preps:
        pt, et = parse_power(d['player_total']), parse_power(d['enemy_total'])
        d['pt'], d['et'] = pt, et
        if pt and et:
            ratios.append(pt / et)

    w(f'有总战力的场次：{len(ratios)}')
    if ratios:
        w(f'  玩家/敌人 战力比：均值 {statistics.mean(ratios):.2f}  最低 {min(ratios):.2f}  最高 {max(ratios):.2f}')
        w(f'  分布：>=1.5 有 {sum(1 for r in ratios if r>=1.5)} 场, 1.2~1.5 有 {sum(1 for r in ratios if 1.2<=r<1.5)} 场, '
          f'1.0~1.2 有 {sum(1 for r in ratios if 1.0<=r<1.2)} 场, <1.0 有 {sum(1 for r in ratios if r<1.0)} 场')

    w('\n最近 15 场：')
    for d in preps[-15:]:
        ps = '/'.join(str(d['player_slots'].get(i, 0)) for i in range(5))
        es = '/'.join(str(d['enemy_slots'].get(i, 0)) for i in range(5))
        w(f"  {d['file']}: PLAYER {d['player_total']} ({ps}) | ENEMY {d['enemy_total']} ({es})")

    w('\n玩家角色战力（各场集合，看稳定性）：')
    per_slot = {i: [] for i in range(6)}
    for d in preps:
        for i, v in d['player_slots'].items():
            per_slot[i].append(v)
    for i in range(6):
        v = per_slot[i]
        if v:
            w(f'  位{i}: 均值 {statistics.mean(v):,.0f}  区间 {min(v):,}~{max(v):,}  n={len(v)}')

    out.close()
    print('preps', len(preps), 'ratios', len(ratios))


if __name__ == '__main__':
    main()
