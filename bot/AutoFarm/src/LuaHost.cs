using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using MoonSharp.Interpreter;

namespace MLGG.AutoFarm
{
    /// <summary>
    /// 热更脚本宿主：读取 dist/logic.lua，文件一变就重载。
    /// 脚本入口：function run() ... end，内部可以调用 wait(秒) 让出主线程。
    /// </summary>
    public class LuaHost
    {
        readonly AutoFarmRunner _r;
        readonly string _path;
        Script _script;
        MoonSharp.Interpreter.Coroutine _co;
        DateTime _mtime;
        float _waitUntil = -1f;

        public bool Active => _co != null && _co.State != CoroutineState.Dead;

        public LuaHost(AutoFarmRunner runner, string dir)
        {
            _r = runner;
            _path = Path.Combine(dir, "logic.lua");
        }

        public void ForceRestart()
        {
            _mtime = DateTime.MinValue;
            _co = null;
            ReloadIfChanged();
        }

        public void ReloadIfChanged()
        {
            try
            {
                if (!File.Exists(_path)) return;
                var wt = File.GetLastWriteTimeUtc(_path);
                if (wt == _mtime) return;
                _mtime = wt;
                Start();
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("lua reload: " + e.Message); }
        }

        void Start()
        {
            try
            {
                _script = new Script(CoreModules.Preset_SoftSandbox);
                RegisterApi(_script);

                // wait(秒) = coroutine.yield(秒)
                _script.DoString(@"
                    function wait(s) coroutine.yield(s or 0) end
                ");

                _script.DoFile(_path);
                var fn = _script.Globals.Get("run");
                if (fn == null || fn.Type != DataType.Function)
                {
                    AutoFarmPlugin.Log2?.LogWarning("lua: no run() in logic.lua");
                    return;
                }
                _co = _script.CreateCoroutine(fn).Coroutine;
                _waitUntil = -1f;
                AutoFarmPlugin.Log2?.LogInfo("lua: logic.lua loaded");
            }
            catch (Exception e)
            {
                AutoFarmPlugin.Log2?.LogError("lua start: " + e);
                _co = null;
            }
        }

        public void Tick(float now)
        {
            if (!Active) return;
            if (now < _waitUntil) return;
            try
            {
                var res = _co.Resume();
                if (res != null && res.Type == DataType.Number)
                    _waitUntil = now + (float)res.Number;
                else
                    _waitUntil = now;
            }
            catch (Exception e)
            {
                AutoFarmPlugin.Log2?.LogError("lua tick: " + e.Message);
                _co = null;
            }
        }

        // ---------------- 区域协程 ----------------
        MoonSharp.Interpreter.Coroutine _areaCo;
        float _areaWait = -1f;

        public bool HasArea
        {
            get
            {
                if (_script == null) return false;
                var f = _script.Globals.Get("area");
                return f != null && f.Type == DataType.Function;
            }
        }

        public void AreaEnter()
        {
            try
            {
                if (_script == null) return;
                var f = _script.Globals.Get("area");
                if (f == null || f.Type != DataType.Function) return;
                _areaCo = _script.CreateCoroutine(f).Coroutine;
                _areaWait = -1f;
                AutoFarmPlugin.Log2?.LogInfo("lua: area() 启动");
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogError("lua area enter: " + e.Message); }
        }

        public bool AreaActive => _areaCo != null && _areaCo.State != CoroutineState.Dead;

        public void AreaTick(float now)
        {
            if (_areaCo == null) return;
            if (_areaCo.State == CoroutineState.Dead) { _areaCo = null; return; }
            if (now < _areaWait) return;
            try
            {
                var res = _areaCo.Resume();
                if (res != null && res.Type == DataType.Number) _areaWait = now + (float)res.Number;
                else _areaWait = now;
            }
            catch (Exception e)
            {
                AutoFarmPlugin.Log2?.LogError("lua area: " + e.Message);
                _areaCo = null;
            }
        }

        public void AreaLeave() { _areaCo = null; }
        // ---------------- 商店协程 ----------------
        MoonSharp.Interpreter.Coroutine _shopCo;
        float _shopWait = -1f;

        public bool HasShop
        {
            get
            {
                if (_script == null) return false;
                var f = _script.Globals.Get("shop");
                return f != null && f.Type == DataType.Function;
            }
        }

        public void ShopEnter()
        {
            try
            {
                if (_script == null) return;
                var f = _script.Globals.Get("shop");
                if (f == null || f.Type != DataType.Function) return;
                _shopCo = _script.CreateCoroutine(f).Coroutine;
                _shopWait = -1f;
                AutoFarmPlugin.Log2?.LogInfo("lua: shop() 启动");
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogError("lua shop enter: " + e.Message); }
        }

        public void ShopTick(float now)
        {
            if (_shopCo == null) return;
            if (_shopCo.State == CoroutineState.Dead) { _shopCo = null; return; }
            if (now < _shopWait) return;
            try
            {
                var res = _shopCo.Resume();
                if (res != null && res.Type == DataType.Number) _shopWait = now + (float)res.Number;
                else _shopWait = now;
            }
            catch (Exception e)
            {
                AutoFarmPlugin.Log2?.LogError("lua shop: " + e.Message);
                _shopCo = null;
            }
        }

        // 屏幕切换时调用脚本里的 on_screen(name)，用于异常分支判断
        public void OnScreen(string name)
        {
            try
            {
                if (_script == null) return;
                var f = _script.Globals.Get("on_screen");
                if (f == null || f.Type != DataType.Function) return;
                _script.Call(f, name);
            }
            catch (Exception e) { AutoFarmPlugin.Log2?.LogWarning("lua on_screen: " + e.Message); }
        }
        public void ShopLeave() { _shopCo = null; }

        public bool ShopActive => _shopCo != null && _shopCo.State != CoroutineState.Dead;
        void RegisterApi(Script s)
        {
            s.Globals["log"] = (Action<string>)(m => AutoFarmPlugin.Log2?.LogInfo("[lua] " + m));
            s.Globals["screen"] = (Func<string>)(() => _r.ScreenName(_r.Snap));
            s.Globals["click"] = (Action<string>)(sub =>
            {
                var b = ShopScreen.Find(_r.Snap, sub);
                if (b != null) UiScan.Invoke(b);
            });
            // 直接触发 Button.onClick：用于「指针点会被 CanvasGroup 拦掉、只播音效」的界面
            s.Globals["click_direct"] = (Func<string, bool>)(sub => _r.ClickDirect(sub));
            s.Globals["click_label"] = (Action<string>)(label =>
            {
                var b = ShopScreen.FindLabel(_r.Snap, label);
                if (b != null) UiScan.Invoke(b);
            });
            s.Globals["text"] = (Func<string, string>)(sub =>
            {
                foreach (var t in _r.Texts)
                    if (t.Path != null && t.Path.IndexOf(sub, StringComparison.Ordinal) >= 0) return t.Text;
                return "";
            });
            s.Globals["texts"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                int i = 1;
                foreach (var x in _r.Texts) { t[i++] = x.Text ?? ""; }
                return t;
            });
            s.Globals["block_rules"] = (Action<bool>)(v => _r.RulesBlocked = v);
            // 排障：当前文本适配表；canon 可手动看某个词会被归一成什么
            s.Globals["textmap"] = (Func<string>)(() => TextMap.ActiveProfile + " [" + TextMap.Resolved + "]");
            s.Globals["canon"] = (Func<string, string>)(t => TextMap.Canon(t));

            // ---------------- 通用读取（迷宫决策用） ----------------
            s.Globals["clock"] = (Func<double>)(() => _r.Clock());
            s.Globals["trace"] = (Action<string>)(m => _r.Trace(m));
            s.Globals["param"] = (Func<string, string>)(k => _r.CfgParam(k));
            s.Globals["dungeon"] = (Func<string>)(() => _r.ActiveDungeonId());
            // 带路径的文本列表：[{text, path}]，用于按节点区分（比如 5 个角色的 HP%）
            s.Globals["text_items"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                int i = 1;
                foreach (var x in _r.Texts)
                {
                    var o = new Table(s);
                    o["text"] = x.Text ?? "";
                    o["path"] = x.Path ?? "";
                    t[i++] = o;
                }
                return t;
            });
            s.Globals["buttons"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                int i = 1;
                foreach (var it in _r.Snap.Items)
                {
                    var o = new Table(s);
                    o["label"] = it.Label ?? "";
                    o["path"] = it.Path ?? "";
                    o["enabled"] = it.Interactable;
                    o["active"] = it.Go != null;
                    var p = UiScan.ScreenPointOf(it.Comp);
                    o["x"] = (double)p.x;
                    o["y"] = (double)p.y;
                    t[i++] = o;
                }
                return t;
            });
            s.Globals["click_at"] = (Func<double, double, bool>)((nx, ny) => UiScan.ClickAt((float)nx, (float)ny));
            s.Globals["click_real_at"] = (Func<double, double, bool>)((nx, ny) =>
                UiScan.RealClick(new UnityEngine.Vector2((float)(nx * UnityEngine.Screen.width), (float)(ny * UnityEngine.Screen.height))));
            s.Globals["fill"] = (Func<string, double>)(sub => (double)_r.ImageFill(sub));
            s.Globals["story_skip_state"] = (Func<string>)(() => _r.StorySkipState());
            s.Globals["capture"] = (Func<string, string>)(tag => _r.Capture(tag));
            s.Globals["formation_swap"] = (Func<int, string>)(pos => FormationAssist.SwapSupport(pos));
            s.Globals["formation_place"] = (Func<int, long, string>)((pos, mid) => FormationAssist.PlaceSupport(pos, mid));
            s.Globals["helper_char_id"] = (Func<long, int, long, string>)((mid, lv, pw) => FormationAssist.FindHelperCharacterId(mid, lv, pw));
            s.Globals["formation_select_slot"] = (Func<int, string>)(pos => FormationAssist.SelectFormationSlot(pos));
            s.Globals["formation_click_card"] = (Func<int, string>)(idx => FormationAssist.ClickFormationCard(idx));
            s.Globals["formation_click"] = (Func<int, int, string>)((pos, idx) => FormationAssist.ClickFormation(pos, idx));
            s.Globals["formation_dump"] = (Func<string>)(() => FormationAssist.DumpCharacters());
            s.Globals["card_dump"] = (Func<string>)(() => FormationAssist.CardDump());
            s.Globals["character_masters_dump"] = (Func<string>)(() => FormationAssist.DumpCharacterMasters());
            s.Globals["own_dump"] = (Func<string>)(() => FormationAssist.DumpOwnCharacters());
            s.Globals["club_dump"] = (Func<string>)(() => FormationAssist.DumpClubSupport());
            s.Globals["club_all_dump"] = (Func<string>)(() => FormationAssist.DumpAllClubMembers());
            s.Globals["circle_sets_dump"] = (Func<string>)(() => FormationAssist.DumpCircleSets());
            s.Globals["helper_dump"] = (Func<string>)(() => FormationAssist.DumpHelperCandidates());
            s.Globals["helper_click"] = (Func<int, string>)((card) => FormationAssist.HelperClick(card));
            s.Globals["party_dump"] = (Func<string>)(() => FormationAssist.DumpPartySlots());
            s.Globals["party_model_dump"] = (Func<string>)(() => FormationAssist.DumpPartyCharacterModels());
            s.Globals["formation_card_visuals"] = (Func<string>)(() => FormationAssist.DumpFormationCardVisuals());
            s.Globals["formation_selection"] = (Func<string>)(() => FormationAssist.FormationSelection());
            s.Globals["formation_support_cards"] = (Func<string>)(() => FormationAssist.FormationSupportCards());
            s.Globals["formation_support_cards_detail"] = (Func<string>)(() => FormationAssist.FormationSupportCardsDetail());
            s.Globals["available_dump"] = (Func<string>)(() => FormationAssist.DumpAvailableCharacters());
            s.Globals["relic_cards_dump"] = (Func<string>)(() => _r.RelicCardsDump());
            s.Globals["shop_relics_dump"] = (Func<string>)(() => _r.ShopRelicsDump());
            s.Globals["area_step"] = (Func<int, string>)((dir) => FormationAssist.AreaStep(dir));
            s.Globals["auto_pause"] = (Action<string>)((reason) =>
            {
                try
                {
                    var dir = Path.GetDirectoryName(_path);
                    File.WriteAllText(Path.Combine(dir, "pause.txt"), "auto:" + reason);
                }
                catch { }
            });
            s.Globals["viewport"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                t["w"] = UnityEngine.Screen.width;
                t["h"] = UnityEngine.Screen.height;
                return t;
            });

            // ---------------- 商店 ----------------
            s.Globals["shop_rows"] = (Func<string, Table>)(variant =>
            {
                var t = new Table(s);
                int i = 1;
                foreach (var r in _r.ReadRows(variant))
                {
                    var o = new Table(s);
                    o["index"] = r.Index;
                    o["name"] = r.Name;
                    o["detail"] = r.Detail;
                    o["level"] = r.Level;
                    o["cap"] = r.Cap;
                    o["maxed"] = r.Maxed;
                    o["value"] = r.LevelOrZero;      // 满级时返回 cap
                    o["buy"] = r.Buy != null ? r.Buy.Path : "";
                    o["can_buy"] = r.Buy != null && r.Buy.Interactable;
                    o["held"] = r.Held;
                    o["cost"] = r.Cost;
                    o["progress"] = _r.RowProgress(variant, r.Index);
                    t[i++] = o;
                }
                return t;
            });
            s.Globals["ore"] = (Func<long>)(() => _r.OreValue());
            s.Globals["daily_remain"] = (Func<int>)(() => _r.DailyRemain());
            s.Globals["multiplier"] = (Func<string>)(() => _r.MultValue());
            s.Globals["switch_multiplier"] = (Action)(() => _r.ClickMultiplierSwitch());
            s.Globals["can_click"] = (Func<string, bool>)(p => _r.IsClickable(p));
            s.Globals["leave_shop"] = (Func<bool>)(() => _r.LeaveShop());
            s.Globals["daily_raw"] = (Func<string>)(() => ShopScreen.LastDailyRaw);
            s.Globals["stop_all"] = (Action<string>)(reason => _r.StopAll(reason));
            s.Globals["notice"] = (Action<string>)(msg => _r.Notice(msg));
            s.Globals["item_done"] = (Func<string, bool>)(n => _r.IsItemDone(n));
            s.Globals["mark_done"] = (Action<string>)(n => _r.MarkItemDone(n));
            s.Globals["loops_done"] = (Func<int>)(() => _r.LoopsDone());
            s.Globals["loops_target"] = (Func<int>)(() => _r.LoopsTarget());
            s.Globals["club_prefetched"] = (Func<bool>)(() => _r.ClubPrefetched());
            s.Globals["mark_club_prefetched"] = (Action)(() => _r.MarkClubPrefetched());

            s.Globals["cfg_shop"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                var d = _r.Dun();
                if (d == null || d.shop == null) return t;
                var shop = d.shop;

                Func<CfgItem, Table> itemTable = it =>
                {
                    var o = new Table(s);
                    o["name"] = it.name;
                    o["enabled"] = it.enabled;
                    o["percent"] = it.percent;
                    o["target"] = it.targetLevel;
                    o["max"] = it.maxLevel;
                    return o;
                };

                int ci = 1;
                foreach (var cat in shop.categoryOrder)
                {
                    var co = new Table(s);
                    co["key"] = cat;
                    co["disabled"] = shop.disabledCategories != null && shop.disabledCategories.Contains(cat);

                    var subs = new Table(s);
                    int k = 1;
                    if (cat == "mining")
                    {
                        var io = new Table(s);
                        io["name"] = "采掘效率";
                        io["enabled"] = true;
                        var items = new Table(s);
                        int j = 1;
                        foreach (var it in shop.mining) items[j++] = itemTable(it);
                        io["items"] = items;
                        subs[k++] = io;
                    }
                    else
                    {
                        var list = cat == "daily" ? (shop.daily != null ? shop.daily.subcategories : null)
                                 : cat == "equipment" ? shop.equipment : shop.artifact;
                        if (list != null)
                        {
                            foreach (var sub in list)
                            {
                                var so = new Table(s);
                                so["name"] = sub.name;
                                so["enabled"] = sub.enabled;
                                var items = new Table(s);
                                int j = 1;
                                foreach (var it in sub.items) items[j++] = itemTable(it);
                                so["items"] = items;
                                subs[k++] = so;
                            }
                        }
                    }
                    co["subs"] = subs;
                    t[ci++] = co;
                }
                return t;
            });
            s.Globals["area_current"] = (Func<int>)(() => _r.CurrentArea());
            s.Globals["area_want"] = (Func<int>)(() => _r.WantArea());
            s.Globals["area_ok"] = (Action)(() => _r.MarkAreaVerified());
            s.Globals["area_invalidate"] = (Action)(() => _r.InvalidateArea());
            s.Globals["area_rows"] = (Func<Table>)(() =>
            {
                var t = new Table(s);
                int i = 1;
                foreach (var r in _r.DialogRows())
                {
                    var o = new Table(s);
                    o["area"] = r.Area;
                    o["slot"] = r.Slot;
                    o["path"] = r.Path;
                    t[i++] = o;
                }
                return t;
            });
            s.Globals["scroll"] = (Func<string, double, bool>)((sub, v) =>
            {
                var sr = _r.FindScroll(sub);
                if (sr == null) return false;
                sr.verticalNormalizedPosition = UnityEngine.Mathf.Clamp01((float)v);
                return true;
            });
            s.Globals["scroll_info"] = (Func<string, string>)(sub =>
            {
                var sr = _r.FindScroll(sub);
                if (sr == null) return "none";
                return "content=" + (sr.content != null ? sr.content.rect.height.ToString() : "-")
                     + " viewport=" + (sr.viewport != null ? sr.viewport.rect.height.ToString() : "-")
                     + " pos=" + sr.verticalNormalizedPosition.ToString("F3");
            });
            s.Globals["scrollbar"] = (Func<string, double, bool>)((sub, v) =>
            {
                var sb = _r.FindScrollbar(sub);
                if (sb == null) return false;
                sb.value = UnityEngine.Mathf.Clamp01((float)v);
                return true;
            });
            s.Globals["scrollbar_info"] = (Func<string, string>)(sub =>
            {
                var sb = _r.FindScrollbar(sub);
                if (sb == null) return "none";
                return "value=" + sb.value.ToString("F3") + " size=" + sb.size.ToString("F3");
            });
        }
    }
}











