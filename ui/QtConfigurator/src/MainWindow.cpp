#include "MainWindow.h"
#include "ConnectDialog.h"
#include "I18n.h"
#include "ScoringPage.h"
#include "UpdateDialog.h"

#include <QtWidgets>

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QMouseEvent>
#include <QTimer>
#include <QDrag>
#include <QMimeData>
#include <QDialog>
#include <QPlainTextEdit>
#include <QComboBox>
#include <QCheckBox>
#include <QTextCursor>
#include <QScrollBar>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QScreen>
#include <QProcess>
#include <functional>

#ifdef Q_OS_WIN
#  ifndef NOMINMAX
#    define NOMINMAX
#  endif
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
#  include <windowsx.h>
#endif

namespace
{
// 可拖动排序的行/格子：拖到别的格子上一放，就移动过去
class DragRow : public QWidget
{
public:
    explicit DragRow(QWidget *parent = nullptr) : QWidget(parent)
    {
        setAcceptDrops(true);
        setCursor(Qt::OpenHandCursor);
    }

    std::function<void(int, int)> onMoveTo;
    int row = -1;

protected:
    void mousePressEvent(QMouseEvent *e) override
    {
        if (e->button() == Qt::LeftButton)
        {
            m_press = e->pos();
            m_armed = true;
        }
        QWidget::mousePressEvent(e);
    }

    void mouseMoveEvent(QMouseEvent *e) override
    {
        if (!m_armed || !(e->buttons() & Qt::LeftButton))
            return;
        if ((e->pos() - m_press).manhattanLength() < 10)
            return;
        m_armed = false;
        auto *drag = new QDrag(this);
        auto *mime = new QMimeData;
        mime->setData(QStringLiteral("application/x-autofarm-row"), QByteArray::number(row));
        drag->setMimeData(mime);
        drag->setPixmap(grab());
        drag->exec(Qt::MoveAction);
    }

    void dragEnterEvent(QDragEnterEvent *e) override
    {
        if (e->mimeData()->hasFormat(QStringLiteral("application/x-autofarm-row")))
            e->acceptProposedAction();
    }

    void dragMoveEvent(QDragMoveEvent *e) override { e->acceptProposedAction(); }

    void dropEvent(QDropEvent *e) override
    {
        const int from = e->mimeData()->data(QStringLiteral("application/x-autofarm-row")).toInt();
        if (onMoveTo && from >= 0 && from != row)
            onMoveTo(from, row);
        e->acceptProposedAction();
    }

private:
    QPoint m_press;
    bool m_armed = false;
};

QString catName(const QString &key)
{
    // 自由函数里没有 tr()，用上下文翻译；返回的仍是配置里的 key，不影响存储。
    if (key == "daily") return QCoreApplication::translate("MainWindow", "每日");
    if (key == "equipment") return QCoreApplication::translate("MainWindow", "类型装备");
    if (key == "artifact") return QCoreApplication::translate("MainWindow", "圣遗物");
    if (key == "mining") return QCoreApplication::translate("MainWindow", "采掘");
    return key;
}

// 副本只对内置 id 提供翻译；用户自定义的副本仍显示 config.json 里的 name。
QString dungeonLabel(const Dungeon &d)
{
    if (d.id == "maze") return QCoreApplication::translate("MainWindow", "迷宫探索");
    if (d.id == "battle") return QCoreApplication::translate("MainWindow", "战斗副本");
    return d.name;
}

// 参数标签按 key 翻译（key 是稳定的），未知参数回落配置里的 label。
QString paramLabel(const Param &p)
{
    if (p.key == "loops") return QCoreApplication::translate("MainWindow", "循环次数 / 上限");
    if (p.key == "loops_mode") return QCoreApplication::translate("MainWindow", "刷取模式");
    if (p.key == "area") return QCoreApplication::translate("MainWindow", "区域");
    return p.label;
}

// 下拉选项只翻译显示文本，存回去的仍是 config.json 里的原值。
QString paramOptionLabel(const QString &paramKey, const QString &value)
{
    if (paramKey == "loops_mode")
    {
        if (value == QStringLiteral("固定次数"))
            return QCoreApplication::translate("MainWindow", "固定次数");
        if (value == QStringLiteral("目标完成"))
            return QCoreApplication::translate("MainWindow", "目标完成");
        if (value == QStringLiteral("目标完成（不设上限）"))
            return QCoreApplication::translate("MainWindow", "目标完成（不设上限）");
    }
    return value;
}

void clearLayout(QLayout *l)
{
    if (!l) return;
    while (QLayoutItem *item = l->takeAt(0))
    {
        if (QWidget *w = item->widget())
            w->deleteLater();
        delete item;
    }
}
} // namespace

MainWindow::MainWindow(QWidget *parent)
    : QMainWindow(parent)
{
    setWindowFlags(Qt::Window | Qt::FramelessWindowHint);
    setWindowTitle(tr("AutoFarm 配置器"));
    resize(1120, 740);
    // 允许自由缩放，但别小到把页签/商品行挤烂；
    // 英文/日文比中文长，1000×620 是三语言实测不截断的下限。
    setMinimumSize(1000, 620);

    resolvePaths();
    m_cfg = ConfigStore::load(m_cfgPath);
    for (int i = 0; i < m_cfg.dungeons.size(); ++i)
        if (m_cfg.dungeons[i].id == m_cfg.activeDungeon)
            m_dungeonIndex = i;

    buildUi();
    buildNav();
    showDungeon(m_dungeonIndex);

    // 应用级事件过滤器：双击标题栏（包括标题栏上的文字）最大化/还原。
    // 鼠标双击事件不会像按下/抬起那样自动冒泡到父窗口，所以只能这样收。
    qApp->installEventFilter(this);

    m_timer = new QTimer(this);
    connect(m_timer, &QTimer::timeout, this, &MainWindow::updateStatus);
    m_timer->start(1000);
    updateStatus();

    // 启动时静默检查一次更新：不阻塞 UI，无更新/失败都不打扰。
    // --shot / --connect / --update 等调试参数下不自动检查，避免干扰截图/自测。
    const QStringList args = QCoreApplication::arguments();
    const bool skipAuto = args.contains(QStringLiteral("--shot"))
                       || args.contains(QStringLiteral("--connect"))
                       || args.contains(QStringLiteral("--update"))
                       || args.contains(QStringLiteral("--no-update-check"));
    if (!skipAuto && UpdateDialog::autoCheckEnabled())
        QTimer::singleShot(800, this, &MainWindow::autoCheckForUpdates);
}

MainWindow::~MainWindow()
{
    if (qApp)
        qApp->removeEventFilter(this);
}

// ---------------------------------------------------------------- paths

void MainWindow::resolvePaths()
{
    QDir dir(QCoreApplication::applicationDirPath());
    QString found;
    for (int i = 0; i < 8; ++i)
    {
        if (QDir(dir.filePath("bot/dist")).exists())
        {
            found = dir.filePath("bot/dist");
            break;
        }
        if (!dir.cdUp())
            break;
    }
    if (found.isEmpty())
        found = QCoreApplication::applicationDirPath();
    m_distDir = found;
    m_cfgPath = QDir(found).filePath("config.json");
    m_statusPath = QDir(found).filePath("status.json");
    m_pausePath = QDir(found).filePath("pause.txt");
    m_armedPath = QDir(found).filePath("armed.txt");
    m_catalog.load(QDir(found).filePath("catalog/shop_catalog.json"));
}

// ---------------------------------------------------------------- log panel

QString MainWindow::logFilePath() const
{
    if (!m_logSource)
        return QString();
    const QString key = m_logSource->currentData().toString();
    if (key == "bepinex")
        return QDir::cleanPath(QDir(m_distDir).filePath("../../../BepInEx/LogOutput.log"));
    return QDir(m_distDir).filePath(key);
}

void MainWindow::showLogWindow()
{
    const bool wasCreated = (m_logDialog == nullptr);
    if (!m_logDialog)
    {
        m_logDialog = new QDialog(this);
        m_logDialog->setObjectName("LogDialog");
        m_logDialog->setWindowTitle(tr("运行日志"));
        m_logDialog->resize(980, 560);

        auto *lay = new QVBoxLayout(m_logDialog);
        lay->setContentsMargins(12, 12, 12, 12);
        lay->setSpacing(8);

        auto *top = new QHBoxLayout;
        top->setSpacing(8);
        auto *lab = new QLabel(tr("来源："), m_logDialog);
        lab->setObjectName("Muted");
        m_logSource = new QComboBox(m_logDialog);
        m_logSource->addItem(tr("决策日志 (maze.log)"), QStringLiteral("maze.log"));
        m_logSource->addItem(tr("规则动作 (actions.log)"), QStringLiteral("actions.log"));
        m_logSource->addItem(tr("引擎/Lua (LogOutput.log)"), QStringLiteral("bepinex"));
        m_logAuto = new QCheckBox(tr("自动刷新"), m_logDialog);
        m_logAuto->setChecked(true);
        m_logFollow = new QCheckBox(tr("跟随最新"), m_logDialog);
        m_logFollow->setChecked(true);
        m_logFollow->setToolTip(tr("只在滚动条已经在底部时才自动跟随；往上翻看时不会被拉回去"));
        auto *btnRefresh = new QPushButton(tr("刷新"), m_logDialog);
        btnRefresh->setObjectName("Ghost");
        auto *btnClear = new QPushButton(tr("清空视图"), m_logDialog);
        btnClear->setObjectName("Ghost");
        top->addWidget(lab);
        top->addWidget(m_logSource);
        top->addSpacing(12);
        top->addWidget(m_logAuto);
        top->addWidget(m_logFollow);
        top->addWidget(btnRefresh);
        top->addWidget(btnClear);
        top->addStretch();
        lay->addLayout(top);

        m_logPathLabel = new QLabel(m_logDialog);
        m_logPathLabel->setObjectName("LogPath");
        m_logPathLabel->setTextInteractionFlags(Qt::TextSelectableByMouse);
        lay->addWidget(m_logPathLabel);

        m_logView = new QPlainTextEdit(m_logDialog);
        m_logView->setObjectName("LogView");
        m_logView->setReadOnly(true);
        m_logView->setLineWrapMode(QPlainTextEdit::NoWrap);
        m_logView->setMaximumBlockCount(4000);
        m_logView->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        lay->addWidget(m_logView, 1);

        m_logTimer = new QTimer(m_logDialog);
        m_logTimer->setInterval(1000);
        connect(m_logTimer, &QTimer::timeout, this, [this] {
            if (m_logAuto && m_logAuto->isChecked())
                refreshLog(false);
        });
        connect(m_logSource, QOverload<int>::of(&QComboBox::currentIndexChanged), this, [this] {
            m_logPos = 0;
            m_logLoadedPath.clear();
            if (m_logView) m_logView->clear();
            refreshLog(true);
        });
        connect(btnRefresh, &QPushButton::clicked, this, [this] { refreshLog(false); });
        connect(btnClear, &QPushButton::clicked, this, [this] {
            if (m_logView) m_logView->clear();
            // 从“当前文件末尾”重新开始，避免下一秒自动刷新又把旧内容读回来
            QFile f(logFilePath());
            m_logPos = f.open(QIODevice::ReadOnly) ? f.size() : 0;
            m_logLoadedPath = logFilePath();
        });
        connect(m_logDialog, &QDialog::finished, m_logTimer, &QTimer::stop);
    }

    m_logDialog->show();
    m_logDialog->raise();
    m_logDialog->activateWindow();
    if (!m_logTimer->isActive())
        m_logTimer->start();
    // 首次打开读尾部并滚到底；之后再次打开只做增量刷新，保留用户看的位置
    refreshLog(wasCreated);
}

void MainWindow::refreshLog(bool reset)
{
    if (!m_logView || !m_logSource)
        return;

    const QString path = logFilePath();
    if (path.isEmpty())
        return;

    if (reset || path != m_logLoadedPath)
    {
        m_logView->clear();
        m_logPos = 0;
        m_logLoadedPath = path;
    }

    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
    {
        m_logView->setPlainText(tr("无法打开日志文件：\n%1\n%2")
                                    .arg(path, f.errorString()));
        if (m_logPathLabel)
            m_logPathLabel->setText(path);
        return;
    }

    const qint64 size = f.size();
    if (m_logPathLabel)
        m_logPathLabel->setText(QStringLiteral("%1    %2 KB")
                                    .arg(path)
                                    .arg(size / 1024.0, 0, 'f', 1));

    if (m_logPos > size)
    {
        m_logPos = 0;
        m_logView->clear();
    }

    if (m_logPos == 0)
    {
        // 首次打开只读尾部，避免几 MB 的 actions.log 卡住 UI
        const qint64 tailBytes = 256 * 1024;
        const qint64 start = qMax<qint64>(0, size - tailBytes);
        f.seek(start);
        QString text = QString::fromUtf8(f.readAll());
        if (start > 0)
        {
            const int nl = text.indexOf(QLatin1Char('\n'));
            if (nl >= 0)
                text.remove(0, nl + 1);
        }
        const QStringList lines = text.split(QLatin1Char('\n'));
        if (lines.size() > 2000)
            text = lines.mid(lines.size() - 2000).join(QLatin1Char('\n'));
        m_logView->setPlainText(text);
        m_logPos = size;
        if (m_logFollow && m_logFollow->isChecked())
            m_logView->moveCursor(QTextCursor::End);
        return;
    }

    if (size <= m_logPos)
        return;

    auto *sb = m_logView->verticalScrollBar();
    auto *hsb = m_logView->horizontalScrollBar();
    const int oldValue = sb->value();
    const int oldHValue = hsb->value();
    // 只有“跟随最新”且原本就在底部时才滚到底；用户往上翻看时保持不动
    const bool atBottom = (!m_logFollow || m_logFollow->isChecked())
                          && sb->value() >= sb->maximum() - 4;
    f.seek(m_logPos);
    const QByteArray data = f.readAll();
    m_logPos = size;
    if (data.isEmpty())
        return;

    // 用 QTextCursor 在文档末尾插入；insertPlainText 会顺带移动光标/视口，
    // 所以插入后要恢复滚动条位置，避免用户正在看旧日志时被拉到底部。
    QTextCursor cursor(m_logView->document());
    cursor.movePosition(QTextCursor::End);
    cursor.insertText(QString::fromUtf8(data));
    hsb->setValue(oldHValue);
    if (atBottom)
        sb->setValue(sb->maximum());
    else
        sb->setValue(qMin(oldValue, sb->maximum()));
}

// ---------------------------------------------------------------- ui shell

void MainWindow::buildUi()
{
    auto *root = new QWidget(this);
    root->setObjectName("Root");
    setCentralWidget(root);

    auto *rootLayout = new QVBoxLayout(root);
    rootLayout->setContentsMargins(0, 0, 0, 0);
    rootLayout->setSpacing(0);

    // title bar
    auto *titleBar = new QWidget(root);
    titleBar->setObjectName("TitleBar");
    titleBar->setFixedHeight(52);
    auto *tb = new QHBoxLayout(titleBar);
    tb->setContentsMargins(18, 0, 12, 0);
    tb->setSpacing(10);

    m_title = new QLabel(tr("AutoFarm 配置器"), titleBar);
    m_title->setObjectName("AppTitle");
    tb->addWidget(m_title);
    tb->addStretch();

    m_statusPill = new QPushButton(tr("● 未连接"), titleBar);
    m_statusPill->setObjectName("StatusPill");
    m_statusPill->setCursor(Qt::PointingHandCursor);
    m_statusPill->setToolTip(tr("点击安装 / 连接游戏"));
    connect(m_statusPill, &QPushButton::clicked, this, &MainWindow::openConnectDialog);
    tb->addWidget(m_statusPill);

    // 界面语言：重启后生效。菜单项用各语言自己的写法，避免“看不懂当前语言”。
    auto *btnLang = new QToolButton(titleBar);
    btnLang->setObjectName("WinBtn");
    btnLang->setText(I18n::shortLabel(I18n::current()));
    btnLang->setToolTip(tr("界面语言（重启后生效）"));
    btnLang->setPopupMode(QToolButton::InstantPopup);
    auto *langMenu = new QMenu(btnLang);
    for (const QString &code : I18n::languages())
    {
        QAction *act = langMenu->addAction(I18n::displayName(code));
        act->setCheckable(true);
        act->setChecked(code == I18n::current());
        connect(act, &QAction::triggered, this, [this, code, btnLang] {
            // 先让按钮显示新选择，让用户知道“已经记下了，只差重启”。
            btnLang->setText(I18n::shortLabel(code));
            switchLanguage(code);
        });
    }
    btnLang->setMenu(langMenu);
    tb->addWidget(btnLang);

    auto *btnMin = new QToolButton(titleBar);
    btnMin->setText(QStringLiteral("—"));
    btnMin->setObjectName("WinBtn");
    btnMin->setToolTip(tr("最小化"));
    connect(btnMin, &QToolButton::clicked, this, &QWidget::showMinimized);
    tb->addWidget(btnMin);

    m_btnMax = new QToolButton(titleBar);
    m_btnMax->setObjectName("WinBtn");
    connect(m_btnMax, &QToolButton::clicked, this, &MainWindow::toggleMaximize);
    tb->addWidget(m_btnMax);
    updateMaxButton();

    auto *btnClose = new QToolButton(titleBar);
    btnClose->setText(QStringLiteral("✕"));
    btnClose->setObjectName("WinBtn");
    btnClose->setProperty("danger", true);
    btnClose->setToolTip(tr("关闭"));
    connect(btnClose, &QToolButton::clicked, this, &QWidget::close);
    tb->addWidget(btnClose);

    rootLayout->addWidget(titleBar);

    // body
    auto *body = new QWidget(root);
    auto *bodyLayout = new QHBoxLayout(body);
    // 右边留 6px 给“拖动窗口边缘缩放”的命中区：否则内容区最右边的滚动条
    // 会被 WM_NCHITTEST 抢走，靠右拖滚动条会变成调窗口大小。
    bodyLayout->setContentsMargins(0, 0, 6, 0);
    bodyLayout->setSpacing(0);

    m_navBox = new QWidget(body);
    m_navBox->setObjectName("Nav");
    m_navBox->setFixedWidth(210);
    m_navLayout = new QVBoxLayout(m_navBox);
    m_navLayout->setContentsMargins(12, 14, 12, 14);
    m_navLayout->setSpacing(4);
    bodyLayout->addWidget(m_navBox);

    m_content = new QScrollArea(body);
    m_content->setObjectName("Content");
    m_content->setWidgetResizable(true);
    m_content->setFrameShape(QFrame::NoFrame);
    m_content->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    bodyLayout->addWidget(m_content, 1);

    rootLayout->addWidget(body, 1);

    // bottom bar
    auto *bottom = new QWidget(root);
    bottom->setObjectName("BottomBar");
    bottom->setFixedHeight(46);
    auto *bl = new QHBoxLayout(bottom);
    bl->setContentsMargins(18, 0, 18, 0);
    bl->setSpacing(18);

    m_lbOre = new QLabel(tr("龙宫矿 —"), bottom);
    m_lbDaily = new QLabel(tr("今日剩余 —"), bottom);
    m_lbLoop = new QLabel(tr("轮次 —"), bottom);
    m_lbScreen = new QLabel(tr("当前 —"), bottom);
    // 状态文本可能很长（停止原因）。窗口可以缩小时允许它变窄，
    // 文本按可用宽度省略，完整内容放 tooltip。
    m_lbScreen->setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
    m_lbScreen->setMinimumWidth(120);
    for (auto *lb : {m_lbOre, m_lbDaily, m_lbLoop})
    {
        lb->setObjectName("BottomLabel");
        bl->addWidget(lb);
    }
    m_lbScreen->setObjectName("BottomLabel");
    // 状态文字占据剩余宽度（窗口变窄时按实际宽度省略）
    bl->addWidget(m_lbScreen, 1);

    // 文本适配表：官方中文 / 繁體中文 / English / 日文原版 / 第三方汉化。
    // auto 会同时套用所有表。
    auto *textLb = new QLabel(tr("游戏文本"), bottom);
    textLb->setObjectName("BottomLabel");
    bl->addWidget(textLb);
    auto *cmbText = new QComboBox(bottom);
    cmbText->setObjectName("TextProfile");
    // 英文 “Auto (recommended)” 比中文长，固定 124px 会被截断。
    cmbText->setMinimumWidth(124);
    cmbText->setSizeAdjustPolicy(QComboBox::AdjustToContents);
    cmbText->setToolTip(tr("当前游戏的文字版本。auto 会同时识别所有版本，通常不用改；\n"
        "如果两个版本混着装、出现误匹配，再强制选一套。"));
    cmbText->addItem(tr("自动（推荐）"), QStringLiteral("auto"));
    cmbText->addItem(tr("官方中文"), QStringLiteral("official-cn"));
    cmbText->addItem(tr("繁體中文"), QStringLiteral("zh-tw"));
    cmbText->addItem(QStringLiteral("English"), QStringLiteral("en"));
    cmbText->addItem(tr("日文原版"), QStringLiteral("jp"));
    cmbText->addItem(tr("其它汉化"), QStringLiteral("fan-cn"));
    cmbText->addItem(tr("自定义"), QStringLiteral("custom"));
    int textIdx = cmbText->findData(m_cfg.textProfile);
    if (textIdx < 0)
    {
        textIdx = 0;
        m_cfg.textProfile = QStringLiteral("auto");
    }
    cmbText->setCurrentIndex(textIdx);
    connect(cmbText, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
            [this, cmbText](int) {
                m_cfg.textProfile = cmbText->currentData().toString();
                saveConfig();
            });
    bl->addWidget(cmbText);

    m_btnRun = new QPushButton(tr("开始"), bottom);
    m_btnRun->setObjectName("Primary");
    m_btnRun->setFixedSize(96, 30);
    connect(m_btnRun, &QPushButton::clicked, this, [this] {
        if (QFile::exists(m_armedPath))
        {
            QFile::remove(m_armedPath);
            QFile::remove(m_pausePath);
        }
        else
        {
            QFile::remove(m_pausePath);
            QFile f(m_armedPath);
            if (f.open(QIODevice::WriteOnly))
                f.write("armed by configurator");
        }
        updateStatus();
    });
    bl->addWidget(m_btnRun);

    m_btnPause = new QPushButton(tr("暂停"), bottom);
    m_btnPause->setObjectName("Ghost");
    m_btnPause->setFixedSize(96, 30);
    connect(m_btnPause, &QPushButton::clicked, this, [this] {
        if (!QFile::exists(m_armedPath)) return;
        if (QFile::exists(m_pausePath))
            QFile::remove(m_pausePath);
        else
        {
            QFile f(m_pausePath);
            if (f.open(QIODevice::WriteOnly))
                f.write("paused by configurator");
        }
        updateStatus();
    });
    bl->addWidget(m_btnPause);

    m_btnLog = new QPushButton(tr("日志"), bottom);
    m_btnLog->setObjectName("Ghost");
    m_btnLog->setFixedSize(72, 30);
    m_btnLog->setToolTip(tr("查看 maze.log / actions.log / BepInEx 日志"));
    connect(m_btnLog, &QPushButton::clicked, this, [this] { showLogWindow(); });
    bl->addWidget(m_btnLog);

    rootLayout->addWidget(bottom);
}

void MainWindow::buildNav()
{
    clearLayout(m_navLayout);

    auto *title = new QLabel(tr("副本"), m_navBox);
    title->setObjectName("NavTitle");
    m_navLayout->addWidget(title);

    m_navButtons.clear();
    for (int i = 0; i < m_cfg.dungeons.size(); ++i)
    {
        const auto &d = m_cfg.dungeons[i];
        auto *b = new QPushButton(dungeonLabel(d), m_navBox);
        b->setObjectName("NavItem");
        b->setCheckable(true);
        b->setChecked(i == m_dungeonIndex);
        b->setCursor(Qt::PointingHandCursor);
        connect(b, &QPushButton::clicked, this, [this, i] { showDungeon(i); });
        m_navLayout->addWidget(b);
        m_navButtons.append(b);
    }

    m_navLayout->addSpacing(12);
    auto *toolTitle = new QLabel(tr("工具"), m_navBox);
    toolTitle->setObjectName("NavTitle");
    m_navLayout->addWidget(toolTitle);

    m_btnScoring = new QPushButton(tr("评分表"), m_navBox);
    m_btnScoring->setObjectName("NavItem");
    m_btnScoring->setCheckable(true);
    m_btnScoring->setCursor(Qt::PointingHandCursor);
    connect(m_btnScoring, &QPushButton::clicked, this, [this] { showScoring(); });
    m_navLayout->addWidget(m_btnScoring);

    auto *btnConnect = new QPushButton(tr("连接游戏"), m_navBox);
    btnConnect->setObjectName("NavItem");
    btnConnect->setCursor(Qt::PointingHandCursor);
    connect(btnConnect, &QPushButton::clicked, this, &MainWindow::openConnectDialog);
    m_navLayout->addWidget(btnConnect);

    auto *btnUpdate = new QPushButton(tr("检查更新"), m_navBox);
    btnUpdate->setObjectName("NavItem");
    btnUpdate->setCursor(Qt::PointingHandCursor);
    btnUpdate->setToolTip(tr("检查 GitHub 上的新版本；可启用预发布版（抢先体验）"));
    connect(btnUpdate, &QPushButton::clicked, this, &MainWindow::openUpdateDialog);
    m_navLayout->addWidget(btnUpdate);

    m_navLayout->addStretch();

    auto *hint = new QLabel(tr("更多副本可在\nconfig.json 中扩展"), m_navBox);
    hint->setObjectName("Muted");
    m_navLayout->addWidget(hint);
}

// ---------------------------------------------------------------- pages

void MainWindow::selectCategory(int index)
{
    if (index < 0 || index >= currentShop().categoryOrder.size())
        return;
    m_catIndex = index;
    m_subIndex = 0;
    rebuildShop();
}

void MainWindow::showDungeon(int index)
{
    if (index < 0 || index >= m_cfg.dungeons.size())
        return;
    if (m_btnScoring)
        m_btnScoring->setChecked(false);
    // 评分页切走时只摘下来，不销毁，回来时状态还在
    if (m_scoringPage && m_content->widget() == m_scoringPage)
    {
        m_content->takeWidget();
        m_scoringPage->setParent(nullptr);
    }
    m_dungeonIndex = index;
    m_cfg.activeDungeon = m_cfg.dungeons[index].id;
    m_catIndex = 0;
    m_subIndex = 0;
    m_capLabel = nullptr;
    m_loopsSpin = nullptr;
    m_loopsUnit = nullptr;
    saveConfig();

    for (int i = 0; i < m_navButtons.size(); ++i)
        m_navButtons[i]->setChecked(i == index);

    auto *page = new QWidget;
    page->setObjectName("Page");
    m_page = page;
    m_pageLayout = new QVBoxLayout(page);
    m_pageLayout->setContentsMargins(22, 18, 22, 18);
    m_pageLayout->setSpacing(16);

    auto *header = new QLabel(dungeonLabel(m_cfg.dungeons[index]), page);
    header->setObjectName("PageTitle");
    m_pageLayout->addWidget(header);

    const auto &d = m_cfg.dungeons[index];

    if (d.id == "battle")
    {
        auto *body = new QWidget;
        auto *v = new QVBoxLayout(body);
        v->setContentsMargins(0, 4, 0, 4);
        v->setSpacing(10);

        auto *sw = new QCheckBox(tr("启用副本刷取（关闭后点「开始」也不会执行）"), body);
        sw->setChecked(d.enabled);
        connect(sw, &QCheckBox::toggled, this, [this, index](bool on) {
            m_cfg.dungeons[index].enabled = on;
            saveConfig();
        });
        v->addWidget(sw);

        auto *story = new QCheckBox(tr("自动过剧情（选第一个选项 + 展开菜单点 Skip + 过完点 OK）"), body);
        story->setChecked(d.storyAuto);
        story->setToolTip(tr("剧情有选项，开启后自动选第一个；关闭则剧情完全手动"));
        connect(story, &QCheckBox::toggled, this, [this, index](bool on) {
            m_cfg.dungeons[index].storyAuto = on;
            saveConfig();
        });
        v->addWidget(story);

        auto *desc = new QLabel(
            tr("支持副本：主线关卡 / 模拟战斗（自动识别）\n"
                           "流程：检测「开始关卡」或「出击准备」→ 点击 → 准备页「出击」→ 战斗「Skip」→ 结算「下一步」→ 循环\n"
                           "剧情：开启「自动过剧情」后自动选第一个选项、展开右上角菜单点 Skip、过完点 OK；关闭则完全手动\n"
                           "失败：出现 DEFEAT / 战斗失败 / 敗北 时自动暂停"),
            body);
        desc->setObjectName("Hint");
        desc->setWordWrap(true);
        v->addWidget(desc);

        m_pageLayout->addWidget(makeCard(tr("副本刷取"), body));
    }
    else if (!d.params.isEmpty())
    {
        auto *body = new QWidget;
        auto *grid = new QGridLayout(body);
        grid->setContentsMargins(0, 4, 0, 4);
        grid->setHorizontalSpacing(14);
        grid->setVerticalSpacing(10);
        grid->setColumnStretch(1, 1);
        for (int i = 0; i < d.params.size(); ++i)
        {
            auto *lb = new QLabel(paramLabel(d.params[i]), body);
            lb->setObjectName("FieldLabel");
            lb->setMinimumWidth(80);
            grid->addWidget(lb, i, 0);
            grid->addWidget(makeParamRow(d.params[i], i), i, 1);
        }
        m_pageLayout->addWidget(makeCard(tr("刷取设置"), body));
    }

    // 停止条件说明：让用户知道什么时候会停下来
    {
        auto *tip = new QLabel(
            d.id == "battle"
                ? tr("停止条件：① 手动点「停止」　② 战斗失败（DEFEAT）自动暂停　"
                                 "③ 未开启自动过剧情时剧情界面等待手动处理　④ 同一按钮连点 4 次界面无变化（游戏请求失败）自动停止")
                : tr("停止条件：① 所有购买项已达标　② 循环次数跑完（「不设上限」模式除外）　③ 货币清空后离开商店　"
                                 "④ 余额清不掉或没有可买商品时停在商店　⑤ 同一按钮连点 4 次界面无变化（游戏请求失败）"),
            page);
        tip->setObjectName("Hint");
        tip->setWordWrap(true);
        m_pageLayout->addWidget(tip);
    }

    if (d.hasShop)
        m_pageLayout->addWidget(makeCard(tr("商店策略"), nullptr), 1);

    m_pageLayout->addStretch();
    m_content->setWidget(page);

    if (d.hasShop)
        rebuildShop();
    syncLoopModeUi();
}

void MainWindow::showScoring(const QString &table, int sheet)
{
    for (QPushButton *b : m_navButtons)
        b->setChecked(false);
    if (m_btnScoring)
        m_btnScoring->setChecked(true);

    if (!m_scoringPage)
    {
        const QString root = QDir(m_distDir).absoluteFilePath(QStringLiteral("../.."));
        m_scoringPage = new ScoringPage(root, this);
    }

    if (m_content->widget() != m_scoringPage)
    {
        if (QWidget *current = m_content->widget())
        {
            m_content->takeWidget();
            current->deleteLater();
        }
        m_page = nullptr;
        m_pageLayout = nullptr;
        m_content->setWidget(m_scoringPage);
    }

    if (!table.isEmpty())
        m_scoringPage->setTable(table);
    if (sheet >= 0)
        m_scoringPage->selectSheet(sheet);
    else
        m_scoringPage->reload();
}

void MainWindow::openConnectDialog()
{
    ConnectDialog dlg(this);
    dlg.exec();
    // 安装后 bot/dist 的联接可能刚建立；刷新一次状态灯
    updateStatus();
}

void MainWindow::autoCheckForUpdates()
{
    if (m_updateDialog)
        return;
    auto *dlg = new UpdateDialog(this);
    dlg->setAttribute(Qt::WA_DeleteOnClose);
    m_updateDialog = dlg;
    connect(dlg, &UpdateDialog::updateLaunched, this, [] {
        QTimer::singleShot(0, qApp, [] {
            for (QWidget *w : QApplication::topLevelWidgets())
                w->close();
            QCoreApplication::quit();
        });
    });
    dlg->startCheck(true);
}

void MainWindow::openUpdateDialog()
{
    if (m_updateDialog)
    {
        m_updateDialog->show();
        m_updateDialog->raise();
        m_updateDialog->activateWindow();
        m_updateDialog->startCheck(false);
        return;
    }
    auto *dlg = new UpdateDialog(this);
    dlg->setAttribute(Qt::WA_DeleteOnClose);
    m_updateDialog = dlg;
    connect(dlg, &UpdateDialog::updateLaunched, this, [] {
        QTimer::singleShot(0, qApp, [] {
            for (QWidget *w : QApplication::topLevelWidgets())
                w->close();
            QCoreApplication::quit();
        });
    });
    dlg->show();
    dlg->startCheck(false);
}

QWidget *MainWindow::makeCard(const QString &title, QWidget *body)
{
    auto *card = new QWidget;
    card->setObjectName("Card");
    auto *l = new QVBoxLayout(card);
    l->setContentsMargins(18, 12, 18, 14);
    l->setSpacing(10);

    auto *t = new QLabel(title, card);
    t->setObjectName("CardTitle");
    l->addWidget(t);

    if (body)
        l->addWidget(body);
    else
        l->addStretch(1);

    return card;
}

QWidget *MainWindow::makeParamRow(const Param &p, int index)
{
    auto *host = new QWidget;
    auto *l = new QHBoxLayout(host);
    l->setContentsMargins(0, 0, 0, 0);
    l->setSpacing(8);

    if (p.type == "cycle")
    {
        auto *cb = new QComboBox(host);
        for (int oi = 0; oi < p.options.size(); ++oi)
        {
            const QString &opt = p.options[oi];
            QString text = paramOptionLabel(p.key, opt);
            if (oi < p.optionIds.size())
            {
                const QString localized =
                    m_catalog.name(QStringLiteral("modes"), p.optionIds[oi], I18n::current());
                if (!localized.isEmpty())
                    text = localized;
            }
            cb->addItem(text, opt);
        }
        const int current = cb->findData(p.value);
        cb->setCurrentIndex(current >= 0 ? current : 0);
        // 不固定宽度：按最长选项算最小宽度，避免「目标完成（不设上限）」被截断，
        // 同时给弹出列表同样的最小宽度（弹出层默认跟随组合框宽度）。
        int longest = 0;
        for (int i = 0; i < cb->count(); ++i)
            longest = qMax(longest, cb->fontMetrics().horizontalAdvance(cb->itemText(i)));
        cb->setSizeAdjustPolicy(QComboBox::AdjustToContents);
        cb->setMinimumWidth(qMax(200, longest + 72));
        cb->view()->setMinimumWidth(cb->minimumWidth());
        connect(cb, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
                [this, index, cb](int) {
                    m_cfg.dungeons[m_dungeonIndex].params[index].value =
                        cb->currentData().toString();
                    saveConfig();
                    if (m_cfg.dungeons[m_dungeonIndex].params[index].key == "loops_mode")
                        syncLoopModeUi();
                });
        l->addWidget(cb);
    }
    else
    {
        auto *sp = new QSpinBox(host);
        sp->setRange(p.min, p.max);
        sp->setKeyboardTracking(false);
        sp->setValue(p.value.toInt());
        sp->setFixedWidth(96);
        const QString key = p.key;
        connect(sp, QOverload<int>::of(&QSpinBox::valueChanged), this, [this, index, key](int v) {
            m_cfg.dungeons[m_dungeonIndex].params[index].value = QString::number(v);
            saveConfig();
            if (key == "area")
            {
                if (m_capLabel)
                    m_capLabel->setText(tr("等级上限 %1").arg(levelCap()));
                rebuildShop();
            }
        });
        l->addWidget(sp);

        if (key == "area")
        {
            auto *unit = new QLabel(tr("区"), host);
            unit->setObjectName("Muted");
            l->addWidget(unit);
            m_capLabel = new QLabel(tr("等级上限 %1").arg(levelCap()), host);
            m_capLabel->setObjectName("Muted");
            l->addWidget(m_capLabel);
        }
        else
        {
            auto *unit = new QLabel(tr("次"), host);
            unit->setObjectName("Muted");
            l->addWidget(unit);
            if (key == "loops")
            {
                m_loopsSpin = sp;
                m_loopsUnit = unit;
            }
        }
    }
    l->addStretch();
    return host;
}

// ---------------------------------------------------------------- shop

Shop &MainWindow::currentShop()
{
    return m_cfg.dungeons[m_dungeonIndex].shop;
}

QVector<ShopSub> *MainWindow::currentSubs()
{
    auto &s = currentShop();
    const QString cat = s.categoryOrder.value(m_catIndex);
    if (cat == "daily") return &s.daily;
    if (cat == "equipment") return &s.equipment;
    if (cat == "artifact") return &s.artifact;
    return nullptr;
}

QVector<ShopItem> *MainWindow::currentItems()
{
    auto &s = currentShop();
    const QString cat = s.categoryOrder.value(m_catIndex);

    auto subs = currentSubs();
    if (subs)
    {
        if (m_subIndex < 0 || m_subIndex >= subs->size())
            return nullptr;
        return &(*subs)[m_subIndex].items;
    }
    if (cat == "mining")
        return &s.mining;
    return nullptr;
}

// 名称本地化：id 查目录；用户把名字改得和目录中文名不一样时，按“自定义名”原样显示。
QString MainWindow::itemLabel(const ShopItem &it) const
{
    if (it.id.isEmpty())
        return it.name;
    const QString zh = m_catalog.zhName(QStringLiteral("items"), it.id);
    if (zh.isEmpty())
        return it.name;
    if (!it.name.isEmpty() && it.name != zh)
        return it.name;
    const QString localized = m_catalog.name(QStringLiteral("items"), it.id, I18n::current());
    return localized.isEmpty() ? it.name : localized;
}

QString MainWindow::subLabel(const ShopSub &sub) const
{
    if (sub.id.isEmpty())
        return sub.name;
    const QString zh = m_catalog.zhName(QStringLiteral("subs"), sub.id);
    if (zh.isEmpty())
        return sub.name;
    if (!sub.name.isEmpty() && sub.name != zh)
        return sub.name;
    const QString localized = m_catalog.name(QStringLiteral("subs"), sub.id, I18n::current());
    return localized.isEmpty() ? sub.name : localized;
}

QString MainWindow::itemMetaValue(const ShopItem &it) const
{
    // C# 写的 itemMeta 键是“归一化后的商店行名”，随游戏语言而变。
    // 依次试：配置里的名字、目录里的中/日/英名，命中哪个算哪个。
    QStringList keys{it.name};
    if (!it.id.isEmpty())
    {
        for (const char *lang : {"zh", "ja", "en"})
        {
            const QString name =
                m_catalog.name(QStringLiteral("items"), it.id, QString::fromLatin1(lang));
            if (!name.isEmpty() && !keys.contains(name))
                keys << name;
        }
    }
    for (const QString &key : keys)
    {
        const auto found = m_status.itemMeta.constFind(key);
        if (found != m_status.itemMeta.constEnd())
            return found.value();
    }
    return QStringLiteral("—");
}

// 区域 → 装备等级上限：1~100 区每 10 区 +10（100 区 = 110），101 区以上每 10 区 +5；
// 200+ 区域按同一公式继续外推，不再把区域硬夹在 200。
int MainWindow::currentArea() const
{
    int area = 90;
    for (const auto &p : m_cfg.dungeons[m_dungeonIndex].params)
        if (p.key == "area")
            area = p.value.toInt();
    return qBound(1, area, 999);
}

int MainWindow::levelCap() const
{
    const int area = currentArea();
    if (area <= 100)
        return 10 + (area / 10) * 10;
    return 110 + ((area - 100) / 10) * 5;
}

// 201 层起新增的圣遗物结晶：初始 20 级，之后每 10 层 +10。
// （用户暂未确认更高层的真实上限，先按这个公式外推；勾「满级」时实际用游戏内 cap，不受影响。）
int MainWindow::crystalLevelCap() const
{
    const int area = currentArea();
    if (area <= 200)
        return 20;
    return 20 + ((area - 200) / 10) * 10;
}

bool MainWindow::isCrystalArtifact(const ShopItem &it) const
{
    return it.id.contains(QStringLiteral(".crystal_"))
           || it.name.contains(QStringLiteral("圣遗物结晶"))
           || it.name.contains(QStringLiteral("アーティファクト結晶"));
}

int MainWindow::itemLevelCap(const ShopItem &it) const
{
    return isCrystalArtifact(it) ? crystalLevelCap() : levelCap();
}

bool MainWindow::isShopItemLocked(const ShopItem &it) const
{
    // 200 层及以下：结晶商品仍显示，但置灰并提示 200 以上开放。
    return isCrystalArtifact(it) && currentArea() <= 200;
}

bool MainWindow::isUnlimitedMode() const
{
    for (const auto &p : m_cfg.dungeons[m_dungeonIndex].params)
        if (p.key == "loops_mode")
            return p.value.contains(QStringLiteral("不设上限"));
    return false;
}

void MainWindow::updateLoopLabel()
{
    if (!m_lbLoop)
        return;
    if (isUnlimitedMode())
        m_lbLoop->setText(tr("轮次 %1（不设上限）").arg(m_status.loop));
    else
        m_lbLoop->setText(m_status.loops > 0
                              ? tr("轮次 %1/%2").arg(m_status.loop).arg(m_status.loops)
                              : tr("轮次 —"));
}

void MainWindow::syncLoopModeUi()
{
    if (!m_loopsSpin)
        return;
    const bool unlimited = isUnlimitedMode();
    m_loopsSpin->setEnabled(!unlimited);
    m_loopsSpin->setToolTip(unlimited
        ? tr("此模式不设循环上限：直到所有目标完成才停止（也可手动停止）")
        : QString());
    if (m_loopsUnit)
        m_loopsUnit->setText(unlimited ? tr("次（此模式不生效）") : tr("次"));
    updateLoopLabel();
}

void MainWindow::rebuildShop()
{
    if (!m_cfg.dungeons[m_dungeonIndex].hasShop || !m_page)
        return;

    auto cards = m_page->findChildren<QWidget *>(QString(), Qt::FindChildrenRecursively);
    QWidget *shopCard = nullptr;
    for (auto *w : cards)
        if (w->objectName() == "Card")
            shopCard = w;
    if (!shopCard)
        return;

    auto *cardLayout = qobject_cast<QVBoxLayout *>(shopCard->layout());
    if (!cardLayout)
        return;

    while (cardLayout->count() > 1)
    {
        QLayoutItem *item = cardLayout->takeAt(1);
        if (QWidget *w = item->widget())
            w->deleteLater();
        delete item;
    }

    auto &s = currentShop();

    // 大类页签 + 优先级
    auto *catRow = new QWidget(shopCard);
    auto *cl = new QHBoxLayout(catRow);
    cl->setContentsMargins(0, 0, 0, 0);
    cl->setSpacing(6);

    m_catButtons.clear();
    for (int i = 0; i < s.categoryOrder.size(); ++i)
    {
        // 每个大类是一个可拖动的格子：拖动柄 + 勾选 + 页签
        auto *cell = new DragRow(catRow);
        auto *ccl = new QHBoxLayout(cell);
        ccl->setContentsMargins(0, 0, 0, 0);
        ccl->setSpacing(2);

        auto *hnd = new QLabel(QStringLiteral("⠿"), cell);
        hnd->setObjectName("Handle");
        hnd->setToolTip(tr("拖动调整大类优先级"));
        ccl->addWidget(hnd);

        auto *chk = new QCheckBox(cell);
        chk->setObjectName("Tiny");
        chk->setToolTip(tr("是否刷取该大类"));
        chk->setChecked(!s.disabledCategories.contains(s.categoryOrder[i]));
        connect(chk, &QCheckBox::toggled, this, [this, i](bool on) {
            auto &sh = currentShop();
            const QString key = sh.categoryOrder[i];
            if (on) sh.disabledCategories.removeAll(key);
            else if (!sh.disabledCategories.contains(key)) sh.disabledCategories << key;
            saveConfig();
        });
        ccl->addWidget(chk);

        auto *b = new QPushButton(catName(s.categoryOrder[i]), cell);
        b->setObjectName("Tab");
        b->setCheckable(true);
        b->setChecked(i == m_catIndex);
        b->setCursor(Qt::PointingHandCursor);
        connect(b, &QPushButton::clicked, this, [this, i] {
            m_catIndex = i;
            m_subIndex = 0;
            rebuildShop();
        });
        ccl->addWidget(b);

        cell->row = i;
        cell->onMoveTo = [this](int f, int t) { moveCategoryTo(f, t); };
        cl->addWidget(cell);
        m_catButtons.append(b);
    }
    cl->addStretch();

    // 大类全选：勾选当前大类下所有子类的所有商品
    {
        auto *allChk = new QCheckBox(tr("全选"), catRow);
        allChk->setObjectName("Tiny");
        allChk->setToolTip(tr("全选/取消该大类下的所有商品"));
        bool allOn = true;
        bool anyVisible = false;
        if (auto *subs = currentSubs(); subs)
            for (const auto &sub : *subs)
                for (const auto &it : sub.items)
                    if (!isShopItemLocked(it))
                    {
                        anyVisible = true;
                        if (!it.enabled) { allOn = false; break; }
                    }
        allChk->setChecked(anyVisible && allOn);
        connect(allChk, &QCheckBox::toggled, this, [this](bool on) {
            if (auto *subs = currentSubs(); subs)
                for (auto &sub : *subs)
                    for (auto &it : sub.items)
                        if (!isShopItemLocked(it))
                            it.enabled = on;
            saveConfig();
            rebuildShop();
        });
        cl->addWidget(allChk);
    }

    auto *order = new QLabel(tr("拖动 ⠿ 调整优先级"), catRow);
    order->setObjectName("Muted");
    cl->addWidget(order);

    cardLayout->addWidget(catRow);

    // 子类页签
    if (auto subs = currentSubs(); subs && !subs->isEmpty())
    {
        if (m_subIndex >= subs->size())
            m_subIndex = 0;
        auto *subRow = new QWidget(shopCard);
        auto *sl = new QHBoxLayout(subRow);
        sl->setContentsMargins(0, 0, 0, 0);
        sl->setSpacing(6);
        auto *tag = new QLabel(tr("子类"), subRow);
        tag->setObjectName("Muted");
        sl->addWidget(tag);
        for (int i = 0; i < subs->size(); ++i)
        {
            // 每个子类是一个可拖动的格子
            auto *cell = new DragRow(subRow);
            auto *scl = new QHBoxLayout(cell);
            scl->setContentsMargins(0, 0, 0, 0);
            scl->setSpacing(2);

            auto *hnd = new QLabel(QStringLiteral("⠿"), cell);
            hnd->setObjectName("Handle");
            hnd->setToolTip(tr("拖动调整子类优先级"));
            scl->addWidget(hnd);

            auto *chk = new QCheckBox(cell);
            chk->setObjectName("Tiny");
            chk->setToolTip(tr("是否刷取该子类"));
            chk->setChecked((*subs)[i].enabled);
            connect(chk, &QCheckBox::toggled, this, [this, i](bool on) {
                if (auto *v = currentSubs(); v && i < v->size())
                {
                    (*v)[i].enabled = on;
                    saveConfig();
                }
            });
            scl->addWidget(chk);

            auto *b = new QPushButton(subLabel((*subs)[i]), cell);
            b->setObjectName("SubTab");
            b->setCheckable(true);
            b->setChecked(i == m_subIndex);
            b->setCursor(Qt::PointingHandCursor);
            connect(b, &QPushButton::clicked, this, [this, i] {
                m_subIndex = i;
                rebuildShop();
            });
            scl->addWidget(b);

            cell->row = i;
            cell->onMoveTo = [this](int f, int t) { moveSubTo(f, t); };
            sl->addWidget(cell);
        }
        sl->addStretch();

        // 子类全选：勾选当前子类的所有商品
        {
            auto *allChk = new QCheckBox(tr("全选"), subRow);
            allChk->setObjectName("Tiny");
            allChk->setToolTip(tr("全选/取消该子类的所有商品"));
            bool allOn = true;
            bool anyVisible = false;
            if (m_subIndex < subs->size())
                for (const auto &it : (*subs)[m_subIndex].items)
                    if (!isShopItemLocked(it))
                    {
                        anyVisible = true;
                        if (!it.enabled) { allOn = false; break; }
                    }
            allChk->setChecked(anyVisible && allOn);
            connect(allChk, &QCheckBox::toggled, this, [this](bool on) {
                auto *v = currentSubs();
                if (!v || m_subIndex >= v->size()) return;
                for (auto &it : (*v)[m_subIndex].items)
                    if (!isShopItemLocked(it))
                        it.enabled = on;
                saveConfig();
                rebuildShop();
            });
            sl->addWidget(allChk);
        }
        cardLayout->addWidget(subRow);
    }

    // 商品列表
    auto *scroll = new QScrollArea(shopCard);
    scroll->setObjectName("ItemScroll");
    scroll->setWidgetResizable(true);
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setMinimumHeight(260);

    m_itemsHost = new QWidget;
    m_itemsLayout = new QVBoxLayout(m_itemsHost);
    m_itemsLayout->setContentsMargins(0, 0, 0, 0);
    m_itemsLayout->setSpacing(2);
    scroll->setWidget(m_itemsHost);
    cardLayout->addWidget(scroll, 1);

    rebuildItems();
}

void MainWindow::rebuildItems()
{
    if (!m_itemsLayout || !m_itemsHost)
        return;
    clearLayout(m_itemsLayout);

    auto *items = currentItems();
    if (!items || items->isEmpty())
    {
        auto *empty = new QLabel(tr("这个子类还没有配置商品"), m_itemsHost);
        empty->setObjectName("Muted");
        empty->setContentsMargins(6, 12, 0, 0);
        m_itemsLayout->addWidget(empty);
        m_itemsLayout->addStretch();
        return;
    }

    // 表头（每日类没有等级概念，只显示占比）
    {
        const bool dailyCat = currentShop().categoryOrder.value(m_catIndex) == "daily";
        auto *head = new QWidget(m_itemsHost);
        head->setObjectName("ItemHead");
        auto *hl = new QHBoxLayout(head);
        hl->setContentsMargins(8, 2, 8, 6);
        hl->setSpacing(8);
        auto *c1 = new QLabel(tr("优先级"), head);
        c1->setObjectName("Muted");
        c1->setFixedWidth(62);
        auto *c2 = new QLabel(tr("刷 / 商品"), head);
        c2->setObjectName("Muted");
        auto *c3 = new QLabel(dailyCat ? tr("当前持有")
                                       : tr("当前等级 / 持有"), head);
        c3->setObjectName("Muted");
        c3->setFixedWidth(120);
        auto *c4 = new QLabel(dailyCat ? tr("占比") : tr("目标"), head);
        c4->setObjectName("Muted");
        c4->setFixedWidth(84);
        auto *c5 = new QLabel(dailyCat ? QString() : tr("满级"), head);
        c5->setObjectName("Muted");
        c5->setFixedWidth(56);
        hl->addWidget(c1);
        hl->addWidget(c2, 1);
        hl->addWidget(c3);
        hl->addWidget(c4);
        hl->addWidget(c5);
        m_itemsLayout->addWidget(head);
    }

    for (int i = 0; i < items->size(); ++i)
        m_itemsLayout->addWidget(makeItemRow(i));
    m_itemsLayout->addStretch();
}

QWidget *MainWindow::makeItemRow(int index)
{
    auto *items = currentItems();
    if (!items || index < 0 || index >= items->size())
        return new QWidget;

    auto &it = (*items)[index];
    const bool daily = currentShop().categoryOrder.value(m_catIndex) == "daily";
    const bool locked = isShopItemLocked(it);

    auto *row = new DragRow(m_itemsHost);
    row->setObjectName(locked ? QStringLiteral("ItemRowLocked") : QStringLiteral("ItemRow"));
    row->row = index;
    row->onMoveTo = [this](int f, int t) { moveItemTo(f, t); };
    auto *l = new QHBoxLayout(row);
    l->setContentsMargins(8, 4, 8, 4);
    l->setSpacing(8);

    auto *idx = new QLabel(QString::number(index + 1), row);
    idx->setObjectName("Muted");
    idx->setFixedWidth(18);
    l->addWidget(idx);

    auto *hnd = new QLabel(QStringLiteral("⠿"), row);
    hnd->setObjectName("Handle");
    hnd->setToolTip(tr("拖动调整商品优先级"));
    l->addWidget(hnd);

    auto *en = new QCheckBox(row);
    en->setObjectName("Tiny");
    en->setToolTip(tr("是否刷取该商品"));
    en->setChecked(it.enabled);
    connect(en, &QCheckBox::toggled, this, [this, index](bool on) {
        if (auto *vec = currentItems(); vec && index < vec->size())
        {
            (*vec)[index].enabled = on;
            saveConfig();
        }
    });
    l->addWidget(en);

    auto *name = new QLabel(itemLabel(it), row);
    name->setObjectName("ItemName");
    if (locked)
        name->setToolTip(tr("区域 200 以上开放强化"));
    l->addWidget(name, 1);

    // 属性备注（类型装备/圣遗物）；未开放的结晶在这里给逐条提示。
    QLabel *noteLbl = nullptr;
    {
        QString note;
        if (locked)
            note = tr("区域 200 以上开放强化");
        else if (it.name.contains(QStringLiteral("传感器")) || it.name.contains(QStringLiteral("驱动器")))
            note = tr("HP + 攻击");
        else if (it.name.contains(QStringLiteral("喷气发动机")) || it.name.contains(QStringLiteral("专用电池")))
            note = tr("HP + 防御");
        if (!note.isEmpty())
        {
            noteLbl = new QLabel(note, row);
            noteLbl->setObjectName("Note");
            l->addWidget(noteLbl);
        }
    }

    const int cap = itemLevelCap(it);

    if (daily)
    {
        auto *meta = new QLabel(itemMetaValue(it), row);
        meta->setObjectName("Muted");
        meta->setFixedWidth(120);
        l->addWidget(meta);

        auto *sp = new QSpinBox(row);
        sp->setRange(0, 100);
        sp->setKeyboardTracking(false);
        sp->setSingleStep(5);
        sp->setSuffix(QStringLiteral("%"));
        sp->setValue(it.percent);
        sp->setFixedWidth(84);
        connect(sp, QOverload<int>::of(&QSpinBox::valueChanged), this, [this, index](int v) {
            if (auto *vec = currentItems(); vec && index < vec->size())
            {
                (*vec)[index].percent = v;
                saveConfig();
            }
        });
        l->addWidget(sp);
    }
    else
    {
        auto *cur = new QLabel(itemMetaValue(it), row);
        cur->setObjectName("Muted");
        cur->setFixedWidth(120);
        l->addWidget(cur);

        if (it.targetLevel > cap)
            it.targetLevel = cap;

        auto *target = new QSpinBox(row);
        target->setRange(1, cap);
        target->setKeyboardTracking(false);
        target->setValue(it.targetLevel > 0 ? it.targetLevel : cap);
        target->setFixedWidth(84);
        target->setEnabled(!it.maxLevel);
        connect(target, QOverload<int>::of(&QSpinBox::valueChanged), this, [this, index, cap](int v) {
            if (auto *vec = currentItems(); vec && index < vec->size())
            {
                (*vec)[index].targetLevel = qBound(1, v, cap);
                (*vec)[index].maxLevel = false;
                saveConfig();
            }
        });
        l->addWidget(target);

        auto *maxCb = new QCheckBox(tr("满级"), row);
        maxCb->setChecked(it.maxLevel);
        connect(maxCb, &QCheckBox::toggled, this, [this, index, target](bool on) {
            if (auto *vec = currentItems(); vec && index < vec->size())
            {
                (*vec)[index].maxLevel = on;
                (*vec)[index].targetLevel = 0;
                target->setEnabled(!on);
                saveConfig();
            }
        });
        l->addWidget(maxCb);
    }

    if (locked)
    {
        // 主题 QSS 的 ID 选择器会盖过父级行样式，所以这里直接给子控件上局部样式。
        // 整行置灰，只有「区域 200 以上开放强化」提示保留琥珀色。
        row->setStyleSheet(QStringLiteral("background-color:#121821;"));
        for (auto *lbl : row->findChildren<QLabel *>())
            lbl->setStyleSheet(lbl == noteLbl ? QStringLiteral("color:#b39a5e;")
                                              : QStringLiteral("color:#5f6b7b;"));
        for (auto *chk : row->findChildren<QCheckBox *>())
        {
            chk->setStyleSheet(QStringLiteral(
                "QCheckBox { color:#5f6b7b; }"
                "QCheckBox::indicator:checked { background:#4a5565; border-color:#4a5565; }"));
            chk->setEnabled(false);
        }
        for (auto *sp : row->findChildren<QSpinBox *>())
        {
            sp->setStyleSheet(QStringLiteral(
                "QSpinBox { color:#5f6b7b; background:#121821; border:1px solid #1d2632; }"
                "QSpinBox QLineEdit { color:#5f6b7b; }"));
            sp->setEnabled(false);
        }
        row->setEnabled(false);
        row->setToolTip(tr("区域 200 以上开放强化"));
    }
    return row;
}

void MainWindow::moveItem(int from, int to)
{
    auto *items = currentItems();
    if (!items || from < 0 || to < 0 || from >= items->size() || to >= items->size())
        return;
    items->swapItemsAt(from, to);
    saveConfig();
    rebuildItems();
}

// 拖动排序：把 from 移到 to 的位置（其余顺移）
void MainWindow::moveItemTo(int from, int to)
{
    auto *items = currentItems();
    if (!items || from < 0 || to < 0 || from >= items->size() || to >= items->size() || from == to)
        return;
    const ShopItem it = items->takeAt(from);
    items->insert(to, it);
    saveConfig();
    rebuildItems();
}

void MainWindow::moveSubTo(int from, int to)
{
    auto *subs = currentSubs();
    if (!subs || from < 0 || to < 0 || from >= subs->size() || to >= subs->size() || from == to)
        return;
    const ShopSub sub = subs->takeAt(from);
    subs->insert(to, sub);
    m_subIndex = to;
    saveConfig();
    rebuildShop();
}

void MainWindow::moveCategoryTo(int from, int to)
{
    auto &s = currentShop();
    if (from < 0 || to < 0 || from >= s.categoryOrder.size() || to >= s.categoryOrder.size() || from == to)
        return;
    const QString key = s.categoryOrder.takeAt(from);
    s.categoryOrder.insert(to, key);
    m_catIndex = to;
    saveConfig();
    rebuildShop();
}

void MainWindow::moveSub(int from, int to)
{
    auto *subs = currentSubs();
    if (!subs || from < 0 || to < 0 || from >= subs->size() || to >= subs->size())
        return;
    subs->swapItemsAt(from, to);
    m_subIndex = to;
    saveConfig();
    rebuildShop();
}

void MainWindow::moveCategory(int delta)
{
    auto &s = currentShop();
    const int to = m_catIndex + delta;
    if (to < 0 || to >= s.categoryOrder.size())
        return;
    s.categoryOrder.swapItemsAt(m_catIndex, to);
    m_catIndex = to;
    saveConfig();
    rebuildShop();
}

void MainWindow::saveConfig()
{
    ConfigStore::save(m_cfgPath, m_cfg);
}

void MainWindow::updateStatus()
{
    m_status = ConfigStore::loadStatus(m_statusPath);
    const bool paused = QFile::exists(m_pausePath);

    const bool armed = QFile::exists(m_armedPath);
    if (!QFile::exists(m_statusPath))
    {
        m_statusPill->setText(tr("● 未连接"));
        m_statusPill->setProperty("state", "off");
    }
    else if (!armed)
    {
        m_statusPill->setText(tr("○ 已停止"));
        m_statusPill->setProperty("state", "off");
    }
    else if (paused)
    {
        m_statusPill->setText(tr("○ 已暂停"));
        m_statusPill->setProperty("state", "paused");
    }
    else if (m_status.hint.startsWith(QStringLiteral("当前副本已关闭")))
    {
        m_statusPill->setText(tr("○ 已关闭"));
        m_statusPill->setProperty("state", "off");
    }
    else
    {
        m_statusPill->setText(tr("● 运行中"));
        m_statusPill->setProperty("state", "running");
    }
    m_statusPill->style()->unpolish(m_statusPill);
    m_statusPill->style()->polish(m_statusPill);

    m_btnRun->setText(armed ? tr("停止") : tr("开始"));
    m_btnPause->setText(paused ? tr("继续") : tr("暂停"));
    m_btnPause->setEnabled(armed);

    // 脚本自行停止时提醒用户：弹窗 + 任务栏闪烁（截图模式下不弹，避免卡住）
    // 启动后的第一次读取只记录、不弹窗——那是上一次运行留下的旧原因
    const bool shotMode = QCoreApplication::arguments().contains(QStringLiteral("--shot"));
    if (!shotMode && !m_status.stop.isEmpty() && m_status.stop != m_lastStop)
    {
        const bool firstLoad = m_lastStop.isEmpty() && m_firstStatus;
        m_lastStop = m_status.stop;
        if (!firstLoad)
        {
            QApplication::alert(this, 0);
            QMessageBox box(this);
            box.setWindowTitle(tr("自动化已停止"));
            box.setIcon(QMessageBox::Information);
            box.setTextFormat(Qt::RichText);
            box.setText(tr("<b style='font-size:14px'>自动化已停止</b><br/><br/>"
                "<span style='color:#c9d6e4'>原因：</span>%1<br/>"
                "<span style='color:#c9d6e4'>时间：</span>%2")
                .arg(m_status.stop.toHtmlEscaped(),
                     m_status.stopAt.isEmpty() ? QStringLiteral("-") : m_status.stopAt.toHtmlEscaped()));
            box.setInformativeText(tr("这是脚本自行结束，不是出错。\n"
                "请到游戏里手动处理（例如点「完成」离开商店），处理完可以再点「开始」继续。"));
            box.setStandardButtons(QMessageBox::Ok);
            box.exec();
        }
    }
    else if (m_status.stop.isEmpty())
    {
        m_lastStop.clear();
    }
    m_firstStatus = false;

    // 提醒：战斗失败会自动暂停；其它提醒不停止自动化
    if (!shotMode && !m_status.notice.isEmpty() && m_status.notice != m_lastNotice)
    {
        m_lastNotice = m_status.notice;
        QApplication::alert(this, 0);
        auto *box = new QMessageBox(this);
        box->setAttribute(Qt::WA_DeleteOnClose);
        box->setWindowTitle(paused ? tr("已暂停") : tr("运行提醒"));
        box->setIcon(QMessageBox::Warning);
        box->setTextFormat(Qt::RichText);
        box->setText(tr("<b style='font-size:14px'>%3</b><br/><br/>"
            "<span style='color:#c9d6e4'>内容：</span>%1<br/>"
            "<span style='color:#c9d6e4'>时间：</span>%2")
            .arg(m_status.notice.toHtmlEscaped(),
                 m_status.noticeAt.isEmpty() ? QStringLiteral("-") : m_status.noticeAt.toHtmlEscaped(),
                 paused ? tr("已暂停") : tr("运行提醒")));
        box->setInformativeText(paused
            ? tr("自动化已暂停，请到游戏里手动处理；处理完点「继续」即可接着刷。")
            : tr("自动化仍在继续运行，无需干预。\n"
                             "（例如迷宫战斗失败：游戏会进入结算，已获得的龙宫矿会照常用于购买。）"));
        box->setStandardButtons(QMessageBox::Ok);
        box->open();   // 非模态，不阻塞自动化
    }
    else if (m_status.notice.isEmpty())
    {
        m_lastNotice.clear();
    }

    m_lbOre->setText(tr("龙宫矿 %1").arg(m_status.ore));
    int remain = 0;
    for (auto v : m_status.dailyRemaining)
        remain += v;
    m_lbDaily->setText(remain > 0 ? tr("今日剩余 %1").arg(remain) : tr("今日剩余 —"));
    updateLoopLabel();
    if (!m_status.stop.isEmpty() && !armed)
        setScreenText(tr("已停止：%1").arg(m_status.stop));
    else if (!m_status.hint.isEmpty())
        setScreenText(tr("提示：%1").arg(m_status.hint));
    else
        setScreenText(m_status.screen.isEmpty() ? tr("当前 —")
                                                : tr("当前 %1").arg(m_status.screen));
}

void MainWindow::setScreenText(const QString &text)
{
    if (!m_lbScreen)
        return;
    m_screenText = text;
    m_lbScreen->setToolTip(text);
    const int avail = qMax(60, m_lbScreen->contentsRect().width() - 2);
    m_lbScreen->setText(m_lbScreen->fontMetrics().elidedText(text, Qt::ElideRight, avail));
}

void MainWindow::resizeEvent(QResizeEvent *e)
{
    QMainWindow::resizeEvent(e);
    // 窗口宽度变了，底部状态文本要重新按新宽度省略
    if (!m_screenText.isEmpty())
        setScreenText(m_screenText);
}

void MainWindow::toggleMaximize()
{
    if (!m_maximized)
    {
        m_normalGeometry = geometry();

        QScreen *scr = windowHandle() ? windowHandle()->screen() : nullptr;
        if (!scr)
            scr = QGuiApplication::primaryScreen();
        if (!scr)
            return;

        // 无边框窗口用 availableGeometry 手动“最大化”，不会盖住任务栏
        setGeometry(scr->availableGeometry());
        m_maximized = true;
    }
    else
    {
        if (m_normalGeometry.isValid())
            setGeometry(m_normalGeometry);
        m_maximized = false;
    }
    updateMaxButton();
}

void MainWindow::updateMaxButton()
{
    if (!m_btnMax)
        return;
    m_btnMax->setText(m_maximized ? QStringLiteral("❐") : QStringLiteral("□"));
    m_btnMax->setToolTip(m_maximized ? tr("向下还原")
                                     : tr("最大化（双击标题栏也可以）"));
}

// 语言切换：界面文案是启动时装的翻译，所以最简单的做法是存设置 + 重启。
void MainWindow::switchLanguage(const QString &code)
{
    if (code == I18n::current())
        return;
    I18n::setCurrent(code);

    QMessageBox box(this);
    box.setWindowTitle(tr("界面语言"));
    box.setText(tr("界面语言已切换，重启配置器后生效。"));
    box.setInformativeText(tr("现在需要重启吗？游戏里的自动化不受影响。"));
    box.setStandardButtons(QMessageBox::Yes | QMessageBox::No);
    box.button(QMessageBox::Yes)->setText(tr("立即重启"));
    box.button(QMessageBox::No)->setText(tr("稍后"));
    if (box.exec() == QMessageBox::Yes)
    {
        QProcess::startDetached(QCoreApplication::applicationFilePath(), QStringList());
        QCoreApplication::quit();
    }
}

bool MainWindow::nativeEvent(const QByteArray &eventType, void *message, qintptr *result)
{
#ifdef Q_OS_WIN
    // 无边框窗口没有系统边框，这里自己回答 WM_NCHITTEST，
    // 让窗口四边/四角可以像普通窗口一样拖动缩放（光标也会变成缩放箭头）。
    if (eventType == "windows_generic_MSG" && message && result)
    {
        MSG *msg = static_cast<MSG *>(message);
        if (msg->message == WM_NCHITTEST && !m_maximized)
        {
            RECT rc;
            if (GetWindowRect(msg->hwnd, &rc))
            {
                const int border = qMax(4, qRound(6 * devicePixelRatioF()));
                const int x = GET_X_LPARAM(msg->lParam);
                const int y = GET_Y_LPARAM(msg->lParam);

                const bool left = x >= rc.left && x < rc.left + border;
                const bool right = x < rc.right && x >= rc.right - border;
                const bool top = y >= rc.top && y < rc.top + border;
                const bool bottom = y < rc.bottom && y >= rc.bottom - border;

                if (top && left) *result = HTTOPLEFT;
                else if (top && right) *result = HTTOPRIGHT;
                else if (bottom && left) *result = HTBOTTOMLEFT;
                else if (bottom && right) *result = HTBOTTOMRIGHT;
                else if (left) *result = HTLEFT;
                else if (right) *result = HTRIGHT;
                else if (top) *result = HTTOP;
                else if (bottom) *result = HTBOTTOM;
                else return QMainWindow::nativeEvent(eventType, message, result);

                return true;
            }
        }
    }
#endif
    return QMainWindow::nativeEvent(eventType, message, result);
}

void MainWindow::mousePressEvent(QMouseEvent *e)
{
    if (e->button() == Qt::LeftButton && e->pos().y() < 52)
    {
        m_dragging = true;
        m_pressGlobal = e->globalPosition().toPoint();
        m_restoreOnDrag = m_maximized;
        m_dragOffset = e->globalPosition().toPoint() - frameGeometry().topLeft();
    }
    QMainWindow::mousePressEvent(e);
}

void MainWindow::mouseMoveEvent(QMouseEvent *e)
{
    if (m_dragging && (e->buttons() & Qt::LeftButton))
    {
        const QPoint g = e->globalPosition().toPoint();
        if (m_restoreOnDrag)
        {
            // 最大化时按着标题栏不松手不算拖动；真的动了才还原，
            // 这样单击/双击最大化窗口的标题栏不会被“还原”打断。
            if ((g - m_pressGlobal).manhattanLength() < 6)
                return;
            const qreal relX = width() > 0 ? (g.x() - geometry().x()) / qreal(width()) : 0.5;
            toggleMaximize();
            QRect geo = geometry();
            geo.moveTo(g.x() - qRound(relX * geo.width()), g.y() - 26);
            setGeometry(geo);
            m_restoreOnDrag = false;
            m_dragOffset = g - frameGeometry().topLeft();
        }
        move(g - m_dragOffset);
    }
    QMainWindow::mouseMoveEvent(e);
}

void MainWindow::mouseReleaseEvent(QMouseEvent *e)
{
    m_dragging = false;
    m_restoreOnDrag = false;
    QMainWindow::mouseReleaseEvent(e);
}

bool MainWindow::eventFilter(QObject *obj, QEvent *ev)
{
    // 双击标题栏 = 最大化 / 还原（按钮上的双击不处理，交给按钮自己）
    if (ev->type() == QEvent::MouseButtonDblClick)
    {
        auto *w = qobject_cast<QWidget *>(obj);
        auto *me = static_cast<QMouseEvent *>(ev);
        if (w && me->button() == Qt::LeftButton && w->window() == this
            && !qobject_cast<QAbstractButton *>(w))
        {
            const QPoint pos = w->mapTo(this, me->position().toPoint());
            if (pos.x() >= 0 && pos.x() < width() && pos.y() >= 0 && pos.y() < 52)
            {
                m_dragging = false;
                m_restoreOnDrag = false;
                toggleMaximize();
                return true;
            }
        }
    }
    return QMainWindow::eventFilter(obj, ev);
}




