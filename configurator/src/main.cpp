#include <QApplication>
#include <QFile>
#include <QTimer>

#include "MainWindow.h"

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("AutoFarmConfigurator"));

    QFile qss(QStringLiteral(":/res/theme.qss"));
    if (qss.open(QIODevice::ReadOnly))
        app.setStyleSheet(QString::fromUtf8(qss.readAll()));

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
