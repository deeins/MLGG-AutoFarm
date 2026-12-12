local function read_team()
    local hp, ex = {}, {}
    for _, it in ipairs(items_matching("CharacterIconContainer")) do
        local p = it.path
        -- 跳过带 (1) 后缀的重复节点，只要主数值节点
        if not p:find("/Hp/Text (TMP) (1)", 1, true) and p:find("/Hp/Text (TMP)", 1, true) then
            local v = to_pct(it.text)
            if v then hp[#hp + 1] = v end
        elseif not p:find("/Ex/Text (TMP) (1)", 1, true) and p:find("/Ex/Text (TMP)", 1, true) then
            local v = to_pct(it.text)
            if v then ex[#ex + 1] = v end
        end
    end
    return hp, ex
end

local function read_depth()
    for _, it in ipairs(items_matching("ProgressPercent/ProgressText")) do
        local a, b = strip_tags(it.text):match("(%d+)%s*/%s*(%d+)")
        if a then
            S.depth = tonumber(a)
            S.max_depth = tonumber(b)
            return true
        end
    end
    return false
end

local function avg_hp()
    if #S.hp == 0 then return -1 end
    local sum = 0
    for _, v in ipairs(S.hp) do sum = sum + v end
    return sum / #S.hp
end

local function min_hp()
    if #S.hp == 0 then return -1 end
    local m = 999
    for _, v in ipairs(S.hp) do if v < m then m = v end end
    return m
end

-- ---------- 遗物评分 ----------
-- >>> RELIC_TABLE  （由 bot/tools/scoring/relic_apply.py 从 data/scoring/relics.xlsx 生成，别手改；评级后带 * 的是手调分数）
local RELIC_TABLE = {
    ["复苏"] = { score = 120, note = "防暴毙效果一流" },   -- S
    ["擦除者"] = { score = 120, note = "有成长，前期拿到效果还不错" },   -- S
    ["欧米伽矿物"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["破损的黄金像"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["神奇金块"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["精英增幅"] = { score = 120, note = "前期看到必选的成长遗物，拿到后，有机会就需要打风险战斗" },   -- S
    ["重力子"] = { score = 120, note = "自动评级（按你的风格推断，待复核）" },   -- S
    ["最终"] = { score = 95, note = "自动评级（按你的风格推断，待复核）" },   -- B*
    ["怠惰"] = { score = 90, note = "自动评级（按你的风格推断，待复核）" },   -- B*
    ["倒计时口哨"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["共鸣"] = { score = 80, note = "虽然消耗资源，但增伤效果还不错" },   -- A
    ["力量（物理）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["原力（EN）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["原力（敏捷）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["四重选择器（未使用）"] = { score = 80, note = "未解锁。遗物选项+1，稳定的强度提升" },   -- A
    ["增幅齿轮（可爱）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（勇猛）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（机敏）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（聪慧）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["增幅（逗趣）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["失落赌注"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["强化封印（害羞）"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["强欲契约书"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["战斗同步"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["收藏家"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["暗影长袍"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["派对拼盘"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["混沌之球"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["灵魂契约书"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["爆裂"] = { score = 80, note = "能有效降低队伍损伤的遗物，优先度较高" },   -- A
    ["珍稀化石"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["绝对切断"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["肉搏连击"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["能量链接"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["脉冲齿轮"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["贪婪"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["黄金像"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["龙宫收藏"] = { score = 80, note = "自动评级（按你的风格推断，待复核）" },   -- A
    ["(名字暂时没获取到）"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["傲气"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["免疫减益"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["共鸣核心"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["军团之魂"] = { score = 50, note = "回复数值还行" },   -- B
    ["半鱼人之鳞片"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["南瓜灯"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["双重连击"] = { score = 50, note = "也就boss战可能用的出来，收益不是那么高" },   -- B
    ["增幅齿轮"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["影院套餐"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["快速代码"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["愤怒的契约书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["护甲外壳"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["新星终结"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["无声设备"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["暴食"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["暴食契约书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["极限风暴"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["欧米伽之门"] = { score = 50, note = "降低血线，比较有用" },   -- B
    ["欧米伽插头"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["死灵之书"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["沉没的宝箱"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["沉默的布谷鸟钟"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["狂暴"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["猫耳帽"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["相位转移"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["石英炼金术"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["神秘液体"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["神秘贝壳"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["精力充沛能量饮料"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["绝对领域"] = { score = 50, note = "没啥选的可以考虑" },   -- B
    ["美丽泡泡"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["落泪的女神像"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["虚空护甲"] = { score = 50, note = "伤害较高可以选" },   -- B
    ["蜂巢护盾"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["谜团圆球"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["负向位移"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["超载突袭"] = { score = 50, note = "开局可以削减一些血量，有效减轻战损" },   -- B
    ["镜面反射"] = { score = 50, note = "补点伤害" },   -- B
    ["闪耀的半鱼人之鳞片"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["零号护盾"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["风险插槽"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["驱动圣药"] = { score = 50, note = "自动评级（按你的风格推断，待复核）" },   -- B
    ["驱魔"] = { score = 50, note = "虽然消耗资源，但有效防暴毙了，数值不错" },   -- B
    ["龙宫矿核心"] = { score = 50, note = "经济类，还算有用" },   -- B
    ["下压力"] = { score = 25, note = "防暴毙用" },   -- C
    ["傲慢契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["动力流"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["可疑的金锤"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["吸收"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["哈尔护盾"] = { score = 25, note = "boss战有点用，可以降低一些伤害" },   -- C
    ["嫉妒"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["完美打击"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["巨大毒翼"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["强化封印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（EN）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（敏捷）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微型能量（物理）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（勇猛）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（可爱）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（害羞）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（机敏）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（聪慧）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["微量增幅（逗趣）"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["怠惰的契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["情绪增幅"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["护盾破碎"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["推进极限"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["新星再生"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["暗黑护盾"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["暴怒"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["核心力量"] = { score = 25, note = "数值比较低" },   -- C
    ["梦魇娃娃"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["死亡之环"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["死亡代码"] = { score = 25, note = "两个遗物换一次属性翻倍，到后期倒是可以选" },   -- C
    ["死灵烙印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["水生植物"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["沉重铁锚"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["治疗限制"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["活力核心"] = { score = 25, note = "持续恢复，有一定作用，没什么续航可以选" },   -- C
    ["烈焰地狱"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["烤肉"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["煌光之翼"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["生命之力"] = { score = 25, note = "防暴毙用" },   -- C
    ["生命核心"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["祈愿石像"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["神秘液体X"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["精炼纯水"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["脉冲"] = { score = 25, note = "不知道怪给的debuff降低的数值，缺伤害的时候可以选" },   -- C
    ["脉冲力场"] = { score = 25, note = "发动有条件，触发频率低" },   -- C
    ["色欲契约书"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["苍草盆栽"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["蠕虫粉碎"] = { score = 25, note = "防暴毙用" },   -- C
    ["诅咒之环"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["超光子驱动"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["速度封印"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["钓鱼竿"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["零度闪光"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["霜冻肉"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["鲜血法球"] = { score = 25, note = "自动评级（按你的风格推断，待复核）" },   -- C
    ["三位一体AP"] = { score = 10, note = "3回合很难进到，只有boss战有用" },   -- D
    ["不设防指虎"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["伤害减免"] = { score = 10, note = "没什么使用空间，就算用到了，自己可能也是残血了" },   -- D
    ["冰糖葫芦"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["双重元素"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["嫉妒契约书"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["小型蠕虫粉碎"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["微型相位转移"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["护甲纹章"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["护甲限制"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["斯卡拉糖葫芦"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["新星恢复"] = { score = 10, note = "用处不大" },   -- D
    ["旧羊皮纸"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（勇猛）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（可爱）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（害羞）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（机敏）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（聪慧）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["欧米伽石（逗趣）"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["生命之壳"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["生命爆发"] = { score = 10, note = "数值给的比较低，HP在迷宫没什么用，最多前期选项太烂，防暴毙" },   -- D
    ["生锈黑斧"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["神秘物件"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["系统修复"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["速度限制"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["银长刀"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["骨鱼"] = { score = 10, note = "自动评级（按你的风格推断，待复核）" },   -- D
    ["七彩的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["丰收"] = { score = 5, note = "基本不会考虑的遗物，因为休息比较少，而且也不会一直休息，要两次休息才能有收益，收益还是随机的" },   -- E
    ["共鸣核心+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["千佑留的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["反转黄金像"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["可疑铁砧"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["商店促销（未使用）"] = { score = 5, note = "脚本商店策略还不完整，暂时不考虑买" },   -- E
    ["增幅诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["学员会长的咖喱"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["微型增幅齿轮"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["护甲诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["拉米的录音机"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["擦除者＋"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["某处的钥匙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["梅露的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["欧米伽矿"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["死灵炼金"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["水晶"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["清澈泉水"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命提升"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命烙印"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["生命诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["白奈的录音笔"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["突然死亡口哨"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["粉色马卡龙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["精英增幅+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["缤纷马卡龙"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["能量电池"] = { score = 5, note = "没什么用，一般不会休息" },   -- E
    ["苍草种子"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["装甲齿轮"] = { score = 5, note = "一般不休息，没啥用" },   -- E
    ["装甲齿轮+"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的球体"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的羽翼"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["褪色的鳞片"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["速度诅咒"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["遭遇战"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["野兽肉"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["金长刀"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
    ["黏糊的泥块"] = { score = 5, note = "自动评级（按你的风格推断，待复核）" },   -- E
}
-- <<< RELIC_TABLE

-- kw 命中即加分；phase 表示只在某阶段有效：
--   early = 只在前期值钱（成长类），late = 后期更值钱（爆发类）
local RELIC_RULES = {
    { kw = { "复活", "苏生", "复生", "再生", "再起", "不屈" }, w = 90, tag = "revive" },
    { kw = { "成长", "每场战斗", "每次战斗", "战斗后", "累积", "层数" }, w = 55, tag = "growth" },
    { kw = { "最大HP", "护盾", "减伤", "受到伤害", "防御", "恢复", "回复", "治疗" }, w = 45, tag = "defense" },
    { kw = { "攻击力", "暴击", "伤害", "增幅", "技能", "AP" }, w = 40, tag = "offense" },
    { kw = { "龙宫矿", "报酬", "掉落", "金币" }, w = 25, tag = "economy" },
}

-- 迷宫阶段：按进度比例划分；不在逻辑里写 0.35/0.7
local PHASE = { early_max = 0.35, late_min = 0.7 }

local function phase_of()
    if S.max_depth <= 0 then return "mid" end
    local r = S.depth / S.max_depth
    if r <= PHASE.early_max then return "early" end
    if r >= PHASE.late_min then return "late" end
    return "mid"
end

-- 遗物类别：按名字+描述识别，用于「阶段性优先级」加权
-- 用户的策略：前期优先回复 + 防暴毙，顺带找攻击/速度；后期才堆输出
local RELIC_TAGS = {
    { tag = "revive",  kw = { "复活", "苏生", "复生", "不屈", "免死", "再起", "復活", "蘇生" } },
    { tag = "heal",    kw = { "恢复", "回复", "治疗", "治愈", "完全恢复", "最大HP", "回復", "治癒" } },
    { tag = "defense", kw = { "护盾", "减伤", "受到伤害", "防御", "装甲", "降低", "シールド", "軽減", "被ダメージ" } },
    { tag = "speed",   kw = { "速度", "行动", "行動" } },
    { tag = "attack",  kw = { "攻击力", "暴击", "技能威力", "威力", "增幅", "伤害", "攻撃力", "会心", "ダメージ" } },
    { tag = "growth",  kw = { "成长", "每场战斗", "每次战斗", "战斗后", "累积", "层数", "成長", "戦闘後", "蓄積", "スタック" } },
    { tag = "economy", kw = { "龙宫矿", "报酬", "掉落", "龍宮鉱", "報酬", "ドロップ" } },
}

local function relic_tags(card)
    -- 有 masterId 时直接用生成表（官方中文描述算出的标签），不受当前版本名字/描述翻译影响
    if card.mid and RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[card.mid] then
        return RELIC_TAGS_BY_MID[card.mid]
    end
    local text = tostring(card.name or "") .. " " .. tostring(card.detail or "")
    local out = {}
    for _, r in ipairs(RELIC_TAGS) do
        for _, k in ipairs(r.kw) do
            if text:find(k, 1, true) then
                out[r.tag] = true
                break
            end
        end
    end
    return out
end

-- 本次运行是否已经拿过某一类遗物（用名字关键词粗判）
local function owns_any(kws)
    for _, name in ipairs(S.relics) do
        local t = tostring(name)
        for _, k in ipairs(kws) do
            if t:find(k, 1, true) then return true end
        end
    end
    return false
end

local function owns_count(kws)
    local n = 0
    for _, name in ipairs(S.relics) do
        local t = tostring(name)
        for _, k in ipairs(kws) do
            if t:find(k, 1, true) then n = n + 1; break end
        end
    end
    return n
end

-- 按 masterId 判断是否已经拿过某类遗物（名字随版本/汉化变，ID 不变）
local function owns_mid(mid)
    if not mid or mid <= 0 then return false end
    for _, m in ipairs(S.relic_mids or {}) do
        if m == mid then return true end
    end
    return false
end

local function relic_has_tag(mid, tag)
    local t = RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[mid]
    return t ~= nil and t[tag] == true
end

local function owns_revive()
    for _, mid in ipairs(S.relic_mids or {}) do
        if relic_has_tag(mid, "revive") then return true end
    end
    -- 旧 DLL / ID 拿不到时退回名字关键词（官方中文仍然有效）
    return owns_any({ "复活", "苏生", "复生", "复苏", "不屈", "復活", "蘇生", "再起" })
end

local function owns_revive_count()
    local n = 0
    for _, mid in ipairs(S.relic_mids or {}) do
        if relic_has_tag(mid, "revive") then n = n + 1 end
    end
    if n > 0 then return n end
    return owns_count({ "复活", "苏生", "复生", "复苏", "不屈", "復活", "蘇生", "再起" })
end

-- 地图层的 Boss 是 5/10/15；但 ProgressText 的分子是 3/8/13（比地图层少 2）
-- 所以按进度分子取模：3/8/13 是 Boss 本体，2/7/12 是 Boss 前一层
local function boss_soon()
    local d = S.depth
    if d <= 0 then return false end
    return d % MAZE.boss_interval >= MAZE.boss_window_start
end

-- 遗物评分的固定权重：基础分 / 阶段倍率 / 保底分
local RELIC_BASE = { revive = 90, heal = 55, defense = 45, attack = 45, speed = 35, growth = 55, economy = 25 }
local RELIC_MULT = {
    early_survival = 1.3,
    early_growth = 1.25,
    early_growth_hard = 1.5,
    early_attack = 0.95,
    late_growth = 0.3,
    late_attack_speed = 1.15,
    hard_attack = 1.35,
    hard_speed = 1.2,
    hard_economy = 0.5,
    low_hp_heal = 1.3,
    low_hp_economy = 0.6,
    missing_revive = 1.4,
    revive_hard = 1.2,
    boss_revive = 1.5,
    boss_heal = 1.2,
}
local RELIC_FLOOR = { heal_low_hp = 60, revive_normal = 80, revive_hard = 110 }

local function score_relic(card, context)
    context = context or "relic"
    local tags = relic_tags(card)
    local is_life_core = (tonumber(card.mid) == 4002)
        or tostring(card.name or ""):find("生命核心", 1, true) ~= nil
    -- 生命核心的“完全恢复”只在局内商店商品上生效；
    -- 遗物三选一里的同名遗物没有回满能力，满血/残血都没有这个价值，直接按最低档。
    if is_life_core and context ~= "shop" then
        tags = {}
    end
    local phase = phase_of()
    local ahp = avg_hp()
    local hard_area = MAZE.help_hard_area or 100
    local hits = {}

    -- 基础分：优先用人工评级表；日文/汉化版名字会变，所以有 masterId 时按 ID 查
    local base
    local rated = card.name and RELIC_TABLE[card.name]
    if not rated and card.mid and RELIC_SCORE_BY_MID then
        local s = RELIC_SCORE_BY_MID[card.mid]
        if s then
            rated = { score = s }
            hits[#hits + 1] = "按ID"
        end
    end
    if rated then
        base = rated.score or 0
    else
        base = 0
        for _, tag in ipairs({ "revive", "heal", "defense", "attack", "speed", "growth", "economy" }) do
            if tags[tag] then base = base + (RELIC_BASE[tag] or 0) end
        end
    end
    if is_life_core and context ~= "shop" then
        base = 0
        hits[#hits + 1] = "遗物选择无回满"
    end

    -- 阶段性加权（用户实测策略：动态，不是固定优先级）
    local mult = 1.0
    if phase == "early" then
        if tags.heal or tags.revive or tags.defense then
            mult = mult * RELIC_MULT.early_survival
            hits[#hits + 1] = "前期生存"
        end
        if tags.growth then
            mult = mult * ((area_want() >= hard_area) and RELIC_MULT.early_growth_hard or RELIC_MULT.early_growth)
        end
        if tags.attack then mult = mult * RELIC_MULT.early_attack end
    elseif phase == "late" then
        if tags.growth then mult = mult * RELIC_MULT.late_growth end
        if tags.attack or tags.speed then mult = mult * RELIC_MULT.late_attack_speed end
    end

    -- 高难区域：伤害不够会在回合上限翻车，攻击/速度额外加权
    if area_want() >= hard_area then
        if tags.attack then mult = mult * RELIC_MULT.hard_attack; hits[#hits + 1] = "高难输出" end
        if tags.speed then mult = mult * RELIC_MULT.hard_speed end
        if tags.economy then mult = mult * RELIC_MULT.hard_economy end
    end

    -- 队伍状态加权
    if ahp >= 0 and ahp < MAZE.low_hp then
        if tags.heal or tags.defense then
            mult = mult * RELIC_MULT.low_hp_heal
            hits[#hits + 1] = "残血"
        end
        if tags.economy then mult = mult * RELIC_MULT.low_hp_economy end
    end

    -- 还没有复活/防暴毙，且过了前期：补一张保险
    if tags.revive and phase ~= "early" and not owns_revive() then
        mult = mult * RELIC_MULT.missing_revive
        hits[#hits + 1] = "缺保险"
    end

    -- 残血时，回复类保底分（评级表里被低估也要能买到）
    if tags.heal and ahp >= 0 and ahp < MAZE.heal_floor_hp and base < RELIC_FLOOR.heal_low_hp then
        base = RELIC_FLOOR.heal_low_hp
        hits[#hits + 1] = "保底回复"
    end
    local revive_floor = (area_want() >= hard_area) and RELIC_FLOOR.revive_hard or RELIC_FLOOR.revive_normal
    if tags.revive and base < revive_floor then
        base = revive_floor
        hits[#hits + 1] = "保底防暴毙"
    end
    if tags.revive and area_want() >= hard_area then
        mult = mult * RELIC_MULT.revive_hard
    end

    -- Boss 窗口：复活和回满更值钱
    if boss_soon() then
        if tags.revive and owns_revive_count() < 1 then
            mult = mult * RELIC_MULT.boss_revive
            hits[#hits + 1] = "Boss前缺复活"
        elseif tags.heal then
            mult = mult * RELIC_MULT.boss_heal
        end
    end

    local sc = base * mult
    -- 全队健康时，纯回复类（生命核心/完全恢复等）的“回满”价值为 0；
    -- 只保留最大HP等副价值，避免满血时还压过输出/遗物。
    local mhp = min_hp()
    if tags.heal and mhp >= 0 and mhp >= (MAZE.heal_healthy_hp or 90) then
        sc = sc * (MAZE.heal_healthy_mult or 0.5)
        hits[#hits + 1] = "满血降权"
    end
    if rated and rated.note and rated.note ~= "" then
        hits[#hits + 1] = "表:" .. rated.note
    end
    return sc, hits
end

local function split_tabs(line)
    -- 不用 (.-)\t：遗物描述很长时 MoonSharp 会抛 "pattern too complex"。
    -- plain find 分割，O(n)，也不会回溯。
    local f = {}
    local start = 1
    while true do
        local pos = line:find("\t", start, true)
        if not pos then
            f[#f + 1] = line:sub(start)
            break
        end
        f[#f + 1] = line:sub(start, pos - 1)
        start = pos + 1
    end
    return f
end

local function read_relic_cards()
    local cards = {}
    local function slot_of(path)
        local t = path:match("RelicCard ?%(?(%d?)%)?/Container/")
        if not t then return nil end
        if t == "" then return 1 end      -- RelicCard
        return tonumber(t) + 1            -- RelicCard (1) → 2
    end

    for _, it in ipairs(items_matching("MazeRelicSelection")) do
        local p = it.path
        local slot = nil
        if p:find("/Container/HeadText", 1, true) then
            slot = slot_of(p)
            if slot then
                cards[slot] = cards[slot] or { slot = slot }
                cards[slot].name = strip_tags(it.text)
                cards[slot].btn = p:gsub("/Container/HeadText$", "/Container")
            end
        elseif p:find("/Container/Detail/DetailText", 1, true) then
            slot = slot_of(p)
            if slot then
                cards[slot] = cards[slot] or { slot = slot }
                cards[slot].detail = strip_tags(it.text)
            end
        end
    end

    -- 新版 DLL：直接从 RelicCardComponent 读 masterId（名字随版本/汉化变，ID 不变）。
    -- 没有这个 API 时完全退回上面的文本扫描。
    if relic_cards_dump then
        local ok, txt = pcall(relic_cards_dump)
        if ok and type(txt) == "string" then
            local sawMid = false
            local okParse, errParse = pcall(function()
                local dumped = {}
                for line in txt:gmatch("[^\r\n]+") do
                    local f = split_tabs(line)
                    if #f >= 3 then
                        local path = f[6] or ""
                        local opt = tonumber(f[1])
                        local mid = tonumber(f[2]) or 0
                        -- 兜底：AssetId 里常带遗物数字 ID（relic_1001 / 1001_R…）。
                        -- 只有能查到评分/标签表时才采用，避免误用资源序号。
                        if mid == 0 then
                            local asset = tostring(f[3] or "")
                            local n = tonumber(asset:match("(%d+)"))
                            if n and ((RELIC_SCORE_BY_MID and RELIC_SCORE_BY_MID[n])
                                or (RELIC_TAGS_BY_MID and RELIC_TAGS_BY_MID[n])) then
                                mid = n
                            end
                        end
                        if mid > 0 then sawMid = true end
                        local slot = (path ~= "" and slot_of(path)) or (opt and opt + 1) or nil
                        if slot then
                            dumped[slot] = {
                                slot = slot,
                                mid = mid,
                                name = strip_tags(f[4] or ""),
                                detail = strip_tags(f[5] or ""),
                                btn = path ~= "" and path or nil,
                            }
                        end
                    end
                end
                for slot, d in pairs(dumped) do
                    local c = cards[slot] or { slot = slot }
                    if (c.name or "") == "" then c.name = d.name end
                    if (c.detail or "") == "" then c.detail = d.detail end
                    c.mid = d.mid
                    c.btn = c.btn or d.btn
                    cards[slot] = c
                end
            end)
            if not okParse then
                logf("relic_cards_dump 解析失败，退回文本扫描: %s", tostring(errParse))
            elseif not sawMid then
                logf("relic_cards_dump 没有拿到 mid: %s", txt)
            end
        end
    end

    local list = {}
    for i = 1, 3 do if cards[i] and cards[i].name and cards[i].name ~= "" then list[#list + 1] = cards[i] end end
    return list
end

local function choose_relic(cards, used)
    local best, best_score = nil, -1
    local report = {}
    for _, c in ipairs(cards) do
        if not used[c.slot] then
            local sc, hits = score_relic(c, "relic")
            report[#report + 1] = string.format("%d:%s(mid=%s)=%.0f[%s]",
                c.slot, c.name, tostring(c.mid or 0), sc, table.concat(hits, "/"))
            if sc > best_score then best, best_score = c, sc end
        end
    end
    trv("遗物评分 %s | 深度 %d/%d 均血 %.0f%%",
        table.concat(report, "  "), S.depth, S.max_depth, avg_hp())
    if best and best_score > 0 then return best, best_score end

    -- 全都没命中关键词：按保底张数
    local fb = cards[MAZE.relic_fallback] or cards[#cards]
    if fb and not used[fb.slot] then return fb, 0 end
    for _, c in ipairs(cards) do if not used[c.slot] then return c, 0 end end
    return nil, 0
end

-- ---------- 路线评分 ----------
-- 结构（2026-12-03 实测）：
--   MapScrollView Variant/Content/<列>
--     └ Container/Layout/{Top|Center|Bottom}RputeMapCard [Variant]/BackImage  ← 可点的分支卡
--          └ TextBack/Text (TMP)                                            ← "BATTLE"/"REST"/"EVENT"/"HELP"…
--   注意：Top 卡片的节点名没有 " Variant"（TopRputeMapCard/BackImage），
--   以前按 "RputeMapCard Variant/BackImage" 匹配，导致顶部那一行永远读不到，
--   于是「只剩底部 HELP 可选」，被当成唯一选项选了外援。
--   只有「当前节点」的那一列卡片是 interactable，其它列点不动
--   RouteCard/Container/HeadText = 当前已选类型；点分支卡会刷新它
-- 分支类型取「完整标签」，否则 BOSS_BATTLE 会被截成 BOSS，和 HeadText 对不上
-- 顺序有讲究：长标签必须排在短标签前面
local ROUTE_KINDS = { "RISKY_BATTLE", "BOSS_BATTLE", "ELITE_BATTLE", "BATTLE", "BOSS", "REST", "SHOP", "EVENT", "HELP" }

local function read_route_cards()
    local cards = {}
    for _, it in ipairs(items_matching("RputeMapCard")) do
        local p = it.path
        if p:find("/BackImage/TextBack/Text (TMP)", 1, true) then
            local col = tonumber(p:match("MapScrollView Variant/Content/(%d+)"))
            local row = p:match("/Layout/(%a+)RputeMapCard")
            local label = strip_tags(it.text):upper()
            local kind = nil
            for _, k in ipairs(ROUTE_KINDS) do
                if label:find(k, 1, true) then kind = k break end
            end
            if col and row and kind then
                local cardPath = p:gsub("/TextBack/Text %(TMP%)$", "")
                cards[#cards + 1] = {
                    col = col, row = row, kind = kind, path = cardPath,
                    x = it.x, y = it.y, label_x = it.x, label_y = it.y,
                }
            end
        end
    end
    return cards
end

-- 标记哪些分支卡当前可点（interactable）
local function mark_clickable(cards)
    local byPath = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        if b.path then byPath[b.path] = b end
    end
    for _, c in ipairs(cards) do
        local b = byPath[c.path]
        c.enabled = b and b.enabled or false
        if b then
            c.button_x, c.button_y = b.x, b.y
            -- x/y 保持文字标签位置；卡片 BackImage 的 Button 中心可能是整列中心，
            -- 用它做坐标点击会落到当前 Center 卡，切不到 Top/Bottom 分支。
        end
    end
    return cards
end

local function choose_route(cards)
    local ahp, mhp = avg_hp(), min_hp()
    local best, best_score = nil, -1e9
    local report = {}
    local function skipped(c)
        if c.kind == "EVENT" and not MAZE.event_on then return true end
        if c.kind == "HELP" and not MAZE.help_on then
            -- 高难区域（用户：高难一定要用支援）才把它当候选
            if not (MAZE.help_hard_only and area_want() >= (MAZE.help_hard_area or 100)) then
                return true
            end
        end
        if c.kind == "SHOP" and not MAZE.shop_on then return true end
        return false
    end

    for _, c in ipairs(cards) do
        local skip = skipped(c)
        if c.enabled and not skip then
            local sc = MAZE.route_score[c.kind] or MAZE.route_default_score
            if c.kind == "RISKY_BATTLE" then
                -- 用户策略：风险战优先（龙宫矿多），但血量不足时让位给休息/事件
                if ahp >= MAZE.risky_full_hp and mhp >= MAZE.risky_full_min_hp then
                    sc = sc + MAZE.risky_full_bonus
                elseif ahp >= MAZE.risky_mid_hp and mhp >= MAZE.risky_mid_min_hp then
                    sc = sc + MAZE.risky_mid_bonus
                else
                    sc = sc - MAZE.risky_low_penalty
                end
                -- Boss 前血量不满：不要把队伍打残进 Boss
                if boss_soon() and ahp < MAZE.risky_boss_hp then
                    sc = sc - MAZE.risky_boss_penalty
                end
                -- 高难/低胜率：第一场 Boss 前避战发育
                local area = S.last_area or area_want()
                local runs = S.area_runs[area] or 0
                local fails = S.area_early_fails[area] or 0
                local history_bad = runs >= MAZE.risk_early_min_runs
                    and fails / runs >= MAZE.risk_early_fail_rate
                local early = S.depth < MAZE.boss_progress_mod
                local hard = area >= MAZE.risk_early_avoid_area or history_bad
                local strong = ahp >= MAZE.risk_early_hp and mhp >= MAZE.risk_early_min_hp
                    and (owns_revive() or owns_mid(2001) or owns_mid(2003) or owns_mid(2004))
                if early and hard and not strong then
                    sc = sc - MAZE.risk_early_penalty
                end
                -- 有复活类遗物时，风险战的安全边际更高
                if owns_revive() then
                    sc = sc + MAZE.risky_revive_bonus
                end
                -- 风险战协同遗物：欧米伽之门（敌方 HP -25%）、黄金像（出撃给矿）
                if owns_mid(2001) or owns_mid(3011) or owns_mid(3023) or owns_mid(3030) then
                    sc = sc + MAZE.risky_synergy_bonus
                end
                -- 精英增幅：选择风险战斗可获得额外遗物，滚雪球
                if owns_mid(2003) or owns_mid(2004) then
                    sc = sc + MAZE.risky_elite_bonus
                end
            elseif c.kind == "REST" then
                if ahp < MAZE.rest_low_hp then sc = sc + MAZE.rest_low_bonus end
                -- 高难：中低血量（rest_low_hp~rest_mid_hp）也值得停下来回血
                if area_want() >= (MAZE.help_hard_area or 100)
                    and ahp >= MAZE.rest_low_hp and ahp < MAZE.rest_mid_hp then
                    sc = sc + MAZE.rest_mid_bonus
                end
                if ahp >= MAZE.rest_high_hp then sc = sc - MAZE.rest_high_penalty end
                -- Boss 前把血补满更值钱
                if boss_soon() and ahp >= 0 and ahp < MAZE.rest_boss_hp then
                    sc = sc + MAZE.rest_boss_bonus
                end
            elseif c.kind == "HELP" then
                -- 外援：借高练度角色，高难优先
                if MAZE.help_hard_only and area_want() >= (MAZE.help_hard_area or 100) then
                    sc = sc + (MAZE.help_bonus or 45)
                end
            elseif c.kind == "BATTLE" or c.kind == "BOSS" then
                if ahp >= MAZE.battle_safe_hp then sc = sc + MAZE.battle_safe_bonus end
            elseif c.kind == "EVENT" then
                if ahp < MAZE.event_low_hp then sc = sc - MAZE.event_low_penalty end
            end
            report[#report + 1] = string.format("%s=%.0f", c.kind, sc)
            if sc > best_score then best, best_score = c, sc end
        end
    end

    -- 只剩没有策略的类型（EVENT/HELP/SHOP）时不主动点，
    -- 交回 rules.txt 点右下「路线选择」走游戏默认项：
    -- 硬点这类节点等于替游戏做了个我们不会评估的决定（外援就是这样被选进去的）。
    if not best then
        local all = {}
        for _, c in ipairs(cards) do
            if c.enabled then all[#all + 1] = c.kind end
        end
        if #all > 0 then
            tr("路线只剩无策略类型（%s），交回规则点默认", table.concat(all, "/"))
            return nil, -1e9
        end
    end

    if #report == 0 then return nil, -1e9 end
    trv("路线评分 %s | 深度 %d/%d 均血 %.0f%%",
        table.concat(report, " "), S.depth, S.max_depth, ahp)
    return best, best_score
end
local function current_route_head()
    for _, it in ipairs(items_matching("MazeRouteSelection/Container/RouteCard/Container/HeadText")) do
        return strip_tags(it.text):upper()
    end
    return ""
end

-- 轮询等 HeadText 变成目标类型（文本扫描约 1.5 秒一次，不能点完立刻读）
local function wait_route_head(kind, timeout)
    local n = math.floor((timeout or 3.0) / 0.3)
    for _ = 1, n do
        if current_route_head() == kind then return true end
        wait(0.3)
    end
    return current_route_head() == kind
end

-- ---------- 各界面处理 ----------
local handling = nil          -- 当前脚本正在接管的界面
local handle_since = 0
local relic_used = {}
local relic_try = 0
local relic_since = nil

local function release(s)
    if handling then
        handling = nil
        relic_since = nil
        block_rules(false)
        tr("交回 rules.txt（离开 %s）", tostring(s))
    end
end

local function handle_relic()
    local ok, err = pcall(function()
        -- 超时/次数保护：脚本卡在遗物界面时把控制权还给 rules.txt，别把跑图卡死
        if relic_since == nil then relic_since = clock and clock() or 0; relic_try = 0 end
        if clock and (clock() - relic_since) > 8.0 then
            logf("遗物界面处理超时，交回 rules.txt")
            relic_used = {}; relic_since = nil; release("选遗物")
            return
        end
        if relic_try >= 4 then
            logf("遗物已尝试 %d 次仍未离开，交回 rules.txt", relic_try)
            relic_used = {}; relic_try = 0; relic_since = nil; release("选遗物")
            return
        end

        block_rules(true)
        handling = "选遗物"
        local hp, ex = read_team()
        if #hp > 0 then S.hp = hp end
        if #ex > 0 then S.ex = ex end
        read_depth()

        local cards = read_relic_cards()
        if #cards == 0 then
            -- 界面还没渲染完整，下一轮再看
            return
        end
        local pick, score = choose_relic(cards, relic_used)
        if not pick then
            relic_used = {}
            pick, score = choose_relic(cards, relic_used)
        end
        if not pick then return end

        relic_try = relic_try + 1
        relic_used[pick.slot] = true
        tr("选遗物 #%d「%s」（分 %.0f）", pick.slot, tostring(pick.name), score)
        -- 多语言下名字不可靠：优先走组件路径，失败再按名字兜底
        if pick.btn then
            click(pick.btn)
        else
            click_label(pick.name)
        end
        wait(1.0)
        if screen() == "选遗物" then
            if pick.btn then
                click_label(pick.name)
            else
                click(pick.btn)
            end
            wait(0.8)
        end
        if screen() ~= "选遗物" then
            S.relics[#S.relics + 1] = pick.name
            S.relic_mids = S.relic_mids or {}
            S.relic_mids[#S.relic_mids + 1] = tonumber(pick.mid) or 0
            relic_used = {}
            relic_try = 0
            relic_since = nil
            release("选遗物")
        end
    end)
    if not ok then logf("handle_relic 出错: %s", tostring(err)) end
end

local route_try = 0
local route_since = nil
local route_obs_sig = ""

local function handle_route()
    local ok, err = pcall(function()
        -- 路线界面也在读队伍状态，顺手更新一次
        local hp = read_team()
        if #hp > 0 then S.hp = hp end
        read_depth()

        local cards = mark_clickable(read_route_cards())
        local pick, score = choose_route(cards)

        if not pick then
            -- 认不出可点的分支：不接管，让 rules.txt 走默认
            if handling then release("路线选择") end
            return
        end

        if not MAZE.route_on then
            local sig = pick.kind .. "@" .. tostring(pick.col)
            if sig ~= route_obs_sig then
                route_obs_sig = sig
                logf("路线（只观察）：可点 %s，分 %.0f", pick.kind, score)
            end
            return
        end

        if route_since == nil then route_since = clock and clock() or 0; route_try = 0 end
        if clock and (clock() - route_since) > 12.0 then
            logf("路线处理超时，交回 rules.txt")
            route_since = nil; route_try = 0; release("路线选择")
            return
        end
        if route_try >= 4 then
            logf("路线已尝试 %d 次仍未离开，交回 rules.txt", route_try)
            route_since = nil; route_try = 0; release("路线选择")
            return
        end

        block_rules(true)
        handling = "路线选择"

        -- 点路线卡，然后循环等 HeadText 真的变成目标类型再确认。
        -- HeadText 快照约 1.5 秒刷新一次，最多等约 3.6 秒；
        -- 中途每隔 1.2 秒补点一次，避免第一次点击被吞。
        local head = current_route_head()
        route_try = route_try + 1
        tr("选路线 %s（分 %.0f，当前 %s）→ 点卡片 %s", pick.kind, score, head, tostring(pick.path))
        -- 路线卡的选中处理可能在 EventTrigger/父节点上，Button.onClick 不一定负责选中。
        -- 统一使用真实鼠标点击卡片 Button 中心；老 DLL 没有 click_real_at 时退回路径点击。
        local vp = viewport and viewport() or { w = 1920, h = 1080 }
        local function click_route_card()
            if click_real_at and pick.button_x and pick.button_y then
                tr("路线点击：真实鼠标 button=%.0f,%.0f kind=%s", pick.button_x, pick.button_y, tostring(pick.kind))
                click_real_at(pick.button_x / vp.w, pick.button_y / vp.h)
            else
                tr("路线点击：路径 kind=%s path=%s", tostring(pick.kind), tostring(pick.path))
                click(pick.path)
            end
        end
        click_route_card()
        local matched = false
        for attempt = 1, 8 do
            if current_route_head() == pick.kind then
                matched = true
                break
            end
            wait(0.3)
            if attempt == 4 then click_route_card() end
        end
        if matched then
            tr("路线已选中 %s", pick.kind)
        else
            tr("等待路线 %s 超时，当前 %s，按现状确认", pick.kind, current_route_head())
        end

        if screen() == "路线选择" then
            click("RouteSelectButton")
            wait(1.2)
        end
        if screen() ~= "路线选择" then
            route_since = nil; route_try = 0
            release("路线选择")
        end
    end)
    if not ok then logf("handle_route 出错: %s", tostring(err)) end
end

-- ---------- 迷宫事件（MazeEvent：休息「片刻安宁」/ 选项事件）----------
-- screen() 对这类界面只认得「未知」，所以按路径判断。
-- 结构（实测）：
--   选项页：MazeEvent/Container/DecisionContainer/DecisionLayout/Selections/SelectionContainerN/SelectionN
--   结果页：MazeEvent/Container/OutcomeContainer/ButtonContainer/Button Variant Next
--   坑：结果页里仍然留着选项文字（例如「进行休息」），所以必须先判结果页。
local EVENT_ROOT = "GameUi/Maze/MazeEvent/"

local function is_event_screen()
    for _, it in ipairs(items_matching(EVENT_ROOT)) do
        if it.path and it.path:find("/Container/", 1, true) then return true end
    end
    return false
end

local function event_outcome_button()
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(EVENT_ROOT, 1, true) and p:find("OutcomeContainer/ButtonContainer/Button Variant Next", 1, true) then
            return b
        end
    end
    return nil
end

local function event_options()
    local labels = {}
    for _, it in ipairs(items_matching(EVENT_ROOT)) do
        local p = it.path or ""
        local base = p:match("^(.-/Selections/SelectionContainer%d+/Selection%d+)/Text")
        if base then labels[base] = strip_tags(it.text) end
    end

    local out = {}
    for _, b in ipairs(buttons and buttons() or {}) do
        local p = b.path or ""
        if p:find(EVENT_ROOT, 1, true) then
            local base = p:match("^(.-/Selections/SelectionContainer(%d+)/Selection(%d+))$")
            if base then
                out[#out + 1] = {
                    path = p,
                    label = labels[base] or strip_tags(b.label or ""),
                    group = tonumber(b.path:match("SelectionContainer(%d+)") or "0"),
                }
            end
        end
    end
    return out
end

local EVENT_PREFER = { "遗物", "宝物", "宝箱", "龙宫矿", "强化", "获得", "报酬", "攻击力", "技能",
                       "遺物", "レリック", "寶物", "龍宮鉱", "強化", "獲得", "報酬", "攻撃力", "スキル" }
local EVENT_AVOID = { "休息", "休整", "睡眠", "离开", "放弃", "撤退",
                      "休憩", "離脱", "諦め", "撤退" }

local function score_event_option(opt)
    local label = opt.label or ""
    local sc = 0
    for _, k in ipairs(EVENT_PREFER) do
        if label:find(k, 1, true) then sc = sc + 30 end
    end
    for _, k in ipairs(EVENT_AVOID) do
        if label:find(k, 1, true) then
            sc = sc - 25
            -- 残血时休息才有意义
            if avg_hp() >= 0 and avg_hp() < 55 then sc = sc + 40 end
        end
    end
    return sc
end

local event_try = 0
local event_since = nil
local event_option_done = false

-- 事件界面的按钮优先直接触发 onClick。
-- 原因：结果页的父 CanvasGroup 可能 interactable=false，指针点击只会触发
-- SoundEffectOnClick（能听到音效），但 Button.OnPointerClick 会拒绝调用 onClick。
-- 直接 onClick 可以绕过这层拦截；旧 DLL 没有 click_direct 时回退到普通 click。
local function click_event(sub)
    if click_direct then
        local ok = click_direct(sub)
        if ok then return true end
    end
    -- 旧 DLL 没有 click_direct 时，用按钮中心做一次 UI 射线点击。
    -- 这能命中按钮的实际子节点/命中区域，避免只触发表现层音效。
    if click_at and buttons and viewport then
        local vp = viewport()
        if vp and vp.w and vp.h and vp.w > 0 and vp.h > 0 then
            for _, b in ipairs(buttons()) do
                if (b.path or ""):find(sub, 1, true) then
                    click_at(b.x / vp.w, b.y / vp.h)
                    return true
                end
            end
        end
    end
    click(sub)
    return true
end

local function leave_event()
    event_since = nil
    event_try = 0
    event_option_done = false
    release("事件")
end

local function handle_event()
    local ok, err = pcall(function()
        if event_since == nil then
            event_since = clock and clock() or 0
            event_try = 0
            event_option_done = false
        end
        if clock and (clock() - event_since) > 12.0 then
            tr("事件界面处理超时，交回 rules.txt")
            leave_event()
            return
        end
        if event_try >= 4 then
            tr("事件已尝试 %d 次仍未离开，交回 rules.txt", event_try)
            leave_event()
            return
        end

        block_rules(true)
        handling = "事件"

        local hp = read_team()
        if #hp > 0 then S.hp = hp end
        read_depth()

        local opts = event_options()
        local nx = event_outcome_button()

        -- 先点可见的选项卡：OutcomeContainer 可能是隐藏的预加载层
        -- （CanvasGroup alpha=0 / blocksRaycasts=false），此时 Next 只会响音效，
        -- 真正的动作在可见的 SelectionN 上。
        if #opts > 0 and not event_option_done then
            local best, best_score, report = nil, -1e9, {}
            for _, o in ipairs(opts) do
                local sc = score_event_option(o)
                report[#report + 1] = string.format("%s=%.0f", o.label, sc)
                if sc > best_score then best, best_score = o, sc end
            end
            if best then
                event_try = event_try + 1
                tr("事件选项：%s → 选「%s」(%.0f)", table.concat(report, " / "), best.label, best_score)
                click_event(best.path)
                event_option_done = true
                wait(1.5)
                if not is_event_screen() then leave_event(); return end
                -- 选完选项后结果层才会显示/可交互，再点「下一步」
                nx = event_outcome_button()
                if nx then
                    event_try = event_try + 1
                    tr("事件结果页 → 下一步（均血 %.0f%%）", avg_hp())
                    click_event("OutcomeContainer/ButtonContainer/Button Variant Next")
                    wait(1.3)
                end
                if not is_event_screen() then leave_event() end
                return
            end
        end

        -- 结果页 / 没有选项的界面：点下一步
        if nx then
            event_try = event_try + 1
            tr("事件结果页 → 下一步（均血 %.0f%%）", avg_hp())
            click_event("OutcomeContainer/ButtonContainer/Button Variant Next")
            wait(1.3)
            if not is_event_screen() then leave_event() end
            return
        end
    end)
    if not ok then logf("handle_event 出错: %s", tostring(err)) end
end

