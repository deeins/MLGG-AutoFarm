"""Segment bot/dist/maze.log into runs and compare cleared vs failed runs."""
import io
import re
from collections import Counter

LOG = 'bot/dist/maze.log'
OUT = '.tmp/run_summary.txt'

ts_re = re.compile(r'^\[(\d\d:\d\d:\d\d)\.\d+\]\s+(?:\[maze\]\s*)?(.*)$')
settle_re = re.compile(r'结算：区域=(\d+) 深度=(\d+)/(\d+) 击杀=(\d+) 最终矿=(\d+)')
route_re = re.compile(r'选路线\s*([A-Z_]+)')
relic_re = re.compile(r'选遗物\s*#(\d)[「"](.+?)[」"]')
shop_re = re.compile(r'迷宫商店：买「(.+?)」')
hp_re = re.compile(r'均血\s*(-?\d+)%')
depth_re = re.compile(r'深度\s*(\d+)/(\d+)')


def main():
    runs = []
    cur = None
    for raw in io.open(LOG, encoding='utf-8', errors='replace'):
        m = ts_re.match(raw.rstrip('\n'))
        if not m:
            continue
        t, msg = m.group(1), m.group(2)
        if cur is None:
            cur = {'start': t, 'routes': [], 'relics': [], 'buys': [], 'hp': [], 'depth': 0}
        r = route_re.search(msg)
        if r:
            cur['routes'].append(r.group(1))
        r = relic_re.search(msg)
        if r:
            cur['relics'].append(r.group(2))
        r = shop_re.search(msg)
        if r:
            cur['buys'].append(r.group(1))
        r = hp_re.search(msg)
        if r:
            cur['hp'].append(int(r.group(1)))
        r = depth_re.search(msg)
        if r:
            cur['depth'] = max(cur['depth'], int(r.group(1)))
        s = settle_re.search(msg)
        if s:
            cur.update({'end': t, 'area': int(s.group(1)), 'depth': int(s.group(2)),
                        'max': int(s.group(3)), 'kills': int(s.group(4)), 'ore': int(s.group(5))})
            runs.append(cur)
            cur = None

    out = io.open(OUT, 'w', encoding='utf-8')

    def w(s=''):
        out.write(s + '\n')

    w(f'runs={len(runs)}')
    w('')
    w('%-9s %-5s %-5s %-5s %-5s %-6s %s' % ('开始', '深度', '击杀', '矿', '均血低', '商店', '遗物'))
    for r in runs:
        low = min(r['hp']) if r['hp'] else -1
        relic_cnt = Counter(r['relics'])
        top = ','.join(f'{k}x{v}' for k, v in relic_cnt.most_common(4))
        w('%-9s %2d/%-2d %5d %5d %5d%% %-6s %s' % (
            r['start'], r['depth'], r.get('max', 15), r['kills'], r['ore'],
            low, '/'.join(r['buys']) or '-', top))

    clears = [r for r in runs if r['depth'] >= r.get('max', 15)]
    fails = [r for r in runs if r['depth'] < r.get('max', 15)]
    w('')
    w(f'通关 {len(clears)} 局 / 失败 {len(fails)} 局')
    for label, group in (('通关', clears), ('失败', fails)):
        if not group:
            continue
        w(f'--- {label} ---')
        w('  平均击杀 %.0f，平均矿 %.0f' % (
            sum(r['kills'] for r in group) / len(group), sum(r['ore'] for r in group) / len(group)))
        c = Counter()
        for r in group:
            for b in r['buys']:
                c['买:' + b] += 1
            for name in r['relics']:
                c['遗物:' + name] += 1
        w('  高频：' + ', '.join(f'{k}×{v}' for k, v in c.most_common(8)))
    out.close()
    print('runs', len(runs), 'clears', len(clears))


if __name__ == '__main__':
    main()
