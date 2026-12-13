using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using Assets.Battle.Hud;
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
        // 社团预取按“每次点开始只做一次”持久化：Lua 热重载会丢 S 表，
        // 放在 Runner 里跨脚本重载保留，armed 上升沿再清零。
        bool _clubPrefetched;
        bool _areaStarted;
        float _scanMs;
        CfgRoot _cfg;
        DateTime _cfgTime = DateTime.MinValue;
        bool _waiting;
        string _waitSig = "";
        float _waitDeadline;
        float _nextTextMapFlush;
        bool _textMapReady;

        // 界面签名代数：只在按钮/开关集合变化时 +1。用来区分「同一屏反复重试」
        // 和「流程走完一圈又回到同一屏」——后者不能累积退避，否则每圈越点越慢。
        long _sigGen;
        float _lastLatency;
        int _slowActions;

        // 网络错误弹窗（EmergencyModal）的重试节奏：第一次立刻点，之后递增等待
        float _netModalSince = -1f;
        float _netLastClick = -9999f;
        int _netRetry;

        void Awake()
        {
            _startTime = Time.unscaledTime;
            AutoFarmPlugin.Log2?.LogInfo("AutoFarmRunner Awake, dir=" + Dir);
            try { Directory.CreateDirectory(Dir); } catch { }
            // 文本适配表要在第一次扫描前就绪；目录不存在时内部有内置兜底
            try { TextMap.Init(Path.Combine(Dir, "textmap"), "auto"); _textMapReady = true; }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap init: " + e.Message); }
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
                // 新的一次运行：允许重新做一次社团预取
                _clubPrefetched = false;
                // 每次「开始」重置已完成轮数；否则达到循环上限后重新开始，
                // 配置器还显示旧轮数，商店收尾也会立刻按“已达上限”停下。
                _loops = 0;
                // 清掉上一次运行留下的停止原因/提醒，避免 UI 一打开就弹旧内容
                StopReason = "";
                StopAt = "";
                NoticeText = "";
                NoticeAt = "";
                HintText = "";
                _stallCount = 0;
                _stallUntil = -1f;
                // 网络弹窗与延迟统计按每次「开始」重新计数，方便看单次运行是否达标
                _netModalSince = -1f;
                _netLastClick = -9999f;
                _netRetry = 0;
                _lastLatency = 0f;
                _slowActions = 0;
                foreach (var rule in _rules)
                {
                    rule.Escalate = 0;
                    rule.LoggedDup = false;
                    rule.DelaySince = -1f;
                    rule.CondSince = -1f;
                    rule.Backoff = 1f;
                    rule.SameCount = 0;
                }
                if (_lua != null) { _lua.AreaLeave(); _lua.ShopLeave(); _lua.ForceRestart(); }
                AutoFarmPlugin.Log2?.LogInfo("armed: 重置区域校验/商店标记，重跑 logic.lua");
            }
            _armedPrev = armed;

            // 遗物表探测：存在 relics.txt 时执行一次（不要求 armed）
            if (File.Exists(Path.Combine(Dir, "relics.txt"))) DumpAllRelics();
            if (File.Exists(Path.Combine(Dir, "probe.txt"))) ProbeRelicTable();
            if (File.Exists(Path.Combine(Dir, "list.txt"))) DumpRelicList();

            if (!armed || paused)
            {
                if (now >= _nextStatus)
                {
                    _nextStatus = now + 2f;
                    WriteIdleStatus();
                }
                return;
            }

            // 配置/规则热加载：即使副本被关闭也要继续读，否则改了开关无法恢复
            if (now >= _nextRulesCheck)
            {
                _nextRulesCheck = now + 1f;
                ReloadRules(false);
                ReloadConfig(false);   // 配置改了要立刻生效（区域、循环次数等）
                if (_textMapReady) TextMap.Tick();   // textmap/*.json 热加载
            }

            // 当前副本被关闭：点「开始」也不执行任何动作
            var activeDun = _cfg != null ? _cfg.Active() : null;
            if (activeDun != null && !activeDun.enabled)
            {
                if (now >= _nextStatus)
                {
                    _nextStatus = now + 2f;
                    Hint("当前副本已关闭：请在配置器勾选「启用副本刷取」");
                    WriteIdleStatus();
                }
                return;
            }
            if (HintText != null && HintText.StartsWith("当前副本已关闭", StringComparison.Ordinal))
                HintText = "";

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
            ApplyTextMap();

            _scanMs = _scanMs * 0.7f + (float)(DateTime.UtcNow - scanT0).TotalMilliseconds * 0.3f;
            float interval = 0.5f;
            // 重场景降频只为保护主线程，但仍要保证「组件刷新后 5 秒内能点到」：
            // 原来 3 秒一档太慢，这里封顶 1.5 秒。
            if (_scanMs > 80f) interval = 1.5f;
            else if (_scanMs > 30f) interval = 1.0f;
            if (_snap.Items.Count < 3) interval = Math.Max(interval, 1.5f);   // 加载中的空界面
            if (_waiting) interval = 0.5f;   // 刚点过：尽快确认界面是否已经切换
            _nextScan = now + interval;

            var sig = _snap.Signature();
            if (sig != _lastSig)
            {
                _lastSig = sig;
                _sigGen++;
                // 界面刚变化：下一轮立刻重扫文本，避免 hastext/nottext 读到旧文本
                // （战斗结算先确认 DEFEAT 再点下一步，靠的就是这份新鲜文本）
                _nextTextScan = now;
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
                if (now >= _nextTextMapFlush)
                {
                    _nextTextMapFlush = now + 10f;
                    try { TextMap.FlushMiss(); } catch (Exception) { }
                }
            }

            UiScan.TickRealClick();
            DialogDump(now);
            CheckScreenChange();
            CheckAnomalies();

            // 观察模式：存在 observe.txt 时只扫描并写快照，不执行任何动作
            if (File.Exists(Path.Combine(Dir, "observe.txt")))
            {
                if (now >= _nextStatus) { _nextStatus = now + 2f; WriteStatus(); }
                return;
            }

            // 网络错误弹窗优先处理：盖在任何界面上都先点「确认」，并按次数放慢重试。
            // 不处理的话，规则会继续点弹窗底下的按钮，流程会乱。
            if (HandleNetworkModal(now))
            {
                if (now >= _nextStatus) { _nextStatus = now + 2f; WriteStatus(); }
                return;
            }

            // 重新加载脚本（改了文件就重载），不占用规则执行
            if (_lua != null) _lua.ReloadIfChanged();

            // 迷宫主界面：区域未确认前不执行任何规则（否则会先点探索准备）
            // 有 logic.lua 的 area() 就交给脚本，否则用内置实现
            // 只有「迷宫探索」需要区域校验；战斗副本等其它副本没有这个概念
            if (ActiveDungeonId() == "maze" && InMazeTop(_snap) && !_areaVerified)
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

            if (InShop(_snap) && HasShopConfig())
            {
                ShopTick(now);
                return;
            }
            if (_shopHandled)
            {
                _shopHandled = false;
                if (_lua != null) _lua.ShopLeave();
            }

            // 通用 Lua 协程（logic.lua 的 run()）：迷宫决策逻辑在这里跑
            if (_lua != null) _lua.Tick(now);

            // 卡住重试等待期内不执行规则
            if (now < _stallUntil)
            {
                if (now >= _nextStatus) { _nextStatus = now + 2f; WriteStatus(); }
                return;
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
            if (RulesBlocked) return;   // Lua 脚本独占控制时不跑规则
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
                // dungeon= 限定规则只在对应副本生效；不写 = 所有副本通用
                if (r.Dungeons.Count > 0 && !r.Dungeons.Contains(ActiveDungeonId())) continue;
                // story_ 开头的是剧情自动化规则，只在配置器勾选「自动过剧情」时生效
                if (r.Id.StartsWith("story_", StringComparison.Ordinal) && !StoryAutoEnabled()) continue;

                if (!RuleMatches(r)) { r.CondSince = -1f; continue; }

                // 可执行性：点击类规则必须先找到「可交互」的目标。
                // 只满足 has、但目标还没刷出来/还是灰的，不算“组件已出现”，不计响应延迟。
                bool isPause = r.Action == "pause";
                bool isPos = r.Action == "clickpos" || (r.PosX >= 0f && r.PosY >= 0f && r.Click.Count == 0);
                UiItem target = null;
                if (!isPause && !isPos)
                {
                    target = PickTarget(r);
                    if (target == null) { r.CondSince = -1f; continue; }
                }
                if (r.CondSince < 0f) r.CondSince = now;

                // 冷却：只有「界面没变过」时才按退避放大，并封顶 4 秒。
                // 流程走完一圈又回到同一屏时签名代数已经变了，属于新一次交互，
                // 不能被上一圈的退避拖慢（这就是之前越刷越卡、出现 16/32/64 秒间隔的原因）。
                bool sameGen = _sigGen == r.LastFireGen;
                float cool = sameGen
                    ? Mathf.Min(r.Cooldown * Mathf.Max(1f, r.Backoff), MaxSameScreenRetry)
                    : r.Cooldown;
                if (now - r.LastFired < cool) continue;

                // delay：条件首次满足后先观察 N 秒再执行，给文本/图片扫描留出时间
                // （战斗结算页要先确认是不是 DEFEAT，不能立刻点「下一步」）
                if (r.Delay > 0f)
                {
                    if (r.DelaySince < 0f) { r.DelaySince = now; return; }
                    if (now - r.DelaySince < r.Delay) return;
                }

                if (isPause)
                {
                    Fire(r, now, "PAUSE", "");
                    try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), r.Id + " @ " + DateTime.Now.ToString("HH:mm:ss")); } catch { }
                    // 让配置器知道为什么暂停（战斗失败等）
                    Notice(r.Id == "battle_defeat" ? "战斗失败（DEFEAT），已自动暂停" : ("已暂停：" + r.Id));
                    return;
                }

                if (isPos)
                {
                    bool hit = UiScan.ClickAt(r.PosX, r.PosY);
                    Fire(r, now, "pos(" + r.PosX + "," + r.PosY + ") hit=" + hit, "");
                    _gate = now + Mathf.Max(0.2f, r.Wait);
                    return;
                }

                Fire(r, now, target.Label, target.Path);
                // 点击方式随卡住次数升级：0 指针链 → 1 onClick → 2 真实鼠标注入
                UiScan.Invoke(target, Math.Min(r.Escalate, 2));
                _waitSig = _lastSig;
                _waitDeadline = now + Mathf.Max(0.5f, r.Wait);
                _waiting = true;
                return;
            }
        }

        bool RuleMatches(Rule r)
        {
            foreach (var h in r.Has)
                if (!AnyContains(h)) return false;
            foreach (var n in r.Not)
                if (AnyContains(n)) return false;
            foreach (var h in r.HasText)
                if (!AnyTextContains(h)) return false;
            foreach (var n in r.NotText)
                if (AnyTextContains(n)) return false;
            return true;
        }

        // 网络错误弹窗（EmergencyModal）：点「确认」回标题，重试间隔 5s → 15s → 30s。
        // 返回 true 表示当前有弹窗，调用方应跳过本轮的其它动作。
        bool HandleNetworkModal(float now)
        {
            UiItem ok = null;
            foreach (var it in _snap.Items)
            {
                var p = it.Path ?? "";
                if (p.IndexOf("EmergencyModal", StringComparison.Ordinal) < 0) continue;
                if (p.IndexOf("Ok Button Variant", StringComparison.Ordinal) >= 0
                    || p.EndsWith("/Ok", StringComparison.Ordinal))
                {
                    ok = it;
                    break;
                }
            }

            if (ok == null)
            {
                // 弹窗消失 3 秒以上才重置重试计数，避免它闪一下就重新计数
                if (_netModalSince > 0f && now - _netModalSince > 3f)
                {
                    _netRetry = 0;
                    _netModalSince = -1f;
                }
                return false;
            }

            if (_netModalSince < 0f)
            {
                _netModalSince = now;
                _netRetry = 0;
                Notice("检测到网络连接错误，自动点「确认」返回标题；重试间隔会逐步拉长");
                AutoFarmPlugin.Log2?.LogWarning("network modal detected: " + ok.Path);
            }

            // 第 1-2 次间隔 5 秒，第 3-4 次 15 秒，第 5 次起 30 秒
            float wait = _netRetry < 2 ? 5f : (_netRetry < 4 ? 15f : 30f);
            if (now - _netLastClick < wait) return true;

            _netRetry++;
            _netLastClick = now;
            // 前两次用合成点击；之后升级成真实鼠标注入（有些弹窗只认真实输入）
            UiScan.Invoke(ok, _netRetry >= 2 ? 2 : 0);
            float next = _netRetry < 2 ? 5f : (_netRetry < 4 ? 15f : 30f);
            Hint("网络错误：已点确认（第 " + _netRetry + " 次），" + (int)next + " 秒后重试");
            try
            {
                File.AppendAllText(Path.Combine(Dir, "actions.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] rule=net_ok click=\"OK\" path=\""
                    + ok.Path + "\" items=" + _snap.Items.Count + " netRetry=" + _netRetry + "\n");
            }
            catch (Exception) { }

            if (_netRetry >= 9)
                StopAll("网络错误持续（已自动重试 " + _netRetry + " 次），请检查网络后重新开始");
            return true;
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
                if (hits.Count > 1 && !r.LoggedDup)
                {
                    r.LoggedDup = true;
                    var names = new List<string>();
                    foreach (var h in hits) names.Add((h.Interactable ? "[可点] " : "[禁用] ") + h.Path);
                    AutoFarmPlugin.Log2?.LogWarning("目标有 " + hits.Count + " 个匹配（" + r.Id + "）：\n"
                        + string.Join("\n", names.ToArray()));
                }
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
            // 「组件出现/变成可点 → 实际点击」的响应延迟：超过 5 秒预算就告警，
            // 并写入 actions.log 的 lat= 字段，方便事后验证是否达标。
            float latency = r.CondSince >= 0f ? Mathf.Max(0f, now - r.CondSince) : 0f;
            _lastLatency = latency;
            if (latency > LatencyBudget) _slowActions++;
            r.CondSince = -1f;
            r.DelaySince = -1f;
            // 注意：这里必须用「签名代数」而不是上一次的签名字符串。
            // 流程走完一圈回到同一个界面时，签名字符串和上一圈完全一样，
            // 用字符串比较会把它误判成“界面没变”，于是退避翻倍（8→16→32→64 秒）。
            bool sameGen = _sigGen == r.LastFireGen;
            if (sameGen)
            {
                r.Backoff = Mathf.Min(r.Backoff * 2f, 8f);
                r.SameCount++;
            }
            else
            {
                r.Backoff = 1f;
                r.SameCount = 0;
            }
            r.LastFireGen = _sigGen;
            _lastAction = DateTime.Now.ToString("HH:mm:ss") + " " + r.Id + " -> " + label;
            if (r.Id == "result_next") _loops++;    // 每次迷宫结算算完成一轮
            try
            {
                File.AppendAllText(Path.Combine(Dir, "actions.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] rule=" + r.Id
                    + " click=\"" + label + "\" path=\"" + path + "\" items=" + _snap.Items.Count
                    + " lat=" + latency.ToString("F2", System.Globalization.CultureInfo.InvariantCulture) + "\n");
            }
            catch (Exception) { }

            if (latency > LatencyBudget)
                AutoFarmPlugin.Log2?.LogWarning("latency " + latency.ToString("F2") + "s > "
                    + LatencyBudget + "s: " + r.Id + " -> " + label);

            // 同一规则连续 4 次点击后界面毫无变化 → 大概率是游戏请求失败
            // 重试节奏：前 6 次每 5 秒一次；之后每 30 秒一次，30 秒档再 4 次仍无响应就停止
            if (r.SameCount >= 4)
            {
                r.SameCount = 0;
                // 合成点击对某些按钮无效 → 直接升级到真实鼠标注入
                r.Escalate = 2;
                _stallCount++;

                float delay;
                if (_stallCount <= FastStallRetries) delay = FastStallDelay;
                else if (_stallCount <= FastStallRetries + SlowStallRetries) delay = SlowStallDelay;
                else
                {
                    try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), "stall: " + r.Id); } catch { }
                    StopAll("连续 " + _stallCount + " 次界面无响应（最后一次 " + r.Id + "），已停止");
                    return;
                }

                _stallUntil = now + delay;
                int total = FastStallRetries + SlowStallRetries;
                Hint("界面无响应（" + r.Id + "），" + (int)delay + " 秒后重试（第 "
                     + _stallCount + "/" + total + " 次）");
                AutoFarmPlugin.Log2?.LogWarning("stall: " + r.Id + " → 等待 " + (int)delay + "s 后重试（第 "
                                                + _stallCount + "/" + total + " 次）");
            }
        }

        // 卡住重试参数：前 6 次 5 秒，之后 30 秒一次共 4 次，再失败就停止
        const int FastStallRetries = 6;
        const int SlowStallRetries = 4;
        const float FastStallDelay = 5f;
        const float SlowStallDelay = 30f;
        float _stallUntil;
        int _stallCount;

        // 响应预算：组件出现（可点）到实际点击超过 5 秒记一次告警，用于验证达标
        const float LatencyBudget = 5f;
        // 同一屏内的重试间隔上限。真卡住时交给上面的 5s/30s stall 节奏，
        // 不再让 cooldown*backoff 把单次等待拉长到几十秒。
        const float MaxSameScreenRetry = 4f;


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

        void ApplyTextMap()
        {
            if (!_textMapReady) return;
            try
            {
                foreach (var it in _snap.Items)
                {
                    if (string.IsNullOrEmpty(it.Label)) continue;
                    if (string.IsNullOrEmpty(it.RawLabel)) it.RawLabel = it.Label;
                    it.Label = TextMap.Canon(it.RawLabel, it.Path);
                }
                foreach (var t in _texts)
                {
                    if (t == null || string.IsNullOrEmpty(t.Text)) continue;
                    if (string.IsNullOrEmpty(t.RawText)) t.RawText = t.Text;
                    t.Text = TextMap.Canon(t.RawText, t.Path);
                }
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("textmap apply: " + e.Message); }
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
                sb.AppendLine("textmap=" + TextMap.ActiveProfile + " [" + TextMap.Resolved + "] miss=" + TextMap.MissCount + " unmapped=" + TextMap.UnmappedCount);
                sb.AppendLine("actions=" + _actionCount);
                sb.AppendLine("lastAction=" + _lastAction);
                sb.AppendLine("lastLatency=" + _lastLatency.ToString("F2", System.Globalization.CultureInfo.InvariantCulture) + "s");
                sb.AppendLine("slowActions=" + _slowActions);
                File.WriteAllText(Path.Combine(Dir, "status.txt"), sb.ToString());

                var labels = new System.Text.StringBuilder();
                foreach (var it in _snap.Items) labels.AppendLine(it.Label + " | " + it.Path);
                File.WriteAllText(Path.Combine(Dir, "current_buttons.txt"), labels.ToString());

                var txt = new System.Text.StringBuilder();
                foreach (var t in _texts) txt.AppendLine(t.Text + " | " + t.Path);
                File.WriteAllText(Path.Combine(Dir, "current_texts.txt"), txt.ToString());

                // 原始文字单独留一份：排查 textmap 时对照用
                var raw = new System.Text.StringBuilder();
                foreach (var t in _texts) raw.AppendLine((t.RawText ?? t.Text) + " | " + t.Path);
                File.WriteAllText(Path.Combine(Dir, "current_texts_raw.txt"), raw.ToString());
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
                if (_cfg != null)
                {
                    // 配置器切了「文本版本」：立即重建归一化表
                    try { TextMap.SetProfile(_cfg.textProfile); } catch (Exception) { }
                }
                if (_cfg != null && _cfg.Active() != null)
                    _loopCount = _cfg.Active().ParamInt("loops", 0);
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

        // 当前副本 id（config.json 的 activeDungeon），用于规则/流程分流
        internal string ActiveDungeonId()
        {
            var d = _cfg != null ? _cfg.Active() : null;
            return d != null ? (d.id ?? "") : "";
        }

        // 当前副本的字符串参数（例如 loops_mode = 固定次数 / 目标完成）
        internal string CfgParam(string key)
        {
            var d = _cfg != null ? _cfg.Active() : null;
            return d != null ? d.ParamStr(key, "") : "";
        }

        // 决策轨迹：BepInEx 日志会被下次启动覆盖，关键判断单独落一份 dist/maze.log
        internal void Trace(string msg)
        {
            try
            {
                File.AppendAllText(Path.Combine(Dir, "maze.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] " + (msg ?? "") + "\n",
                    new UTF8Encoding(false));
            }
            catch (Exception) { }
        }

        // 当前副本是否配置了商店（只有迷宫调装商店有）
        internal bool HasShopConfig()
        {
            var d = _cfg != null ? _cfg.Active() : null;
            return d != null && d.shop != null;
        }

        // 是否开启「自动过剧情」（剧情有选项，默认关闭）
        internal bool StoryAutoEnabled()
        {
            var d = _cfg != null ? _cfg.Active() : null;
            return d != null && d.storyAuto;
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
                if (p.Contains("SimulateStageSelection")) return "模拟战斗准备";
                if (p.Contains("GameUi/Simulate")) return "模拟战斗";
                if (p.Contains("MainQuest")) return "主线关卡";
                if (p.Contains("MemoryOrganization")) return "编队";
                if (p.Contains("GameUi/Scenario")) return "剧情";
                if (p.Contains("Battle Component")) return p.Contains("Result Navigation") ? "战斗结算" : "战斗中";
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
            if (!paused && HasShopConfig() && _lua != null && _lua.HasShop)
            {
                if (!_shopHandled)
                {
                    _shopHandled = true;
                    AutoFarmPlugin.Log2?.LogInfo("shop detected, lua shop starts");
                    ClearDoneItems();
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
            new System.Text.RegularExpressions.Regex(@"(?:区域|區域|エリア|Area)\s*(\d+)",
                System.Text.RegularExpressions.RegexOptions.IgnoreCase);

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
                if (int.TryParse(s, out var v2) && v2 >= 1) return v2;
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
        internal void InvalidateArea() { _areaVerified = false; }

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
        bool _relicsDumped;

        // 稀有度字典 → "R:名字 / Sr:名字"
        static string DictToText(Il2CppSystem.Collections.Generic.IDictionary<Assets.Api.Client.RelicRarities, string> d)
        {
            if (d == null) return "";
            var parts = new List<string>();
            try
            {
                foreach (Assets.Api.Client.RelicRarities r in Enum.GetValues(typeof(Assets.Api.Client.RelicRarities)))
                {
                    string v = null;
                    try { v = d[r]; } catch (Exception) { continue; }
                    if (!string.IsNullOrEmpty(v)) parts.Add(r + ":" + v);
                }
            }
            catch (Exception e) { return "<" + e.GetType().Name + ">"; }
            return string.Join(" / ", parts.ToArray());
        }

        bool _listed;

        // 强类型导出：直接遍历 MazeRelicMasterMemoryTable
        internal void DumpRelicList()
        {
            var sb = new StringBuilder();
            try
            {
                var db = Assets.Api.MemoryDB.MemoryDB.Instance;
                if (db == null) { sb.AppendLine("MemoryDB.Instance null"); }
                else
                {
                    var table = db.MazeRelicsMaster;
                    if (table == null) sb.AppendLine("MazeRelicsMaster null");
                    else
                    {
                        int count = table.Count;
                        sb.AppendLine("count=" + count);
                        if (count <= 0) return;      // 主数据还没加载完，下帧再试

                        var items = table.Items;     // IList<MazeRelicMaster>
                        for (int i = 0; i < items.Count; i++)
                        {
                            var r = items[i];
                            if (r == null) continue;
                            sb.Append((long)r.Id).Append('\t')
                              .Append(r.Rarity).Append('\t')
                              .Append(r.MaxRarity).Append('\t')
                              .Append(DictToText(r.Names)).Append('\t')
                              .Append(DictToText(r.Descriptions)).Append('\n');
                        }
                    }
                }
            }
            catch (Exception e) { sb.AppendLine("error: " + e); }
            try
            {
                File.WriteAllText(Path.Combine(Dir, "relics_list.txt"), sb.ToString());
                File.Delete(Path.Combine(Dir, "list.txt"));
            }
            catch { }
            AutoFarmPlugin.Log2?.LogInfo("relic list written");
        }
        bool _probed;

        // 遗物三选一：把每张卡的 masterId 带出来。
        // 日文/汉化版名字会变，但 MazeRelicMaster.Id 不变，Lua 用 ID 查评分最稳。
        internal string RelicCardsDump()
        {
            var sb = new StringBuilder();
            try
            {
                var db = Assets.Api.MemoryDB.MemoryDB.Instance;
                var byAsset = new Dictionary<string, long>(StringComparer.Ordinal);
                var byName = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
                var validIds = new HashSet<long>();
                void AddNameValue(object obj, long id)
                {
                    if (obj == null) return;
                    try
                    {
                        if (obj is string s)
                        {
                            if (!string.IsNullOrEmpty(s)) byName[s.Trim()] = id;
                            return;
                        }
                        var vp = obj.GetType().GetProperty("Value");
                        if (vp != null)
                        {
                            var v = vp.GetValue(obj) as string;
                            if (!string.IsNullOrEmpty(v)) byName[v.Trim()] = id;
                        }
                    }
                    catch (Exception) { }
                }
                void AddNames(object namesObj, long id)
                {
                    if (namesObj == null) return;
                    try
                    {
                        // Il2Cpp 字典通常不实现 System.Collections.IDictionary；
                        // 优先走 Values.GetEnumerator()，再退回 GetEnumerator()。
                        var valuesProp = namesObj.GetType().GetProperty("Values");
                        var values = valuesProp != null ? valuesProp.GetValue(namesObj) : null;
                        var enumObj = values != null
                            ? values.GetType().GetMethod("GetEnumerator")?.Invoke(values, null)
                            : namesObj.GetType().GetMethod("GetEnumerator")?.Invoke(namesObj, null);
                        var en = enumObj as System.Collections.IEnumerator;
                        if (en != null)
                        {
                            while (en.MoveNext()) AddNameValue(en.Current, id);
                            return;
                        }
                        if (namesObj is System.Collections.IEnumerable seq)
                        {
                            foreach (var item in seq) AddNameValue(item, id);
                            return;
                        }
                        // 最后直接按稀有度索引
                        var itemProp = namesObj.GetType().GetProperty("Item");
                        if (itemProp != null)
                        {
                            foreach (Assets.Api.Client.RelicRarities r in Enum.GetValues(typeof(Assets.Api.Client.RelicRarities)))
                            {
                                try
                                {
                                    var v = itemProp.GetValue(namesObj, new object[] { r }) as string;
                                    if (!string.IsNullOrEmpty(v)) byName[v.Trim()] = id;
                                }
                                catch (Exception) { }
                            }
                        }
                    }
                    catch (Exception) { }
                }
                if (db != null && db.MazeRelicsMaster != null)
                {
                    var items = db.MazeRelicsMaster.Items;
                    for (int i = 0; i < items.Count; i++)
                    {
                        var m = items[i];
                        if (m == null) continue;
                        try
                        {
                            validIds.Add(m.Id);
                            var ids = m.AssetIds;
                            if (ids != null)
                            {
                                foreach (Assets.Api.Client.RelicRarities r in Enum.GetValues(typeof(Assets.Api.Client.RelicRarities)))
                                {
                                    if (!ids.ContainsKey(r)) continue;
                                    var a = ids[r];
                                    if (!string.IsNullOrEmpty(a)) byAsset[a] = m.Id;
                                }
                            }
                            // 资源键在部分语言/版本下会变；用 MasterData 的 Names 字典兜底。
                            var np = m.GetType().GetProperty("Names");
                            var namesObj = np != null ? np.GetValue(m) : null;
                            AddNames(namesObj, m.Id);
                        }
                        catch (Exception) { }
                    }
                }

                var cards = UnityEngine.Object.FindObjectsOfType<Assets.GameUi.Maze.RelicSelection.Card.RelicCardComponent>();
                if (cards == null) return "";
                var list = new List<Assets.GameUi.Maze.RelicSelection.Card.RelicCardComponent>();
                foreach (var c in cards) if (c != null) list.Add(c);
                list.Sort((a, b) => string.CompareOrdinal(UiScan.PathOf(a.transform), UiScan.PathOf(b.transform)));
                AutoFarmPlugin.Log2?.LogInfo("relic dump: names=" + byName.Count + " assets=" + byAsset.Count + " cards=" + list.Count);

                foreach (var c in list)
                {
                    long mid = 0;
                    string asset = "";
                    try
                    {
                        var icon = c.icon;
                        if (icon != null && icon.iconArgs != null && icon.iconArgs.MainArgs != null
                            && icon.iconArgs.MainArgs.RelicArgs != null)
                            asset = icon.iconArgs.MainArgs.RelicArgs.AssetId ?? "";
                    }
                    catch (Exception) { }
                    if (!string.IsNullOrEmpty(asset)) byAsset.TryGetValue(asset, out mid);
                    // 兜底：有些版本的 AssetId 是 relic_1001 / 1001_R 这类带数字的 key
                    if (mid == 0 && !string.IsNullOrEmpty(asset))
                    {
                        var mm = System.Text.RegularExpressions.Regex.Match(asset, @"(\d{3,})");
                        if (mm.Success && long.TryParse(mm.Groups[1].Value, out var num) && validIds.Contains(num))
                            mid = num;
                    }
                    // 再兜底：RelicCardComponent.icon.Id 有时就是 masterId
                    if (mid == 0)
                    {
                        try
                        {
                            var icon = c.icon;
                            if (icon != null && validIds.Contains(icon.Id)) mid = icon.Id;
                        }
                        catch (Exception) { }
                    }

                    string name = "";
                    string detail = "";
                    try { if (c.headText != null) name = c.headText.text ?? ""; } catch (Exception) { }
                    try { if (c.detailText != null) detail = c.detailText.text ?? ""; } catch (Exception) { }
                    name = (name ?? "").Replace("\t", " ").Replace("\n", " ").Replace("\r", " ").Trim();
                    detail = (detail ?? "").Replace("\t", " ").Replace("\n", " ").Replace("\r", " ").Trim();

                    // 最后兜底：按 MasterData 名字反查（英文/繁中/日文都可命中）
                    if (mid == 0 && name.Length > 0) byName.TryGetValue(name, out mid);

                    sb.Append(c.OptionId).Append('\t')
                      .Append(mid).Append('\t')
                      .Append(asset).Append('\t')
                      .Append(name).Append('\t')
                      .Append(detail).Append('\t')
                      .Append(UiScan.PathOf(c.transform)).Append('\n');
                }
            }
            catch (Exception e) { sb.AppendLine("error: " + e.Message); }
            return sb.ToString();
        }

        // 迷宫内商店：按遗物图标 AssetId 反查 MazeRelicMaster.Id。
        // UI 名字会随语言/汉化变，Lua 侧用 slot -> mid 查评分/标签。
        internal string ShopRelicsDump()
        {
            var sb = new StringBuilder();
            try
            {
                var db = Assets.Api.MemoryDB.MemoryDB.Instance;
                var byAsset = new Dictionary<string, long>(StringComparer.Ordinal);
                var validIds = new HashSet<long>();
                if (db != null && db.MazeRelicsMaster != null)
                {
                    var items = db.MazeRelicsMaster.Items;
                    for (int i = 0; i < items.Count; i++)
                    {
                        var m = items[i];
                        if (m == null) continue;
                        try
                        {
                            validIds.Add(m.Id);
                            var ids = m.AssetIds;
                            if (ids == null) continue;
                            foreach (Assets.Api.Client.RelicRarities r in Enum.GetValues(typeof(Assets.Api.Client.RelicRarities)))
                            {
                                if (!ids.ContainsKey(r)) continue;
                                var a = ids[r];
                                if (!string.IsNullOrEmpty(a)) byAsset[a] = m.Id;
                            }
                        }
                        catch (Exception) { }
                    }
                }

                var icons = UnityEngine.Object.FindObjectsOfType<Assets.GameUi.Icon.IconBase>();
                if (icons == null) return "";
                foreach (var icon in icons)
                {
                    if (icon == null) continue;
                    string path = UiScan.PathOf(icon.transform);
                    if (!path.Contains("GameUi/Maze/MazeShop") || !path.Contains("RelicContainer")) continue;
                    var slotMatch = System.Text.RegularExpressions.Regex.Match(path, @"/ScrollView Variant/Content/(\d+)/");
                    if (!slotMatch.Success) continue;
                    int slot = int.Parse(slotMatch.Groups[1].Value);

                    long mid = 0;
                    string asset = "";
                    try
                    {
                        if (icon.iconArgs != null && icon.iconArgs.MainArgs != null
                            && icon.iconArgs.MainArgs.RelicArgs != null)
                            asset = icon.iconArgs.MainArgs.RelicArgs.AssetId ?? "";
                    }
                    catch (Exception) { }
                    if (!string.IsNullOrEmpty(asset)) byAsset.TryGetValue(asset, out mid);
                    if (mid == 0 && !string.IsNullOrEmpty(asset))
                    {
                        var mm = System.Text.RegularExpressions.Regex.Match(asset, @"(\d{3,})\s*$");
                        if (mm.Success && long.TryParse(mm.Groups[1].Value, out var num) && validIds.Contains(num))
                            mid = num;
                    }
                    if (mid == 0)
                    {
                        try { if (validIds.Contains(icon.Id)) mid = icon.Id; } catch (Exception) { }
                    }
                    sb.Append(slot).Append('\t').Append(mid).Append('\n');
                }
            }
            catch (Exception e) { sb.AppendLine("error: " + e.Message); }
            return sb.ToString();
        }

        internal void ProbeRelicTable()        {
            if (_probed) return;
            _probed = true;
            var sb = new StringBuilder();
            try
            {
                Type dbType = null;
                foreach (var asm in AppDomain.CurrentDomain.GetAssemblies())
                {
                    try { dbType = asm.GetType("Assets.Api.MemoryDB.MemoryDB"); } catch { }
                    if (dbType != null) break;
                }
                if (dbType == null) { sb.AppendLine("MemoryDB not found"); }
                else
                {
                    var instProp = dbType.GetProperty("Instance", System.Reflection.BindingFlags.Static |
                                                                  System.Reflection.BindingFlags.Public |
                                                                  System.Reflection.BindingFlags.NonPublic);
                    object db = instProp != null ? instProp.GetValue(null) : null;
                    sb.AppendLine("MemoryDB instance: " + (db == null ? "null" : db.GetType().FullName));

                    var tProp = dbType.GetProperty("MazeRelicsMaster");
                    object table = db != null && tProp != null ? tProp.GetValue(db) : null;
                    sb.AppendLine("MazeRelicsMaster: " + (table == null ? "null" : table.GetType().FullName));

                    if (table != null)
                    {
                        var tt = table.GetType();
                        sb.AppendLine("-- fields --");
                        foreach (var f in tt.GetFields(System.Reflection.BindingFlags.Instance |
                                                       System.Reflection.BindingFlags.Public |
                                                       System.Reflection.BindingFlags.NonPublic))
                        {
                            object v = null;
                            try { v = f.GetValue(table); } catch { }
                            sb.AppendLine("  " + f.Name + " : " + f.FieldType.Name + " = "
                                          + (v == null ? "null" : v.GetType().Name));
                        }
                        sb.AppendLine("-- properties --");
                        foreach (var pr in tt.GetProperties(System.Reflection.BindingFlags.Instance |
                                                            System.Reflection.BindingFlags.Public |
                                                            System.Reflection.BindingFlags.NonPublic))
                            sb.AppendLine("  " + pr.Name + " : " + pr.PropertyType.Name);
                    }
                }
            }
            catch (Exception e) { sb.AppendLine("error: " + e); }
            try { File.WriteAllText(Path.Combine(Dir, "relics_table.txt"), sb.ToString()); } catch { }
            AutoFarmPlugin.Log2?.LogInfo("relic table probe written");
        }
        // 尝试从 MemoryDB 里把所有遗物导出来（探测用：先看能不能拿到表）
        internal void DumpAllRelics()
        {
            if (_relicsDumped) return;
            _relicsDumped = true;
            var sb = new StringBuilder();
            try
            {
                sb.AppendLine("=== relic master dump " + DateTime.Now.ToString("HH:mm:ss") + " ===");
                Type dbType = null;
                foreach (var asm in AppDomain.CurrentDomain.GetAssemblies())
                {
                    try { dbType = asm.GetType("Assets.Api.MemoryDB.MemoryDB"); } catch { }
                    if (dbType != null) { sb.AppendLine("MemoryDB type: " + asm.GetName().Name); break; }
                }
                if (dbType == null) { sb.AppendLine("MemoryDB type NOT FOUND"); }
                else
                {
                    sb.AppendLine("-- static members --");
                    foreach (var m in dbType.GetMembers(System.Reflection.BindingFlags.Static |
                                                        System.Reflection.BindingFlags.Public |
                                                        System.Reflection.BindingFlags.NonPublic))
                        sb.AppendLine("  " + m.MemberType + " " + m.Name);

                    sb.AppendLine("-- instance properties (MazeRelic...) --");
                    foreach (var pr in dbType.GetProperties(System.Reflection.BindingFlags.Instance |
                                                            System.Reflection.BindingFlags.Public |
                                                            System.Reflection.BindingFlags.NonPublic))
                    {
                        if (pr.Name.IndexOf("Relic", StringComparison.OrdinalIgnoreCase) >= 0)
                            sb.AppendLine("  " + pr.Name + " : " + pr.PropertyType.FullName);
                    }
                }
            }
            catch (Exception e) { sb.AppendLine("error: " + e.Message); }
            try { File.WriteAllText(Path.Combine(Dir, "relics_dump.txt"), sb.ToString()); } catch { }
            AutoFarmPlugin.Log2?.LogInfo("relic dump written");
        }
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
        // ---- 本次商店已完成的商品（避免重复检查/重复购买）----
        readonly HashSet<string> _doneItems = new HashSet<string>();

        internal bool IsItemDone(string name) { return _doneItems.Contains(name); }
        internal void MarkItemDone(string name) { if (!string.IsNullOrEmpty(name)) _doneItems.Add(name); }
        internal void ClearDoneItems() { _doneItems.Clear(); }
        // ---- 通知（不停止自动化，只提醒用户）----
        public string NoticeText = "";
        public string NoticeAt = "";

        public string HintText = "";

        // 轻提示：只显示在状态栏，不弹窗
        internal void Hint(string msg)
        {
            try
            {
                HintText = msg;
                AutoFarmPlugin.Log2?.LogInfo("HINT: " + msg);
            }
            catch (Exception) { }
        }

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
        float _nextDefeatScan;

        // 战斗结算的 VICTORY/DEFEAT 是图片（txt_result_defeat.png / bg_result_defeat.jpg），
        // 文本扫描抓不到，所以结算页额外扫一次 Image/RawImage 的 sprite 名。
        static bool NameLooksDefeat(string n)
        {
            if (string.IsNullOrEmpty(n)) return false;
            n = n.ToLowerInvariant();
            if (n.StartsWith("defeated")) return false;   // DefeatedCount 之类不是结算标题
            return n.StartsWith("defeat") || n.Contains("result_defeat") || n.Contains("defeat_text");
        }

        static bool NameLooksVictory(string n)
        {
            if (string.IsNullOrEmpty(n)) return false;
            n = n.ToLowerInvariant();
            return n.StartsWith("victory") || n.Contains("result_victory") || n.Contains("result_win") || n.Contains("victory_text");
        }

        bool ResultLooksDefeat()
        {
            // 最可靠：直接读结算界面的 ResultBackground，比较当前背景/标题用的是
            // victory* 还是 defeat* 预设 sprite。
            try
            {
                var bgs = Resources.FindObjectsOfTypeAll<ResultBackground>();
                if (bgs != null)
                {
                    foreach (var bg in bgs)
                    {
                        try
                        {
                            if (bg == null || !bg.gameObject.activeInHierarchy) continue;

                            var curBg = bg.background;
                            if (curBg != null && curBg.enabled && curBg.gameObject.activeInHierarchy)
                            {
                                var sp = curBg.sprite;
                                if (sp != null && bg.defeatBackground != null && sp == bg.defeatBackground) return true;
                                if (sp != null && bg.victoryBackground != null && sp == bg.victoryBackground) return false;
                            }

                            var curLb = bg.label;
                            if (curLb != null && curLb.enabled && curLb.gameObject.activeInHierarchy)
                            {
                                var sp = curLb.sprite;
                                if (sp != null && bg.defeatLabel != null && sp == bg.defeatLabel) return true;
                                if (sp != null && bg.victoryLabel != null && sp == bg.victoryLabel) return false;
                            }
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }

            // 兜底：按 sprite 名找 defeat / victory
            bool defeat = false, victory = false;
            try
            {
                var imgs = Resources.FindObjectsOfTypeAll<Image>();
                if (imgs != null)
                {
                    foreach (var im in imgs)
                    {
                        try
                        {
                            if (im == null || !im.enabled || !im.gameObject.activeInHierarchy) continue;
                            if (im.color.a <= 0.01f) continue;
                            var sp = im.sprite;
                            var n = sp != null ? sp.name : "";
                            if (NameLooksDefeat(n) || NameLooksDefeat(im.gameObject.name)) defeat = true;
                            if (NameLooksVictory(n) || NameLooksVictory(im.gameObject.name)) victory = true;
                        }
                        catch (Exception) { }
                    }
                }
                var raws = Resources.FindObjectsOfTypeAll<RawImage>();
                if (raws != null)
                {
                    foreach (var ri in raws)
                    {
                        try
                        {
                            if (ri == null || !ri.enabled || !ri.gameObject.activeInHierarchy) continue;
                            if (ri.color.a <= 0.01f) continue;
                            var tx = ri.texture;
                            var n = tx != null ? tx.name : "";
                            if (NameLooksDefeat(n) || NameLooksDefeat(ri.gameObject.name)) defeat = true;
                            if (NameLooksVictory(n) || NameLooksVictory(ri.gameObject.name)) victory = true;
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }
            // 同时存在胜利图时按胜利处理，避免把预加载的失败背景误判
            return defeat && !victory;
        }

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
                    if (TextMap.IsDefeat(s))
                    {
                        defeat = true;
                        break;
                    }
                }

                // 结果图只在结算页扫，避免平时每帧遍历 Image
                var activeId = ActiveDungeonId();
                // 迷宫结算页会保留预加载的「战斗失败」文字；即使正常通关也可能扫到，
                // 是否失败由 Lua 按深度（depth/max）判定，这里不要把结算页残留文案当 DEFEAT。
                if (defeat && activeId == "maze")
                {
                    foreach (var t in _texts)
                    {
                        if (t.Path != null && t.Path.IndexOf("MazeSearchResult", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            defeat = false;
                            break;
                        }
                    }
                }
                if (!defeat && activeId == "battle" && AnyContains("Result Navigation"))
                {
                    float now = Time.unscaledTime;
                    if (now >= _nextDefeatScan)
                    {
                        _nextDefeatScan = now + 0.5f;
                        defeat = ResultLooksDefeat();
                    }
                }

                if (defeat && !_defeatSeen)
                {
                    _defeatSeen = true;
                    AutoFarmPlugin.Log2?.LogWarning("DEFEAT detected (dungeon=" + activeId + ")");
                    if (activeId == "maze")
                    {
                        // 迷宫：失败仍继续结算/购买
                        Notice("战斗失败（DEFEAT），将继续结算并照常购买");
                    }
                    else
                    {
                        // 战斗副本：直接暂停，等用户处理
                        try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), "battle_defeat @ " + DateTime.Now.ToString("HH:mm:ss")); } catch { }
                        Notice("战斗失败（DEFEAT），已自动暂停");
                    }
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
                // 界面变了说明有进展，清空卡住重试计数
                _stallCount = 0;
                _stallUntil = -1f;
                foreach (var r in _rules) r.DelaySince = -1f;
                if (_lua != null) _lua.OnScreen(name);
            }
            catch (Exception) { }
        }
        internal int LoopsDone() { return _loops; }
        internal int LoopsTarget() { return _loopCount; }
        internal bool ClubPrefetched() { return _clubPrefetched; }
        internal void MarkClubPrefetched() { _clubPrefetched = true; }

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

        // 直接触发按钮的 onClick（绕开 CanvasGroup/IsInteractable 的指针拦截）。
        // 事件结果页的「下一步」在父 CanvasGroup 不可交互时，指针点击只会播音效。
        internal bool ClickDirect(string sub)
        {
            var it = ShopScreen.Find(_snap, sub);
            if (it == null) return false;
            var state = UiScan.ClickState(it);
            try
            {
                AutoFarmPlugin.Log2?.LogInfo("direct click: " + it.Path + " | " + state);
                File.AppendAllText(Path.Combine(Dir, "actions.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] direct path=\"" + it.Path
                    + "\" " + state + "\n");
            }
            catch (Exception) { }
            return UiScan.InvokeDirect(it);
        }

        // ============ 通用读取：导出给 Lua 做决策 ============

        internal double Clock() { return Time.unscaledTime; }

        // 读某个 Image 的填充量（血条/能量条/进度条）。path 片段匹配，返回 -1 = 没找到
        internal float ImageFill(string sub)
        {
            try
            {
                var imgs = Resources.FindObjectsOfTypeAll<Image>();
                if (imgs != null)
                {
                    foreach (var im in imgs)
                    {
                        try
                        {
                            if (im == null || !im.gameObject.activeInHierarchy) continue;
                            var p = UiScan.PathOf(im.transform);
                            if (p.IndexOf(sub, StringComparison.Ordinal) < 0) continue;
                            return im.fillAmount;
                        }
                        catch (Exception) { }
                    }
                }
            }
            catch (Exception) { }
            return -1f;
        }

        // 剧情 SkipButton 的图标/状态采样：按钮不消失但 sprite 会变，
        // 用来判断当前是 skip off 还是 on，避免规则反复点同一个按钮。
        internal string StorySkipState()
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("auto=" + (StoryAutoEnabled() ? "True" : "False"));
                var imgs = Resources.FindObjectsOfTypeAll<Image>();
                if (imgs != null)
                {
                    foreach (var im in imgs)
                    {
                        try
                        {
                            if (im == null || !im.gameObject.activeInHierarchy) continue;
                            var p = UiScan.PathOf(im.transform);
                            if (p.IndexOf("Scenario", StringComparison.Ordinal) < 0
                                || p.IndexOf("SkipButton", StringComparison.Ordinal) < 0) continue;
                            var sp = im.sprite;
                            sb.AppendLine(string.Format(
                                "img path={0} sprite={1} tex={2} color={3} enabled={4} type={5}",
                                p,
                                sp != null ? sp.name : "-",
                                sp != null && sp.texture != null ? sp.texture.name : "-",
                                im.color,
                                im.enabled,
                                im.type));
                        }
                        catch (Exception) { }
                    }
                }
                var btns = Resources.FindObjectsOfTypeAll<Button>();
                if (btns != null)
                {
                    foreach (var b in btns)
                    {
                        try
                        {
                            if (b == null || !b.gameObject.activeInHierarchy) continue;
                            var p = UiScan.PathOf(b.transform);
                            if (p.IndexOf("Scenario", StringComparison.Ordinal) < 0
                                || p.IndexOf("SkipButton", StringComparison.Ordinal) < 0) continue;
                            sb.AppendLine(string.Format(
                                "btn path={0} interactable={1} enabled={2}",
                                p, b.interactable, b.enabled));
                        }
                        catch (Exception) { }
                    }
                }
                return sb.Length > 0 ? sb.ToString() : "none";
            }
            catch (Exception e) { return "err: " + e.Message; }
        }

        internal string Capture(string tag)
        {
            try
            {
                var sb = new StringBuilder();
                sb.AppendLine("===== capture \"" + tag + "\" " + DateTime.Now.ToString("HH:mm:ss.fff")
                              + " screen=" + ScreenName(_snap) + " =====");
                sb.AppendLine("---- buttons (enabled | label | path | screenPos) ----");
                foreach (var it in _snap.Items)
                {
                    var p = UiScan.ScreenPointOf(it.Comp);
                    sb.AppendLine((it.Interactable ? "[x] " : "[ ] ") + (it.Label ?? "")
                                  + " | " + (it.Path ?? "") + " | " + (int)p.x + "," + (int)p.y);
                }
                sb.AppendLine("---- texts (text | path) ----");
                foreach (var t in _texts)
                    sb.AppendLine((t.Text ?? "") + " | " + (t.Path ?? ""));

                sb.AppendLine("---- images (fill | type | w x h | path) ----");
                int n = 0;
                try
                {
                    var imgs = Resources.FindObjectsOfTypeAll<Image>();
                    if (imgs != null)
                    {
                        foreach (var im in imgs)
                        {
                            try
                            {
                                if (im == null || !im.gameObject.activeInHierarchy) continue;
                                var p = UiScan.PathOf(im.transform);
                                bool interesting = im.type == Image.Type.Filled
                                    || p.IndexOf("Gauge", StringComparison.OrdinalIgnoreCase) >= 0
                                    || p.IndexOf("Hp", StringComparison.OrdinalIgnoreCase) >= 0
                                    || p.IndexOf("Bar", StringComparison.OrdinalIgnoreCase) >= 0
                                    || p.IndexOf("Progress", StringComparison.OrdinalIgnoreCase) >= 0;
                                if (!interesting) continue;
                                var rt = im.rectTransform;
                                sb.AppendLine(im.fillAmount.ToString("F3") + " | " + im.type + " | "
                                              + (rt != null ? (int)rt.rect.width + "x" + (int)rt.rect.height : "-")
                                              + " | " + p);
                                if (++n > 400) break;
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
                                if (sl == null || !sl.gameObject.activeInHierarchy) continue;
                                sb.AppendLine("slider " + sl.normalizedValue.ToString("F3")
                                              + " | " + UiScan.PathOf(sl.transform));
                            }
                            catch (Exception) { }
                        }
                    }
                }
                catch (Exception) { }

                var safe = new StringBuilder();
                foreach (var ch in tag) safe.Append(char.IsLetterOrDigit(ch) ? ch : '_');
                var name = "capture_" + safe + ".txt";
                File.WriteAllText(Path.Combine(Dir, name), sb.ToString());
                AutoFarmPlugin.Log2?.LogInfo("capture -> " + name + " (items=" + _snap.Items.Count
                                             + " texts=" + _texts.Count + " images=" + n + ")");
                return name;
            }
            catch (Exception e) { return "ERR:" + e.Message; }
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
                    float p;
                    if (_areaScrollPos < 0)
                    {
                        // 200 只是旧上限的初始猜测；目标 >200 时先到顶，下一轮用真实顶部算。
                        p = (want > 200) ? 1f : 1f - (200f - want) / 199f;
                    }
                    else p = _areaScrollPos;
                    int maxA = rows[0].Area;
                    int minA = rows[rows.Count - 1].Area;
                    if (want > 200 && p >= 0.999f)
                    {
                        if (maxA < want)
                        {
                            AutoFarmPlugin.Log2?.LogWarning("area target " + want + " above list max " + maxA + "; pause");
                            try { File.WriteAllText(Path.Combine(Dir, "pause.txt"), "area target above max " + want + ">" + maxA); } catch { }
                            _areaVerified = true;
                            return;
                        }
                        // 已到顶：用真实最大层级计算一次精确位置，之后仍走 min/max 微调
                        p = 1f - (maxA - want) / Mathf.Max(1f, maxA - 1f);
                    }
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
                sb.AppendLine("lastLatency=" + _lastLatency.ToString("F2", System.Globalization.CultureInfo.InvariantCulture) + "s");
                sb.AppendLine("slowActions=" + _slowActions);
                File.WriteAllText(Path.Combine(Dir, "status.txt"), sb.ToString());
                File.WriteAllText(Path.Combine(Dir, "status.json"),
                    "{\n  \"running\": false,\n  \"armed\": " + (File.Exists(Path.Combine(Dir, "armed.txt")) ? "true" : "false") +
                    ",\n  \"paused\": " + (File.Exists(Path.Combine(Dir, "pause.txt")) ? "true" : "false") +
                    ",\n  \"screen\": \"-\",\n  \"loop\": " + _loops + ",\n  \"loops\": " + _loopCount +
                    ",\n  \"ore\": -1,\n  \"lastAction\": \"idle\",\n  \"lastLatency\": "
                    + _lastLatency.ToString("F2", System.Globalization.CultureInfo.InvariantCulture)
                    + ",\n  \"slowActions\": " + _slowActions + ",\n  \"itemMeta\": {},\n  \"dailyRemaining\": {}" +
                    ",\n  \"dailyRaw\": \"\",\n  \"stop\": \"" + Esc(StopReason) + "\",\n  \"stopAt\": \"" + StopAt +
                    "\",\n  \"notice\": \"" + Esc(NoticeText) + "\",\n  \"noticeAt\": \"" + NoticeAt +
                    "\",\n  \"hint\": \"" + Esc(HintText) + "\"\n}\n");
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
                sb.Append("  \"lastLatency\": ").Append(_lastLatency.ToString("F2", System.Globalization.CultureInfo.InvariantCulture)).Append(",\n");
                sb.Append("  \"slowActions\": ").Append(_slowActions).Append(",\n");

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
                sb.Append("  \"noticeAt\": \"").Append(NoticeAt).Append("\",\n");
                sb.Append("  \"hint\": \"").Append(Esc(HintText)).Append("\"\n");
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

















































