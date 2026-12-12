#include "I18n.h"

#include <QApplication>
#include <QDir>
#include <QFile>
#include <QFont>
#include <QLocale>
#include <QSettings>
#include <QStandardPaths>
#include <QTranslator>

namespace
{
// QTranslator 的生命周期必须覆盖整个 app，挂到 app 上由它负责释放。
QTranslator *g_appTranslator = nullptr;
QTranslator *g_qtTranslator = nullptr;

QString qtLocale(const QString &code)
{
    if (code == QLatin1String("ja")) return QStringLiteral("ja_JP");
    if (code == QLatin1String("zh")) return QStringLiteral("zh_CN");
    return QStringLiteral("en");
}

QStringList fontFamilies(const QString &code)
{
    // 三种语言都保留 CJK 兜底：商品名、评分表内容仍是中文。
    if (code == QLatin1String("ja"))
        return {QStringLiteral("Yu Gothic UI"), QStringLiteral("Meiryo UI"),
                QStringLiteral("Microsoft YaHei UI"), QStringLiteral("Segoe UI")};
    if (code == QLatin1String("en"))
        return {QStringLiteral("Segoe UI"), QStringLiteral("Microsoft YaHei UI"),
                QStringLiteral("Yu Gothic UI")};
    return {QStringLiteral("Microsoft YaHei UI"), QStringLiteral("Segoe UI"),
            QStringLiteral("Yu Gothic UI")};
}

// 语言设置存文件而不是只写注册表：
// 便携、可直接查看，而且受限账户/沙箱里注册表可能不可写（QSettings 会返回 AccessError）。
QString portablePath()
{
    return QCoreApplication::applicationDirPath() + QStringLiteral("/ui-language.txt");
}

QString fallbackPath()
{
    QString dir = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation);
    if (dir.isEmpty())
        dir = QDir::homePath() + QStringLiteral("/.autofarm");
    QDir().mkpath(dir);
    return dir + QStringLiteral("/ui-language.txt");
}

QString readCode(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
        return QString();
    return QString::fromUtf8(f.readLine()).trimmed();
}

bool writeCode(const QString &path, const QString &code)
{
    QFile f(path);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text))
        return false;
    return f.write(code.toUtf8() + '\n') > 0;
}
} // namespace

QStringList I18n::languages()
{
    return {QStringLiteral("zh"), QStringLiteral("ja"), QStringLiteral("en")};
}

QString I18n::displayName(const QString &code)
{
    if (code == QLatin1String("ja")) return QStringLiteral("日本語");
    if (code == QLatin1String("en")) return QStringLiteral("English");
    return QStringLiteral("中文");
}

QString I18n::shortLabel(const QString &code)
{
    if (code == QLatin1String("ja")) return QStringLiteral("日");
    if (code == QLatin1String("en")) return QStringLiteral("EN");
    return QStringLiteral("中");
}

QString I18n::systemDefault()
{
    switch (QLocale::system().language())
    {
    case QLocale::Japanese: return QStringLiteral("ja");
    case QLocale::Chinese: return QStringLiteral("zh");
    case QLocale::English: return QStringLiteral("en");
    default: return QStringLiteral("zh");
    }
}

QString I18n::current()
{
    QString code = readCode(portablePath());
    if (languages().contains(code))
        return code;

    code = readCode(fallbackPath());
    if (languages().contains(code))
        return code;

    // 兼容旧版本写在注册表里的选择（也是受限环境的第二选择）
    code = QSettings().value(QStringLiteral("ui/language")).toString();
    if (languages().contains(code))
        return code;

    return systemDefault();
}

void I18n::setCurrent(const QString &code)
{
    if (!writeCode(portablePath(), code))
        writeCode(fallbackPath(), code);

    // 顺手写一份注册表：老版本升级上来时能读到，也方便排查。
    QSettings().setValue(QStringLiteral("ui/language"), code);
}

void I18n::apply(QApplication &app, const QString &code)
{
    // 中文是源语言，不需要配置器自己的 .qm；日/英才装。
    if (code != QLatin1String("zh"))
    {
        g_appTranslator = new QTranslator(&app);
        if (g_appTranslator->load(QStringLiteral(":/i18n/af_") + code + QStringLiteral(".qm")))
            app.installTranslator(g_appTranslator);
    }

    // Qt 自带控件（QMessageBox 的 OK/取消、输入框右键菜单）跟着界面语言走。
    g_qtTranslator = new QTranslator(&app);
    if (g_qtTranslator->load(QStringLiteral(":/i18n/qtbase_") + qtLocale(code)
                             + QStringLiteral(".qm")))
        app.installTranslator(g_qtTranslator);

    QFont font = app.font();
    font.setFamilies(fontFamilies(code));
    app.setFont(font);
}
