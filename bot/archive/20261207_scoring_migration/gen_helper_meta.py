#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
生成/更新 HELPER_META（支援映射表）。

工作流（这就是“人工可读 → 脚本可读”）：

  1. 人工维护 bot/data/helper_meta.csv（UTF-8 BOM，Excel 双击按列打开）
       列：master_id  title  name  aliases  role  roles  tier  rating  special  notes  enabled
       - aliases：| 分隔的别名（可留空）
       - roles：主定位+复合定位，如 dps:1.0,tank:0.6,support:0.4
       - enabled：1 启用，0 跳过

  2. 运行本脚本：
       python bot/tools/gen_helper_meta.py

     它会读 CSV，校验后生成：
       bot/scripts/maze/45_helper_meta.lua   -- 里面就是 HELPER_META Lua 表
     然后 sync_scripts.ps1 会把它和 80_helper.lua 一起打包。

  3. 新增/修改角色：改 CSV → 重跑脚本 → sync_scripts（不用手写 Lua 表）。

首次没有 CSV 时，可以从 docs/72-ROLE-PRIORITY.md 初始化：
  python bot/tools/gen_helper_meta.py --from-docs
（已有 CSV 时加 --force 才会覆盖，避免冲掉人工修改）

只检查不写：
  python bot/tools/gen_helper_meta.py --check
打印 Lua 到 stdout：
  python bot/tools/gen_helper_meta.py --stdout
把现有映射表重写为 Excel 友好的 UTF-8 BOM CSV（文件不能被 Excel 占用）：
  python bot/tools/gen_helper_meta.py --normalize

Excel 说明：
  - 无 BOM 的 UTF-8：Excel 会按系统 ANSI(GBK) 解码，中文乱码；
  - TSV：部分 Excel 不按 Tab 分列，所有字段挤到一列；
  - 所以人工源文件用 CSV（逗号分隔）+ UTF-8 BOM，Excel 双击即可按列打开；
  - 脚本读取兼容 CSV/旧 TSV，以及 Excel 可能保存的 UTF-16 LE/BE。
"""

from __future__ import annotations

import argparse
import codecs
import csv
import io
import re
import sys
from collections import Counter
from datetime import datetime
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]          # bot/
DOC = ROOT / "docs" / "72-ROLE-PRIORITY.md"
SOURCE = ROOT / "data" / "helper_meta.csv"
LEGACY_TSV = ROOT / "data" / "helper_meta.tsv"
OUT_LUA = ROOT / "scripts" / "maze" / "45_helper_meta.lua"

TYPE_TO_ATTACKER = {
    "Physical": "PhysicalAttacker",
    "Energy": "EnergyAttacker",
    "EN": "EnergyAttacker",
    "Agility": "AgilityAttacker",
}
GRADE_SCORE = {"EX": 50, "S": 40, "A": 30, "B": 15, "C": 5, "D": 0}
TIER_SCORE = {"SS": 50, "S+": 45, "S": 40, "A+": 32, "A": 30, "B": 15, "C": 5, "—": 20, "?": 20, "": 20}
ROLES = ("dps", "tank", "support", "control")
HEADER = ["master_id", "title", "name", "aliases", "role", "roles", "tier", "rating", "special", "notes", "enabled"]


def die(msg: str) -> None:
    print(f"ERROR: {msg}", file=sys.stderr)
    raise SystemExit(1)


def split_row(line: str) -> list[str]:
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    return [c.strip() for c in s.split("|")]


def parse_docs() -> tuple[list[dict[str, Any]], list[str]]:
    """从 72-ROLE-PRIORITY.md 初始化 SOURCE 数据（只在 --from-docs 用）。"""
    if not DOC.exists():
        die(f"找不到 {DOC}")
    records: dict[int, dict[str, Any]] = {}
    warnings: list[str] = []
    section_role: str | None = None
    section_title = ""
    gamekee = False
    gamekee_grade: dict[int, str] = {}
    gamekee_alias: dict[int, str] = {}

    for lineno, line in enumerate(DOC.read_text(encoding="utf-8").splitlines(), 1):
        if line.startswith("### "):
            heading = line[4:].strip()
            section_title = heading
            gamekee = False
            if heading.startswith("输出"):
                section_role = "dps"
            elif heading.startswith("坦克"):
                section_role = "tank"
            elif heading.startswith("辅助"):
                section_role = "support"
            elif heading.startswith("控制"):
                section_role = "control"
            else:
                section_role = None
            continue
        if line.startswith("## "):
            gamekee = line[3:].strip().startswith("6.")
            section_role = None
            section_title = line[3:].strip()
            continue
        if not line.startswith("|"):
            continue
        cols = split_row(line)
        if len(cols) < 2:
            continue

        if gamekee:
            if len(cols) >= 7 and cols[0].isdigit():
                gm = re.match(r"^(\d+)$", cols[3])
                if not gm:
                    continue
                mid = int(gm.group(1))
                if mid not in records:
                    warnings.append(f"line {lineno}: GameKee master={mid} 不在角色总表")
                    continue
                grade = cols[1].strip()
                if grade in GRADE_SCORE:
                    gamekee_grade[mid] = grade
                alias = cols[7].strip() if len(cols) > 7 else ""
                if alias and alias not in ("—",):
                    gamekee_alias[mid] = alias
            continue

        if section_role is None or not cols[0].isdigit() or len(cols) < 10:
            continue
        try:
            mid = int(cols[1])
        except ValueError:
            continue
        title, name, type_attr, pos, rarity = cols[2], cols[3], cols[4], cols[5], cols[6]
        try:
            power = int(cols[7])
        except ValueError:
            power = 0
            warnings.append(f"line {lineno}: master={mid} power 非法: {cols[7]!r}")
        tier = cols[8] or "—"
        notes = cols[9]
        if mid in records:
            warnings.append(f"line {lineno}: master={mid} 重复，保留第一次")
            continue
        type_name, _, attr = type_attr.partition("/")
        type_name, attr = type_name.strip(), attr.strip()
        primary = section_role
        roles = {primary: 1.0}
        if primary != "tank" and any(k in notes for k in ("半坦", "替队友承伤", "防暴毙", "援护", "承伤")):
            roles["tank"] = max(roles.get("tank", 0.0), 0.6)
        if primary != "support" and any(k in notes for k in ("护盾", "增伤", "回复", "治疗", "辅助")):
            roles["support"] = max(roles.get("support", 0.0), 0.4)
        if primary != "control" and any(k in notes for k in ("眩晕", "击晕", "控制", "削AP", "回避", "减益", "debuff", "减速")):
            roles["control"] = max(roles.get("control", 0.0), 0.5)
        if primary != "dps" and any(k in notes for k in ("输出", "AoE", "aoe", "单体", "威力")):
            roles["dps"] = max(roles.get("dps", 0.0), 0.4)

        official = (
            TYPE_TO_ATTACKER.get(type_name, "Attacker")
            if primary == "dps"
            else {"tank": "Tank", "support": "Supporter", "control": "Controller"}[primary]
        )
        records[mid] = {
            "master_id": mid,
            "title": title,
            "name": name,
            "official_role": official,
            "role": primary,
            "roles": roles,
            "tier": tier,
            "rating": TIER_SCORE.get(tier, 20),
            "special": 0,
            "type": type_name,
            "attribute": attr,
            "position": pos,
            "rarity": rarity,
            "power": power,
            "aliases": [],
            "notes": notes,
            "source_section": section_title,
        }

    if not records:
        die(f"{DOC} 没解析到角色")

    for mid, grade in gamekee_grade.items():
        records[mid]["tier"] = grade
        records[mid]["rating"] = GRADE_SCORE[grade]

    # 注意：不要把 GameKee 的“另一套称号”塞进 aliases。
    # 那样表里会出现 title 一列称号、aliases 又一列称号，看起来像写了两遍。
    # aliases 只保留人工维护的短名/角色名；生成时由 CSV 的 aliases 列提供。
    for r in records.values():
        r["aliases"] = []

    return [records[k] for k in sorted(records)], warnings


def write_source(records: list[dict[str, Any]]) -> None:
    SOURCE.parent.mkdir(parents=True, exist_ok=True)
    # CSV + UTF-8 BOM：Excel 双击就能按列打开；TSV 在部分 Excel 里会被当成
    # 无分隔符文本，所有列挤到一列。UTF-8 BOM 同时解决中文乱码。
    with SOURCE.open("w", encoding="utf-8-sig", newline="") as f:
        w = csv.writer(f, delimiter=",", lineterminator="\n")
        w.writerow(HEADER)
        for r in records:
            roles = ",".join(f"{k}:{float(v):.2f}" for k, v in sorted(r["roles"].items()))
            w.writerow(
                [
                    r["master_id"],
                    r["title"],
                    r.get("name", ""),
                    "|".join(
                        a for a in r.get("aliases", [])
                        if a and a != r["title"] and a != r.get("name", "")
                    ),
                    r["role"],
                    roles,
                    r["tier"],
                    r["rating"],
                    r["special"],
                    r["notes"],
                    1,
                ]
            )


def source_path() -> Path:
    """优先 CSV；兼容旧的 helper_meta.tsv（迁移时自动读取）。"""
    if SOURCE.exists():
        return SOURCE
    if LEGACY_TSV.exists():
        return LEGACY_TSV
    return SOURCE


def read_source_text() -> str:
    """读取映射表；兼容 Excel 可能保存的 UTF-8 BOM / UTF-16 LE/BE。"""
    raw = source_path().read_bytes()
    if raw.startswith(codecs.BOM_UTF16_LE) or raw.startswith(codecs.BOM_UTF16_BE):
        return raw.decode("utf-16")
    if raw.startswith(codecs.BOM_UTF8):
        return raw.decode("utf-8-sig")
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        # 最后的兜底：中文 Windows 的 ANSI；不推荐，但至少能读出来
        return raw.decode("gbk")


def read_source() -> tuple[list[dict[str, Any]], list[str]]:
    path = source_path()
    if not path.exists():
        die(f"找不到 {SOURCE}（或旧 {LEGACY_TSV}）；首次运行请加 --from-docs 从 72 文档初始化")
    warnings: list[str] = []
    rows: list[dict[str, Any]] = []
    text = read_source_text()
    header_line = text.splitlines()[0] if text else ""
    if path.suffix.lower() == ".tsv" or "\t" in header_line:
        delimiter = "\t"
    elif ";" in header_line and "," not in header_line:
        # 部分 Excel 区域设置会把 CSV 存成分号分隔
        delimiter = ";"
    else:
        delimiter = ","
    reader = csv.DictReader(io.StringIO(text), delimiter=delimiter)
    missing = [c for c in HEADER if c not in (reader.fieldnames or [])]
    if missing:
        die(f"映射表缺少列: {', '.join(missing)}")
    for lineno, row in enumerate(reader, 2):
            title = (row.get("title") or "").strip()
            if not title:
                warnings.append(f"line {lineno}: title 为空，跳过")
                continue
            try:
                mid = int((row.get("master_id") or "").strip())
            except ValueError:
                warnings.append(f"line {lineno}: master_id 非法（{row.get('master_id')!r}），跳过")
                continue
            enabled = (row.get("enabled") or "1").strip().lower() not in ("0", "false", "no")
            if not enabled:
                continue
            role = (row.get("role") or "").strip().lower()
            if role not in ROLES:
                warnings.append(f"line {lineno}: master={mid} role={role!r} 非法，按 unknown")
                role = "unknown"
            roles: dict[str, float] = {}
            raw_roles = (row.get("roles") or "").strip()
            if raw_roles:
                for part in raw_roles.split(","):
                    k, _, v = part.partition(":")
                    k = k.strip().lower()
                    if k not in ROLES:
                        warnings.append(f"line {lineno}: master={mid} roles 非法键 {k!r}")
                        continue
                    try:
                        roles[k] = float(v)
                    except ValueError:
                        warnings.append(f"line {lineno}: master={mid} roles 权重非法 {part!r}")
            if role in ("dps", "tank", "support", "control"):
                roles.setdefault(role, 1.0)
            aliases = [a.strip() for a in (row.get("aliases") or "").split("|") if a.strip()]
            try:
                rating = int((row.get("rating") or "0").strip())
            except ValueError:
                warnings.append(f"line {lineno}: master={mid} rating 非法，按 0")
                rating = 0
            try:
                special = int((row.get("special") or "0").strip())
            except ValueError:
                warnings.append(f"line {lineno}: master={mid} special 非法，按 0")
                special = 0
            rows.append(
                {
                    "master_id": mid,
                    "title": title,
                    "name": (row.get("name") or "").strip(),
                    "role": role,
                    "roles": roles,
                    "tier": (row.get("tier") or "—").strip(),
                    "rating": rating,
                    "special": special,
                    "notes": (row.get("notes") or "").strip(),
                    "aliases": aliases,
                }
            )

    mids = [r["master_id"] for r in rows]
    if len(mids) != len(set(mids)):
        warnings.append("master_id 有重复")
    titles = [r["title"] for r in rows]
    if len(titles) != len(set(titles)):
        warnings.append("title 有重复（HELPER_META 按 title 匹配会冲突）")
    return rows, warnings


def lua_str(s: Any) -> str:
    s = "" if s is None else str(s)
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif ch == "\t":
            out.append("\\t")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def lua_table(records: list[dict[str, Any]]) -> str:
    name_counts = Counter(r.get("name", "") for r in records if r.get("name"))
    lines = [
        "-- ============================================================",
        "-- AUTO-GENERATED by bot/tools/gen_helper_meta.py",
        f"-- source: bot/data/helper_meta.csv；生成时间 {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}",
        "-- 不要手改；改 CSV 后重新运行脚本。",
        "-- ============================================================",
        "",
        "HELPER_META_COUNT = %d" % len(records),
        "",
        "HELPER_META = {",
    ]
    for r in records:
        roles = ", ".join(f"{k} = {float(v):.2f}" for k, v in sorted(r["roles"].items()))
        match_aliases = list(r["aliases"])
        # 角色名只在全表唯一时才作为匹配别名，避免同名多版本串角色；
        # CSV 里仍保留独立的 name 列，aliases 不重复显示。
        if r.get("name") and name_counts[r["name"]] == 1 and r["name"] not in match_aliases:
            match_aliases.append(r["name"])
        aliases = ", ".join(lua_str(a) for a in match_aliases)
        lines.append("    {")
        lines.append(
            f"        mid = {int(r['master_id'])}, pattern = {lua_str(r['title'])},"
            f" title = {lua_str(r['title'])}, name = {lua_str(r.get('name', ''))},"
            f" role = {lua_str(r['role'])},"
        )
        lines.append(f"        roles = {{ {roles} }},")
        lines.append(
            f"        tier = {lua_str(r['tier'])}, rating = {int(r['rating'])}, special = {int(r['special'])},"
        )
        lines.append(f"        aliases = {{ {aliases} }},")
        lines.append(f"        notes = {lua_str(r['notes'])},")
        lines.append("    },")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    ap = argparse.ArgumentParser(description="从 bot/data/helper_meta.csv 生成 HELPER_META Lua 表")
    ap.add_argument("--from-docs", action="store_true", help="从 docs/72-ROLE-PRIORITY.md 重新生成 CSV 映射表（会覆盖）")
    ap.add_argument("--force", action="store_true", help="配合 --from-docs，允许覆盖已有映射表")
    ap.add_argument("--check", action="store_true", help="只校验 CSV，不写 Lua")
    ap.add_argument("--stdout", action="store_true", help="把生成的 Lua 打到 stdout，不写文件")
    ap.add_argument(
        "--normalize",
        action="store_true",
        help="读取现有映射表后重写为 UTF-8 BOM CSV（Excel 友好），不改内容",
    )
    args = ap.parse_args()

    if hasattr(sys.stdout, "reconfigure"):
        try:
            sys.stdout.reconfigure(encoding="utf-8")
        except Exception:
            pass

    warnings: list[str] = []
    if args.normalize:
        records, warnings = read_source()
        try:
            write_source(records)
        except PermissionError:
            die(f"{SOURCE} 被占用：先关闭 Excel/Typora/编辑器，再运行 --normalize")
        print(f"已把映射表重写为 UTF-8 BOM CSV（Excel 友好）：{SOURCE}")
        for w in warnings:
            print("WARN:", w)
        return 0

    if args.from_docs:
        if (SOURCE.exists() or LEGACY_TSV.exists()) and not args.force:
            die(f"{SOURCE} 已存在；确实要覆盖请加 --force")
        records, doc_warnings = parse_docs()
        warnings.extend(doc_warnings)
        write_source(records)
        print(f"已从文档初始化 CSV 映射表：{SOURCE}（{len(records)} 条）")
    else:
        records, warnings = read_source()
        if not SOURCE.exists() and LEGACY_TSV.exists():
            write_source(records)
            print(f"已把旧 TSV 迁移为 CSV：{SOURCE}")

    counts = Counter(r["role"] for r in records)
    print(f"HELPER_META：{len(records)} 条  dps={counts['dps']} tank={counts['tank']} support={counts['support']} control={counts['control']}")
    for w in warnings:
        print("WARN:", w)

    if not records:
        die("没有可用记录")

    if args.check:
        return 0

    text = lua_table(records)
    if args.stdout:
        print(text)
        return 0

    OUT_LUA.parent.mkdir(parents=True, exist_ok=True)
    OUT_LUA.write_text(text, encoding="utf-8", newline="\n")
    print(f"已写入：{OUT_LUA}")
    print("下一步：运行 bot/tools/sync_scripts.ps1（或配置器里点停止再开始）让脚本重载。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
