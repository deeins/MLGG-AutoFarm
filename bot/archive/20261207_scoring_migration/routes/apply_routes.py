"""把 bot/data/routes.xlsx 的路线评分写回 bot/scripts/maze/40_config.lua。

用法：
    python research/routes/apply_routes.py            # 预览：会改哪几个数，不写文件
    python research/routes/apply_routes.py --write    # 写入 + 自动合成 dist/logic.lua
    python research/routes/apply_routes.py --ask      # 预览后确认再写（启动器用这个）
    python research/routes/apply_routes.py --no-sync  # 只写 lua，不重建 dist

只改「数值」，不动注释和排版；Excel 里未知的行会直接报错，避免打错字被静默忽略。
"""
import argparse
import os
import shutil
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import route_spec as S

SHEET_ROUTES = '路线基础分'
SHEET_PARAMS = '路线加权'
SHEET_SWITCHES = '开关'

SYNC = os.path.join(S.ROOT, 'bot', 'tools', 'sync_scripts.ps1')


def _cell_text(v):
    return '' if v is None else str(v).strip()


def read_xlsx(path=None):
    from openpyxl import load_workbook
    path = path or S.XLSX
    if not os.path.exists(path):
        raise SystemExit('找不到 %s，先跑：python research/routes/export_routes.py'
                         % os.path.relpath(path, S.ROOT))
    wb = load_workbook(path, data_only=True)
    for name in (SHEET_ROUTES, SHEET_PARAMS, SHEET_SWITCHES):
        if name not in wb.sheetnames:
            raise SystemExit('routes.xlsx 里缺少「%s」页（现有：%s）'
                             % (name, '、'.join(wb.sheetnames)))

    errors = []

    # ---- 路线基础分 ----
    ws = wb[SHEET_ROUTES]
    routes = {}
    for row in ws.iter_rows(min_row=2, values_only=True):
        kind = _cell_text(row[0] if len(row) > 0 else None)
        if not kind:
            continue
        val = row[2] if len(row) > 2 else None
        if kind.upper() == S.DEFAULT_KEY.upper() or kind == S.DEFAULT_KEY:
            key = S.DEFAULT_KEY
        elif kind.upper() in dict((k, 1) for k, _a, _b in S.ROUTE_TYPES):
            key = kind.upper()
        else:
            errors.append('「%s」页有未知路线类型：%r' % (SHEET_ROUTES, kind))
            continue
        try:
            routes[key] = int(round(float(val)))
        except (TypeError, ValueError):
            errors.append('「%s」页 %s 的基础分不是数字：%r' % (SHEET_ROUTES, kind, val))

    # ---- 路线加权 ----
    ws = wb[SHEET_PARAMS]
    scalars = {}
    for row in ws.iter_rows(min_row=2, values_only=True):
        key = _cell_text(row[1] if len(row) > 1 else None)
        if not key:
            continue
        if key not in S.KIND:
            errors.append('「%s」页有未知参数：%r' % (SHEET_PARAMS, key))
            continue
        val = row[2] if len(row) > 2 else None
        try:
            raw = float(val)
        except (TypeError, ValueError):
            errors.append('「%s」页 %s 的数值不是数字：%r' % (SHEET_PARAMS, key, val))
            continue
        if S.KIND[key] == 'int':
            if abs(raw - round(raw)) > 1e-9:
                errors.append('「%s」页 %s 应该是整数，现在是 %r' % (SHEET_PARAMS, key, val))
                continue
            scalars[key] = int(round(raw))
        else:
            scalars[key] = raw

    # ---- 开关 ----
    ws = wb[SHEET_SWITCHES]
    switches = {}
    for row in ws.iter_rows(min_row=2, values_only=True):
        key = _cell_text(row[0] if len(row) > 0 else None)
        if not key:
            continue
        if key not in S.SWITCHES_KEYS:
            errors.append('「%s」页有未知开关：%r' % (SHEET_SWITCHES, key))
            continue
        val = row[1] if len(row) > 1 else None
        if isinstance(val, bool):
            switches[key] = val
            continue
        word = _cell_text(val).lower()
        if word in S.TRUE_WORDS:
            switches[key] = True
        elif word in S.FALSE_WORDS:
            switches[key] = False
        else:
            errors.append('「%s」页 %s 的值不是 TRUE/FALSE：%r' % (SHEET_SWITCHES, key, val))

    # ---- 完整性 ----
    for kind, _label, _doc in S.ROUTE_TYPES:
        if kind not in routes:
            errors.append('「%s」页缺少路线类型：%s' % (SHEET_ROUTES, kind))
    if S.DEFAULT_KEY not in routes:
        errors.append('「%s」页缺少 %s' % (SHEET_ROUTES, S.DEFAULT_KEY))
    for key in S.ALL_KEYS:
        if key not in scalars:
            errors.append('「%s」页缺少参数：%s' % (SHEET_PARAMS, key))
    for key, _doc in S.SWITCHES:
        if key not in switches:
            errors.append('「%s」页缺少开关：%s' % (SHEET_SWITCHES, key))

    if errors:
        print('Excel 有问题，没动 lua：')
        for e in errors:
            print('  !! ' + e)
        raise SystemExit(6)
    return routes, scalars, switches


def main():
    ap = argparse.ArgumentParser(description='把 routes.xlsx 导入 40_config.lua')
    ap.add_argument('--write', action='store_true', help='写入 lua 并合成 dist')
    ap.add_argument('--ask', action='store_true',
                    help='预览后在本窗口确认再写（给双击启动器用）')
    ap.add_argument('--no-sync', action='store_true', help='只写 lua，不跑 sync_scripts.ps1')
    ap.add_argument('--xlsx', default=S.XLSX, help='源表（默认 bot/data/routes.xlsx）')
    ap.add_argument('--config', default=S.CONFIG_LUA, help='目标 lua（测试用）')
    args = ap.parse_args()

    routes, scalars, switches = read_xlsx(args.xlsx)
    text = S.read_text(args.config)
    cur = S.parse_lua(text)
    if cur['missing']:
        print('!! %s 里找不到这些字段：%s'
              % (os.path.relpath(args.config, S.ROOT), '、'.join(cur['missing'])))
        return 3

    changes = []   # (显示名, 旧值, 新值, 应用函数)
    for kind, _label, _doc in S.ROUTE_TYPES:
        old, new = cur['routes'].get(kind), routes[kind]
        if old != new:
            changes.append(('route_score.%s' % kind, old, new,
                            lambda t, k=kind, v=new: S.set_route_score(t, k, v)))
    old, new = cur['routes'].get(S.DEFAULT_KEY), routes[S.DEFAULT_KEY]
    if old != new:
        changes.append((S.DEFAULT_KEY, old, new,
                        lambda t, v=new: S.set_scalar(t, S.DEFAULT_KEY, v)))

    for key in S.ALL_KEYS:
        old, new = cur['scalars'].get(key), scalars[key]
        if S.KIND[key] == 'float':
            same = old is not None and abs(float(old) - float(new)) < 1e-9
        else:
            same = old == new
        if not same:
            changes.append((key, old, new, lambda t, k=key, v=new: S.set_scalar(t, k, v)))

    for key, _doc in S.SWITCHES:
        old, new = cur['scalars'].get(key), switches[key]
        if old != new:
            changes.append((key, old, new, lambda t, k=key, v=new: S.set_switch(t, k, v)))

    print('Excel：路线类型 %d 个 + 默认分，加权参数 %d 个，开关 %d 个'
          % (len(S.ROUTE_TYPES), len(S.PARAMS), len(S.SWITCHES)))
    print('%s：当前值都能对上' % os.path.relpath(args.config, S.ROOT))

    if not changes:
        print('\n没有任何变化，不用写。')
        return 0

    print('\n变化：%d 处' % len(changes))
    for name, old, new, _fn in changes:
        shown_old = ('%s' % old) if old is not None else '?'
        if isinstance(new, bool) or isinstance(old, bool):
            shown_old = 'TRUE' if old else 'FALSE'
            shown_new = 'TRUE' if new else 'FALSE'
        elif isinstance(new, float) or isinstance(old, float):
            shown_new = '%g' % float(new)
        else:
            shown_new = '%s' % new
        print('  ~ %-28s %s → %s' % (name, shown_old, shown_new))

    if not args.write:
        if not args.ask:
            print('\n（预览模式，没写文件。加 --write 才会写入并合成 dist/logic.lua）')
            return 0
        try:
            ans = input('\n确认写入 40_config.lua 并重建 dist/logic.lua？[y/N] ')
        except (EOFError, KeyboardInterrupt):
            ans = ''
        if ans.strip().lower() not in ('y', 'yes', '是'):
            print('已取消，没有写任何文件。')
            return 0

    for name, _old, _new, fn in changes:
        text, ok = fn(text)
        if not ok:
            print('!! 写 %s 时在 lua 里找不到对应字段，已中止（文件未改）' % name)
            return 7

    S.write_text(text, args.config)
    print('\n已写入 ' + os.path.relpath(args.config, S.ROOT))

    if args.no_sync:
        print('按 --no-sync 跳过合成；记得自己跑 bot/tools/sync_scripts.ps1')
        return 0

    ps = shutil.which('powershell') or shutil.which('pwsh')
    if not ps:
        print('!! 找不到 powershell，dist/logic.lua 没更新，手动跑 bot/tools/sync_scripts.ps1')
        return 5
    print('合成 dist/logic.lua ...')
    res = subprocess.run([ps, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SYNC])
    if res.returncode != 0:
        print('!! 合成失败（退出码 %d），dist/logic.lua 可能没更新' % res.returncode)
        return 5
    return 0


if __name__ == '__main__':
    sys.exit(main())
