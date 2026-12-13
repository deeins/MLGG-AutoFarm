#include "Config.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

namespace
{
QJsonArray toJson(const QVector<ShopItem> &items)
{
    QJsonArray a;
    for (const auto &it : items)
    {
        QJsonObject o;
        if (!it.id.isEmpty())
            o["id"] = it.id;
        o["name"] = it.name;
        o["enabled"] = it.enabled;
        o["percent"] = it.percent;
        o["targetLevel"] = it.targetLevel;
        o["maxLevel"] = it.maxLevel;
        a.append(o);
    }
    return a;
}

QVector<ShopItem> itemsFromJson(const QJsonArray &a)
{
    QVector<ShopItem> out;
    for (const auto &v : a)
    {
        const auto o = v.toObject();
        ShopItem it;
        it.id = o["id"].toString();
        it.name = o["name"].toString();
        it.enabled = o["enabled"].toBool(true);
        it.percent = o["percent"].toInt(100);
        it.targetLevel = o["targetLevel"].toInt(0);
        it.maxLevel = o["maxLevel"].toBool(false);
        out.append(it);
    }
    return out;
}

QJsonArray subsToJson(const QVector<ShopSub> &subs)
{
    QJsonArray a;
    for (const auto &s : subs)
    {
        QJsonObject o;
        if (!s.id.isEmpty())
            o["id"] = s.id;
        o["name"] = s.name;
        o["enabled"] = s.enabled;
        o["items"] = toJson(s.items);
        a.append(o);
    }
    return a;
}

QVector<ShopSub> subsFromJson(const QJsonArray &a)
{
    QVector<ShopSub> out;
    for (const auto &v : a)
    {
        const auto o = v.toObject();
        ShopSub s;
        s.id = o["id"].toString();
        s.name = o["name"].toString();
        s.enabled = o["enabled"].toBool(true);
        s.items = itemsFromJson(o["items"].toArray());
        out.append(s);
    }
    return out;
}

ShopItem mkItem(const QString &name, bool enabled = true, int percent = 100)
{
    ShopItem it;
    it.name = name;
    it.enabled = enabled;
    it.percent = percent;
    return it;
}

ShopSub mkSub(const QString &name, const QVector<ShopItem> &items = {})
{
    ShopSub s;
    s.name = name;
    s.items = items;
    return s;
}

// ---------------------------------------------------------------- 内置 ID
// config.json v3 给每个商品/子类/选项加稳定 id；id 只用来查名称目录和多语言显示，
// 存储的 name/value 仍是中文 canonical，Lua 侧现有匹配不受影响。
struct BuiltinSubId
{
    const char *cat;
    const char *name;
    const char *id;
};

struct BuiltinItemId
{
    const char *cat;
    const char *sub;
    const char *name;
    const char *id;
};

const BuiltinSubId kBuiltinSubs[] = {
    {"daily", "技能报告I", "daily.report_1"},
    {"daily", "技能报告II", "daily.report_2"},
    {"daily", "磁盘", "daily.disk"},
    {"daily", "单元", "daily.unit"},
    {"equipment", "物理型", "equipment.phys"},
    {"equipment", "EN型", "equipment.en"},
    {"equipment", "敏捷型", "equipment.agile"},
    {"artifact", "物理型", "artifact.phys"},
    {"artifact", "EN型", "artifact.en"},
    {"artifact", "敏捷型", "artifact.agile"},
};

const BuiltinItemId kBuiltinItems[] = {
    // 每日：技能报告 I
    {"daily", "技能报告I", "机敏技能报告Ⅰ", "daily.report_1.clever"},
    {"daily", "技能报告I", "逗趣技能报告I", "daily.report_1.comical"},
    {"daily", "技能报告I", "可爱技能报告I", "daily.report_1.cute"},
    {"daily", "技能报告I", "害羞技能报告I", "daily.report_1.shy"},
    {"daily", "技能报告I", "聪慧技能报告Ⅰ", "daily.report_1.smart"},
    {"daily", "技能报告I", "勇猛技能报告I", "daily.report_1.brave"},
    // 每日：技能报告 II
    {"daily", "技能报告II", "机敏技能报告Ⅱ", "daily.report_2.clever"},
    {"daily", "技能报告II", "逗趣技能报告II", "daily.report_2.comical"},
    {"daily", "技能报告II", "可爱技能报告II", "daily.report_2.cute"},
    {"daily", "技能报告II", "害羞技能报告II", "daily.report_2.shy"},
    {"daily", "技能报告II", "聪慧技能报告Ⅱ", "daily.report_2.smart"},
    {"daily", "技能报告II", "勇猛技能报告II", "daily.report_2.brave"},
    // 每日：磁盘 / 单元
    {"daily", "磁盘", "更新盘", "daily.disk.update"},
    {"daily", "单元", "更新单元", "daily.unit.update"},
    // 类型装备
    {"equipment", "物理型", "物理型装备：喷气发动机", "equipment.phys.jet"},
    {"equipment", "物理型", "物理型专用电池", "equipment.phys.battery"},
    {"equipment", "物理型", "物理型装备驱动器", "equipment.phys.actuator"},
    {"equipment", "物理型", "物理型装备传感器", "equipment.phys.sensor"},
    {"equipment", "EN型", "EN型装备：喷气发动机", "equipment.en.jet"},
    {"equipment", "EN型", "EN型专用电池", "equipment.en.battery"},
    {"equipment", "EN型", "EN型装备驱动器", "equipment.en.actuator"},
    {"equipment", "EN型", "EN型装备传感器", "equipment.en.sensor"},
    {"equipment", "敏捷型", "敏捷型装备：喷气发动机", "equipment.agile.jet"},
    {"equipment", "敏捷型", "敏捷型专用电池", "equipment.agile.battery"},
    {"equipment", "敏捷型", "敏捷型装备：驱动器", "equipment.agile.actuator"},
    {"equipment", "敏捷型", "敏捷型装备传感器", "equipment.agile.sensor"},
    // 圣遗物
    {"artifact", "物理型", "圣遗物【暴击率】", "artifact.phys.crit"},
    {"artifact", "物理型", "圣遗物【行动速度】", "artifact.phys.speed"},
    {"artifact", "物理型", "圣遗物【防御力】", "artifact.phys.def"},
    {"artifact", "物理型", "圣遗物【攻击力】", "artifact.phys.atk"},
    {"artifact", "物理型", "圣遗物【HP】", "artifact.phys.hp"},
    {"artifact", "EN型", "圣遗物【暴击率】", "artifact.en.crit"},
    {"artifact", "EN型", "圣遗物【行动速度】", "artifact.en.speed"},
    {"artifact", "EN型", "圣遗物【防御力】", "artifact.en.def"},
    {"artifact", "EN型", "圣遗物【攻击力】", "artifact.en.atk"},
    {"artifact", "EN型", "圣遗物【HP】", "artifact.en.hp"},
    {"artifact", "敏捷型", "圣遗物【暴击率】", "artifact.agile.crit"},
    {"artifact", "敏捷型", "圣遗物【行动速度】", "artifact.agile.speed"},
    {"artifact", "敏捷型", "圣遗物【防御力】", "artifact.agile.def"},
    {"artifact", "敏捷型", "圣遗物【攻击力】", "artifact.agile.atk"},
    {"artifact", "敏捷型", "圣遗物【HP】", "artifact.agile.hp"},
    // 圣遗物结晶（201 层起追加，三个子类各 3 种）
    {"artifact", "物理型", "圣遗物结晶【HP】", "artifact.phys.crystal_hp"},
    {"artifact", "物理型", "圣遗物结晶【攻击力】", "artifact.phys.crystal_atk"},
    {"artifact", "物理型", "圣遗物结晶【防御力】", "artifact.phys.crystal_def"},
    {"artifact", "EN型", "圣遗物结晶【HP】", "artifact.en.crystal_hp"},
    {"artifact", "EN型", "圣遗物结晶【攻击力】", "artifact.en.crystal_atk"},
    {"artifact", "EN型", "圣遗物结晶【防御力】", "artifact.en.crystal_def"},
    {"artifact", "敏捷型", "圣遗物结晶【HP】", "artifact.agile.crystal_hp"},
    {"artifact", "敏捷型", "圣遗物结晶【攻击力】", "artifact.agile.crystal_atk"},
    {"artifact", "敏捷型", "圣遗物结晶【防御力】", "artifact.agile.crystal_def"},
    // 采掘
    {"mining", "", "采掘效率 (资金)", "mining.fund"},
    {"mining", "", "采掘效率 (技术报告)", "mining.tech"},
    {"mining", "", "采掘效率 (训练报告)", "mining.training"},
};

QString lookupSubId(const QString &cat, const QString &name)
{
    for (const auto &s : kBuiltinSubs)
        if (cat == QLatin1String(s.cat) && name == QString::fromUtf8(s.name))
            return QString::fromUtf8(s.id);
    return QString();
}

QString lookupItemId(const QString &cat, const QString &sub, const QString &name)
{
    for (const auto &it : kBuiltinItems)
        if (cat == QLatin1String(it.cat) && sub == QString::fromUtf8(it.sub)
            && name == QString::fromUtf8(it.name))
            return QString::fromUtf8(it.id);
    return QString();
}

QString lookupModeId(const QString &value)
{
    if (value == QString::fromUtf8("固定次数")) return QStringLiteral("fixed");
    if (value == QString::fromUtf8("目标完成")) return QStringLiteral("until_done");
    if (value == QString::fromUtf8("目标完成（不设上限）")) return QStringLiteral("until_goal");
    return QString();
}

// 旧配置的刷取模式只有两项；v4 追加「目标完成（不设上限）」。
// 只补缺项，用户自己加的选项保持原顺序。
void ensureLoopModes(AppConfig &cfg)
{
    const QString noLimit = QString::fromUtf8("目标完成（不设上限）");
    for (auto &d : cfg.dungeons)
    {
        for (auto &p : d.params)
        {
            if (p.key != "loops_mode")
                continue;
            if (!p.options.contains(noLimit))
                p.options << noLimit;
            if (p.optionIds.size() != p.options.size())
            {
                p.optionIds.clear();
                for (const auto &o : p.options)
                    p.optionIds << lookupModeId(o);
            }
        }
    }
}

// v4：201 层起圣遗物每子类追加 3 种「圣遗物结晶」。
// 只在从旧版本升级时补一次，之后用户删掉不会每次加载又冒出来。
void ensureCrystalArtifacts(AppConfig &cfg)
{
    struct CrystalDef
    {
        const char *sub;
        const char *name;
        const char *id;
    };
    static const CrystalDef defs[] = {
        {"物理型", "圣遗物结晶【HP】", "artifact.phys.crystal_hp"},
        {"物理型", "圣遗物结晶【攻击力】", "artifact.phys.crystal_atk"},
        {"物理型", "圣遗物结晶【防御力】", "artifact.phys.crystal_def"},
        {"EN型", "圣遗物结晶【HP】", "artifact.en.crystal_hp"},
        {"EN型", "圣遗物结晶【攻击力】", "artifact.en.crystal_atk"},
        {"EN型", "圣遗物结晶【防御力】", "artifact.en.crystal_def"},
        {"敏捷型", "圣遗物结晶【HP】", "artifact.agile.crystal_hp"},
        {"敏捷型", "圣遗物结晶【攻击力】", "artifact.agile.crystal_atk"},
        {"敏捷型", "圣遗物结晶【防御力】", "artifact.agile.crystal_def"},
    };

    for (auto &d : cfg.dungeons)
    {
        if (!d.hasShop)
            continue;
        for (auto &sub : d.shop.artifact)
        {
            for (const auto &def : defs)
            {
                if (sub.name != QString::fromUtf8(def.sub))
                    continue;
                const QString name = QString::fromUtf8(def.name);
                const QString id = QString::fromUtf8(def.id);
                bool found = false;
                for (const auto &it : sub.items)
                {
                    if (it.id == id || it.name == name)
                    {
                        found = true;
                        break;
                    }
                }
                if (found)
                    continue;
                ShopItem it;
                it.id = id;
                it.name = name;
                it.enabled = true;
                it.percent = 100;
                it.maxLevel = true;   // 新商品初始 20 级：默认按满级刷，不依赖等级公式
                sub.items.append(it);
            }
        }
    }
}


// 给缺 id 的旧配置补 id；幂等，已经是 v4 的配置不会被改动。
void assignBuiltinIds(AppConfig &cfg)
{
    for (auto &d : cfg.dungeons)
    {
        if (!d.hasShop)
            continue;
        auto fixSubs = [](QVector<ShopSub> &subs, const QString &cat) {
            for (auto &sub : subs)
            {
                if (sub.id.isEmpty())
                    sub.id = lookupSubId(cat, sub.name);
                for (auto &it : sub.items)
                    if (it.id.isEmpty())
                        it.id = lookupItemId(cat, sub.name, it.name);
            }
        };
        fixSubs(d.shop.daily, QStringLiteral("daily"));
        fixSubs(d.shop.equipment, QStringLiteral("equipment"));
        fixSubs(d.shop.artifact, QStringLiteral("artifact"));
        for (auto &it : d.shop.mining)
            if (it.id.isEmpty())
                it.id = lookupItemId(QStringLiteral("mining"), QString(), it.name);

        for (auto &p : d.params)
        {
            if (p.options.isEmpty())
                continue;
            if (p.optionIds.size() == p.options.size())
                continue;
            p.optionIds.clear();
            for (const auto &o : p.options)
                p.optionIds << lookupModeId(o);
        }
    }
    if (cfg.version < 4)
        cfg.version = 4;
}
} // namespace

AppConfig ConfigStore::load(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return defaults();

    const auto doc = QJsonDocument::fromJson(f.readAll());
    if (!doc.isObject())
        return defaults();

    const auto root = doc.object();
    AppConfig cfg;
    cfg.version = root["version"].toInt(4);
    cfg.activeDungeon = root["activeDungeon"].toString();
    cfg.textProfile = root["textProfile"].toString(QStringLiteral("auto"));
    if (cfg.textProfile.isEmpty())
        cfg.textProfile = QStringLiteral("auto");

    for (const auto &v : root["dungeons"].toArray())
    {
        const auto o = v.toObject();
        Dungeon d;
        d.id = o["id"].toString();
        d.name = o["name"].toString();
        d.enabled = o["enabled"].toBool(true);
        d.storyAuto = o["storyAuto"].toBool(false);

        for (const auto &pv : o["params"].toArray())
        {
            const auto po = pv.toObject();
            Param p;
            p.key = po["key"].toString();
            p.label = po["label"].toString();
            p.type = po["type"].toString("int");
            p.min = po["min"].toInt(1);
            p.max = po["max"].toInt(99);
            for (const auto &ov : po["options"].toArray())
                p.options << ov.toString();
            for (const auto &ov : po["optionIds"].toArray())
                p.optionIds << ov.toString();
            p.value = po["value"].toString();
            // 旧配置里 area.max 还是 200；升级后要允许 200+ 区域，不能沿用旧上限。
            if (p.key == "area" && p.max < 999) p.max = 999;
            d.params.append(p);
        }

        if (o.contains("shop"))
        {
            d.hasShop = true;
            const auto so = o["shop"].toObject();
            auto &s = d.shop;
            s.type = so["type"].toString("tuneup");
            for (const auto &cv : so["categoryOrder"].toArray())
                s.categoryOrder << cv.toString();
            for (const auto &dv : so["disabledCategories"].toArray())
                s.disabledCategories << dv.toString();
            if (s.categoryOrder.isEmpty())
                s.categoryOrder = {"daily", "equipment", "artifact", "mining"};
            const auto daily = so["daily"].toObject();
            s.dailyMode = daily["mode"].toString("percent");
            s.daily = subsFromJson(daily["subcategories"].toArray());
            s.equipment = subsFromJson(so["equipment"].toArray());
            s.artifact = subsFromJson(so["artifact"].toArray());
            s.mining = itemsFromJson(so["mining"].toArray());
        }

        cfg.dungeons.append(d);
    }

    if (cfg.dungeons.isEmpty())
        return defaults();
    if (cfg.activeDungeon.isEmpty())
        cfg.activeDungeon = cfg.dungeons.first().id;
    // v4 迁移：先补新的刷取模式，再给旧配置补圣遗物结晶，最后补内置 ID。
    const bool upgradeV4 = cfg.version < 4;
    ensureLoopModes(cfg);
    if (upgradeV4)
        ensureCrystalArtifacts(cfg);
    // 旧配置（v2 及更早）没有 id：按 (分类, 子类名, 商品名) 补上内置 ID。
    assignBuiltinIds(cfg);
    return cfg;
}

void ConfigStore::save(const QString &path, const AppConfig &cfg)
{
    QJsonObject root;
    root["version"] = cfg.version;
    root["activeDungeon"] = cfg.activeDungeon;
    root["textProfile"] = cfg.textProfile.isEmpty() ? QStringLiteral("auto") : cfg.textProfile;

    QJsonArray dungeons;
    for (const auto &d : cfg.dungeons)
    {
        QJsonObject o;
        o["id"] = d.id;
        o["name"] = d.name;
        o["enabled"] = d.enabled;
        o["storyAuto"] = d.storyAuto;

        QJsonArray params;
        for (const auto &p : d.params)
        {
            QJsonObject po;
            po["key"] = p.key;
            po["label"] = p.label;
            po["type"] = p.type;
            po["min"] = p.min;
            po["max"] = p.max;
            if (!p.options.isEmpty())
            {
                QJsonArray opts;
                for (const auto &x : p.options)
                    opts.append(x);
                po["options"] = opts;
            }
            if (p.optionIds.size() == p.options.size() && !p.optionIds.isEmpty())
            {
                QJsonArray ids;
                for (const auto &x : p.optionIds)
                    ids.append(x);
                po["optionIds"] = ids;
            }
            po["value"] = p.value;
            params.append(po);
        }
        o["params"] = params;

        if (d.hasShop)
        {
            const auto &s = d.shop;
            QJsonObject so;
            so["type"] = s.type;
            QJsonArray order;
            for (const auto &c : s.categoryOrder)
                order.append(c);
            so["categoryOrder"] = order;
            QJsonArray disabled;
            for (const auto &dc : s.disabledCategories)
                disabled.append(dc);
            so["disabledCategories"] = disabled;

            QJsonObject daily;
            daily["mode"] = s.dailyMode;
            daily["subcategories"] = subsToJson(s.daily);
            so["daily"] = daily;

            so["equipment"] = subsToJson(s.equipment);
            so["artifact"] = subsToJson(s.artifact);
            so["mining"] = toJson(s.mining);
            o["shop"] = so;
        }
        dungeons.append(o);
    }
    root["dungeons"] = dungeons;

    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile f(path);
    if (f.open(QIODevice::WriteOnly))
    {
        f.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
        f.commit();
    }
}

RuntimeStatus ConfigStore::loadStatus(const QString &path)
{
    RuntimeStatus st;
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return st;
    const auto doc = QJsonDocument::fromJson(f.readAll());
    if (!doc.isObject())
        return st;
    const auto o = doc.object();
    st.running = o["running"].toBool();
    st.paused = o["paused"].toBool();
    st.screen = o["screen"].toString();
    st.loop = o["loop"].toInt();
    st.loops = o["loops"].toInt();
    st.ore = static_cast<qint64>(o["ore"].toDouble());
    st.lastAction = o["lastAction"].toString();

    const auto meta = o["itemMeta"].toObject();
    for (auto it = meta.begin(); it != meta.end(); ++it)
        st.itemMeta[it.key()] = it.value().toString();

    const auto price = o["itemPrice"].toObject();
    for (auto it = price.begin(); it != price.end(); ++it)
        st.itemPrice[it.key()] = it.value().toInt();

    const auto daily = o["dailyRemaining"].toObject();
    for (auto it = daily.begin(); it != daily.end(); ++it)
        st.dailyRemaining[it.key()] = it.value().toInt();

    st.dailyRaw = o["dailyRaw"].toString();
    st.stop = o["stop"].toString();
    st.stopAt = o["stopAt"].toString();
    st.notice = o["notice"].toString();
    st.noticeAt = o["noticeAt"].toString();
    st.hint = o["hint"].toString();

    return st;
}

AppConfig ConfigStore::defaults()
{
    AppConfig cfg;
    cfg.activeDungeon = "maze";

    Dungeon d;
    d.id = "maze";
    d.name = QStringLiteral("迷宫探索");

    Param loops;
    loops.key = "loops";
    loops.label = QStringLiteral("循环次数 / 上限");
    loops.type = "int";
    loops.min = 1;
    loops.max = 99;
    loops.value = "3";

    Param loopsMode;
    loopsMode.key = "loops_mode";
    loopsMode.label = QStringLiteral("刷取模式");
    loopsMode.type = "cycle";
    loopsMode.options = {QStringLiteral("固定次数"), QStringLiteral("目标完成"),
                         QStringLiteral("目标完成（不设上限）")};
    loopsMode.optionIds = {QStringLiteral("fixed"), QStringLiteral("until_done"),
                           QStringLiteral("until_goal")};
    loopsMode.value = QStringLiteral("固定次数");

    Param area;
    area.key = "area";
    area.label = QStringLiteral("区域");
    area.type = "int";
    area.min = 1;
    area.max = 999;   // 游戏已有 200+ 区域；200 不再是硬上限
    area.value = "90";

    d.params = {loops, loopsMode, area};

    d.hasShop = true;
    auto &s = d.shop;
    s.categoryOrder = {"daily", "equipment", "artifact", "mining"};

    s.daily = {
        mkSub(QStringLiteral("技能报告I"),
              {mkItem(QStringLiteral("机敏技能报告Ⅰ"), true, 34),
               mkItem(QStringLiteral("逗趣技能报告I"), true, 33),
               mkItem(QStringLiteral("可爱技能报告I"), true, 33),
               mkItem(QStringLiteral("害羞技能报告I"), false, 0),
               mkItem(QStringLiteral("聪慧技能报告Ⅰ"), false, 0),
               mkItem(QStringLiteral("勇猛技能报告I"), false, 0)}),
        mkSub(QStringLiteral("技能报告II"),
              {mkItem(QStringLiteral("机敏技能报告Ⅱ"), false, 0),
               mkItem(QStringLiteral("逗趣技能报告II"), false, 0),
               mkItem(QStringLiteral("可爱技能报告II"), false, 0),
               mkItem(QStringLiteral("害羞技能报告II"), false, 0),
               mkItem(QStringLiteral("聪慧技能报告Ⅱ"), false, 0),
               mkItem(QStringLiteral("勇猛技能报告II"), false, 0)}),
        mkSub(QStringLiteral("磁盘"), {mkItem(QStringLiteral("更新盘"))}),
        mkSub(QStringLiteral("单元"), {mkItem(QStringLiteral("更新单元"))}),
    };

    const QStringList kinds = {QStringLiteral("物理型"), QStringLiteral("EN型"), QStringLiteral("敏捷型")};

    // 注意：游戏内名字不完全对称——物理/EN 的驱动器没有冒号，敏捷的驱动器有冒号
    auto equipmentSub = [](const QString &kind, const QString &jet, const QString &battery,
                           const QString &driver, const QString &sensor) {
        return mkSub(kind, {mkItem(jet), mkItem(battery), mkItem(driver), mkItem(sensor)});
    };
    s.equipment = {
        equipmentSub(kinds[0], QStringLiteral("物理型装备：喷气发动机"), QStringLiteral("物理型专用电池"),
                     QStringLiteral("物理型装备驱动器"), QStringLiteral("物理型装备传感器")),
        equipmentSub(kinds[1], QStringLiteral("EN型装备：喷气发动机"), QStringLiteral("EN型专用电池"),
                     QStringLiteral("EN型装备驱动器"), QStringLiteral("EN型装备传感器")),
        equipmentSub(kinds[2], QStringLiteral("敏捷型装备：喷气发动机"), QStringLiteral("敏捷型专用电池"),
                     QStringLiteral("敏捷型装备：驱动器"), QStringLiteral("敏捷型装备传感器")),
    };

    auto crystalItem = [](const QString &name) {
        ShopItem it = mkItem(name);
        it.maxLevel = true;   // 201 层起新增，初始 20 级；默认按满级刷
        return it;
    };
    auto artifactSub = [&crystalItem](const QString &kind) {
        return mkSub(kind,
                     {mkItem(QStringLiteral("圣遗物【暴击率】")), mkItem(QStringLiteral("圣遗物【行动速度】")),
                      mkItem(QStringLiteral("圣遗物【防御力】")), mkItem(QStringLiteral("圣遗物【攻击力】")),
                      mkItem(QStringLiteral("圣遗物【HP】")),
                      crystalItem(QStringLiteral("圣遗物结晶【HP】")),
                      crystalItem(QStringLiteral("圣遗物结晶【攻击力】")),
                      crystalItem(QStringLiteral("圣遗物结晶【防御力】"))});
    };
    s.artifact = {artifactSub(kinds[0]), artifactSub(kinds[1]), artifactSub(kinds[2])};

    s.mining = {mkItem(QStringLiteral("采掘效率 (资金)")),
                mkItem(QStringLiteral("采掘效率 (技术报告)")),
                mkItem(QStringLiteral("采掘效率 (训练报告)"))};

    cfg.dungeons.append(d);

    // 战斗副本：主线关卡 / 模拟战斗共用一套战斗自动化（无商店）
    Dungeon battle;
    battle.id = "battle";
    battle.name = QStringLiteral("战斗副本");
    battle.enabled = true;
    cfg.dungeons.append(battle);

    // 默认配置也走同一套内置 ID，保证和 load() 的迁移结果一致。
    assignBuiltinIds(cfg);
    return cfg;
}



