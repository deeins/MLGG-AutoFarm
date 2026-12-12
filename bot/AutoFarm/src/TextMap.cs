using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.Json;

namespace MLGG.AutoFarm
{
    // ------------------------------------------------------------------
    // 文本归一化表（“字符匹配表”）
    //
    // 游戏有多个版本/汉化：
    //   * 官方中文：UI 是「开始关卡 / 无语音 / 战斗失败」
    //   * 日文原版：UI 是「クエスト開始 / ボイスなし / 敗北」
    //   * 第三方汉化（MuvluvMod 只翻剧情+MasterData，UI 往往仍是日文）
    //
    // 规则、Lua、商店解析里写死的都是官方中文。这里在“扫描 UI 之后、
    // 规则匹配之前”做一次归一化：把当前版本看到的文字映射回官方中文，
    // 这样规则和脚本不用改，切换版本时只换一份 JSON。
    //
    // 目录：<插件目录>\textmap\*.json
    // 结构：
    // {
    //   "id": "en",
    //   "name": "English",
    //   "priority": 40,
    //   "anchors": ["Quest Start"],           // 仅诊断/覆盖检查，不参与匹配
    //   "ignoreCase": true,                   // 英文查表/替换忽略大小写
    //   "normalizeWidth": true,               // 全角字母数字转半角
    //   "normalizeWhitespace": true,          // 连续空白归一
    //   "passthrough": ["HP", "EX"],          // 原样返回，不参与翻译
    //   "exact":   { "Quest Start": "开始关卡" },
    //   "replace": [ { "from": "Challenge Count", "to": "挑战次数" } ]
    // }
    //
    // auto 模式会合并所有表；custom 也参与。路线卡（BATTLE/REST/...）
    // 按 path 保护，不会被英文表翻成中文。
    // ------------------------------------------------------------------
    public class TextMapReplace
    {
        public string from { get; set; } = "";
        public string to { get; set; } = "";
    }

    public class TextMapFile
    {
        public string id { get; set; } = "";
        public string name { get; set; } = "";
        public int priority { get; set; }
        public List<string> anchors { get; set; } = new List<string>();
        public bool ignoreCase { get; set; }
        public bool normalizeWidth { get; set; }
        public bool normalizeWhitespace { get; set; }
        public List<string> passthrough { get; set; } = new List<string>();
        public Dictionary<string, string> exact { get; set; } = new Dictionary<string, string>();
        public List<TextMapReplace> replace { get; set; } = new List<TextMapReplace>();
    }

    public static class TextMap
    {
        static readonly JsonSerializerOptions JsonOpt = new JsonSerializerOptions
        {
            PropertyNameCaseInsensitive = true,
            ReadCommentHandling = JsonCommentHandling.Skip,
            AllowTrailingCommas = true,
        };

        static readonly string[] DefeatKeys = { "战斗失败", "战斗败北", "戰敗", "戰鬥失敗", "敗北", "击败", "战败", "全灭", "全滅" };

        static string _dir;
        static string _wanted = "auto";
        static string _resolved = "";
        static bool _ignoreCase;
        static bool _normalizeWidth;
        static bool _normalizeWhitespace;
        static readonly List<TextMapFile> _profiles = new List<TextMapFile>();
        static Dictionary<string, string> _exact = new Dictionary<string, string>(StringComparer.Ordinal);
        static Dictionary<string, string> _exactLower = new Dictionary<string, string>(StringComparer.Ordinal);
        static List<TextMapReplace> _replace = new List<TextMapReplace>();
        static readonly HashSet<string> _passthrough = new HashSet<string>(StringComparer.Ordinal);
        static readonly Dictionary<string, string> _cache = new Dictionary<string, string>(StringComparer.Ordinal);
        // 还没被映射掉的日文文本：写 textmap_miss.txt，方便补表
        static readonly Dictionary<string, string> _miss = new Dictionary<string, string>(StringComparer.Ordinal);
        // 所有没命中 exact、replace 的 UI 文本：写 textmap_unmapped.txt，给繁中/英文补表用
        static readonly Dictionary<string, string> _unmapped = new Dictionary<string, string>(StringComparer.Ordinal);
        // 路线卡是英文枚举，不能被英文表翻成中文；按 path 保护
        static readonly HashSet<string> _routeTokens = new HashSet<string>(StringComparer.Ordinal)
        {
            "BATTLE", "BOSS_BATTLE", "ELITE_BATTLE", "RISKY_BATTLE",
            "REST", "SHOP", "EVENT", "HELP", "BOSS"
        };
        static DateTime _filesStamp = DateTime.MinValue;
        static int _fileCount = -1;
        static DateTime _nextCheck = DateTime.MinValue;

        public static string ActiveProfile => _wanted;
        public static string Resolved => _resolved;
        public static string Dir => _dir;

        public static void Init(string dir, string profile)
        {
            _dir = dir;
            _wanted = string.IsNullOrEmpty(profile) ? "auto" : profile.Trim();
            try { Directory.CreateDirectory(_dir); } catch { }
            Reload(true);
        }

        public static void SetProfile(string profile)
        {
            var want = string.IsNullOrEmpty(profile) ? "auto" : profile.Trim();
            if (want == _wanted && _profiles.Count > 0) return;
            _wanted = want;
            Reload(true);
        }

        // 每 2 秒检查一次目录，改完 JSON 不用重启游戏
        public static void Tick()
        {
            var now = DateTime.UtcNow;
            if (now < _nextCheck) return;
            _nextCheck = now.AddSeconds(2);
            try
            {
                if (!Directory.Exists(_dir)) return;
                var files = Directory.GetFiles(_dir, "*.json");
                var stamp = DateTime.MinValue;
                foreach (var f in files)
                {
                    var wt = File.GetLastWriteTimeUtc(f);
                    if (wt > stamp) stamp = wt;
                }
                if (stamp != _filesStamp || files.Length != _fileCount) Reload(true);
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap tick: " + e.Message); }
        }

        static void Reload(bool clearCache)
        {
            var profiles = new List<TextMapFile>();
            try
            {
                if (!string.IsNullOrEmpty(_dir) && Directory.Exists(_dir))
                {
                    foreach (var f in Directory.GetFiles(_dir, "*.json"))
                    {
                        try
                        {
                            var json = File.ReadAllText(f, Encoding.UTF8);
                            var p = JsonSerializer.Deserialize<TextMapFile>(json, JsonOpt);
                            if (p == null) continue;
                            if (string.IsNullOrEmpty(p.id)) p.id = Path.GetFileNameWithoutExtension(f);
                            if (string.IsNullOrEmpty(p.name)) p.name = p.id;
                            profiles.Add(p);
                        }
                        catch (Exception e)
                        {
                            AutoFarmPlugin.Log2?.LogWarning("textmap parse " + Path.GetFileName(f) + ": " + e.Message);
                        }
                    }
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap scan: " + e.Message); }

            if (profiles.Count == 0) profiles.AddRange(Builtin());

            profiles.Sort((a, b) =>
            {
                int c = a.priority.CompareTo(b.priority);
                return c != 0 ? c : string.CompareOrdinal(a.id, b.id);
            });

            _profiles.Clear();
            _profiles.AddRange(profiles);

            // 配置里选了一个不存在的 profile（用户删了文件/拼错）时退回 auto
            bool wantedFound = _wanted == "auto";
            foreach (var p in _profiles)
                if (p.id == _wanted) { wantedFound = true; break; }
            if (!wantedFound) _wanted = "auto";

            var use = new List<TextMapFile>();
            foreach (var p in _profiles)
            {
                if (_wanted == "auto" || p.id == _wanted || p.id == "custom") use.Add(p);
            }
            // 选择的配置不存在（用户删了文件）时退回 auto，至少还能工作
            if (use.Count == 0)
            {
                use.AddRange(_profiles);
                _wanted = "auto";
            }

            var exact = new Dictionary<string, string>(StringComparer.Ordinal);
            var rep = new Dictionary<string, string>(StringComparer.Ordinal);
            var passthrough = new HashSet<string>(StringComparer.Ordinal);
            var ids = new List<string>();
            bool ignoreCase = false, normalizeWidth = false, normalizeWhitespace = false;
            foreach (var p in use)
            {
                ids.Add(p.id);
                ignoreCase |= p.ignoreCase;
                normalizeWidth |= p.normalizeWidth;
                normalizeWhitespace |= p.normalizeWhitespace;
                if (p.passthrough != null)
                {
                    foreach (var s in p.passthrough)
                        if (!string.IsNullOrEmpty(s)) passthrough.Add(s.Trim());
                }
                if (p.exact != null)
                {
                    foreach (var kv in p.exact)
                    {
                        if (string.IsNullOrEmpty(kv.Key)) continue;
                        exact[kv.Key.Trim()] = kv.Value ?? "";
                    }
                }
                if (p.replace != null)
                {
                    foreach (var r in p.replace)
                    {
                        if (r == null || string.IsNullOrEmpty(r.from)) continue;
                        rep[r.from] = r.to ?? "";
                    }
                }
            }

            var exactLower = new Dictionary<string, string>(StringComparer.Ordinal);
            if (ignoreCase)
            {
                foreach (var kv in exact)
                {
                    var k = kv.Key.ToLowerInvariant();
                    if (!exactLower.ContainsKey(k)) exactLower[k] = kv.Value;
                }
                var lowered = new HashSet<string>(StringComparer.Ordinal);
                foreach (var s in passthrough) lowered.Add(s.ToLowerInvariant());
                foreach (var s in lowered) passthrough.Add(s);
            }

            var repList = new List<TextMapReplace>();
            foreach (var kv in rep)
                if (kv.Key != kv.Value) repList.Add(new TextMapReplace { from = kv.Key, to = kv.Value });
            // 长的先替换，避免「購入回数」被「購入」抢先拆开
            repList.Sort((a, b) =>
            {
                int c = b.from.Length.CompareTo(a.from.Length);
                return c != 0 ? c : string.CompareOrdinal(a.from, b.from);
            });

            _exact = exact;
            _exactLower = exactLower;
            _replace = repList;
            _ignoreCase = ignoreCase;
            _normalizeWidth = normalizeWidth;
            _normalizeWhitespace = normalizeWhitespace;
            _passthrough.Clear();
            foreach (var s in passthrough) _passthrough.Add(s);
            _resolved = string.Join(",", ids.ToArray());
            _cache.Clear();
            _miss.Clear();
            _unmapped.Clear();
            // 记录实际文件的修改时间/数量，Tick 用 != 比较，避免时钟粒度导致漏掉
            _filesStamp = DateTime.MinValue;
            _fileCount = -1;
            try
            {
                if (!string.IsNullOrEmpty(_dir) && Directory.Exists(_dir))
                {
                    var files = Directory.GetFiles(_dir, "*.json");
                    _fileCount = files.Length;
                    foreach (var f in files)
                    {
                        var wt = File.GetLastWriteTimeUtc(f);
                        if (wt > _filesStamp) _filesStamp = wt;
                    }
                }
            }
            catch { }
            AutoFarmPlugin.Log2?.LogInfo("textmap: profile=" + _wanted + " use=" + _resolved
                + " exact=" + _exact.Count + " replace=" + _replace.Count);
        }

        static bool IsRouteToken(string s)
        {
            return s != null && _routeTokens.Contains(s.Trim().ToUpperInvariant());
        }

        static bool IsPassthrough(string s)
        {
            if (string.IsNullOrEmpty(s)) return false;
            if (_passthrough.Contains(s)) return true;
            if (_ignoreCase && _passthrough.Contains(s.ToLowerInvariant())) return true;
            return false;
        }

        static string CollapseWhitespace(string s)
        {
            if (string.IsNullOrEmpty(s)) return s ?? "";
            var sb = new StringBuilder(s.Length);
            bool inWs = false;
            foreach (var c in s)
            {
                if (char.IsWhiteSpace(c))
                {
                    inWs = true;
                    continue;
                }
                if (inWs && sb.Length > 0) sb.Append(' ');
                inWs = false;
                sb.Append(c);
            }
            return sb.ToString().Trim();
        }

        static string NormalizeWidth(string s)
        {
            if (string.IsNullOrEmpty(s)) return s ?? "";
            var a = s.ToCharArray();
            for (int i = 0; i < a.Length; i++)
            {
                var c = a[i];
                if (c == '\u3000') a[i] = ' ';
                else if (c >= '\uFF01' && c <= '\uFF5E') a[i] = (char)(c - 0xFEE0);
            }
            return new string(a);
        }

        static string ReplaceCaseAware(string input, string from, string to)
        {
            if (string.IsNullOrEmpty(input) || string.IsNullOrEmpty(from)) return input;
            if (!_ignoreCase) return input.Replace(from, to);

            int idx = 0;
            StringBuilder sb = null;
            while (true)
            {
                int hit = input.IndexOf(from, idx, StringComparison.OrdinalIgnoreCase);
                if (hit < 0) break;
                if (sb == null) sb = new StringBuilder(input.Length + to.Length);
                sb.Append(input, idx, hit - idx);
                sb.Append(to);
                idx = hit + from.Length;
            }
            if (sb == null) return input;
            sb.Append(input, idx, input.Length - idx);
            return sb.ToString();
        }

        // 把当前版本的一串文字归一成官方中文；path 只用于未命中日志/路线保护
        public static string Canon(string raw, string path = null)
        {
            if (string.IsNullOrEmpty(raw)) return raw ?? "";
            if (_cache.TryGetValue(raw, out var cached))
            {
                if (path != null) NoteMiss(raw, path, cached);
                return cached;
            }

            var t = raw.Trim();

            // 路线卡是英文枚举：即使英文表开了 ignoreCase，也不能把 REST 翻成休息
            if (path != null
                && path.IndexOf("MazeRouteSelection", StringComparison.Ordinal) >= 0
                && IsRouteToken(t))
            {
                _cache[raw] = t;
                return t;
            }

            if (IsPassthrough(t))
            {
                _cache[raw] = t;
                if (path != null) NoteMiss(raw, path, t);
                return t;
            }

            string lookup = t;
            if (_normalizeWhitespace) lookup = CollapseWhitespace(lookup);
            if (_normalizeWidth) lookup = NormalizeWidth(lookup);

            string hit;
            if (_exact.TryGetValue(t, out hit) || (_exact.TryGetValue(lookup, out hit)))
            {
                _cache[raw] = hit ?? "";
                if (path != null) NoteMiss(raw, path, hit ?? "");
                return hit ?? "";
            }
            if (_ignoreCase
                && (_exactLower.TryGetValue(t.ToLowerInvariant(), out hit)
                    || _exactLower.TryGetValue(lookup.ToLowerInvariant(), out hit)))
            {
                _cache[raw] = hit ?? "";
                if (path != null) NoteMiss(raw, path, hit ?? "");
                return hit ?? "";
            }

            var work = lookup;
            bool changed = false;
            if (_replace.Count > 0)
            {
                for (int i = 0; i < _replace.Count; i++)
                {
                    var r = _replace[i];
                    if (work.IndexOf(r.from, _ignoreCase ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal) >= 0)
                    {
                        work = ReplaceCaseAware(work, r.from, r.to);
                        changed = true;
                    }
                }
            }

            // 没有任何映射时返回原文，避免把未覆盖的文本改坏
            var result = changed ? work : t;
            if (_cache.Count > 8192) _cache.Clear();
            _cache[raw] = result;
            if (path != null) NoteMiss(raw, path, result);
            return result;
        }

        public static bool IsDefeat(string text)
        {
            if (string.IsNullOrEmpty(text)) return false;
            if (text.IndexOf("DEFEAT", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            var t = Canon(text);
            foreach (var k in DefeatKeys)
                if (t.IndexOf(k, StringComparison.Ordinal) >= 0) return true;
            return false;
        }

        static bool LooksLikeText(string s)
        {
            if (string.IsNullOrEmpty(s)) return false;
            foreach (var c in s)
            {
                if (char.IsLetter(c)) return true;
                if (c >= '\u4e00' && c <= '\u9fff') return true;
            }
            return false;
        }

        static void NoteMiss(string raw, string path, string canon)
        {
            if (string.IsNullOrEmpty(raw) || raw.Length > 120) return;
            if (_miss.Count < 300 && HasKana(canon) && !_miss.ContainsKey(raw))
                _miss[raw] = path ?? "";
            if (_unmapped.Count < 500
                && LooksLikeText(raw)
                && !IsPassthrough(raw)
                && string.Equals(canon, raw.Trim(), StringComparison.Ordinal)
                && !_unmapped.ContainsKey(raw))
                _unmapped[raw] = path ?? "";
        }

        public static int MissCount => _miss.Count;
        public static int UnmappedCount => _unmapped.Count;

        public static void FlushMiss()
        {
            if (string.IsNullOrEmpty(_dir)) return;
            try
            {
                if (_miss.Count > 0)
                {
                    var sb = new StringBuilder();
                    sb.AppendLine("# 这些文本归一化后仍含日文假名，说明当前 textmap 没覆盖。");
                    sb.AppendLine("# 照着下面 raw 补到 textmap\\custom.json 的 exact/replace 里即可（热加载）。");
                    sb.AppendLine("# raw text | ui path");
                    foreach (var kv in _miss)
                        sb.AppendLine(kv.Key + " | " + kv.Value);
                    File.WriteAllText(Path.Combine(_dir, "textmap_miss.txt"), sb.ToString(), new UTF8Encoding(false));
                    _miss.Clear();
                }
                if (_unmapped.Count > 0)
                {
                    var sb = new StringBuilder();
                    sb.AppendLine("# 没命中 exact/replace 的 UI 文本（按当前 profile 汇总，最多 500 条）。");
                    sb.AppendLine("# 给繁中/英文补表用；不要把角色/遗物 MasterData 名字直接塞进来。");
                    sb.AppendLine("# raw text | ui path");
                    foreach (var kv in _unmapped)
                        sb.AppendLine(kv.Key + " | " + kv.Value);
                    File.WriteAllText(Path.Combine(_dir, "textmap_unmapped.txt"), sb.ToString(), new UTF8Encoding(false));
                    _unmapped.Clear();
                }
            }
            catch (Exception) { }
        }

        public static bool HasKana(string s)
        {
            if (string.IsNullOrEmpty(s)) return false;
            foreach (var c in s)
            {
                if (c >= '\u3040' && c <= '\u30ff') return true;
                if (c >= '\u31f0' && c <= '\u31ff') return true;
            }
            return false;
        }

        // 没装 textmap 目录（老版本/精简包）时的兜底：只覆盖规则真正用到的几个词
        static List<TextMapFile> Builtin()
        {
            var jp = new TextMapFile { id = "jp-builtin", name = "内嵌日文兜底", priority = 50 };
            jp.exact["クエスト開始"] = "开始关卡";
            jp.exact["シナリオ再生"] = "播放剧情";
            jp.exact["ボイスなし"] = "无语音";
            jp.exact["敗北"] = "战斗失败";
            jp.exact["所持数"] = "持有数";
            jp.exact["探索を開始したいエリアを選択してください"] = "选择想要开始探索的区域";
            jp.replace.Add(new TextMapReplace { from = "敗北", to = "战斗失败" });
            jp.replace.Add(new TextMapReplace { from = "エリア", to = "区域" });
            jp.replace.Add(new TextMapReplace { from = "購入", to = "购买" });
            jp.replace.Add(new TextMapReplace { from = "強化", to = "强化" });
            jp.replace.Add(new TextMapReplace { from = "挑戦回数", to = "挑战次数" });

            var fan = new TextMapFile { id = "fan-cn-builtin", name = "内嵌汉化兜底", priority = 60 };
            fan.exact["没有声音"] = "无语音";
            fan.exact["击败"] = "战斗失败";
            fan.exact["拥有数量"] = "持有数";
            fan.replace.Add(new TextMapReplace { from = "没有声音", to = "无语音" });
            fan.replace.Add(new TextMapReplace { from = "击败", to = "战斗失败" });
            fan.replace.Add(new TextMapReplace { from = "拥有数量", to = "持有数" });
            return new List<TextMapFile> { jp, fan };
        }
    }
}
