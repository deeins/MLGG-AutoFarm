using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace MLGG.AutoFarm
{
    /// <summary>
    /// 调装商店购买执行器。
    /// 流程：大类 → 子类 → 商品（按优先级），每次动作后等界面变化，而不是固定 sleep。
    /// </summary>
    public class ShopExecutor
    {
        readonly string _dir;
        CfgRoot _cfg;
        CfgDungeon _dun;

        public bool Running { get; private set; }
        public string LastLog { get; private set; } = "";

        // 进度
        int _catI, _subI, _itemI;
        string _phase = "idle";
        float _waitUntil;
        int _rowTries;
        float _rowRetryAt;
        string _waitSig;
        int _actions;

        // 当前子类上下文
        string _variant = "";
        List<ShopRow> _rows = new List<ShopRow>();
        List<CfgItem> _plan = new List<CfgItem>();
        int _itemNeed;          // 本商品还差几级
        bool _itemMax;
        int _itemIndex;

        public ShopExecutor(string dir) { _dir = dir; }

        public void Stop(string reason)
        {
            if (Running) Log("stop: " + reason);
            Running = false;
            _phase = "idle";
        }

        public void Start(CfgRoot cfg, CfgDungeon dun)
        {
            _cfg = cfg;
            _dun = dun;
            if (_cfg == null || _dun == null || _dun.shop == null || _dun.shop.categoryOrder == null)
                return;
            _catI = 0; _subI = 0; _itemI = 0; _actions = 0;
            _phase = "select_cat";
            Running = true;
            Log("start, order=" + string.Join(">", _dun.shop.categoryOrder.ToArray()));
        }

        static string Variant(string cat)
        {
            switch (cat)
            {
                case "daily": return "Daily";
                case "equipment": return "TypeEquipment";
                case "artifact": return "Artifact";
                case "mining": return "Activity";
            }
            return "";
        }

        static string TabName(string cat)
        {
            switch (cat)
            {
                case "daily": return "Tab Variant Daily";
                case "equipment": return "Tab Variant Equipement";   // 游戏内确实拼错了
                case "artifact": return "Tab Variant Artifact";
                case "mining": return "Tab Variant Activity";
            }
            return "";
        }

        List<CfgSub> Subs(string cat)
        {
            var s = _dun.shop;
            if (cat == "daily") return s.daily != null ? s.daily.subcategories : null;
            if (cat == "equipment") return s.equipment;
            if (cat == "artifact") return s.artifact;
            return null;
        }

        void Log(string msg)
        {
            LastLog = msg;
            try
            {
                File.AppendAllText(Path.Combine(_dir, "shop_exec.log"),
                    "[" + DateTime.Now.ToString("HH:mm:ss.fff") + "] " + msg + "\n");
            }
            catch { }
        }

        void WaitForChange(UiSnapshot snap, string nextPhase, float timeout = 2.0f, float now = 0f)
        {
            _waitSig = snap.Signature();
            _waitUntil = now + timeout;
            _phase = nextPhase;
        }

        bool ChangeDone(UiSnapshot snap, float now)
        {
            if (now >= _waitUntil) return true;
            return snap.Signature() != _waitSig;
        }

        /// <summary>每帧调用；snap 是当前界面快照。</summary>
        public void Tick(UiSnapshot snap, float now)
        {
            if (!Running) return;
            if (_actions > 200) { Stop("too many actions"); return; }

            try { Step(snap, now); }
            catch (Exception e) { Log("error: " + e); Stop("exception"); }
        }

        void Step(UiSnapshot snap, float now)
        {
            var shop = _dun.shop;

            if (_phase == "select_cat")
            {
                if (_catI >= shop.categoryOrder.Count) { Finish("all categories done"); return; }
                var cat = shop.categoryOrder[_catI];
                if (shop.disabledCategories != null && shop.disabledCategories.Contains(cat)) { _catI++; return; }
                _variant = Variant(cat);
                if (_variant.Length == 0) { _catI++; return; }

                var tab = ShopScreen.Find(snap, TabName(cat));
                if (tab == null) { Log("tab not found: " + cat); _catI++; return; }
                UiScan.Invoke(tab);
                _actions++;
                Log("select category " + cat);
                WaitForChange(snap, "after_cat", 2.5f, now);
                return;
            }

            if (_phase == "after_cat")
            {
                if (!ChangeDone(snap, now)) return;
                _subI = 0;
                _phase = "select_sub";
                return;
            }

            if (_phase == "select_sub")
            {
                var subs = Subs(shop.categoryOrder[_catI]);
                if (subs != null && _subI < subs.Count)
                {
                    if (!subs[_subI].enabled) { _subI++; return; }
                    var subBtn = ShopScreen.Find(snap, "CategoryButton ScrollView/Content/" + _subI);
                    if (subBtn != null)
                    {
                        UiScan.Invoke(subBtn);
                        _actions++;
                        Log("select sub " + _subI + " " + subs[_subI].name);
                        WaitForChange(snap, "read_rows", 2.0f, now);
                        return;
                    }
                    Log("sub button missing " + _subI);
                }
                _phase = "read_rows";
                return;
            }

            if (_phase == "wait_rows")
            {
                if (now < _rowRetryAt) return;
                _phase = "read_rows";
                return;
            }

            if (_phase == "read_rows")
            {
                _rows = ShopScreen.Rows(snap, _variant);
                if (_rows.Count == 0 && _rowTries < 6)
                {
                    _rowTries++;
                    Log("rows=0, retry " + _rowTries);
                    _rowRetryAt = now + 0.5f;
                    _phase = "wait_rows";
                    return;
                }
                _rowTries = 0;
                Log("rows=" + _rows.Count + " " + DescribeRows());
                _itemI = 0;
                AdvanceItem();
                return;
            }

            if (_phase == "next_item")
            {
                if (_plan.Count == 0) BuildPlan();
                if (_itemI >= _plan.Count)
                {
                    _plan.Clear();
                    _itemI = 0;
                    _phase = "next_sub";
                    return;
                }
                _phase = "prepare_item";
                return;
            }

            if (_phase == "prepare_item")
            {
                // _plan[_itemI] 是当前商品配置；找到对应行
                var cfgItem = _plan[_itemI];
                if (!cfgItem.enabled) { AdvanceItem(); return; }
                var row = FindRow(cfgItem.name);
                if (row == null) { Log("row not found: " + cfgItem.name); AdvanceItem(); return; }

                bool daily = shop.categoryOrder[_catI] == "daily";
                if (daily)
                {
                    int remain;
                    int used, limit;
                    remain = ShopScreen.DailyRemaining(snap, out used, out limit);
                    int want = Allocate(cfgItem, remain);
                    if (want <= 0) { Log("daily skip " + cfgItem.name); AdvanceItem(); return; }
                    Log("daily buy " + cfgItem.name + " x" + want + " (剩余" + remain + ")");
                    _itemNeed = want;
                }
                else
                {
                    int target = cfgItem.maxLevel ? row.Cap : cfgItem.targetLevel;
                    if (target <= 0) target = row.Cap;
                    int need = target - row.Level;
                    if (row.Maxed || need <= 0) { Log("done already " + cfgItem.name + " Lv" + row.Level); AdvanceItem(); return; }
                    _itemNeed = need;
                    _itemMax = cfgItem.maxLevel;
                    Log("leveled " + cfgItem.name + " Lv" + row.Level + "→" + target + " need=" + need);
                }

                _phase = "do_buy";
                return;
            }

            if (_phase == "do_buy")
            {
                if (_itemNeed <= 0) { AdvanceItem(); return; }

                var row = FindRow(_plan[_itemI].name);
                if (row == null || row.Buy == null) { Log("no buy button: " + _plan[_itemI].name); AdvanceItem(); return; }

                bool daily = shop.categoryOrder[_catI] == "daily";
                int mode = daily ? 1 : (_itemMax ? 99 : (_itemNeed >= 10 ? 10 : 1));

                if (!EnsureMultiplier(snap, mode, now)) return;   // 需要切换倍率，等下次 Tick

                UiScan.Invoke(row.Buy);
                _actions++;
                Log("buy " + row.Name + " mode=" + mode);

                int before = row.LevelOrZero;
                _pendingName = row.Name;
                _pendingLevel = before;
                WaitForChange(snap, "after_buy", 1.5f, now);
                return;
            }

            if (_phase == "after_buy")
            {
                if (!ChangeDone(snap, now)) return;
                _rows = ShopScreen.Rows(snap, _variant);
                var row = FindRow(_pendingName);
                bool daily = shop.categoryOrder[_catI] == "daily";

                if (daily)
                {
                    _itemNeed--;
                    _phase = _itemNeed > 0 ? "do_buy" : "next_item";
                    return;
                }

                int nowLevel = row == null ? -1 : row.LevelOrZero;
                if (nowLevel > _pendingLevel)
                {
                    _itemNeed -= Math.Max(1, nowLevel - _pendingLevel);
                    Log("level " + _pendingLevel + "→" + nowLevel + " left=" + _itemNeed);
                    _phase = _itemNeed > 0 ? "do_buy" : "next_item";
                }
                else
                {
                    Log("no progress (money out?) stop item");
                    AdvanceItem();
                }
                return;
            }

            if (_phase == "next_sub")
            {
                var subs = Subs(shop.categoryOrder[_catI]);
                _subI++;
                if (subs != null && _subI < subs.Count) { _phase = "select_sub"; return; }
                _catI++;
                _phase = "select_cat";
                return;
            }

            if (_phase == "done") return;
        }

        // 当前正在等结果的商品
        string _pendingName = "";
        int _pendingLevel = -1;

        void BuildPlan()
        {
            var subs = Subs(_dun.shop.categoryOrder[_catI]);
            if (subs != null && _subI < subs.Count)
                _plan.AddRange(subs[_subI].items);
            else if (_dun.shop.categoryOrder[_catI] == "mining")
                _plan.AddRange(_dun.shop.mining);
        }

        void AdvanceItem()
        {
            _itemI++;
            _phase = "next_item";
        }

        ShopRow FindRow(string name)
        {
            foreach (var r in _rows)
                if (string.Equals(r.Name, name, StringComparison.Ordinal)) return r;
            return null;
        }

        int Allocate(CfgItem item, int remain)
        {
            if (remain <= 0) return 0;
            if (!item.enabled || item.percent <= 0) return 0;
            int total = 0;
            foreach (var it in _plan) if (it.enabled) total += it.percent;
            if (total <= 0) return 0;
            return Math.Max(0, remain * item.percent / total);
        }

        bool EnsureMultiplier(UiSnapshot snap, int mode, float now)
        {
            var cur = ShopScreen.Multiplier(snap);
            bool ok;
            if (mode == 1) ok = cur == "×1" || cur == "x1";
            else if (mode == 10) ok = cur == "×10" || cur == "x10";
            else ok = cur.Length > 0 && !cur.Contains("1") && !cur.Contains("10");
            if (ok) return true;

            if (now < _multClickAt) return false;
            var sw = ShopScreen.Find(snap, "MagnificationSwitchButtonContainer/Button Variant Switch");
            if (sw == null) { Log("multiplier switch not found"); return true; }
            UiScan.Invoke(sw);
            _actions++;
            _multClickAt = now + 0.6f;
            Log("switch multiplier, current=" + cur + " want=" + mode);
            return false;
        }

        float _multClickAt;

        string DescribeRows()
        {
            var sb = new StringBuilder();
            foreach (var r in _rows) sb.Append(r.Name).Append("(").Append(r.Detail).Append("); ");
            return sb.ToString();
        }

        void Finish(string why)
        {
            Log("finish: " + why);
            Running = false;
            _phase = "done";
        }
    }
}




