"""Link route picks (maze.log) with battle prep 战力 (captures) to estimate per-type enemy power."""
import glob
import io
import os
import re
import statistics
from collections import Counter, defaultdict

LOG = 'bot/dist/maze.log'
CAPS = 'bot/dist/capture_*.txt'

pick_re = re.compile(r'^\[(\d\d:\d\d:\d\d)\.\d+\]\s+(?:\[maze\]\s*)?(?:选路线|選路線)\s*([A-Z_]+)')
score_re = re.compile(r'^\[(\d\d:\d\d:\d\d)\.\d+\]\s+(?:\[maze\]\s*)?(?:路线评分|路線評分).*?深度\s*(\d+)/(\d+)')


def parse_power(s):
    if not s:
        return None
    s = s.strip().replace(',', '')
    if s.endswith('K'):
        return int(float(s[:-1]) * 1000)
    if s.endswith('M'):
        return int(float(s[:-1]) * 1000000)
    try:
        return int(float(s))
    except ValueError:
        return None


def parse_prep(path):
    txt = io.open(path, encoding='utf-8', errors='replace').read()
    if 'QuestPreparation' not in txt:
        return None
    player = enemy = None
    for line in txt.splitlines():
        if line.endswith('/VsBack/Player/PlayerPower'):
            player = line.rsplit(' | ', 1)[0].strip()
        elif line.endswith('/VsBack/PveBack/Enemy/EnemyPower'):
            enemy = line.rsplit(' | ', 1)[0].strip()
    p, e = parse_power(player), parse_power(enemy)
    if not p or not e:
        return None
    head = txt.splitlines()[0]
    m = re.search(r'(\d\d:\d\d:\d\d)', head)
    return {'file': os.path.basename(path), 'time': m.group(1) if m else None,
            'player': p, 'enemy': e}


def main():
    picks = []
    for line in io.open(LOG, encoding='utf-8', errors='replace'):
        m = pick_re.match(line)
        if m:
            picks.append((m.group(1), m.group(2)))

    preps = []
    for p in sorted(glob.glob(CAPS), key=os.path.getmtime):
        d = parse_prep(p)
        if d and d['time']:
            preps.append(d)
    preps.sort(key=lambda d: d['time'])

    out = io.open('.tmp/power_by_route.txt', 'w', encoding='utf-8')

    def w(s=''):
        out.write(s + '\n')

    w(f'route picks: {len(picks)}  battles with 战力: {len(preps)}')

    by_type = defaultdict(list)
    for b in preps:
        prior = [p for p in picks if p[0] <= b['time']]
        b['route'] = prior[-1][1] if prior else '?'
        by_type[b['route']].append(b)

    w('\n按路线类型统计敌人战力：')
    for k in sorted(by_type, key=lambda k: -len(by_type[k])):
        rows = by_type[k]
        en = [r['enemy'] for r in rows]
        pl = [r['player'] for r in rows]
        w(f'  {k:14s} 场次 {len(rows):3d}  敌人战力 均值 {statistics.mean(en):,.0f} '
          f'区间 {min(en):,}~{max(en):,}  我方 {statistics.mean(pl):,.0f}  '
          f'战力比 {statistics.mean(pl)/statistics.mean(en):.2f}')

    w('\n前 20 场明细：')
    for b in preps[:20]:
        w(f"  {b['time']} {b['route']:14s} 我方 {b['player']:,} 敌方 {b['enemy']:,} "
          f"比 {b['player']/b['enemy']:.2f}")

    out.close()
    print('ok')


if __name__ == '__main__':
    main()
