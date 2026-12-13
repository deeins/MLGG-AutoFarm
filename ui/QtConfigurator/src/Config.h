#pragma once

#include <QHash>
#include <QString>
#include <QStringList>
#include <QVector>

struct ShopItem
{
    QString id;             // 内置稳定 ID（如 equipment.phys.jet）；空 = 用户自定义
    QString name;           // 中文 canonical / 用户自定义显示名
    bool enabled = true;
    int percent = 100;      // 每日：购买次数分配百分比
    int targetLevel = 0;    // 有等级商品：目标等级（0 = 未设置）
    bool maxLevel = false;  // 有等级商品：刷到满级
};

struct ShopSub
{
    QString id;             // 内置稳定 ID（如 daily.report_1）
    QString name;
    bool enabled = true;
    QVector<ShopItem> items;
};

struct Param
{
    QString key;
    QString label;
    QString type = "int";   // int | cycle
    int min = 1;
    int max = 99;
    QStringList options;    // 显示/存储用的中文 canonical
    QStringList optionIds;  // 与 options 平行的稳定 ID（fixed / until_done）
    QString value;
};

struct Shop
{
    QString type = "tuneup";
    QStringList categoryOrder;      // daily / equipment / artifact / mining
    QStringList disabledCategories; // 不刷取的大类
    QString dailyMode = "percent";  // percent | manual
    QVector<ShopSub> daily;
    QVector<ShopSub> equipment;
    QVector<ShopSub> artifact;
    QVector<ShopItem> mining;
};

struct Dungeon
{
    QString id;
    QString name;
    bool enabled = true;
    bool storyAuto = false;   // 自动过剧情（默认关闭）
    QVector<Param> params;
    bool hasShop = false;
    Shop shop;
};

struct AppConfig
{
    int version = 4;   // v4：新增圣遗物结晶（201 层起）与「目标完成（不设上限）」模式
    QString activeDungeon;
    // 文本适配表：auto / official-cn / zh-tw / en / jp / fan-cn / custom
    QString textProfile = "auto";
    QVector<Dungeon> dungeons;
};

struct RuntimeStatus
{
    bool running = false;
    bool paused = false;
    QString screen;
    int loop = 0;
    int loops = 0;
    qint64 ore = 0;
    QString lastAction;
    QHash<QString, QString> itemMeta;
    QHash<QString, int> itemPrice;
    QHash<QString, int> dailyRemaining;
    QString dailyRaw;
    QString stop;      // 停止原因（非空表示自动化已自行停止）
    QString stopAt;
    QString notice;     // 提醒（不停止自动化）
    QString noticeAt;
    QString hint;       // 轻提示（只显示在状态栏）
};

class ConfigStore
{
public:
    static AppConfig load(const QString &path);
    static void save(const QString &path, const AppConfig &cfg);
    static AppConfig defaults();
    static RuntimeStatus loadStatus(const QString &path);
};




