using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;
using Assets.Api.Client;
using Assets.Api.MemoryDB;
using Assets.GameUi.Circle.CircleMemberList;
using Assets.GameUi.Icon;
using Assets.GameUi.Maze.HelperDecision;
using Assets.GameUi.Maze.Top;
using Assets.GameUi.Organization;
using Il2CppInterop.Runtime.InteropTypes.Arrays;
using UniRx;
using VContainer;
using VContainer.Unity;
using UnityEngine;
using UnityEngine.UI;

namespace MLGG.AutoFarm
{
    /// <summary>
    /// 编队界面（选择外援）直接操作：
    ///   OrganizationController.SelectCharacterSlot(position) + ApplyCharacterParty(...)
    /// 不模拟鼠标点击，直接用游戏自己的编队回调。
    /// </summary>
    public static class FormationAssist
    {
        public static string SwapSupport(int position)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";

                RefreshCharactersIfStale(controller);
                var chars = controller.Characters != null ? controller.Characters.Value : null;
                if (chars == null) return "no Characters";

                OrganizationController.AvailableCharacterArgs supporter = null;
                for (int i = 0; i < chars.Length; i++)
                {
                    var c = chars[i];
                    if (c != null && c.IsSupporter) { supporter = c; break; }
                }
                if (supporter == null) return "no supporter in Characters";

                var slot = new Il2CppSystem.Nullable<int>(position);
                controller.SelectCharacterSlot(slot, false);

                // 注意：TrialPartyCharacterMasterId 的 getter 在“无值 nullable”上会抛
                // NullReferenceException（Il2CppInterop 的 Nullable 构造问题），
                // 支援角色通常没有 trial id，所以直接传空 nullable，不去读它。
                Il2CppSystem.Nullable<int> option = default(Il2CppSystem.Nullable<int>);
                try { option = supporter.OptionId; } catch { }
                var noTrial = new Il2CppSystem.Nullable<long>();

                controller.SelectCharacter(
                    supporter.CharacterMasterId,
                    noTrial,
                    option);

                return string.Format("ok pos={0} id={1} opt={2}",
                    position, supporter.CharacterMasterId,
                    option.HasValue ? option.Value.ToString() : "-");
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        public static string PlaceSupport(int position, long characterId)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";

                RefreshCharactersIfStale(controller);
                var chars = controller.Characters != null ? controller.Characters.Value : null;
                if (chars == null) return "no Characters";

                OrganizationController.AvailableCharacterArgs target = null;
                for (int i = 0; i < chars.Length; i++)
                {
                    var c = chars[i];
                    long cid = 0;
                    try { cid = c != null && c.CharacterId.HasValue ? c.CharacterId.Value : 0; } catch { }
                    if (c != null && cid == characterId)
                    {
                        target = c;
                        break;
                    }
                }
                if (target == null) return "no character id=" + characterId;

                var slot = new Il2CppSystem.Nullable<int>(position);
                controller.SelectCharacterSlot(slot, false);

                Il2CppSystem.Nullable<int> option = default(Il2CppSystem.Nullable<int>);
                try { option = target.OptionId; } catch { }
                var noTrial = new Il2CppSystem.Nullable<long>();

                controller.SelectCharacter(
                    target.CharacterId.Value,
                    noTrial,
                    option);

                return string.Format("ok pos={0} char={1} mid={2} opt={3}",
                    position, target.CharacterId.Value, target.CharacterMasterId,
                    option.HasValue ? option.Value.ToString() : "-");
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 外援卡进入 Organization 后，用 masterId + level + power 找当前候选的实例 CharacterId。
        /// helper_dump 的 IconCharacterArgs 没有 CharacterId，必须进编队后从 AvailableCharacterArgs 取。
        /// </summary>
        public static string FindHelperCharacterId(long masterId, int level, long power)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";
                RefreshCharactersIfStale(controller);
                var chars = controller.Characters != null ? controller.Characters.Value : null;
                if (chars == null) return "no Characters";
                var db = GetMemoryDB();
                long ownId = db != null ? FindOwnInIndex(GetOwnCharIndex(db), masterId, level, power) : 0;
                if (ownId > 0)
                    return string.Format("char={0} mid={1} level={2} power={3} canonical=True",
                        ownId, masterId, level, power);

                OrganizationController.AvailableCharacterArgs fallback = null;
                int fbLv = 0; long fbPw = 0, fbCid = 0;
                for (int i = 0; i < chars.Length; i++)
                {
                    var c = chars[i];
                    if (c == null || c.CharacterMasterId != masterId) continue;
                    int lv = 0;
                    long pw = 0;
                    long cid = 0;
                    bool sup = false;
                    try { lv = c.Level.HasValue ? c.Level.Value : 0; } catch { }
                    try { pw = c.Power; } catch { }
                    try { cid = c.CharacterId.HasValue ? c.CharacterId.Value : 0; } catch { }
                    try { sup = c.IsSupporter; } catch { }
                    if (level > 0 && lv > 0 && lv != level) continue;
                    if (power > 0 && pw > 0 && pw != power) continue;
                    if (cid == 0) continue;
                    if (sup)
                    {
                        return string.Format("char={0} mid={1} level={2} power={3} supporter=True",
                            cid, masterId, lv, pw);
                    }
                    if (fallback == null) { fallback = c; fbLv = lv; fbPw = pw; fbCid = cid; }
                }
                if (fallback != null)
                {
                    return string.Format("char={0} mid={1} level={2} power={3} supporter=False",
                        fbCid, masterId, fbLv, fbPw);
                }
                return "no match mid=" + masterId + " level=" + level + " power=" + power;
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        public static string SelectFormationSlot(int position)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";

                var slot = new Il2CppSystem.Nullable<int>(position);
                controller.SelectCharacterSlot(slot, false);
                return "selected pos=" + position;
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        public static string ClickFormationCard(int cardIndex)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                if (content == null) return "no content";
                if (cardIndex < 0 || cardIndex >= content.childCount)
                    return "cardIndex out of range " + cardIndex + "/" + content.childCount;
                var card = content.GetChild(cardIndex);
                var btn = card.GetComponentInChildren<Button>(true);
                if (btn == null) return "no card button";
                btn.onClick.Invoke();
                return "clicked card index=" + cardIndex;
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 直接调组件按钮：选中 PartySlots 中 Position==position 的槽，
        /// 再点 CharacterScrollView/Content/cardIndex 的卡（等价于玩家两次点击）。
        /// 不点确定。
        /// </summary>
        public static string ClickFormation(int position, int cardIndex)
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";

                IconSlot target = null;
                var slots = org.playerParty.PartySlots.Slots;
                for (int i = 0; i < slots.Length; i++)
                {
                    var s = slots[i];
                    if (s != null && s.Position == position) { target = s; break; }
                }
                if (target == null) return "no slot pos=" + position;
                target.Button.onClick.Invoke();

                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                if (content == null) return "no content";
                if (cardIndex < 0 || cardIndex >= content.childCount) return "cardIndex out of range";
                var card = content.GetChild(cardIndex);
                var btn = card.GetComponentInChildren<Button>(true);
                if (btn == null) return "no card button";
                btn.onClick.Invoke();

                return string.Format("clicked slot pos={0} cardIndex={1}", position, cardIndex);
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 只读：把右侧 CharacterScrollView/Content/<n> 每张卡的真实角色打出来，
        /// 用于建立 Content 索引 ↔ 角色 的映射。
        /// </summary>
        public static string CardDump()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";

                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                if (content == null) return "no content";
                var sb = new StringBuilder();
                sb.AppendLine("Cards=" + content.childCount);
                for (int i = 0; i < content.childCount; i++)
                {
                    var child = content.GetChild(i);
                    var icon = child.GetComponentInChildren<IconBase>(true);
                    if (icon == null || icon.iconArgs == null || icon.iconArgs.MainArgs == null
                        || icon.iconArgs.MainArgs.CharacterArgs == null)
                    {
                        sb.AppendLine("[" + i + "] no character icon");
                        continue;
                    }
                    var ca = icon.iconArgs.MainArgs.CharacterArgs;
                    string desc = "?";
                    try
                    {
                        var m = controller.memoryDB.CharactersMaster[ca.MasterId];
                        if (m != null)
                            desc = string.Format("{0} type={1} attr={2} pos={3}",
                                m.Name, m.Type, m.Attribute, m.PositionType);
                    }
                    catch { }
                    sb.AppendLine(string.Format("[{0}] master={1} lv={2} rarity={3} type={4} attr={5} {6}",
                        i, ca.MasterId, ca.Level, ca.CharacterRarity, ca.CharacterType, ca.CharacterAttribute, desc));
                }
                return sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 只读：把游戏内存里的全部 CharacterMaster 导出（Id / 称号 / 角色名 / 类型 / 属性 /
        /// 前後 / 职介 / 稀有度 / 战力区间），用于和 GameKee 表做名字映射。
        /// </summary>
        public static string DumpCharacterMasters()
        {
            try
            {
                IMemoryDB db = null;
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org != null && org.Controller != null) db = org.Controller.memoryDB;
                if (db == null)
                {
                    var scope = UnityEngine.Object.FindObjectOfType<LifetimeScope>();
                    if (scope != null)
                    {
                        try { db = scope.Container.Resolve<IMemoryDB>(); } catch { }
                    }
                }
                if (db == null) return "no IMemoryDB";
                var table = db.CharactersMaster;
                if (table == null) return "no CharactersMaster";

                var sb = new StringBuilder();
                int n = 0;
                var dict = table.GetByCharacterBaseMasterId;
                if (dict == null) return "no GetByCharacterBaseMasterId";
                foreach (var kv in dict)
                {
                    var list = kv.Value;
                    if (list == null) continue;
                    for (int j = 0; j < list.Count; j++)
                    {
                        var m = list[j];
                        if (m == null) continue;
                    string baseName = "?";
                    try { baseName = m.CharacterBaseMaster != null ? m.CharacterBaseMaster.Name : "?"; } catch { }
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}",
                        m.Id, m.Name, baseName, m.Type, m.Attribute, m.PositionType,
                        m.RoleType, m.DefaultRarity, m.MinCombatPower, m.MaxCombatPower));
                    n++;
                    }
                }
                return "count=" + n + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        static IMemoryDB _dbCache;
        static float _dbCacheAt = -999f;
        static float _lastCharactersRefreshAt = -999f;

        // RefreshCharacters 会重建整张可选角色列表；旧代码每个 dump 都强制刷一次
        // （有的地方连刷两次），是支援流程卡顿/GC 抖动的主因之一。
        // 1 秒内复用，够新也不会反复重建。
        static void RefreshCharactersIfStale(OrganizationController controller, bool force = false)
        {
            if (controller == null) return;
            float now = UnityEngine.Time.unscaledTime;
            if (!force && controller.Characters != null && controller.Characters.Value != null
                && now - _lastCharactersRefreshAt <= 1f) return;
            try { controller.RefreshCharacters(); } catch { }
            _lastCharactersRefreshAt = now;
        }

        static IMemoryDB GetMemoryDB()
        {
            // IMemoryDB 是常驻服务；每次 dump 都 FindObjectOfType<LifetimeScope>()
            // 会做全场景扫描，是支援流程卡顿的来源之一。缓存 2 秒。
            float now = UnityEngine.Time.unscaledTime;
            if (_dbCache != null && now - _dbCacheAt < 2f) return _dbCache;

            IMemoryDB db = null;
            var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
            if (org != null && org.Controller != null) db = org.Controller.memoryDB;
            if (db == null)
            {
                var scope = UnityEngine.Object.FindObjectOfType<LifetimeScope>();
                if (scope != null)
                {
                    try { db = scope.Container.Resolve<IMemoryDB>(); } catch { }
                }
            }
            if (db != null)
            {
                _dbCache = db;
                _dbCacheAt = now;
            }
            return db;
        }

        struct OwnCharEntry
        {
            public long Id;
            public int Level;
            public long Power;
        }

        // 一次调用内把 IMemoryDB.Characters 拷一次，按 masterId 建索引。
        // 旧代码对每个槽位/每个可选角色都 CopyTo 全表一次，是 O(n²)。
        static Dictionary<long, List<OwnCharEntry>> BuildOwnCharIndex(IMemoryDB db)
        {
            var map = new Dictionary<long, List<OwnCharEntry>>();
            if (db == null) return map;
            try
            {
                var table = db.Characters;
                if (table == null) return map;
                int count = table.Count;
                var arr = new Il2CppReferenceArray<Character>(count);
                table.CopyTo(arr, 0);
                for (int i = 0; i < count; i++)
                {
                    var c = arr[i];
                    if (c == null) continue;
                    long mid = 0;
                    try { mid = c.CharacterMasterId; } catch { continue; }
                    if (mid == 0) continue;
                    int lv = 0;
                    long pw = 0;
                    try { lv = c.Level; } catch { }
                    try { pw = c.CombatPower; } catch { }
                    if (!map.TryGetValue(mid, out var list))
                    {
                        list = new List<OwnCharEntry>(2);
                        map[mid] = list;
                    }
                    list.Add(new OwnCharEntry { Id = c.Id, Level = lv, Power = pw });
                }
            }
            catch { }
            return map;
        }

        static long FindOwnInIndex(Dictionary<long, List<OwnCharEntry>> index, long masterId, int level, long power)
        {
            if (index == null || !index.TryGetValue(masterId, out var list)) return 0;
            long best = 0;
            int bestScore = -1;
            for (int i = 0; i < list.Count; i++)
            {
                var e = list[i];
                int score = 0;
                if (level > 0 && e.Level == level) score += 2;
                if (power > 0 && e.Power == power) score += 2;
                if (score > bestScore) { bestScore = score; best = e.Id; }
            }
            return best;
        }

        static Dictionary<long, List<OwnCharEntry>> _ownIndexCache;
        static float _ownIndexAt = -999f;

        // 角色表在一次编入内基本不变；失败轮询时不要每次重拷全表。
        static Dictionary<long, List<OwnCharEntry>> GetOwnCharIndex(IMemoryDB db)
        {
            float now = UnityEngine.Time.unscaledTime;
            if (_ownIndexCache != null && now - _ownIndexAt < 1f) return _ownIndexCache;
            _ownIndexCache = BuildOwnCharIndex(db);
            _ownIndexAt = now;
            return _ownIndexCache;
        }

        // PartyCharacters 也一次拷贝，按 Id / CharacterId / 指针建索引。
        static Dictionary<long, Character> BuildPartyCharIndex(IMemoryDB db)
        {
            var map = new Dictionary<long, Character>();
            if (db == null) return map;
            try
            {
                var table = db.PartyCharacters;
                if (table == null) return map;
                try { table.UpdateCache(); } catch { }
                int count = table.Count;
                var arr = new Il2CppReferenceArray<PartyCharacter>(count);
                table.CopyTo(arr, 0);
                for (int i = 0; i < count; i++)
                {
                    var pc = arr[i];
                    if (pc == null) continue;
                    Character chr = null;
                    try { chr = pc.Character; } catch { }
                    if (chr == null) continue;
                    long pcId = 0, pcCharId = 0, ptr = 0;
                    try { pcId = pc.Id; } catch { }
                    try { pcCharId = pc.CharacterId.HasValue ? pc.CharacterId.Value : 0; } catch { }
                    try { ptr = chr.Pointer.ToInt64(); } catch { }
                    if (pcId != 0) map[pcId] = chr;
                    if (pcCharId != 0) map[pcCharId] = chr;
                    if (ptr != 0) map[ptr] = chr;
                }
            }
            catch { }
            return map;
        }

        public static string DumpPartyCharacterModels()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var table = db.PartyCharacters;
                if (table == null) return "no PartyCharacters";
                try { table.UpdateCache(); } catch { }
                int count = table.Count;
                var arr = new Il2CppReferenceArray<PartyCharacter>(count);
                table.CopyTo(arr, 0);
                var sb = new StringBuilder();
                sb.AppendLine("count=" + count);
                for (int i = 0; i < count; i++)
                {
                    var pc = arr[i];
                    if (pc == null) { sb.AppendLine(i + "\tnull"); continue; }
                    long id = 0, partyId = 0, pos = 0, charId = 0, realId = 0, master = 0, charPtr = 0;
                    string chr = "null";
                    try { id = pc.Id; } catch { }
                    try { partyId = pc.PartyId; } catch { }
                    try { pos = pc.Position; } catch { }
                    try { charId = pc.CharacterId.HasValue ? pc.CharacterId.Value : 0; } catch { }
                    try
                    {
                        var c = pc.Character;
                        if (c != null) { realId = c.Id; master = c.CharacterMasterId; charPtr = c.Pointer.ToInt64(); chr = "ok"; }
                    }
                    catch { }
                    sb.AppendLine(string.Format("{0}\tid={1}\tparty={2}\tpos={3}\tcharId={4}\trealId={5}\tmid={6}\tptr={7}\tchar={8}",
                        i, id, partyId, pos, charId, realId, master, charPtr, chr));
                }
                return sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        static Character FindPartyCharacterModel(IMemoryDB db, long viewId)
        {
            try
            {
                var table = db.PartyCharacters;
                if (table == null) return null;
                try { table.UpdateCache(); } catch { }
                int count = table.Count;
                var arr = new Il2CppReferenceArray<PartyCharacter>(count);
                table.CopyTo(arr, 0);
                for (int i = 0; i < count; i++)
                {
                    var pc = arr[i];
                    if (pc == null) continue;
                    try
                    {
                        long pcId = pc.Id;
                        long pcCharId = 0;
                        long pcPtr = 0;
                        try { pcCharId = pc.CharacterId.HasValue ? pc.CharacterId.Value : 0; } catch { }
                        try { if (pc.Character != null) pcPtr = pc.Character.Pointer.ToInt64(); } catch { }
                        if (pcId != viewId && pcCharId != viewId && pcPtr != viewId) continue;
                        return pc.Character;
                    }
                    catch { }
                }
            }
            catch { }
            return null;
        }

        static long FindOwnCharacterId(IMemoryDB db, long masterId, int level, long power)
        {
            try
            {
                var table = db.Characters;
                if (table == null) return 0;
                int count = table.Count;
                var arr = new Il2CppReferenceArray<Character>(count);
                table.CopyTo(arr, 0);
                long best = 0;
                int bestScore = -1;
                for (int i = 0; i < count; i++)
                {
                    var c = arr[i];
                    if (c == null || c.CharacterMasterId != masterId) continue;
                    int lv = 0;
                    long pw = 0;
                    try { lv = c.Level; } catch { }
                    try { pw = c.CombatPower; } catch { }
                    int score = 0;
                    if (level > 0 && lv == level) score += 2;
                    if (power > 0 && pw == power) score += 2;
                    if (score > bestScore) { bestScore = score; best = c.Id; }
                }
                return best;
            }
            catch { return 0; }
        }

        public static string DumpAvailableCharacters()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null || org.Controller == null) return "no OrganizationComponent";
                var controller = org.Controller;
                var db = controller.memoryDB ?? GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                RefreshCharactersIfStale(controller);
                var chars = controller.Characters != null ? controller.Characters.Value : null;
                if (chars == null) return "no Characters";
                var sb = new StringBuilder();
                int n = 0;
                // 一次建索引：旧实现每个角色都 FindOwnCharacterId 全表拷贝一次。
                var ownIndex = GetOwnCharIndex(db);
                for (int i = 0; i < chars.Length; i++)
                {
                    var c = chars[i];
                    if (c == null) continue;
                    long mid = c.CharacterMasterId;
                    long cid = 0;
                    try { cid = c.CharacterId.HasValue ? c.CharacterId.Value : 0; } catch { }
                    CharacterMaster m = null;
                    try { m = db.CharactersMaster[mid]; } catch { }
                    int lv = 0;
                    long pw = 0;
                    bool sup = false;
                    try { lv = c.Level.HasValue ? c.Level.Value : 0; } catch { }
                    try { pw = c.Power; } catch { }
                    try { sup = c.IsSupporter; } catch { }
                    long ownId = FindOwnInIndex(ownIndex, mid, lv, pw);
                    if (cid == 0 && ownId == 0) continue;
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}",
                        cid, mid, lv, pw,
                        c.Rarity.HasValue ? c.Rarity.Value.ToString() : "Unknown",
                        m != null ? m.RoleType.ToString() : "?",
                        m != null ? m.PositionType.ToString() : "?",
                        sup,
                        m != null ? m.Name : "?",
                        ownId));
                    n++;
                }
                return "count=" + n + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 只读：自己的全部角色（IMemoryDB.Characters）。
        /// 输出：masterId / 称号 / 类型 / 属性 / 前後 / 职介 / 稀有度 / 等级 / 战力 / 实例ID
        /// </summary>
        public static string DumpOwnCharacters()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var table = db.Characters;
                if (table == null) return "no Characters";
                int count = table.Count;
                var arr = new Il2CppReferenceArray<Character>(count);
                table.CopyTo(arr, 0);
                var sb = new StringBuilder();
                for (int i = 0; i < count; i++)
                {
                    var c = arr[i];
                    if (c == null) continue;
                    CharacterMaster m = null;
                    try { m = db.CharactersMaster[c.CharacterMasterId]; } catch { }
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}",
                        c.CharacterMasterId,
                        m != null ? m.Name : "?",
                        m != null ? m.Type.ToString() : "?",
                        m != null ? m.Attribute.ToString() : "?",
                        m != null ? m.PositionType.ToString() : "?",
                        m != null ? m.RoleType.ToString() : "?",
                        c.CharacterRarity, c.Level, c.CombatPower, c.Id));
                }
                return "count=" + count + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        static string TransformPath(Transform t)
        {
            var parts = new List<string>();
            while (t != null)
            {
                parts.Add(t.name);
                t = t.parent;
            }
            parts.Reverse();
            return string.Join("/", parts);
        }

        static string CharacterLine(IMemoryDB db, IconBase.IconCharacterArgs ca)
        {
            if (ca == null) return null;
            string asset = "", asset2 = "", bg = "";
            try { asset = ca.AssetId ?? ""; } catch { }
            try { asset2 = ca.CharacterAssetId2 ?? ""; } catch { }
            try { bg = ca.BackgroundAssetId ?? ""; } catch { }
            long mid = ca.MasterId;
            if (mid == 0 && long.TryParse(asset, out long am)) mid = am;
            CharacterMaster m = null;
            try { m = db.CharactersMaster[mid]; } catch { }
            string power = "";
            try
            {
                if (ca.CombatPower.HasValue) power = ca.CombatPower.Value.ToString();
            }
            catch { }
            return string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}\t{10}\t{11}",
                mid,
                m != null ? m.Name : "?",
                m != null ? m.Type.ToString() : ca.CharacterType.ToString(),
                m != null ? m.Attribute.ToString() : ca.CharacterAttribute.ToString(),
                m != null ? m.PositionType.ToString() : "?",
                m != null ? m.RoleType.ToString() : ca.CharacterRole.ToString(),
                ca.CharacterRarity, ca.Level, power, asset, asset2, bg);
        }

        /// <summary>
        /// 只读：社团成员列表每个成员的 3 个支援角色。
        /// 不读成员名/Rank/总战力等玩家信息。
        /// 输出：成员序号 / 支援位(0..2) / masterId / 称号 / 类型 / 属性 / 前後 / 职介 / 稀有度 / 等级 / 战力
        /// </summary>
        public static string DumpClubSupport()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var icons = UnityEngine.Object.FindObjectsOfType<IconBase>();
                var sb = new StringBuilder();
                int n = 0;
                var seen = new HashSet<string>();
                foreach (var icon in icons)
                {
                    if (icon == null || icon.iconArgs == null || icon.iconArgs.MainArgs == null) continue;
                    var ca = icon.iconArgs.MainArgs.CharacterArgs;
                    if (ca == null) continue;
                    string path = TransformPath(icon.transform);
                    if (!path.Contains("CircleMemberList") || !path.Contains("SupportIcons")) continue;
                    if (!seen.Add(path)) continue;
                    var mc = Regex.Match(path, @"/Content/(\d+)/");
                    int member = mc.Success ? int.Parse(mc.Groups[1].Value) : -1;
                    int slot = path.Contains("Support (2)") ? 2 : (path.Contains("Support (1)") ? 1 : 0);
                    string line = CharacterLine(db, ca);
                    if (line == null) continue;
                    sb.AppendLine(member + "\t" + slot + "\t" + line);
                    n++;
                }
                return "count=" + n + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        static string IconArgsLine(IMemoryDB db, IconBase.IconArgs ia)
        {
            if (ia == null || ia.MainArgs == null || ia.MainArgs.CharacterArgs == null) return "";
            var ca = ia.MainArgs.CharacterArgs;
            string asset = "";
            try { asset = ca.AssetId ?? ""; } catch { }
            long mid = ca.MasterId;
            if (mid == 0 && long.TryParse(asset, out long am)) mid = am;
            CharacterMaster m = null;
            try { m = db.CharactersMaster[mid]; } catch { }
            string power = "";
            try { if (ca.CombatPower.HasValue) power = ca.CombatPower.Value.ToString(); } catch { }
            return string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}",
                mid,
                m != null ? m.Name : "?",
                m != null ? m.Type.ToString() : ca.CharacterType.ToString(),
                m != null ? m.Attribute.ToString() : ca.CharacterAttribute.ToString(),
                m != null ? m.PositionType.ToString() : "?",
                m != null ? m.RoleType.ToString() : ca.CharacterRole.ToString(),
                ca.CharacterRarity, ca.Level, power, asset);
        }

        /// <summary>
        /// 只读：社团成员列表 Controller 的全量 ArgsList（不是可见 UI 行）。
        /// 每个成员 3 个支援角色；不读成员名/UserCode/总战力/Rank。
        /// </summary>
        public static string DumpAllClubMembers()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var comp = UnityEngine.Object.FindObjectOfType<CircleMemberListComponent>();
                if (comp == null) return "no CircleMemberListComponent";
                var ctrl = comp.Controller;
                if (ctrl == null) return "no CircleMemberListController";
                var vm = ctrl.Model != null ? ctrl.Model.Value : null;
                if (vm == null || vm.ArgsList == null) return "no ArgsList";
                var list = vm.ArgsList;
                var sb = new StringBuilder();
                int n = 0;
                for (int i = 0; i < list.Length; i++)
                {
                    var cell = list[i];
                    if (cell == null) continue;
                    string[] lines =
                    {
                        IconArgsLine(db, cell.AttackerCharacterIconArgs),
                        IconArgsLine(db, cell.DefenderCharacterIconArgs),
                        IconArgsLine(db, cell.SupporterCharacterIconArgs)
                    };
                    for (int slot = 0; slot < 3; slot++)
                    {
                        if (string.IsNullOrEmpty(lines[slot])) continue;
                        sb.AppendLine(i + "\t" + slot + "\t" + lines[slot]);
                        n++;
                    }
                }
                return "members=" + list.Length + " count=" + n + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 只读：社团支援角色设置（CircleSupportCharacterSets）。
        /// 输出：成员/设置 Id / AttackerCharacterId / DefenderCharacterId / SupporterCharacterId / HelpPoints
        /// </summary>
        public static string DumpCircleSets()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var table = db.CircleSupportCharacterSets;
                if (table == null) return "no CircleSupportCharacterSets";
                int count = table.Count;
                var arr = new Il2CppReferenceArray<CircleSupportCharacterSet>(count);
                table.CopyTo(arr, 0);
                var sb = new StringBuilder();
                for (int i = 0; i < count; i++)
                {
                    var s = arr[i];
                    if (s == null) continue;
                    string a = "?", d = "?", sup = "?";
                    try { a = s.AttackerCharacterId.HasValue ? s.AttackerCharacterId.Value.ToString() : "-"; } catch { }
                    try { d = s.DefenderCharacterId.HasValue ? s.DefenderCharacterId.Value.ToString() : "-"; } catch { }
                    try { sup = s.SupporterCharacterId.HasValue ? s.SupporterCharacterId.Value.ToString() : "-"; } catch { }
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}",
                        s.Id, a, d, sup, s.HelpPointsToReceive));
                }
                return "count=" + count + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 只读：支援角色选择界面的候选卡。
        /// 输出：卡片序号 / masterId / 称号 / 类型 / 属性 / 前後 / 职介 / 稀有度 / 等级 / 战力
        /// </summary>
        // 只看支援选择面板下的 IconBase，避免 FindObjectsOfType<IconBase>() 扫全场景。
        static IconBase[] HelperDecisionIcons()
        {
            try
            {
                var comp = UnityEngine.Object.FindObjectOfType<MazeHelperDecisionComponent>();
                if (comp != null)
                {
                    var icons = comp.GetComponentsInChildren<IconBase>(true);
                    if (icons != null && icons.Length > 0) return icons;
                }
            }
            catch { }
            return UnityEngine.Object.FindObjectsOfType<IconBase>();
        }

        public static string DumpHelperCandidates()
        {
            try
            {
                var db = GetMemoryDB();
                if (db == null) return "no IMemoryDB";
                var icons = HelperDecisionIcons();
                var sb = new StringBuilder();
                int n = 0;
                var seen = new HashSet<string>();
                foreach (var icon in icons)
                {
                    if (icon == null || icon.iconArgs == null || icon.iconArgs.MainArgs == null) continue;
                    var ca = icon.iconArgs.MainArgs.CharacterArgs;
                    if (ca == null) continue;
                    string path = TransformPath(icon.transform);
                    if (!path.Contains("MazeHelperDecision") || !path.Contains("IconContainer")) continue;
                    if (!seen.Add(path)) continue;
                    var mc = Regex.Match(path, @"/Content/(\d+)/");
                    int card = mc.Success ? int.Parse(mc.Groups[1].Value) : -1;
                    string line = CharacterLine(db, ca);
                    if (line == null) continue;
                    sb.AppendLine(card + "\t" + line);
                    n++;
                }
                return "count=" + n + "\n" + sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 点击支援角色选择界面的第 card 张卡（Content/&lt;card&gt; 下的按钮）。
        /// 用实时组件而不是旧 UI 快照，避免候选异步加载后路径失效。
        /// </summary>
        public static string HelperClick(int card)
        {
            try
            {
                var icons = HelperDecisionIcons();
                foreach (var icon in icons)
                {
                    if (icon == null || icon.iconArgs == null || icon.iconArgs.MainArgs == null) continue;
                    if (icon.iconArgs.MainArgs.CharacterArgs == null) continue;
                    string path = TransformPath(icon.transform);
                    if (!path.Contains("MazeHelperDecision") || !path.Contains("IconContainer")) continue;
                    var mc = Regex.Match(path, @"/Content/(\d+)/");
                    if (!mc.Success || int.Parse(mc.Groups[1].Value) != card) continue;
                    Transform t = icon.transform;
                    Transform content = null;
                    while (t != null)
                    {
                        if (t.parent != null && t.parent.name == "Content" && t.name == card.ToString())
                        {
                            content = t;
                            break;
                        }
                        t = t.parent;
                    }
                    if (content == null) continue;
                    var buttons = content.GetComponentsInChildren<Button>(true);
                    Button btn = null;
                    foreach (var b in buttons)
                    {
                        if (b != null && b.name.IndexOf("Helper", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            btn = b;
                            break;
                        }
                    }
                    if (btn == null)
                    {
                        var bc = content.Find("ButtonContainer");
                        if (bc != null) btn = bc.GetComponentInChildren<Button>(true);
                    }
                    if (btn == null && buttons.Length > 0) btn = buttons[0];
                    if (btn == null) continue;
                    btn.onClick.Invoke();
                    return "clicked card " + card + " button=" + btn.name + " path=" + path;
                }
                return "card not found " + card;
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }

        /// <summary>
        /// 编队槽：位置 / masterId / Power / Level / Rarity / HpPercent / IsSupporter。
        /// 用于支援编入时选最弱/最需要替换的槽，而不是盲选 slot0。
        /// </summary>
        static bool HasSupportBadge(Transform card)
        {
            try
            {
                var tasuki = card.Find("Container/Parts/TopLeft/Tasuki");
                if (tasuki == null || !tasuki.gameObject.activeInHierarchy) return false;
                var raw = tasuki.GetComponent<RawImage>();
                return raw != null && raw.texture != null
                    && raw.texture.name.IndexOf("support", StringComparison.OrdinalIgnoreCase) >= 0;
            }
            catch { return false; }
        }

        static bool HasSelectMarker(Transform root)
        {
            try
            {
                var sel = root.Find("Container/OverlayFrame/Select");
                if (sel != null && sel.gameObject.activeInHierarchy) return true;
                foreach (var t in root.GetComponentsInChildren<Transform>(true))
                {
                    if (t == null || t.name != "Select") continue;
                    if (t.parent != null && t.parent.name == "OverlayFrame" && t.gameObject.activeInHierarchy)
                        return true;
                }
                return false;
            }
            catch { return false; }
        }

        public static string FormationSupportCards()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                if (content == null) return "no content";
                var sb = new StringBuilder();
                for (int i = 0; i < content.childCount; i++)
                {
                    var card = content.GetChild(i);
                    if (!HasSupportBadge(card)) continue;
                    long mid = 0;
                    try
                    {
                        var icon = card.GetComponentInChildren<IconBase>(true);
                        if (icon != null && icon.iconArgs != null && icon.iconArgs.MainArgs != null
                            && icon.iconArgs.MainArgs.CharacterArgs != null)
                            mid = icon.iconArgs.MainArgs.CharacterArgs.MasterId;
                    }
                    catch { }
                    if (sb.Length > 0) sb.Append(',');
                    sb.Append(i).Append(':').Append(mid);
                }
                return sb.Length == 0 ? "none" : sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        // 支援卡明细：同一 master 可能有多张不同稀有度/等级的卡。
        // 只靠 index:mid 无法区分副本；这里把每张卡的实际属性一起带出来，
        // Lua 用 mid+rarity+level 精确映射到候选卡。
        public static string FormationSupportCardsDetail()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                if (content == null) return "no content";
                var sb = new StringBuilder();
                for (int i = 0; i < content.childCount; i++)
                {
                    var card = content.GetChild(i);
                    if (!HasSupportBadge(card)) continue;
                    IconBase.IconCharacterArgs ca = null;
                    try
                    {
                        var icon = card.GetComponentInChildren<IconBase>(true);
                        if (icon != null && icon.iconArgs != null && icon.iconArgs.MainArgs != null)
                            ca = icon.iconArgs.MainArgs.CharacterArgs;
                    }
                    catch { }
                    if (ca == null) continue;
                    long mid = 0;
                    string rarity = "";
                    int level = 0;
                    long power = 0;
                    try { mid = ca.MasterId; } catch { }
                    try { rarity = ca.CharacterRarity.ToString(); } catch { }
                    try { level = ca.Level; } catch { }
                    try { if (ca.CombatPower.HasValue) power = ca.CombatPower.Value; } catch { }
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}", i, mid, rarity, level, power));
                }
                return sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        public static string FormationSelection()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                var sb = new StringBuilder();
                int selCard = -1, selSlot = -1;
                var supportCards = new List<int>();
                if (content != null)
                {
                    for (int i = 0; i < content.childCount; i++)
                    {
                        var card = content.GetChild(i);
                        if (HasSelectMarker(card)) selCard = i;
                        if (HasSupportBadge(card)) supportCards.Add(i);
                    }
                }
                var slots = org.transform.Find("PlayerPartyOrganization/Slots");
                if (slots != null)
                {
                    for (int i = 0; i < slots.childCount; i++)
                    {
                        if (HasSelectMarker(slots.GetChild(i))) { selSlot = i; break; }
                    }
                }
                sb.Append("card=").Append(selCard)
                  .Append(" slot=").Append(selSlot)
                  .Append(" support_cards=").Append(string.Join(",", supportCards.ToArray()));
                return sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        public static string DumpFormationCardVisuals()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var content = org.characterSelectionPanel.ScrollView.LoopScrollRect.content;
                var sb = new StringBuilder();
                sb.AppendLine("cards=" + (content == null ? -1 : content.childCount));

                Action<Transform, string, StringBuilder> dumpNode = null;
                dumpNode = (t, path, outSb) =>
                {
                    if (t == null) return;
                    var go = t.gameObject;
                    string name = go.name ?? "";
                    var img = go.GetComponent<Image>();
                    var raw = go.GetComponent<RawImage>();
                    var btn = go.GetComponent<Button>();
                    var txt = go.GetComponent<Text>();
                    string key = name.ToLowerInvariant();
                    bool nameHit = key.Contains("select") || key.Contains("check") || key.Contains("mark")
                        || key.Contains("focus") || key.Contains("frame") || key.Contains("overlay")
                        || key.Contains("support") || key.Contains("rental");
                    if (img != null || raw != null || btn != null || txt != null || nameHit)
                    {
                        string comp = "";
                        if (img != null)
                        {
                            string spr = "null";
                            try { if (img.sprite != null) spr = img.sprite.name; } catch { }
                            comp += string.Format(" Image(en={0},spr={1},col={2})", img.enabled, spr, img.color);
                        }
                        if (raw != null)
                        {
                            string tex = "null";
                            try { if (raw.texture != null) tex = raw.texture.name; } catch { }
                            comp += string.Format(" Raw(en={0},tex={1},col={2})", raw.enabled, tex, raw.color);
                        }
                        if (btn != null) comp += " Button(inter=" + btn.interactable + ")";
                        if (txt != null) comp += " Text(" + (txt.text ?? "").Replace("\n", " ") + ")";
                        outSb.AppendLine(string.Format("{0}\tactiveSelf={1}\tactiveHier={2}{3}",
                            path, go.activeSelf, go.activeInHierarchy, comp));
                    }
                    for (int j = 0; j < t.childCount; j++)
                    {
                        var ch = t.GetChild(j);
                        dumpNode(ch, path + "/" + (ch.name ?? "?"), outSb);
                    }
                };

                for (int i = 0; i < content.childCount; i++)
                {
                    var child = content.GetChild(i);
                    sb.AppendLine("=== card " + i + " " + child.name + " ===");
                    dumpNode(child, child.name, sb);
                }

                var slots = org.transform.Find("PlayerPartyOrganization/Slots");
                if (slots != null)
                {
                    for (int i = 0; i < slots.childCount; i++)
                    {
                        var sl = slots.GetChild(i);
                        sb.AppendLine("=== party slot " + i + " " + sl.name + " ===");
                        dumpNode(sl, sl.name, sb);
                    }
                }
                return sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        public static string DumpPartySlots()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null || org.Controller == null) return "no OrganizationComponent";
                var db = org.Controller.memoryDB ?? GetMemoryDB();
                var party = org.Controller.Party != null ? org.Controller.Party.Value : null;
                if (party == null || party.CharacterSlots == null) return "no Party";

                // 整个 dump 只建一次索引：旧实现每个槽位都全表拷贝一次。
                // 自己角色索引按需构建（大多数槽位 PartyCharacters 就能命中）。
                Dictionary<long, List<OwnCharEntry>> ownIndex = null;
                var partyIndex = BuildPartyCharIndex(db);

                var sb = new StringBuilder();
                for (int i = 0; i < party.CharacterSlots.Length; i++)
                {
                    var s = party.CharacterSlots[i];
                    if (s == null) { sb.AppendLine("slot[" + i + "] null"); continue; }
                    var c = s.Character;
                    string hp = "", lv = "", rar = "", power = "";
                    bool sup = false;
                    long mid = s.CharacterMasterId;
                    long cid = 0;
                    long realCid = 0;
                    if (c != null)
                    {
                        try { hp = c.HpPercent.HasValue ? c.HpPercent.Value.ToString() : ""; } catch { }
                        try { lv = c.Level.HasValue ? c.Level.Value.ToString() : ""; } catch { }
                        try { rar = c.Rarity.HasValue ? c.Rarity.Value.ToString() : ""; } catch { }
                        try { power = c.Power.ToString(); } catch { }
                        try { sup = c.IsSupporter; } catch { }
                        try { mid = c.CharacterMasterId; } catch { }
                        try { cid = c.CharacterId.HasValue ? c.CharacterId.Value : 0; } catch { }
                        if (cid != 0 && partyIndex.TryGetValue(cid, out var model) && model != null)
                        {
                            realCid = model.Id;
                        }
                        if (realCid == 0)
                        {
                            int lvl = 0;
                            long pwr = 0;
                            int.TryParse(lv, out lvl);
                            long.TryParse(power, out pwr);
                            if (ownIndex == null) ownIndex = GetOwnCharIndex(db);
                            realCid = FindOwnInIndex(ownIndex, mid, lvl, pwr);
                        }
                    }
                    // 名字/类型/属性/前後适正直接从 Master 表取，省掉 Lua 侧再跑一次
                    // formation_dump（那个会遍历全部角色并拼接大字符串）。
                    string name = "", ctype = "", attr = "", cpos = "";
                    if (db != null && mid > 0)
                    {
                        try
                        {
                            var m = db.CharactersMaster[mid];
                            if (m != null)
                            {
                                name = m.Name ?? "";
                                ctype = m.Type.ToString();
                                attr = m.Attribute.ToString();
                                cpos = m.PositionType.ToString();
                            }
                        }
                        catch { }
                    }
                    sb.AppendLine(string.Format("{0}\t{1}\t{2}\t{3}\t{4}\t{5}\t{6}\t{7}\t{8}\t{9}\t{10}\t{11}\t{12}\t{13}\t{14}",
                        i, s.Position, mid, s.ExistsCharacter, sup, power, lv, rar, hp, cid, realCid,
                        name, ctype, attr, cpos));
                }
                return sb.ToString();
            }
            catch (Exception e) { return "err: " + e; }
        }

        /// <summary>
        /// 在 MazeTop 界面切换区域（+1 下一个，-1 上一个）。
        /// 只改当前选择，不进入迷宫。
        /// </summary>
        public static string AreaStep(int dir)
        {
            try
            {
                var comp = UnityEngine.Object.FindObjectOfType<MazeTopComponent>();
                if (comp == null || comp.Controller == null) return "no MazeTop";
                if (dir >= 0) comp.Controller.SelectNextArea();
                else comp.Controller.SelectPreviousArea();
                return "ok";
            }
            catch (Exception e) { return "err: " + e; }
        }

        /// <summary>
        /// 只读诊断：打印 OrganizationController.Characters 与当前 Party 槽位。
        /// 不修改任何编队状态。
        /// </summary>
        public static string DumpCharacters()
        {
            try
            {
                var org = UnityEngine.Object.FindObjectOfType<OrganizationComponent>();
                if (org == null) return "no OrganizationComponent";
                var controller = org.Controller;
                if (controller == null) return "no OrganizationController";

                RefreshCharactersIfStale(controller);
                var chars = controller.Characters != null ? controller.Characters.Value : null;

                // masterId -> CharacterMaster（名字/类型/属性/前後适正）
                Func<long, string> describe = (id) =>
                {
                    try
                    {
                        var m = controller.memoryDB.CharactersMaster[id];
                        if (m == null) return "?";
                        return string.Format("{0} type={1} attr={2} pos={3}",
                            m.Name, m.Type, m.Attribute, m.PositionType);
                    }
                    catch { return "?"; }
                };

                var sb = new StringBuilder();
                sb.AppendLine("Characters=" + (chars == null ? -1 : chars.Length));
                if (chars != null)
                {
                    for (int i = 0; i < chars.Length; i++)
                    {
                        var c = chars[i];
                        if (c == null) { sb.AppendLine("[" + i + "] null"); continue; }
                        string opt = "?", trial = "?", cid = "?";
                        try { opt = c.OptionId.HasValue ? c.OptionId.Value.ToString() : "-"; } catch { opt = "ERR"; }
                        try { trial = c.TrialPartyCharacterMasterId.HasValue ? c.TrialPartyCharacterMasterId.Value.ToString() : "-"; } catch { trial = "ERR"; }
                        try { cid = c.CharacterId.HasValue ? c.CharacterId.Value.ToString() : "-"; } catch { cid = "ERR"; }
                        sb.AppendLine(string.Format("[{0}] master={1} char={2} opt={3} trial={4} supporter={5} {6}",
                            i, c.CharacterMasterId, cid, opt, trial, c.IsSupporter, describe(c.CharacterMasterId)));
                    }
                }

                var party = controller.Party != null ? controller.Party.Value : null;
                if (party != null && party.CharacterSlots != null)
                {
                    sb.AppendLine("Party slots=" + party.CharacterSlots.Length);
                    for (int i = 0; i < party.CharacterSlots.Length; i++)
                    {
                        var s = party.CharacterSlots[i];
                        if (s == null) { sb.AppendLine("slot[" + i + "] null"); continue; }
                        string so = "?";
                        try { so = s.Character != null ? (s.Character.OptionId.HasValue ? s.Character.OptionId.Value.ToString() : "-") : "nochar"; } catch { so = "ERR"; }
                        sb.AppendLine(string.Format("slot[{0}] pos={1} master={2} exists={3} opt={4} {5}",
                            i, s.Position, s.CharacterMasterId, s.ExistsCharacter, so,
                            describe(s.CharacterMasterId)));
                    }
                }
                return sb.ToString();
            }
            catch (Exception e)
            {
                return "err: " + e;
            }
        }
    }
}
