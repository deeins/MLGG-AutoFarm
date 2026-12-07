"""Analyze captured 路线选择 screens: what cards were clickable, what was selected."""
import glob
import os
import re
import io

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
CAP = os.path.join(ROOT, 'bot', 'dist')
OUT = os.path.join(ROOT, '.tmp', 'route_analysis.txt')

card_re = re.compile(r'MapScrollView Variant/Content/(\d+)/Container/Layout/(\w+?)RputeMapCard(?: Variant)?/BackImage$')
text_card_re = re.compile(r'MapScrollView Variant/Content/(\d+)/Container/Layout/(\w+?)RputeMapCard(?: Variant)?/BackImage/TextBack/Text \(TMP\)$')


def parse(path):
    info = {'file': os.path.basename(path), 'hp': [], 'cards': {}, 'selected': None,
            'head': '', 'depth': ''}
    with open(path, encoding='utf-8', errors='replace') as fh:
        section = ''
        for line in fh:
            line = line.rstrip('\n')
            if line.startswith('====='):
                m = re.search(r'capture "([^"]+)" ([\d:.]+)', line)
                if m:
                    info['stamp'] = m.group(2)
                continue
            if line.startswith('---- buttons'):
                section = 'buttons'
                continue
            if line.startswith('---- texts'):
                section = 'texts'
                continue
            if line.startswith('---- images'):
                section = 'images'
                continue

            if section == 'buttons':
                m = re.match(r'\[([ x])\] (.*?) \| (.*?) \| (-?\d+),(-?\d+)$', line)
                if not m:
                    continue
                enabled, label, node = m.group(1) == 'x', m.group(2), m.group(3)
                mm = card_re.search(node)
                if mm:
                    key = (int(mm.group(1)), mm.group(2))
                    info['cards'].setdefault(key, {})['enabled'] = enabled
                    continue
                if node.endswith('/Selected/Select'):
                    mm2 = re.search(r'Content/(\d+)/Container/Selected/Select$', node)
                    if mm2:
                        info['selected'] = int(mm2.group(1))
                continue

            if section == 'texts':
                idx = line.rfind(' | ')
                if idx < 0:
                    continue
                text, node = line[:idx], line[idx + 3:]
                if node.endswith('/RouteCard/Container/HeadText'):
                    info['head'] = text
                elif node.endswith('/ProgressPercent/ProgressText'):
                    info['depth'] = re.sub(r'<[^>]*>', '', text)
                elif node.endswith('/Hp/Text (TMP)'):
                    m = re.search(r'CharacterIconContainer(?: \((\d)\))?/Hp/Text', node)
                    val = re.match(r'(\d+)%', text)
                    if val:
                        info['hp'].append(int(val.group(1)))
                else:
                    mm = text_card_re.search(node)
                    if mm:
                        key = (int(mm.group(1)), mm.group(2))
                        info['cards'].setdefault(key, {})['kind'] = re.sub(r'<[^>]*>', '', text)
    return info


def main():
    files = sorted(glob.glob(os.path.join(CAP, 'capture_路线选择_*.txt')),
                   key=lambda p: os.path.getmtime(p))
    out = io.open(OUT, 'w', encoding='utf-8')
    for path in files:
        i = parse(path)
        if not i['cards']:
            continue
        en = ['%d/%s/%s' % (c, r, v.get('kind', '?')) for (c, r), v in sorted(i['cards'].items()) if v.get('enabled')]
        dis = ['%d/%s/%s' % (c, r, v.get('kind', '?')) for (c, r), v in sorted(i['cards'].items()) if not v.get('enabled')]
        out.write('%s  depth=%s hp=%s\n' % (i['file'], i['depth'], ','.join(map(str, i['hp']))))
        out.write('     head=%s  selected_col=%s\n' % (i['head'], i['selected']))
        out.write('     clickable: %s\n' % (' | '.join(en) if en else '(none)'))
        out.write('     disabled : %s\n' % (' | '.join(dis) if dis else '(none)'))
    out.close()
    print('routes:', len(files))
    print('out:', OUT)


if __name__ == '__main__':
    main()
