#pragma once

#include <QHash>
#include <QString>
#include <QStringList>
#include <QVector>

struct ShopItem
{
    QString name;
    bool enabled = true;
    int percent = 100;      // 每日：购买次数分配百分比
    int targetLevel = 0;    // 有等级商品：目标等级（0 = 未设置）
    bool maxLevel = false;  // 有等级商品：刷到满级
};

struct ShopSub
{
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
    QStringList options;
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
    int version = 2;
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




