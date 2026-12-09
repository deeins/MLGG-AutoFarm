using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace MLGG.AutoFarm
{
    public class ShopRow
    {
        public int Index = -1;
        public string Name = "";
        public string Detail = "";   // Lv80/100 或 持有数 82
        public int Held = -1;        // 持有数（每日类用来判断购买是否成功）
        public int Cost = -1;        // 单次投入花费（矿）
        public float Progress = -1f; // 经验进度 0~1（如果有进度条）
        public int Level = -1;
        public int Cap = -1;
        public bool Maxed;
        public UiItem Buy;
        public string Prefix = "";

        public bool Known => Index >= 0 && Name.Length > 0;
        public int LevelOrZero => Maxed ? (Cap > 0 ? Cap : 999) : (Level >= 0 ? Level : -1);
    }

    public static class ShopScreen
    {
        static readonly Regex LvRe = new Regex(@"Lv\.?\s*(\d+)\s*/\s*(\d+)", RegexOptions.IgnoreCase);
        static readonly Regex NumRe = new Regex(@"^-?[\d,]+$");
        static readonly Regex HoldRe = new Regex(@"(?:持有数|所持数|拥有数量|持有数量)\s*([\d,]+)");

        public static string StripTags(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            var sb = new StringBuilder(s.Length);
            bool inTag = false;
            foreach (var ch in s)
            {
                if (ch == '<') { inTag = true; continue; }
                if (ch == '>') { inTag = false; continue; }
                if (!inTag) sb.Append(ch);
            }
            return sb.ToString().Replace("\\n", " ").Trim();
        }

        public static int ParseInt(string s)
        {
            if (string.IsNullOrEmpty(s)) return -1;
            s = s.Replace(",", "").Trim();
            return int.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v) ? v : -1;
        }

        // 从形如 ".../ScrollView Variant X/Content/3/..." 的路径里取出 3
        static bool TryRowIndex(string path, string variant, out int index, out string prefix)
        {
            index = -1;
            prefix = null;
            string marker = "/ScrollView Variant " + variant + "/Content/";
            int at = path.IndexOf(marker, StringComparison.Ordinal);
            if (at < 0) return false;
            int p = at + marker.Length;
            int q = p;
            while (q < path.Length && char.IsDigit(path[q])) q++;
            if (q == p) return false;
            index = int.Parse(path.Substring(p, q - p));
            prefix = path.Substring(0, q);
            return true;
        }

        public static List<ShopRow> Rows(UiSnapshot snap, string variant)
        {
            var map = new Dictionary<int, ShopRow>();
            ShopRow Get(int i, string prefix)
            {
                if (!map.TryGetValue(i, out var r))
                {
                    r = new ShopRow { Index = i, Prefix = prefix };
                    map[i] = r;
                }
                return r;
            }

            foreach (var it in snap.Items)
            {
                if (it.Button == null) continue;
                if (!TryRowIndex(it.Path, variant, out int idx, out var prefix)) continue;
                if (it.Path.EndsWith("Button Variant Purchase", StringComparison.Ordinal))
                    Get(idx, prefix).Buy = it;
            }

            foreach (var t in snap.Texts)
            {
                if (!TryRowIndex(t.Path, variant, out int idx, out var prefix)) continue;
                var s = TextMap.Canon(StripTags(t.Text));
                if (s.Length == 0) continue;
                var row = Get(idx, prefix);

                var m = LvRe.Match(s);
                if (m.Success)
                {
                    row.Level = int.Parse(m.Groups[1].Value);
                    row.Cap = int.Parse(m.Groups[2].Value);
                    row.Detail = "Lv" + row.Level + "/" + row.Cap;
                    continue;
                }
                if (s.Equals("LvMAX", StringComparison.OrdinalIgnoreCase)) { row.Maxed = true; row.Detail = "LvMAX"; continue; }
                if (t.Path.EndsWith("CostText", StringComparison.Ordinal))
                {
                    var cv = ParseInt(s);
                    if (cv >= 0) { row.Cost = cv; continue; }
                }
                var hm = HoldRe.Match(s);
                if (hm.Success)
                {
                    row.Detail = s;
                    row.Held = ParseInt(hm.Groups[1].Value);
                    continue;
                }
                if (s == "NEXT" || s.StartsWith("强化") || s.StartsWith("強化") ||
                    s.StartsWith("购买") || s.StartsWith("購入")) continue;
                if (NumRe.IsMatch(s)) continue;

                // 商品名只认 .../Container/Name 节点；
                // 购买按钮文字会随倍率变化（强化 / 强化×10 / 最大强化），不能当名字
                if (t.Path.EndsWith("/Name", StringComparison.Ordinal))
                {
                    row.Name = s;
                    continue;
                }
                if (t.Path.IndexOf("/UpgradeButtonContainer/", StringComparison.Ordinal) >= 0) continue;
                if (t.Path.EndsWith("CoverText", StringComparison.Ordinal)) continue;
                if (row.Name.Length == 0) row.Name = s;
            }

            var list = new List<ShopRow>();
            foreach (var kv in map)
                if (kv.Value.Known) list.Add(kv.Value);
            list.Sort((a, b) => a.Index.CompareTo(b.Index));
            return list;
        }

        public static UiItem Find(UiSnapshot snap, string pathPart)
        {
            foreach (var it in snap.Items)
                if (it.Path != null && it.Path.IndexOf(pathPart, StringComparison.OrdinalIgnoreCase) >= 0)
                    return it;
            return null;
        }

        public static UiItem FindLabel(UiSnapshot snap, string label)
        {
            foreach (var it in snap.Items)
                if (it.Label != null && it.Label.IndexOf(label, StringComparison.OrdinalIgnoreCase) >= 0)
                    return it;
            return null;
        }

        // 今日购买次数:X/Y → 返回剩余
        // 注意：页面上还有「购买次数上限详情 普通区域:20」这种描述，不能当成本次剩余
        public static int DailyRemaining(UiSnapshot snap, out int used, out int limit)
        {
            used = -1;
            limit = -1;
            string raw = "";
            foreach (var t in snap.Texts)
            {
                var s = TextMap.Canon(StripTags(t.Text));
                // 只认「今日购买次数:0/20」这类行；页面上还有「购买次数上限明细」
                // 之类说明文字，不能用宽泛的「购买次数」去匹配。
                if (s.IndexOf("今日购买次数", StringComparison.Ordinal) < 0 &&
                    s.IndexOf("今天购买次数", StringComparison.Ordinal) < 0 &&
                    s.IndexOf("本日购买次数", StringComparison.Ordinal) < 0 &&
                    s.IndexOf("本日の購入回数", StringComparison.Ordinal) < 0 &&
                    s.IndexOf("購入回数:", StringComparison.Ordinal) < 0 &&
                    s.IndexOf("購入回数：", StringComparison.Ordinal) < 0) continue;
                if (s.IndexOf("上限", StringComparison.Ordinal) >= 0) continue;   // 上限说明行不是本次剩余
                raw = s;
                var m = Regex.Match(s, @"(\d+)\s*/\s*(\d+)");
                if (!m.Success) continue;
                used = int.Parse(m.Groups[1].Value);
                limit = int.Parse(m.Groups[2].Value);
                LastDailyRaw = raw + " → 已用 " + used + "/" + limit;
                return Math.Max(0, limit - used);
            }
            LastDailyRaw = raw.Length > 0 ? raw : "(未找到今日购买次数)";
            return -1;
        }

        public static string LastDailyRaw = "";

        // 龙宫矿余额：商店页里第一个带千分位的数字
        public static long Ore(UiSnapshot snap)
        {
            foreach (var t in snap.Texts)
            {
                var s = StripTags(t.Text);
                if (s.Length >= 4 && s.Contains(",") && NumRe.IsMatch(s))
                {
                    var v = ParseInt(s);
                    if (v > 0) return v;
                }
            }
            return -1;
        }

        // 当前倍率：找到 "×N" 文本
        public static string Multiplier(UiSnapshot snap)
        {
            foreach (var t in snap.Texts)
            {
                var s = StripTags(t.Text);
                if (s.StartsWith("×") || s.StartsWith("x") || s.StartsWith("X"))
                    return s;
            }
            return "";
        }
    }
}



