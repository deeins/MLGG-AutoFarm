#include "Catalog.h"

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>

namespace
{
QString keyFor(const QString &kind, const QString &id)
{
    return kind + QLatin1Char('\n') + id;
}
} // namespace

bool ShopCatalog::load(const QString &path)
{
    m_names.clear();
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return false;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
    if (!doc.isObject())
        return false;

    const QJsonObject groups = doc.object().value(QStringLiteral("names")).toObject();
    for (auto g = groups.begin(); g != groups.end(); ++g)
    {
        const QJsonObject entries = g.value().toObject();
        for (auto e = entries.begin(); e != entries.end(); ++e)
        {
            const QJsonObject langs = e.value().toObject();
            QHash<QString, QString> byLang;
            for (auto l = langs.begin(); l != langs.end(); ++l)
            {
                if (l.value().isString())
                    byLang.insert(l.key(), l.value().toString());
            }
            if (!byLang.isEmpty())
                m_names.insert(keyFor(g.key(), e.key()), byLang);
        }
    }
    return !m_names.isEmpty();
}

QString ShopCatalog::name(const QString &kind, const QString &id, const QString &lang) const
{
    if (id.isEmpty())
        return QString();
    const auto it = m_names.constFind(keyFor(kind, id));
    if (it == m_names.constEnd())
        return QString();
    const QString value = it.value().value(lang);
    if (!value.isEmpty())
        return value;
    return it.value().value(QStringLiteral("zh"));
}

QString ShopCatalog::zhName(const QString &kind, const QString &id) const
{
    return name(kind, id, QStringLiteral("zh"));
}
