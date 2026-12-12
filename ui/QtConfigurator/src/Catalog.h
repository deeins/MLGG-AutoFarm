#pragma once

#include <QHash>
#include <QString>

// 游戏实体名称目录（bot/dist/catalog/shop_catalog.json）。
// id 是稳定键；名称按语言查，缺该语言时回落中文，查不到再由调用方回落配置里的 name。
class ShopCatalog
{
public:
    bool load(const QString &path);
    bool isLoaded() const { return !m_names.isEmpty(); }

    // kind = "categories" / "subs" / "items" / "modes"
    QString name(const QString &kind, const QString &id, const QString &lang) const;
    QString zhName(const QString &kind, const QString &id) const;

private:
    // key = kind + '\n' + id
    QHash<QString, QHash<QString, QString>> m_names;
};
