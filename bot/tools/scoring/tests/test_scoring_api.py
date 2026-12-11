"""scoring_api.py 的自测。

跑法：
    python bot/tools/scoring/tests/test_scoring_api.py

全部在临时目录里对 xlsx 副本操作，不会碰真实表格。
"""

import json
import os
import shutil
import subprocess
import sys
import unittest
import uuid

TEST_DIR = os.path.dirname(os.path.abspath(__file__))
SCORING_DIR = os.path.dirname(TEST_DIR)
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(SCORING_DIR)))  # bot/tools/scoring -> tool
API = os.path.join(SCORING_DIR, 'scoring_api.py')
DATA = os.path.join(ROOT, 'bot', 'data', 'scoring')
TMP_ROOT = os.path.join(ROOT, '.tmp')
PY = sys.executable

SOURCES = {
    'relics': os.path.join(DATA, 'relics.xlsx'),
    'routes': os.path.join(DATA, 'routes.xlsx'),
    'chars': os.path.join(DATA, 'characters.xlsx'),
}


def run(args, payload=None):
    """跑一次 API，返回 (code, json_obj, stderr)。"""
    proc = subprocess.run(
        [PY, API] + args,
        input=None if payload is None else json.dumps(payload, ensure_ascii=False),
        capture_output=True, text=True, encoding='utf-8', errors='replace')
    try:
        obj = json.loads(proc.stdout) if proc.stdout.strip() else None
    except ValueError:
        obj = None
    return proc.returncode, obj, proc.stderr


class ScoringApiTest(unittest.TestCase):
    def setUp(self):
        os.makedirs(TMP_ROOT, exist_ok=True)
        # 注意：不要用 tempfile.mkdtemp（它建的目录带受限 DACL，沙箱下写不进去），
        # 也不要用随机子目录（DSH 沙箱对 .tmp 的子目录禁止删除，会越堆越多）。
        # 用一个固定工作目录，每次只清空里面的文件。
        self.tmp = os.path.join(TMP_ROOT, 'scoring-test-work')
        os.makedirs(self.tmp, exist_ok=True)
        for name in os.listdir(self.tmp):
            p = os.path.join(self.tmp, name)
            if os.path.isfile(p):
                os.remove(p)
            elif os.path.isdir(p):
                for sub in os.listdir(p):
                    sp = os.path.join(p, sub)
                    if os.path.isfile(sp):
                        os.remove(sp)
        self.files = {}
        for table, src in SOURCES.items():
            dst = os.path.join(self.tmp, table + '.xlsx')
            shutil.copy2(src, dst)
            self.files[table] = dst

    def tearDown(self):
        # 保留工作目录本身（沙箱里删不掉），只清文件
        if not os.path.isdir(self.tmp):
            return
        for name in os.listdir(self.tmp):
            p = os.path.join(self.tmp, name)
            if os.path.isfile(p):
                try:
                    os.remove(p)
                except OSError:
                    pass
        shutil.rmtree(os.path.join(self.tmp, '.backup'), ignore_errors=True)

    # ---------------- 工具

    def dump(self, table):
        code, obj, err = run(['dump', '--table', table, '--xlsx', self.files[table]])
        self.assertEqual(code, 0, err)
        self.assertTrue(obj['ok'])
        return obj

    def payload(self, dump, sheet, rows):
        return {'table': dump['table'], 'mtime_ns': dump['mtime_ns'],
                'sheets': {sheet: rows}}

    def cell(self, table, sheet, row, col):
        from openpyxl import load_workbook
        wb = load_workbook(self.files[table], data_only=True)
        return wb[sheet].cell(row, col).value

    # ---------------- dump

    def test_dump_counts(self):
        relics = self.dump('relics')
        self.assertEqual(len(relics['sheets']), 1)
        self.assertEqual(len(relics['sheets'][0]['rows']), 204)
        keys = [r['name'] for r in relics['sheets'][0]['rows']]
        self.assertEqual(len(keys), len(set(keys)))

        routes = self.dump('routes')
        self.assertEqual([len(s['rows']) for s in routes['sheets']], [8, 36, 5])

        chars = self.dump('chars')
        self.assertEqual([len(s['rows']) for s in chars['sheets']], [97, 30])

    def test_relic_hidden_columns(self):
        """ID 等扩展列默认 hidden，名称/评级保持可见。"""
        relics = self.dump('relics')
        cols = relics['sheets'][0]['columns']
        by_title = {c['title']: c for c in cols}
        self.assertTrue(by_title['ID'].get('hidden'), 'ID 列应默认隐藏')
        self.assertFalse(by_title['名称'].get('hidden'))
        self.assertFalse(by_title['评级'].get('hidden'))
        visible = [c['title'] for c in cols if not c.get('hidden')]
        self.assertEqual(len(visible), 7)

        chars = self.dump('chars')
        char_cols = {c['title']: c for c in chars['sheets'][0]['columns']}
        self.assertTrue(char_cols['角色ID'].get('hidden'), '角色ID 应默认隐藏')
        self.assertFalse(char_cols['称号'].get('hidden'))

    def test_chars_total_formula(self):
        """总分是 Excel 公式且没有缓存值，dump 必须自己算出来。"""
        chars = self.dump('chars')
        sheet = chars['sheets'][0]
        self.assertEqual(sheet['default_sort'], {'key': 'x13', 'order': 'desc'})
        self.assertTrue(sheet.get('note'))
        totals = [r['x13'] for r in sheet['rows']]
        self.assertEqual(len(totals), 97)
        self.assertTrue(all(isinstance(t, (int, float)) for t in totals),
                        '总分行应当是真数字')
        self.assertEqual(max(totals), 70)
        self.assertEqual(min(totals), 0)

    # ---------------- preview

    def test_preview_does_not_touch_file(self):
        d = self.dump('relics')
        before = open(self.files['relics'], 'rb').read()
        row = dict(d['sheets'][0]['rows'][0])
        row['grade'] = 'B' if row['grade'] != 'B' else 'C'
        code, obj, err = run(
            ['preview', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 0, err)
        self.assertEqual(len(obj['changes']), 1)
        self.assertEqual(open(self.files['relics'], 'rb').read(), before)

    def test_preview_noop(self):
        d = self.dump('relics')
        row = dict(d['sheets'][0]['rows'][0])
        code, obj, err = run(
            ['preview', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 0, err)
        self.assertEqual(obj['changes'], [])

    # ---------------- apply

    def test_apply_one_change(self):
        d = self.dump('relics')
        row = dict(d['sheets'][0]['rows'][0])
        row_index = row['__row']
        old = row['grade']
        new = 'A' if old != 'A' else 'B'
        row['grade'] = new

        code, obj, err = run(
            ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 0, err)
        self.assertTrue(obj['ok'])
        self.assertEqual(len(obj['changes']), 1)
        self.assertEqual(obj['changes'][0]['old'], old)
        self.assertEqual(obj['changes'][0]['new'], new)

        self.assertEqual(self.cell('relics', '遗物评级', row_index, 6), new)

        backup_dir = os.path.join(self.tmp, '.backup')
        self.assertTrue(os.path.isdir(backup_dir))
        self.assertTrue(os.listdir(backup_dir), '应该生成备份')

        # 幂等：同样的编辑再提交一次，应报告没有变化
        code, obj2, err = run(
            ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            {**self.payload(self.dump('relics'), '遗物评级', [row])})
        self.assertEqual(code, 0, err)
        self.assertEqual(obj2['changes'], [])

    def test_apply_routes_number(self):
        d = self.dump('routes')
        rows = d['sheets'][1]['rows']
        target = next(r for r in rows if r['param'] == 'risky_full_bonus')
        target = dict(target)
        old = target['value']
        target['value'] = old + 5

        code, obj, err = run(
            ['apply', '--table', 'routes', '--xlsx', self.files['routes'], '--json', '-'],
            self.payload(d, '路线加权', [target]))
        self.assertEqual(code, 0, err)
        self.assertEqual(len(obj['changes']), 1)
        self.assertEqual(self.cell('routes', '路线加权', target['__row'], 3), old + 5)

    def test_apply_chars_special(self):
        d = self.dump('chars')
        row = dict(d['sheets'][0]['rows'][0])
        row['special'] = int(row.get('special') or 0) + 5
        code, obj, err = run(
            ['apply', '--table', 'chars', '--xlsx', self.files['chars'], '--json', '-'],
            self.payload(d, '角色评分', [row]))
        self.assertEqual(code, 0, err)
        self.assertEqual(len(obj['changes']), 1)
        self.assertEqual(self.cell('chars', '角色评分', row['__row'], 12), row['special'])

    def test_chars_rating_is_readonly(self):
        d = self.dump('chars')
        row = dict(d['sheets'][0]['rows'][0])
        row['rating'] = int(row['rating']) + 5
        before = open(self.files['chars'], 'rb').read()
        code, obj, err = run(
            ['apply', '--table', 'chars', '--xlsx', self.files['chars'], '--json', '-'],
            self.payload(d, '角色评分', [row]))
        self.assertEqual(code, 0, err)
        self.assertEqual(obj['changes'], [])
        self.assertEqual(open(self.files['chars'], 'rb').read(), before)

    def test_check_ok(self):
        code, obj, err = run(['check'])
        self.assertEqual(code, 0, err)
        self.assertTrue(obj['ok'])
        self.assertEqual(sorted(obj['tables']), ['chars', 'relics', 'routes'])

    def test_check_reports_range_error(self):
        from openpyxl import load_workbook
        p = self.files['chars']
        wb = load_workbook(p)
        ws = wb['角色评分']
        header = [c.value for c in ws[1]]
        ws.cell(2, header.index('特殊加成') + 1).value = 999
        wb.save(p)
        code, obj, err = run(['check', '--table', 'chars', '--xlsx', p])
        self.assertEqual(code, 6, err)
        self.assertFalse(obj['ok'])
        self.assertTrue(any('特殊加成' in e for e in obj['tables']['chars']['errors']))

    # ---------------- 失败路径

    def test_invalid_enum_rejected(self):
        d = self.dump('relics')
        row = dict(d['sheets'][0]['rows'][0])
        row['grade'] = 'X'
        before = open(self.files['relics'], 'rb').read()
        code, obj, err = run(
            ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 6, err)
        self.assertFalse(obj['ok'])
        self.assertEqual(open(self.files['relics'], 'rb').read(), before)
        self.assertFalse(os.path.isdir(os.path.join(self.tmp, '.backup')) and
                         os.listdir(os.path.join(self.tmp, '.backup')))

    def test_stale_mtime_rejected(self):
        d = self.dump('relics')
        row = dict(d['sheets'][0]['rows'][0])
        row['grade'] = 'A' if row['grade'] != 'A' else 'B'
        # 模拟外部修改
        st = os.stat(self.files['relics'])
        os.utime(self.files['relics'], (st.st_atime + 10, st.st_mtime + 10))
        code, obj, err = run(
            ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 8, err)

    def test_locked_file_rejected(self):
        d = self.dump('relics')
        lock = os.path.join(self.tmp, '~$relics.xlsx')
        open(lock, 'wb').close()
        try:
            row = dict(d['sheets'][0]['rows'][0])
            row['grade'] = 'A' if row['grade'] != 'A' else 'B'
            code, _obj, err = run(
                ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
                self.payload(d, '遗物评级', [row]))
            self.assertEqual(code, 9, err)
        finally:
            os.remove(lock)

    def test_missing_file(self):
        code, obj, _err = run(['dump', '--table', 'relics',
                               '--xlsx', os.path.join(self.tmp, 'nope.xlsx')])
        self.assertEqual(code, 3)

    def test_stale_row_key(self):
        d = self.dump('relics')
        row = dict(d['sheets'][0]['rows'][0])
        row['name'] = '不存在的遗物'
        row['grade'] = 'A'
        code, _obj, err = run(
            ['apply', '--table', 'relics', '--xlsx', self.files['relics'], '--json', '-'],
            self.payload(d, '遗物评级', [row]))
        self.assertEqual(code, 8, err)


if __name__ == '__main__':
    unittest.main(verbosity=2)
