using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using UnityEngine;
using UnityEngine.UI;

namespace MLGG.AutoFarm
{
    public class AutoFarmRunner : MonoBehaviour
    {
        string Dir => AutoFarmPlugin.PluginDir;

        List<Rule> _rules = new List<Rule>();
        DateTime _rulesWrite = DateTime.MinValue;
        string _lastSig = "";
        float _nextScan = 0f;
        float _nextTextScan = 0f;
        float _nextRulesCheck = 0f;
        float _nextStatus = 0f;
        float _gate = 0f;
        float _startTime = 0f;
        bool _censusDone = false;
        string _lastAction = "none";
        string _lastInspect = "";
        int _actionCount = 0;
        UiSnapshot _snap = new UiSnapshot();
        List<UiText> _texts = new List<UiText>();
        ShopExecutor _exec;
        LuaHost _lua;
        public bool RulesBlocked;
        bool _armedPrev;
        string _lastDumpScreen = "";
        bool _shopHandled;
        bool _areaStarted;
        float _scanMs;
        CfgRoot _cfg;
        DateTime _cfgTime = DateTime.MinValue;
        bool _waiting;
        string _waitSig = "";
        float _waitDeadline;

        void Awake()
        {
            _startTime = Time.unscaledTime;
            AutoFarmPlugin.Log2?.LogInfo("AutoFarmRunner Awake, dir=" + Dir);
            try { Directory.CreateDirectory(Dir); } catch { }
            ReloadRules(true);
            _exec = new ShopExecutor(Dir);
            _lua = new LuaHost(this, Dir);
            ReloadConfig(true);
            // 每次游戏启动都回到“未开始”状态，必须由配置器点“开始”
            try { File.Delete(Path.Combine(Dir, "armed.txt")); } catch { }
        }

        void Update()
        {
            try { Tick(); }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogError("Tick: " + e); }
        }

        void Tick()
        {
            float now = Time.unscaledTime;

            bool armed = File.Exists(Path.Combine(Dir, "armed.txt"));
            bool paused = File.Exists(Path.Combine(Dir, "pause.txt"));

            // 每次点“开始”（armed 由假变真）都重新做区域校验并重跑脚本
            if (armed && !_armedPrev)
            {
                _areaVerified = false;
                _areaDumped = false;
                _areaTries = 0;
                _areaScrollPos = -1f;
                _areaPhase = 0;
                _areaUnknownSince = -1f;
                _areaStarted = false;
                // 重新开始时把「本次已处理商店」也清掉，否则再次进店不会触发购买
                _shopHandled = false;
                if (_lua != null) { _lua.AreaLeave(); _lua.ShopLeave(); _lua.ForceRestart(); }
                AutoFarmPlugin.Log2?.LogInfo("armed: 重置区域校验/商店标记，重跑 logic.lua");
            }
            _armedPrev = armed;

            if (!armed || paused)
            {
                if (now >= _nextStatus)
                {
                    _nextStatus = now + 2f;
                    WriteIdleStatus();
                }
                return;
            }

            if (now < _nextScan) return;

            // 扫描耗时自适应：场景加载时对象会暴涨到 19 万，扫描变慢就自动降频，
            // 避免把主线程拖死（表现就是“点了开始没反应”）
            var scanT0 = DateTime.UtcNow;
            _nextScan = now + 0.5f;

            if (!_censusDone && now - _startTime > 6f)
            {
                _censusDone = true;
                WriteCensus();
            }

            if (now >= _nextRulesCheck)
            {
                _nextRulesCheck = now + 1f;
                ReloadRules(false);
                ReloadConfig(false);   // 配置改了要立刻生效（区域、循环次数等）
            }

            if (now >= _nextTextScan)
            {
                _nextTextScan = now + 1.5f;
                _snap = UiScan.Collect(true);
                _texts = _snap.Texts;
            }
            else
            {
                _snap = UiScan.Collect(false);
            }

            _scanMs = _scanMs * 0.7f + (float)(DateTime.UtcNow - scanT0).TotalMilliseconds * 0.3f;
            float interval = 0.5f;
            if (_scanMs > 30f) interval = 1.5f;
            if (_scanMs > 80f) interval = 3f;
            if (_snap.Items.Count < 3) interval = Math.Max(interval, 1.5f);   // 加载中的空界面
            _nextScan = now + interval;

            var sig = _snap.Signature();
            if (sig != _lastSig)
            {
                _lastSig = sig;
                // 只在“界面切换”时覆盖写一份快照，避免商店界面反复追加导致卡死
                var scr = ScreenName(_snap);
                if (scr != _lastDumpScreen)
                {
                    _lastDumpScreen = scr;
                    try { File.WriteAllText(Path.Combine(Dir, "ui_dump.txt"), _snap.Dump()); }
                    catch (Exception) { }
                }
            }

            if (now >= _nextStatus)
            {
                _nextStatus = now + 2f;
                WriteStatus();
                DoInspect();
            }

            DialogDump(now);
            CheckScreenChange();
            CheckAnomalies();

            // 重新加载脚本（改了文件就重载），不占用规则执行
            if (_lua != null) _lua.ReloadIfChanged();

            // 迷宫主界面：区域未确认前不执行任何规则（否则会先点探索准备）
            // 有 logic.lua 的 area() 就交给脚本，否则用内置实现
            if (InMazeTop(_snap) && !_areaVerified)
            {
                if (_lua != null && _lua.HasArea)
                {
                    if (!_areaStarted)
                    {
                        _areaStarted = true;
                        _lua.AreaEnter();
                    }
                    _lua.AreaTick(now);
                }
                else
                {
                    AreaCheck(now);
                }
                return;
            }
            if (_areaStarted)
            {
                _areaStarted = false;
                if (_lua != null) _lua.AreaLeave();
            }

            if (InShop(_snap))
            {
                ShopTick(now);
                return;
            }
            if (_shopHandled)
            {
                _shopHandled = false;
                if (_lua != null) _lua.ShopLeave();
            }
            RunRules(now);
        }

        void DoInspect()
        {
            var p = Path.Combine(Dir, "inspect.txt");
            try
            {
                if (!File.Exists(p)) return;
                var want = File.ReadAllText(p).Trim();
                if (want.Length == 0 || want == _lastInspect) return;
                _lastInspect = want;

                var sb = new System.Text.StringBuilder();
                sb.AppendLine("===== inspect \"" + want + "\" " + DateTime.Now.ToString("HH:mm:ss") + " =====");
                foreach (var it in _snap.Items)
                {
                    bool match = (it.Path != null && it.Path.IndexOf(want, StringComparison.OrdinalIgnoreCase) >= 0)
                              || (it.Label != null && it.Label.IndexOf(want, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (!match) continue;
                    sb.AppendLine("ITEM " + it.Path);
                    sb.AppendLine("   label=" + it.Label + "  comps=" + UiScan.ComponentsOf(it.Go));
                    var cur = it.Comp.transform.parent;
                    for (int lvl = 1; lvl <= 3 && cur != null; lvl++)
                    {
                        sb.AppendLine("   ^" + lvl + " " + cur.name + "  comps=" + UiScan.ComponentsOf(cur.gameObject));
                        cur = cur.parent;
                    }
                }
                File.WriteAllText(Path.Combine(Dir, "inspect_out.txt"), sb.ToString());
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("inspect: " + e.Message); }
        }

        void RunRules(float now)
        {
            if (_rules.Count == 0) return;
            if (_waiting)
            {
                if (_lastSig != _waitSig && now < _waitDeadline) { _waiting = false; }
                else if (now > _waitDeadline) { _waiting = false; }
                else return;
            }
            if (now < _gate) return;
            if (File.Exists(Path.Combine(Dir, "pause.txt"))) return;

            foreach (var r in _rules)
            {
                if (!r.Enabled) continue;
                if (now - r.LastFired < r.Cooldown * r.Backoff) continue;

                bool ok = true;
                foreach (var h in r.Has)
                {
                    if (!AnyContains(h)) { ok = false; break; }
                }
                if (!ok) continue;

                foreach (var n in r.Not)
                {
                    if (AnyContains(n)) { ok = false; break; }
                }
                if (!ok) continue;

                foreach (var h in r.HasText)
                {
                    if (!AnyTextContains(h)) { ok = false; break; }
                }
                if (!ok) continue;

                foreach (var n in r.NotText)
                {
                    if (AnyTextContains(n)) { ok = false; break; }
                }
                if (!ok) continue;

                if (r.Action == "pause")
                {
                    Fire(r, now, "PAUSE", "");
                    try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), r.Id + " @ " + DateTime.Now.ToString("HH:mm:ss")); } catch { }
                    return;
                }

                if (r.Action == "clickpos" || (r.PosX >= 0f && r.PosY >= 0f && r.Click.Count == 0))
                {
                    bool hit = UiScan.ClickAt(r.PosX, r.PosY);
                    Fire(r, now, "pos(" + r.PosX + "," + r.PosY + ") hit=" + hit, "");
                    _gate = now + Mathf.Max(0.2f, r.Wait);
                    return;
                }

                var target = PickTarget(r);
                if (target == null) continue;

                Fire(r, now, target.Label, target.Path);
                UiScan.Invoke(target);
                _waitSig = _lastSig;
                _waitDeadline = now + Mathf.Max(0.5f, r.Wait);
                _waiting = true;
                return;
            }
        }

        bool AnyContains(string needle)
        {
            foreach (var it in _snap.Items)
            {
                if (it.Label != null && it.Label.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0) return true;
                if (it.Path != null && it.Path.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0) return true;
            }
            return false;
        }

        bool AnyTextContains(string needle)
        {
            foreach (var t in _texts)
                if (t != null && t.Text != null && t.Text.IndexOf(needle, StringComparison.OrdinalIgnoreCase) >= 0) return true;
            return false;
        }

        UiItem PickTarget(Rule r)
        {
            // 优先使用 clickpath / clicklabel / labeled 的组合匹配
            if (r.ClickPath.Count > 0)
            {
                var hits = new List<UiItem>();
                foreach (var it in _snap.Items)
                {
                    bool pathOk = false;
                    foreach (var p in r.ClickPath)
                    {
                        if (it.Path != null && it.Path.IndexOf(p, StringComparison.OrdinalIgnoreCase) >= 0) { pathOk = true; break; }
                    }
                    if (!pathOk) continue;
                    if (!string.IsNullOrEmpty(r.ClickLabel) &&
                        (it.Label == null || it.Label.IndexOf(r.ClickLabel, StringComparison.OrdinalIgnoreCase) < 0)) continue;
                    if (r.LabeledOnly && string.IsNullOrEmpty(it.Label)) continue;
                    hits.Add(it);
                }
                if (hits.Count == 0) return null;
                int idx0 = r.Index < 0 ? 0 : r.Index;
                if (idx0 >= hits.Count) idx0 = hits.Count - 1;
                var pick0 = hits[idx0];
                return pick0.Interactable ? pick0 : null;
            }

            foreach (var want in r.Click)
            {
                var hits = new List<UiItem>();
                foreach (var it in _snap.Items)
                {
                    bool m = (it.Label != null && it.Label.IndexOf(want, StringComparison.OrdinalIgnoreCase) >= 0)
                          || (it.Path != null && it.Path.IndexOf(want, StringComparison.OrdinalIgnoreCase) >= 0);
                    if (m) hits.Add(it);
                }
                if (hits.Count == 0) continue;
                int idx = r.Index < 0 ? 0 : r.Index;
                if (idx >= hits.Count) idx = hits.Count - 1;
                var pick = hits[idx];
                if (pick.Interactable) return pick;
            }
            return null;
        }

        void Fire(Rule r, float now, string label, string path)
        {
            _actionCount++;
            r.LastFired = now;
            if (_lastSig == r.LastSig)
            {
                r.Backoff = Mathf.Min(r.Backoff * 2f, 8f);
                r.SameCount++;
            }
            else
            {
                r.Backoff = 1f;
                r.SameCount = 0;
            }
            r.LastSig = _lastSig;
            _lastAction = DateTime.Now.ToString("HH:mm:ss") + " " + r.Id + " -> " + label;
            if (r.Id == "result_next") _loops++;    // 每次迷宫结算算完成一轮
            try
            {
                File.AppendAllText(Path.Combine(Dir, "actions.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] rule=" + r.Id
                    + " click=\"" + label + "\" path=\"" + path + "\" items=" + _snap.Items.Count + "\n");
            }
            catch (Exception) { }

            // 同一规则连续 4 次点击后界面毫无变化 → 大概率是游戏请求失败，停下来别再空点
            if (r.SameCount >= 4)
            {
                try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), "stall: " + r.Id); } catch { }
                StopAll("界面无变化（" + r.Id + " 连点 4 次），可能是游戏请求失败");
            }
        }

        void ReloadRules(bool force)
        {
            var p = Path.Combine(Dir, "rules.txt");
            try
            {
                if (!File.Exists(p)) { if (force) _rules = new List<Rule>(); return; }
                var wt = File.GetLastWriteTimeUtc(p);
                if (!force && wt == _rulesWrite) return;
                _rulesWrite = wt;
                _rules = RuleFile.Load(p);
                AutoFarmPlugin.Log2?.LogInfo("Rules loaded: " + _rules.Count);
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("ReloadRules: " + e.Message); }
        }

        void WriteStatus()
        {
            try
            {
                var sb = new System.Text.StringBuilder();
                sb.AppendLine("time=" + DateTime.Now.ToString("HH:mm:ss"));
                sb.AppendLine("uptime=" + (int)(Time.unscaledTime - _startTime) + "s");
                sb.AppendLine("items=" + _snap.Items.Count);
                sb.AppendLine("texts=" + _texts.Count);
                sb.AppendLine("rules=" + _rules.Count);
                sb.AppendLine("actions=" + _actionCount);
                sb.AppendLine("lastAction=" + _lastAction);
                File.WriteAllText(Path.Combine(Dir, "status.txt"), sb.ToString());

                var labels = new System.Text.StringBuilder();
                foreach (var it in _snap.Items) labels.AppendLine(it.Label + " | " + it.Path);
                File.WriteAllText(Path.Combine(Dir, "current_buttons.txt"), labels.ToString());

                var txt = new System.Text.StringBuilder();
                foreach (var t in _texts) txt.AppendLine(t.Text + " | " + t.Path);
                File.WriteAllText(Path.Combine(Dir, "current_texts.txt"), txt.ToString());
                WriteStatusJson();
            }
            catch (Exception) { }
        }

        void WriteCensus()
        {
            try
            {
                var all = Resources.FindObjectsOfTypeAll<MonoBehaviour>();
                var sb = new System.Text.StringBuilder();
                sb.AppendLine("===== census " + DateTime.Now.ToString("HH:mm:ss") + " total=" + (all == null ? 0 : all.Length) + " =====");
                if (all != null)
                {
                    var cls = new Dictionary<string, int>();
                    foreach (var c in all)
                    {
                        try
                        {
                            if (c == null) continue;
                            var p = c.Pointer;
                            var klass = Il2CppInterop.Runtime.IL2CPP.il2cpp_object_get_class(p);
                            var namePtr = Il2CppInterop.Runtime.IL2CPP.il2cpp_class_get_name(klass);
                            var nsPtr = Il2CppInterop.Runtime.IL2CPP.il2cpp_class_get_namespace(klass);
                            string name = System.Runtime.InteropServices.Marshal.PtrToStringAnsi(namePtr) ?? "";
                            string ns = System.Runtime.InteropServices.Marshal.PtrToStringAnsi(nsPtr) ?? "";
                            var full = string.IsNullOrEmpty(ns) ? name : ns + "." + name;
                            cls[full] = cls.TryGetValue(full, out var n) ? n + 1 : 1;
                        }
                        catch (Exception) { }
                    }
                    var keys = new List<string>(cls.Keys);
                    keys.Sort(StringComparer.Ordinal);
                    foreach (var k in keys) sb.AppendLine(cls[k].ToString().PadLeft(5) + "  " + k);
                }
                File.WriteAllText(Path.Combine(Dir, "census.txt"), sb.ToString());
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("census: " + e.Message); }
        }

// ---------------- 商店执行 ----------------

        string CfgPath => Path.Combine(Dir, "config.json");

        void ReloadConfig(bool force)
        {
            try
            {
                var wt = CfgLoader.WriteTime(CfgPath);
                if (!force && wt == _cfgTime) return;
                _cfgTime = wt;
                _cfg = CfgLoader.Load(CfgPath);
                if (_cfg != null && _cfg.Active() != null)
                    _loopCount = _cfg.Active().ParamInt("loops", 3);
                AutoFarmPlugin.Log2?.LogInfo("config: " + (_cfg == null ? "null" : (_cfg.dungeons.Count + " dungeon(s)")));
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("config: " + e.Message); }
        }

        bool InShop(UiSnapshot s)
        {
            foreach (var it in s.Items)
                if (it.Path != null && it.Path.IndexOf("Maze/TuneUpStore", StringComparison.Ordinal) >= 0) return true;
            return false;
        }

        internal string ScreenName(UiSnapshot s)
        {
            foreach (var it in s.Items)
            {
                var p = it.Path ?? "";
                if (p.Contains("Maze/TuneUpStore")) return "调装商店";
                if (p.Contains("MazeSearchResult")) return "迷宫结算";
                if (p.Contains("MazeRouteSelection")) return "路线选择";
                if (p.Contains("MazeRelicSelection")) return "选遗物";
                if (p.Contains("MazeHelperSelection")) return "外援";
                if (p.Contains("Maze/MazeShop")) return "迷宫内商店";
                if (p.Contains("Battle Component")) return "战斗中";
                if (p.Contains("MazeTop")) return "迷宫探索";
                if (p.Contains("QuestPreparation")) return "关卡准备";
            }
            return "未知";
        }

        void ShopTick(float now)
        {
            ReloadConfig(false);
            bool paused = File.Exists(Path.Combine(Dir, "pause.txt"));

            // 优先用 logic.lua 里的 shop()；没有脚本才用内置执行器
            if (!paused && _lua != null && _lua.HasShop)
            {
                if (!_shopHandled)
                {
                    _shopHandled = true;
                    AutoFarmPlugin.Log2?.LogInfo("shop detected, lua shop starts");
                    DumpController();
                    _lua.ShopEnter();
                }
                _lua.ShopTick(now);
                return;
            }

            // 每次进入商店只自动跑一遍，跑完等“离开”退出，避免无脑重复购买
            if (!paused && !_shopHandled && _cfg != null && (_exec == null || !_exec.Running))
            {
                var d = _cfg.Active();
                if (d != null && d.shop != null && d.shop.categoryOrder != null && d.shop.categoryOrder.Count > 0)
                {
                    _shopHandled = true;
                    AutoFarmPlugin.Log2?.LogInfo("shop detected, starting executor");
                    _exec.Start(_cfg, d);
                }
            }
            if (_exec != null && _exec.Running && !paused)
                _exec.Tick(_snap, now);
        }

        int _dumpLines;
        float _nextDialogDump;
        bool _dialogDumped;

        void DialogDump(float now)
        {
            if (_dialogDumped || now < _nextDialogDump) return;
            _nextDialogDump = now + 2f;

            bool isAreaDialog = false;
            foreach (var t in _texts)
                if (t.Text != null && t.Text.IndexOf("选择想要开始探索的区域", StringComparison.Ordinal) >= 0) { isAreaDialog = true; break; }
            if (!isAreaDialog) return;

            _dialogDumped = true;
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("=== area dialog dump " + DateTime.Now.ToString("HH:mm:ss") + " ===");
                var all = Resources.FindObjectsOfTypeAll<MonoBehaviour>();
                if (all != null)
                {
                    foreach (var c in all)
                    {
                        try
                        {
                            if (c == null) continue;
                            var go = c.gameObject;
                            if (go == null || !go.activeInHierarchy) continue;
                            var path = UiScan.PathOf(c.gameObject.transform);
                            if (path.IndexOf("GameUi/Maze", StringComparison.OrdinalIgnoreCase) < 0)
                                continue;
                            if (++_dumpLines > 1500) break;
                            sb.AppendLine(UiScan.ClassName(c) + " | " + path);
                        }
                        catch (Exception) { }
                    }
                }
                sb.AppendLine("--- buttons ---");
                foreach (var it in _snap.Items) sb.AppendLine(it.Label + " | " + it.Path);
                sb.AppendLine("--- texts ---");
                foreach (var t in _texts) sb.AppendLine(t.Text + " | " + t.Path);
                File.WriteAllText(Path.Combine(Dir, "area_dialog.log"), sb.ToString());
                AutoFarmPlugin.Log2?.LogInfo("area dialog dumped");
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("dump: " + e.Message); }
        }
        float _nextAreaCheck;
        bool _areaDumped;
        bool _areaVerified;

        static readonly System.Text.RegularExpressions.Regex AreaRe =
            new System.Text.RegularExpressions.Regex(@"区域\s*(\d+)");

        internal int CurrentArea()
        {
            foreach (var t in _texts)
            {
                if (t.Text == null) continue;
                if (t.Path != null && t.Path.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) >= 0) continue;
                var m = AreaRe.Match(t.Text);
                if (m.Success && int.TryParse(m.Groups[1].Value, out var v)) return v;
            }

            // 区域数字是拆开的单字符节点：AreaDigitsTexts/0..N
            var digits = new List<(int order, string ch)>();
            foreach (var t in _texts)
            {
                if (t.Path == null || t.Text == null) continue;
                if (t.Path.IndexOf("AreaDigitsTexts", StringComparison.Ordinal) < 0) continue;
                var s = ShopScreen.StripTags(t.Text).Trim();
                if (s.Length != 1 || s[0] < '0' || s[0] > '9') continue;
                int order = 0;
                var mm = System.Text.RegularExpressions.Regex.Match(t.Path, @"(\d+)\s*$");
                if (!mm.Success) mm = System.Text.RegularExpressions.Regex.Match(t.Path, @"\((\d+)\)");
                if (mm.Success) order = int.Parse(mm.Groups[1].Value);
                digits.Add((order, s));
            }
            if (digits.Count >= 1)
            {
                // 节点 0 是个位、1 是十位、2 是百位 → 要按索引倒序拼
                digits.Sort((a, b) => b.order.CompareTo(a.order));
                var sb2 = new StringBuilder();
                foreach (var d in digits) sb2.Append(d.ch);
                if (int.TryParse(sb2.ToString(), out var v3)) return v3;
            }
            // 兜底：区域面板 AreaContainer 下的纯数字
            foreach (var t in _texts)
            {
                if (t.Path == null || t.Text == null) continue;
                if (t.Path.IndexOf("AreaContainer", StringComparison.Ordinal) < 0) continue;
                var s = ShopScreen.StripTags(t.Text);
                if (int.TryParse(s, out var v2) && v2 >= 1 && v2 <= 200) return v2;
            }
            return -1;
        }

        bool InMazeTop(UiSnapshot s)
        {
            foreach (var it in s.Items)
                if (it.Path != null && it.Path.IndexOf("GameUi/Maze/MazeTop", StringComparison.Ordinal) >= 0) return true;
            return false;
        }

        internal UiSnapshot Snap => _snap;
        internal List<UiText> Texts => _texts;

        public class DialogRow
        {
            public int Slot;
            public int Area;
            public string Path;
        }

        internal int WantArea()
        {
            return _cfg != null && _cfg.Active() != null ? _cfg.Active().ParamInt("area", -1) : -1;
        }

        internal void MarkAreaVerified() { _areaVerified = true; }

        internal List<DialogRow> DialogRows()
        {
            var list = new List<DialogRow>();
            foreach (var it in _snap.Items)
            {
                if (it.Path == null) continue;
                if (it.Path.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) < 0) continue;
                if (!it.Path.EndsWith("/Button", StringComparison.Ordinal)) continue;
                int slot = -1;
                var m = System.Text.RegularExpressions.Regex.Match(it.Path, @"/Content/(\d+)/");
                if (m.Success) slot = int.Parse(m.Groups[1].Value);
                int area = -1;
                foreach (var t in _texts)
                {
                    if (t.Path == null || t.Text == null) continue;
                    if (!t.Path.Contains("/Content/" + slot + "/")) continue;
                    if (!t.Path.EndsWith("AreaText", StringComparison.Ordinal)) continue;
                    var mm = AreaRe.Match(t.Text);
                    if (mm.Success) { area = int.Parse(mm.Groups[1].Value); break; }
                }
                if (area > 0) list.Add(new DialogRow { Slot = slot, Area = area, Path = it.Path });
            }
            return list;
        }

        // 离开调装商店（点「完成」）
        bool _ctrlDumped;

        // 一次性把商店控制器的字段全打出来，用来找「剩余次数」挂在哪个字段上
        internal void DumpController()
        {
            if (_ctrlDumped) return;
            _ctrlDumped = true;
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("=== MazeTuneUpStoreController dump " + DateTime.Now.ToString("HH:mm:ss") + " ===");
                var all = Resources.FindObjectsOfTypeAll<MonoBehaviour>();
                int found = 0;
                if (all != null)
                {
                    foreach (var mb in all)
                    {
                        try
                        {
                            if (mb == null) continue;
                            var cn = UiScan.ClassName(mb);
                            if (cn == null || cn.IndexOf("TuneUpStore", StringComparison.OrdinalIgnoreCase) < 0) continue;
                            found++;
                            var go = mb.gameObject;
                            sb.AppendLine("--- " + cn + " @ " + (go != null ? go.name : "?") + " | " + UiScan.PathOf(mb.transform));
                            var t = mb.GetType();
                            foreach (var f in t.GetFields(System.Reflection.BindingFlags.Instance |
                                                          System.Reflection.BindingFlags.Public |
                                                          System.Reflection.BindingFlags.NonPublic))
                            {
                                string val;
                                try { var v = f.GetValue(mb); val = v == null ? "null" : v.ToString(); }
                                catch (Exception ex) { val = "<" + ex.GetType().Name + ">"; }
                                sb.AppendLine("   " + f.Name + " (" + f.FieldType.Name + ") = " + val);
                            }
                        }
                        catch (Exception) { }
                    }
                }
                sb.AppendLine("found=" + found);
                File.WriteAllText(Path.Combine(Dir, "controller_dump.txt"), sb.ToString());
                AutoFarmPlugin.Log2?.LogInfo("controller dump: found=" + found);
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("dump controller: " + e.Message); }
        }
        // 读某行经验进度条（Image.fillAmount 或 Slider.value）
        internal float RowProgress(string variant, int index)
        {
            string marker = "ScrollView Variant " + variant + "/Content/" + index + "/Container/Progress";
            try
            {
                var imgs = Resources.FindObjectsOfTypeAll<Image>();
                if (imgs != null)
                {
                    foreach (var im in imgs)
                    {
                        try
                        {
                            if (im == null || im.type != Image.Type.Filled) continue;
                            var p = UiScan.PathOf(im.transform);
                            if (p.IndexOf(marker, StringComparison.Ordinal) < 0) continue;
                            return im.fillAmount;
                        }
                        catch (Exception) { }
                    }
                }
                var sliders = Resources.FindObjectsOfTypeAll<Slider>();
                if (sliders != null)
                {
                    foreach (var sl in sliders)
                    {
                        try
                        {
                            if (sl == null) continue;
                            var p = UiScan.PathOf(sl.transform);
                            if (p.IndexOf(marker, StringComparison.Ordinal) < 0) continue;
                            return sl.normalizedValue;
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }
            return -1f;
        }
        // ---- 通知（不停止自动化，只提醒用户）----
        public string NoticeText = "";
        public string NoticeAt = "";

        internal void Notice(string msg)
        {
            try
            {
                NoticeText = msg;
                NoticeAt = DateTime.Now.ToString("HH:mm:ss");
                AutoFarmPlugin.Log2?.LogWarning("NOTICE: " + msg);
            }
            catch (Exception) { }
        }

        bool _defeatSeen;

        // 异常检测：战斗失败会出现 DEFEAT 界面
        internal void CheckAnomalies()
        {
            try
            {
                bool defeat = false;
                foreach (var t in _texts)
                {
                    if (t.Text == null) continue;
                    var s = ShopScreen.StripTags(t.Text);
                    if (s.Length == 0) continue;
                    if (s.IndexOf("DEFEAT", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        s.IndexOf("战斗失败", StringComparison.Ordinal) >= 0 ||
                        s.IndexOf("敗北", StringComparison.Ordinal) >= 0)
                    {
                        defeat = true;
                        break;
                    }
                }
                if (defeat && !_defeatSeen)
                {
                    _defeatSeen = true;
                    Notice("战斗失败（DEFEAT），将继续结算并照常购买");
                }
                else if (!defeat && _defeatSeen)
                {
                    _defeatSeen = false;
                }
            }
            catch (Exception) { }
        }
        string _lastScreenName = "";

        internal void CheckScreenChange()
        {
            try
            {
                var name = ScreenName(_snap);
                if (name == _lastScreenName) return;
                _lastScreenName = name;
                if (_lua != null) _lua.OnScreen(name);
            }
            catch (Exception) { }
        }
        internal int LoopsDone() { return _loops; }
        internal int LoopsTarget() { return _loopCount; }

        internal bool LeaveShop()
        {
            foreach (var it in _snap.Items)
            {
                if (it.Path == null) continue;
                if (it.Path.IndexOf("TuneUpStore", StringComparison.Ordinal) < 0) continue;
                if (it.Path.IndexOf("Button Variant Leave", StringComparison.Ordinal) < 0) continue;
                UiScan.Invoke(it);
                return true;
            }
            return false;
        }

        // 停止整个自动化，并把原因写给 UI
        internal void StopAll(string reason)
        {
            try
            {
                StopReason = reason;
                StopAt = DateTime.Now.ToString("HH:mm:ss");
                File.Delete(Path.Combine(Dir, "armed.txt"));
                AutoFarmPlugin.Log2?.LogWarning("STOP: " + reason);
            }
            catch (Exception) { }
        }

        public string StopReason = "";
        public string StopAt = "";
        // ---- 给 Lua 的商店原语 ----
        internal CfgDungeon Dun() { return _cfg != null ? _cfg.Active() : null; }

        internal List<ShopRow> ReadRows(string variant) { return ShopScreen.Rows(_snap, variant); }

        internal long OreValue() { return ShopScreen.Ore(_snap); }

        internal int DailyRemain()
        {
            int used, limit;
            return ShopScreen.DailyRemaining(_snap, out used, out limit);
        }

        internal string MultValue() { return ShopScreen.Multiplier(_snap); }

        internal bool ClickMultiplierSwitch()
        {
            var sw = ShopScreen.Find(_snap, "MagnificationSwitchButtonContainer/Button Variant Switch");
            if (sw == null) return false;
            UiScan.Invoke(sw);
            return true;
        }

        internal bool IsClickable(string sub)
        {
            var it = ShopScreen.Find(_snap, sub);
            return it != null && it.Interactable;
        }
        internal Scrollbar FindScrollbar(string sub)
        {
            try
            {
                var all = Resources.FindObjectsOfTypeAll<Scrollbar>();
                if (all == null) return null;
                foreach (var sb in all)
                {
                    try
                    {
                        if (sb == null) continue;
                        if (UiScan.PathOf(sb.transform).IndexOf(sub, StringComparison.Ordinal) >= 0) return sb;
                    }
                    catch (Exception) { }
                }
            }
            catch (Exception) { }
            return null;
        }
        internal ScrollRect FindScroll(string sub)
        {
            try
            {
                var all = Resources.FindObjectsOfTypeAll<ScrollRect>();
                if (all == null) return null;
                foreach (var sr in all)
                {
                    try
                    {
                        if (sr == null) continue;
                        if (UiScan.PathOf(sr.transform).IndexOf(sub, StringComparison.Ordinal) >= 0) return sr;
                    }
                    catch (Exception) { }
                }
            }
            catch (Exception) { }
            return null;
        }
        float _areaUnknownSince = -1f;
        int _areaPhase;
        float _areaPhaseAt;
        int _areaTries;
        float _areaScrollPos = -1f;

        class AreaRow
        {
            public int Slot;
            public int Area;
            public UiItem Btn;
        }

        List<AreaRow> AreaRows()
        {
            var list = new List<AreaRow>();
            foreach (var it in _snap.Items)
            {
                if (it.Path == null) continue;
                if (it.Path.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) < 0) continue;
                if (!it.Path.EndsWith("/Button", StringComparison.Ordinal)) continue;
                var m = System.Text.RegularExpressions.Regex.Match(it.Path, @"/Content/(\d+)/");
                if (!m.Success) continue;
                int slot = int.Parse(m.Groups[1].Value);
                int area = -1;
                foreach (var t in _texts)
                {
                    if (t.Path == null || t.Text == null) continue;
                    if (t.Path.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) < 0) continue;
                    if (!t.Path.Contains("/Content/" + slot + "/")) continue;
                    if (!t.Path.EndsWith("AreaText", StringComparison.Ordinal)) continue;
                    var mm = AreaRe.Match(t.Text);
                    if (mm.Success) { area = int.Parse(mm.Groups[1].Value); break; }
                }
                if (area > 0) list.Add(new AreaRow { Slot = slot, Area = area, Btn = it });
            }
            list.Sort((a, b) => a.Area.CompareTo(b.Area));
            return list;
        }

        ScrollRect AreaScroll()
        {
            try
            {
                var all = Resources.FindObjectsOfTypeAll<ScrollRect>();
                if (all == null) return null;
                foreach (var sr in all)
                {
                    try
                    {
                        if (sr == null) continue;
                        var p = UiScan.PathOf(sr.transform);
                        if (p.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) >= 0) return sr;
                    }
                    catch (Exception) { }
                }
            }
            catch (Exception) { }
            return null;
        }

        bool AreaDialogOpen()
        {
            foreach (var it in _snap.Items)
                if (it.Path != null && it.Path.IndexOf("MazeAreaSelectionWindow", StringComparison.Ordinal) >= 0) return true;
            return false;
        }

        void AreaCheck(float now)
        {
            if (_areaVerified) return;
            if (now < _nextAreaCheck) return;
            _nextAreaCheck = now + 1.2f;

            int want = _cfg != null && _cfg.Active() != null ? _cfg.Active().ParamInt("area", -1) : -1;
            if (want <= 0) { _areaVerified = true; return; }

            if (!AreaDialogOpen())
            {
                int cur = CurrentArea();
                if (cur < 0)
                {
                    if (_areaUnknownSince < 0) _areaUnknownSince = now;
                    if (now - _areaUnknownSince > 15f)
                    {
                        _areaVerified = true;
                        AutoFarmPlugin.Log2?.LogWarning("area unreadable for 15s, proceed anyway");
                    }
                    return;
                }
                if (cur == want)
                {
                    _areaVerified = true;
                    AutoFarmPlugin.Log2?.LogInfo("area ok: " + cur);
                    return;
                }
                if (_areaTries >= 4)
                {
                    AutoFarmPlugin.Log2?.LogWarning("area switch failed after retries; paused");
                    try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), "area switch failed"); } catch { }
                    return;
                }
                _areaTries++;
                AutoFarmPlugin.Log2?.LogInfo("area mismatch: game=" + cur + " config=" + want + ", opening selector");
                var btn = ShopScreen.Find(_snap, "Button Variant AreaSelection");
                if (btn != null) UiScan.Invoke(btn);
                _areaPhaseAt = now + 1.2f;
                return;
            }

            if (now < _areaPhaseAt) return;

            var rows = AreaRows();
            if (rows.Count == 0) { _areaPhaseAt = now + 0.4f; return; }

            AreaRow hit = null;
            foreach (var r in rows) if (r.Area == want) { hit = r; break; }

            if (hit == null)
            {
                var sr = AreaScroll();
                if (sr != null)
                {
                    float p = _areaScrollPos < 0 ? 1f - (200f - want) / 199f : _areaScrollPos;
                    int maxA = rows[0].Area;
                    int minA = rows[rows.Count - 1].Area;
                    if (want > maxA) p += 0.15f;
                    else if (want < minA) p -= 0.15f;
                    _areaScrollPos = Mathf.Clamp01(p);
                    sr.verticalNormalizedPosition = _areaScrollPos;
                }
                _areaPhaseAt = now + 0.35f;
                return;
            }

            if (_areaPhase == 0)
            {
                UiScan.Invoke(hit.Btn);
                _areaPhase = 1;
                _areaPhaseAt = now + 0.4f;
                AutoFarmPlugin.Log2?.LogInfo("area row clicked: " + hit.Area);
                return;
            }

            var ok = ShopScreen.FindLabel(_snap, "选择");
            if (ok != null)
            {
                UiScan.Invoke(ok);
                AutoFarmPlugin.Log2?.LogInfo("area confirmed: " + want);
                _areaPhase = 0;
                _areaScrollPos = -1f;
                _areaPhaseAt = now + 1.5f;
            }
        }


        void WriteIdleStatus()
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("time=" + DateTime.Now.ToString("HH:mm:ss"));
                sb.AppendLine("uptime=" + (int)(Time.unscaledTime - _startTime) + "s");
                sb.AppendLine("idle=1");
                sb.AppendLine("items=0");
                sb.AppendLine("texts=0");
                sb.AppendLine("rules=" + _rules.Count);
                sb.AppendLine("actions=" + _actionCount);
                sb.AppendLine("lastAction=" + _lastAction);
                File.WriteAllText(Path.Combine(Dir, "status.txt"), sb.ToString());
                File.WriteAllText(Path.Combine(Dir, "status.json"),
                    "{\n  \"running\": false,\n  \"armed\": " + (File.Exists(Path.Combine(Dir, "armed.txt")) ? "true" : "false") +
                    ",\n  \"paused\": " + (File.Exists(Path.Combine(Dir, "pause.txt")) ? "true" : "false") +
                    ",\n  \"screen\": \"-\",\n  \"loop\": " + _loops + ",\n  \"loops\": " + _loopCount +
                    ",\n  \"ore\": -1,\n  \"lastAction\": \"idle\",\n  \"itemMeta\": {},\n  \"dailyRemaining\": {}" +
                    ",\n  \"dailyRaw\": \"\",\n  \"stop\": \"" + Esc(StopReason) + "\",\n  \"stopAt\": \"" + StopAt +
                    "\",\n  \"notice\": \"\",\n  \"noticeAt\": \"\"\n}\n");
            }
            catch { }
        }
        void WriteStatusJson()
        {
            try
            {
                var sb = new StringBuilder();
                sb.Append("{\n");
                sb.Append("  \"running\": ").Append(_exec != null && _exec.Running ? "true" : "false").Append(",\n");
                sb.Append("  \"armed\": ").Append(File.Exists(Path.Combine(Dir, "armed.txt")) ? "true" : "false").Append(",\n");
                sb.Append("  \"paused\": ").Append(File.Exists(Path.Combine(Dir, "pause.txt")) ? "true" : "false").Append(",\n");
                sb.Append("  \"screen\": \"").Append(ScreenName(_snap)).Append("\",\n");
                sb.Append("  \"loop\": ").Append(_loops).Append(",\n");
                sb.Append("  \"loops\": ").Append(_loopCount).Append(",\n");
                sb.Append("  \"ore\": ").Append(ShopScreen.Ore(_snap)).Append(",\n");
                sb.Append("  \"lastAction\": \"").Append((_exec != null ? _exec.LastLog : "").Replace("\\", "/").Replace("\"", "'")).Append("\",\n");

                sb.Append("  \"itemMeta\": {");
                bool first = true;
                if (InShop(_snap))
                {
                    foreach (var r in ShopScreen.Rows(_snap, "TypeEquipment")) { AppendMeta(sb, ref first, r); }
                    foreach (var r in ShopScreen.Rows(_snap, "Artifact")) { AppendMeta(sb, ref first, r); }
                    foreach (var r in ShopScreen.Rows(_snap, "Activity")) { AppendMeta(sb, ref first, r); }
                    foreach (var r in ShopScreen.Rows(_snap, "Daily")) { AppendMeta(sb, ref first, r); }
                }
                sb.Append("},\n");

                sb.Append("  \"dailyRemaining\": {},\n");
                sb.Append("  \"dailyRaw\": \"").Append(Esc(ShopScreen.LastDailyRaw)).Append("\",\n");
                sb.Append("  \"stop\": \"").Append(Esc(StopReason)).Append("\",\n");
                sb.Append("  \"stopAt\": \"").Append(StopAt).Append("\",\n");
                sb.Append("  \"notice\": \"").Append(Esc(NoticeText)).Append("\",\n");
                sb.Append("  \"noticeAt\": \"").Append(NoticeAt).Append("\"\n");
                sb.Append("}\n");
                File.WriteAllText(Path.Combine(Dir, "status.json"), sb.ToString());
            }
            catch (Exception) { }
        }

        static string Esc(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            return s.Replace("\\", "/").Replace("\"", "'").Replace("\n", " ").Replace("\r", " ");
        }

        static void AppendMeta(StringBuilder sb, ref bool first, ShopRow r)
        {
            if (string.IsNullOrEmpty(r.Name) || string.IsNullOrEmpty(r.Detail)) return;
            if (!first) sb.Append(", ");
            first = false;
            sb.Append('"').Append(r.Name.Replace("\\", "/").Replace("\"", "'")).Append("\": \"").Append(r.Detail).Append('"');
        }

        int _loopCount;
        int _loops;


}

}




























