"""Analyze bot/dist/maze.log decision traces into strategy statistics."""
import io
import re
import statistics
from collections import Counter, defaultdict

SRC = 'bot/dist/maze.log'

line_re = re.compile(r'^\[(\d\d:\d\d:\d\d\.\d+)\]\s+(?:\[maze\]\s*)?(.*)$')
seg_re = re.compile(r'深度\s*(\d+)/(\d+)\s*均血\s*(-?\d+)%')
hp_re = re.compile(r'当前\s*(\d+)%')

events = []
for raw in io.open(SRC, encoding='utf-8', errors='replace'):
    m = line_re.match(raw.rstrip('\n'))
    if not m:
        continue
    t, msg = m.group(1), m.group(2)
    ev = {'t': t, 'msg': msg, 'kind': 'other'}
    if '路线评分' in msg:
        ev['kind'] = 'route_score'
        g = seg_re.search(msg)
        if g:
            ev['depth'], ev['maxdepth'], ev['ahp'] = int(g.group(1)), int(g.group(2)), int(g.group(3))
        cands = {}
        head = msg.split('|')[0]
        for name, sc in re.findall(r'([A-Z_]+)=(-?\d+)', head):
            cands[name] = int(sc)
        ev['cands'] = cands
    elif '选路线' in msg:
        ev['kind'] = 'route_pick'
        g = re.search(r'(?:选路线|選路線)\s*([A-Z_]+)', msg)
        if not g:
            g = re.search(r'([A-Z_]+)\s*（', msg)
        if g:
            ev['pick'] = g.group(1)
    elif '遗物评分' in msg:
        ev['kind'] = 'relic_score'
        cards = {}
        for slot, name, sc in re.findall(r'(\d):([^=]+)=(-?\d+)', msg.split('|')[0]):
            cards[slot] = (name.strip(), int(sc))
        ev['cards'] = cards
    elif '选遗物' in msg:
        ev['kind'] = 'relic_pick'
        g = re.search(r'选遗物\s*#(\d)[「""](.+?)[」""]', msg)
        if not g:
            g = re.search(r'#(\d).*?[「""](.+?)[」""]', msg)
        if g:
            ev['slot'], ev['relic'] = g.group(1), g.group(2)
    elif '界面 ->' in msg:
        ev['kind'] = 'screen'
        ev['screen'] = msg.split('界面 ->', 1)[1].strip()
    elif '区域' in msg:
        ev['kind'] = 'area'
    events.append(ev)

picks = [e for e in events if e['kind'] == 'route_pick']
relics = [e for e in events if e['kind'] == 'relic_pick']
scores = [e for e in events if e['kind'] == 'route_score']

out = io.open('.tmp/strategy_report.txt', 'w', encoding='utf-8')


def w(s=''):
    out.write(s + '\n')


w('==== 路线选择统计 ====')
cnt = Counter(e['pick'] for e in picks)
for k, v in cnt.most_common():
    w(f'  {k}: {v}')

w('\n==== 每次路线决策时的均血（按深度）====')
by_depth = defaultdict(list)
for e in scores:
    if 'ahp' in e:
        by_depth[e['depth']].append(e['ahp'])
for d in sorted(by_depth):
    vals = by_depth[d]
    w(f'  深度 {d:2d}: 均血均值 {statistics.mean(vals):5.1f}%  最低 {min(vals):3d}%  n={len(vals)}')

w('\n==== 遗物选择 ====')
rc = Counter(e.get('relic') for e in relics if e.get('relic'))
for k, v in rc.most_common(20):
    w(f'  {v:3d}x {k}')

w('\n==== 遗物候选里"最高分"与最终选择的偏差 ====')
diff = 0
for e in events:
    pass
picked_scores = []
for e in relics:
    picked_scores.append(e.get('slot'))

w('\n==== 按深度看"该局掉血"（相邻路线均血差）====')
# 用路线评分序列推每局（深度回溯）
runs = []
cur = []
last_depth = 0
for e in scores:
    if 'depth' not in e:
        continue
    d = e['depth']
    if d <= last_depth and cur:
        runs.append(cur)
        cur = []
    cur.append(e)
    last_depth = d
if cur:
    runs.append(cur)

w(f'  识别出 {len(runs)} 局（按深度回绕切分）')
for i, run in enumerate(runs[:6]):
    seq = ' '.join(f"d{e['depth']}:{e['ahp']}%" for e in run if 'ahp' in e)
    w(f'  局{i+1}: {seq}')

out.close()
print('events', len(events), 'picks', len(picks), 'relics', len(relics), 'runs', len(runs))
