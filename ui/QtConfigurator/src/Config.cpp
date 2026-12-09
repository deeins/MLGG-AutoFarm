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
    cfg.version = root["version"].toInt(2);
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
            p.value = po["value"].toString();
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
    loopsMode.options = {QStringLiteral("固定次数"), QStringLiteral("目标完成")};
    loopsMode.value = QStringLiteral("固定次数");

    Param area;
    area.key = "area";
    area.label = QStringLiteral("区域");
    area.type = "int";
    area.min = 1;
    area.max = 200;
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

    auto artifactSub = [](const QString &kind) {
        return mkSub(kind,
                     {mkItem(QStringLiteral("圣遗物【暴击率】")), mkItem(QStringLiteral("圣遗物【行动速度】")),
                      mkItem(QStringLiteral("圣遗物【防御力】")), mkItem(QStringLiteral("圣遗物【攻击力】")),
                      mkItem(QStringLiteral("圣遗物【HP】"))});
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

    return cfg;
}



