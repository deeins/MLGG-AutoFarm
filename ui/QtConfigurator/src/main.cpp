#include <QApplication>
#include <QDir>
#include <QFile>
#include <QTimer>
#include <QPalette>
#include <QColor>
#include <QIcon>
#include <QTextStream>
#include <QStringConverter>
#include <QHash>
#include <QStringList>
#include <QVector>
#include <QJsonObject>

#include "I18n.h"
#include "MainWindow.h"
#include "ScoringClient.h"
#include "ScoringModel.h"

namespace
{

QString findRepoRoot()
{
    QDir dir(QCoreApplication::applicationDirPath());
    for (int i = 0; i < 8; ++i)
    {
        if (QDir(dir.filePath(QStringLiteral("bot/dist"))).exists())
            return dir.absolutePath();
        if (!dir.cdUp())
            break;
    }
    return QCoreApplication::applicationDirPath();
}

// 追加一行并立即落盘：自测卡住时也能看到跑到哪一步了。
void appendLine(const QString &path, const QString &line)
{
    QFile file(path);
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        return;
    QTextStream out(&file);
    out.setEncoding(QStringConverter::Utf8);
    out << line << '\n';
}

// 只读页的无界面自测：真调 Python、真解析 JSON、真跑排序/筛选。
int runScoringSelftest(const QString &root, const QString &outPath)
{
    QStringList lines;
    int failures = 0;
    QFile trunc(outPath);
    if (trunc.open(QIODevice::WriteOnly | QIODevice::Truncate))
        trunc.close();
    const auto log = [&](const QString &line) {
        lines << line;
        appendLine(outPath, line);
    };
    const auto check = [&](bool ok, const QString &name, const QString &detail = QString()) {
        log(QStringLiteral("%1 %2%3")
                .arg(ok ? QStringLiteral("PASS") : QStringLiteral("FAIL"), name,
                     detail.isEmpty() ? QString()
                                      : QStringLiteral("  [") + detail + QLatin1Char(']')));
        if (!ok)
            ++failures;
    };

    log(QStringLiteral("phase: 查找 Python"));
    ScoringClient client(root);
    const bool ready = client.ensurePython();
    log(QStringLiteral("python: ") + (ready ? client.pythonPath() : QStringLiteral("<none>")));
    check(ready, QStringLiteral("找到带 openpyxl 的 Python"), client.diagnose());
    if (!ready)
    {
        log(QStringLiteral("RESULT: 1 FAILED"));
        return 1;
    }

    const QStringList tables{QStringLiteral("relics"), QStringLiteral("routes"),
                             QStringLiteral("chars")};
    const QVector<QVector<int>> expected{{204}, {8, 36, 5}, {97, 30}};
    QHash<QString, QJsonObject> dumps;

    for (int t = 0; t < tables.size(); ++t)
    {
        log(QStringLiteral("phase: dump ") + tables[t]);
        const ScoringClient::Result result = client.runSync(QStringLiteral("dump"), tables[t]);
        check(result.ok, QStringLiteral("dump ") + tables[t], result.error);
        if (!result.ok)
            continue;
        dumps.insert(tables[t], result.json);

        ScoringModel model;
        QString error;
        check(model.setDump(result.json, &error), QStringLiteral("setDump ") + tables[t], error);
        check(model.sheetCount() == expected[t].size(),
              QStringLiteral("sheet 数 ") + tables[t],
              QString::number(model.sheetCount()));
        for (int s = 0; s < expected[t].size() && s < model.sheetCount(); ++s)
        {
            if (s > 0)
                model.setSheet(s);
            check(model.rowCount() == expected[t][s],
                  QStringLiteral("行数 %1/%2").arg(tables[t]).arg(s),
                  QString::number(model.rowCount()));
        }
    }

    if (dumps.contains(QStringLiteral("chars")))
    {
        ScoringModel model;
        model.setDump(dumps.value(QStringLiteral("chars")), nullptr);
        ScoringFilterProxy proxy;
        proxy.setSourceModel(&model);
        proxy.setSortRole(ScoringModel::SortRole);

        const int ratingCol = model.columnByKey(QStringLiteral("rating"));
        proxy.sort(ratingCol, Qt::DescendingOrder);
        const auto ratingAt = [&](int proxyRow) {
            const QModelIndex src = proxy.mapToSource(proxy.index(proxyRow, ratingCol));
            return model.rowObject(src.row()).value(QStringLiteral("rating")).toDouble();
        };
        if (proxy.rowCount() > 1)
            check(ratingAt(0) >= ratingAt(proxy.rowCount() - 1),
                  QStringLiteral("排序：角色评分按数值降序"),
                  QStringLiteral("%1 … %2").arg(ratingAt(0)).arg(ratingAt(proxy.rowCount() - 1)));

        proxy.setSearchText(QStringLiteral("僵尸"));
        bool allHit = true;
        for (int i = 0; i < proxy.rowCount(); ++i)
        {
            const QModelIndex src = proxy.mapToSource(proxy.index(i, 0));
            const QJsonObject &row = model.rowObject(src.row());
            bool hit = false;
            for (const ScoreColumn &col : model.columns())
            {
                if (model.displayValue(row.value(col.key), col)
                        .contains(QStringLiteral("僵尸")))
                {
                    hit = true;
                    break;
                }
            }
            if (!hit)
                allHit = false;
        }
        check(proxy.rowCount() > 0 && allHit, QStringLiteral("搜索：所有结果都命中关键字"),
              QString::number(proxy.rowCount()));
    }

    if (dumps.contains(QStringLiteral("relics")))
    {
        ScoringModel model;
        model.setDump(dumps.value(QStringLiteral("relics")), nullptr);
        ScoringFilterProxy proxy;
        proxy.setSourceModel(&model);
        proxy.setSortRole(ScoringModel::SortRole);

        const int gradeCol = model.columnByKey(QStringLiteral("grade"));
        proxy.sort(gradeCol, Qt::DescendingOrder);
        QString first;
        QString last;
        if (proxy.rowCount() > 0)
        {
            const QModelIndex src = proxy.mapToSource(proxy.index(0, gradeCol));
            first = model.rowObject(src.row()).value(QStringLiteral("grade")).toString();
            const QModelIndex lastSrc = proxy.mapToSource(proxy.index(proxy.rowCount() - 1, gradeCol));
            last = model.rowObject(lastSrc.row()).value(QStringLiteral("grade")).toString();
        }
        const QVariantMap rankMap = model.columns()[gradeCol].rank;
        bool ordered = true;
        double previous = 1e9;
        for (int i = 0; i < proxy.rowCount(); ++i)
        {
            const QModelIndex src = proxy.mapToSource(proxy.index(i, gradeCol));
            const double rank = rankMap.value(
                model.rowObject(src.row()).value(QStringLiteral("grade")).toString(), -1)
                                    .toDouble();
            if (rank > previous)
            {
                ordered = false;
                break;
            }
            previous = rank;
        }
        check(first == QStringLiteral("S") && ordered,
              QStringLiteral("排序：评级降序（S 在前，逐级下降）"),
              first + QStringLiteral(" … ") + last);
        check(model.defaultSortKey() == QStringLiteral("grade")
                  && model.defaultSortOrder() == Qt::DescendingOrder,
              QStringLiteral("默认排序：评级降序"));

        int expectedA = 0;
        for (const QJsonObject &row : model.rows())
            if (row.value(QStringLiteral("grade")).toString() == QLatin1String("A"))
                ++expectedA;

        proxy.setColumnFilter(QStringLiteral("grade"), QStringLiteral("A"));
        bool allA = true;
        for (int i = 0; i < proxy.rowCount(); ++i)
        {
            const QModelIndex src = proxy.mapToSource(proxy.index(i, gradeCol));
            if (model.rowObject(src.row()).value(QStringLiteral("grade")).toString()
                != QLatin1String("A"))
            {
                allA = false;
                break;
            }
        }
        check(proxy.rowCount() == expectedA && allA,
              QStringLiteral("筛选：评级=A"),
              QStringLiteral("%1/%2").arg(proxy.rowCount()).arg(expectedA));
    }

    log(QStringLiteral("phase: check"));
    const ScoringClient::Result checkResult = client.runSync(QStringLiteral("check"), QString());
    QString checkDetail;
    if (!checkResult.json.isEmpty())
    {
        const QJsonObject tables = checkResult.json.value(QStringLiteral("tables")).toObject();
        QStringList parts;
        for (auto it = tables.begin(); it != tables.end(); ++it)
        {
            const QJsonObject table = it.value().toObject();
            parts << QStringLiteral("%1:%2")
                         .arg(it.key())
                         .arg(table.value(QStringLiteral("errors")).toArray().size());
        }
        checkDetail = parts.join(QStringLiteral(" "));
    }
    check(checkResult.ok, QStringLiteral("check 三张表"),
          checkDetail.isEmpty() ? checkResult.error : checkDetail);

    log(QStringLiteral("phase: 编辑预览"));
    {
        ScoringModel editModel;
        QString editError;
        check(editModel.setDump(dumps.value(QStringLiteral("chars")), &editError),
              QStringLiteral("编辑：载入角色表"), editError);
        const int specialCol = editModel.columnByKey(QStringLiteral("special"));
        check(specialCol >= 0, QStringLiteral("编辑：找到特殊加成列"));
        if (specialCol >= 0 && editModel.rowCount() > 0)
        {
            const int oldValue = editModel.index(0, specialCol).data().toInt();
            check(editModel.setData(editModel.index(0, specialCol), oldValue + 5, Qt::EditRole),
                  QStringLiteral("编辑：setData"));
            check(editModel.isDirty() && editModel.dirtyCount() == 1,
                  QStringLiteral("编辑：脏标记"),
                  QStringLiteral("%1 处").arg(editModel.dirtyCount()));

            const QJsonObject payload = editModel.payload();
            const ScoringClient::Result preview =
                client.runSync(QStringLiteral("preview"), QStringLiteral("chars"), payload, 60000);
            const QJsonArray changes = preview.json.value(QStringLiteral("changes")).toArray();
            check(preview.ok && changes.size() == 1,
                  QStringLiteral("编辑：preview 接受改动"),
                  preview.ok ? QStringLiteral("%1 处").arg(changes.size()) : preview.error);

            editModel.revert();
            check(!editModel.isDirty(), QStringLiteral("编辑：撤销"));
            check(editModel.payload().value(QStringLiteral("sheets")).toObject().isEmpty(),
                  QStringLiteral("编辑：撤销后 payload 为空"));
        }
    }

    log(QString());
    log(failures == 0 ? QStringLiteral("RESULT: ALL PASS")
                      : QStringLiteral("RESULT: %1 FAILED").arg(failures));
    return failures == 0 ? 0 : 1;
}

} // namespace

int main(int argc, char *argv[])
{
    QApplication app(argc, argv);
    // QSettings 用：组织名 + 应用名决定设置写到哪里（HKCU\Software\MLGG\AutoFarmConfigurator）
    QApplication::setOrganizationName(QStringLiteral("MLGG"));
    QApplication::setApplicationName(QStringLiteral("AutoFarmConfigurator"));

    // 界面语言（中文 / 日本語 / English）：必须在建窗口之前装好翻译和字体。
    // --lang zh|ja|en 也可以强制指定并记住，作为“切换不生效”时的救援手段。
    for (int i = 1; i + 1 < argc; ++i)
    {
        if (qstrcmp(argv[i], "--lang") == 0)
        {
            const QString code = QString::fromLocal8Bit(argv[i + 1]);
            if (I18n::languages().contains(code))
                I18n::setCurrent(code);
        }
    }
    I18n::apply(app, I18n::current());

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
    QString pageName;
    QString tableName;
    int sheetIndex = -1;
    QString selftestPath;
    int startCategory = -1;
    bool openConnect = false;
    bool openUpdate = false;
    const QStringList args = QCoreApplication::arguments();
    for (int i = 1; i < args.size(); ++i)
    {
        if (args[i] == QStringLiteral("--shot") && i + 1 < args.size())
            shotPath = args[++i];
        else if (args[i] == QStringLiteral("--connect"))
            openConnect = true;
        else if (args[i] == QStringLiteral("--update"))
            openUpdate = true;
        else if (args[i] == QStringLiteral("--cat") && i + 1 < args.size())
            startCategory = args[++i].toInt();
        else if (args[i] == QStringLiteral("--page") && i + 1 < args.size())
            pageName = args[++i];
        else if (args[i] == QStringLiteral("--table") && i + 1 < args.size())
            tableName = args[++i];
        else if (args[i] == QStringLiteral("--sheet") && i + 1 < args.size())
            sheetIndex = args[++i].toInt();
        else if (args[i] == QStringLiteral("--selftest") && i + 1 < args.size())
            selftestPath = args[++i];
    }

    if (!selftestPath.isEmpty())
        return runScoringSelftest(findRepoRoot(), selftestPath);

    MainWindow w;
    w.show();
    if (startCategory >= 0)
        w.selectCategory(startCategory);
    const bool scoringPage = (pageName == QStringLiteral("scoring"));
    if (scoringPage)
        w.showScoring(tableName, sheetIndex);

    // 调试/截图用：等窗口出来再打开「连接游戏」（模态，会阻塞在 exec 里）
    if (openConnect)
        QTimer::singleShot(300, &w, &MainWindow::openConnectDialog);
    if (openUpdate)
        QTimer::singleShot(300, &w, &MainWindow::openUpdateDialog);

    if (!shotPath.isEmpty())
    {
        const int delay = scoringPage ? 2400 : (openUpdate ? 6000 : (openConnect ? 5000 : 700));
        QTimer::singleShot(delay, [&w, shotPath] {
            QWidget *target = QApplication::activeModalWidget();
            if (!target)
                target = QApplication::activeWindow();
            if (!target)
                target = &w;
            target->grab().save(shotPath);
            if (target != &w)
                target->close();
            QCoreApplication::quit();
        });
    }

    return app.exec();
}
