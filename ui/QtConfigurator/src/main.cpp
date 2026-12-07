#include <QApplication>
#include <QFile>
#include <QTimer>
#include <QPalette>
#include <QColor>
#include <QIcon>

#include "MainWindow.h"

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("AutoFarmConfigurator"));

    // 任务栏 / 窗口图标（由 build.bat 生成的 appicon.qrc 内嵌；文件不存在时为空图标，不影响运行）
    const QIcon appIcon(QStringLiteral(":/app.png"));
    if (!appIcon.isNull())
        QApplication::setWindowIcon(appIcon);

    QFile qss(QStringLiteral(":/res/theme.qss"));
    if (qss.open(QIODevice::ReadOnly))
        app.setStyleSheet(QString::fromUtf8(qss.readAll()));

    // 兜底调色板：QSS 没覆盖到的控件（尤其是 QMessageBox/QDialog）也保持深色，
    // 避免 Windows 默认白底 + 全局白字导致“白底白字”。
    QPalette pal = app.palette();
    pal.setColor(QPalette::Window, QColor("#141b24"));
    pal.setColor(QPalette::WindowText, QColor("#e6edf6"));
    pal.setColor(QPalette::Base, QColor("#0f1620"));
    pal.setColor(QPalette::AlternateBase, QColor("#141b24"));
    pal.setColor(QPalette::Text, QColor("#e6edf6"));
    pal.setColor(QPalette::Button, QColor("#1a222c"));
    pal.setColor(QPalette::ButtonText, QColor("#e6edf6"));
    pal.setColor(QPalette::ToolTipBase, QColor("#1b2430"));
    pal.setColor(QPalette::ToolTipText, QColor("#e6edf6"));
    pal.setColor(QPalette::Highlight, QColor("#1d3a63"));
    pal.setColor(QPalette::HighlightedText, QColor("#ffffff"));
    app.setPalette(pal);

    QString shotPath;
    int startCategory = -1;
    const QStringList args = QCoreApplication::arguments();
    for (int i = 1; i < args.size(); ++i)
    {
        if (args[i] == QStringLiteral("--shot") && i + 1 < args.size())
            shotPath = args[++i];
        else if (args[i] == QStringLiteral("--cat") && i + 1 < args.size())
            startCategory = args[++i].toInt();
    }

    MainWindow w;
    w.show();
    if (startCategory >= 0)
        w.selectCategory(startCategory);

    if (!shotPath.isEmpty())
    {
        QTimer::singleShot(700, [&w, shotPath] {
            w.grab().save(shotPath);
            QCoreApplication::quit();
        });
    }

    return app.exec();
}
