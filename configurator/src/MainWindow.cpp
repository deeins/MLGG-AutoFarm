#include "MainWindow.h"

#include <QtWidgets>

#include <QDir>
#include <QFile>
#include <QMouseEvent>
#include <QTimer>
#include <QDrag>
#include <QMimeData>
#include <functional>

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
    if (key == "daily") return QStringLiteral("每日");
    if (key == "equipment") return QStringLiteral("类型装备");
    if (key == "artifact") return QStringLiteral("圣遗物");
    if (key == "mining") return QStringLiteral("采掘");
    return key;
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
    setWindowTitle(QStringLiteral("AutoFarm 配置器"));
    resize(1120, 740);

    resolvePaths();
    m_cfg = ConfigStore::load(m_cfgPath);
    for (int i = 0; i < m_cfg.dungeons.size(); ++i)
        if (m_cfg.dungeons[i].id == m_cfg.activeDungeon)
            m_dungeonIndex = i;

    buildUi();
    buildNav();
    showDungeon(m_dungeonIndex);

    m_timer = new QTimer(this);
    connect(m_timer, &QTimer::timeout, this, &MainWindow::updateStatus);
    m_timer->start(1000);
    updateStatus();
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

    m_title = new QLabel(QStringLiteral("AutoFarm 配置器"), titleBar);
    m_title->setObjectName("AppTitle");
    tb->addWidget(m_title);
    tb->addStretch();

    m_statusPill = new QLabel(QStringLiteral("● 未连接"), titleBar);
    m_statusPill->setObjectName("StatusPill");
    tb->addWidget(m_statusPill);

    auto *btnMin = new QToolButton(titleBar);
    btnMin->setText(QStringLiteral("—"));
    btnMin->setObjectName("WinBtn");
    connect(btnMin, &QToolButton::clicked, this, &QWidget::showMinimized);
    tb->addWidget(btnMin);

    auto *btnClose = new QToolButton(titleBar);
    btnClose->setText(QStringLiteral("✕"));
    btnClose->setObjectName("WinBtn");
    btnClose->setProperty("danger", true);
    connect(btnClose, &QToolButton::clicked, this, &QWidget::close);
    tb->addWidget(btnClose);

    rootLayout->addWidget(titleBar);

    // body
    auto *body = new QWidget(root);
    auto *bodyLayout = new QHBoxLayout(body);
    bodyLayout->setContentsMargins(0, 0, 0, 0);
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

    m_lbOre = new QLabel(QStringLiteral("龙宫矿 —"), bottom);
    m_lbDaily = new QLabel(QStringLiteral("今日剩余 —"), bottom);
    m_lbLoop = new QLabel(QStringLiteral("轮次 —"), bottom);
    m_lbScreen = new QLabel(QStringLiteral("当前 —"), bottom);
    for (auto *lb : {m_lbOre, m_lbDaily, m_lbLoop, m_lbScreen})
    {
        lb->setObjectName("BottomLabel");
        bl->addWidget(lb);
    }
    bl->addStretch();

    m_btnRun = new QPushButton(QStringLiteral("开始"), bottom);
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

    m_btnPause = new QPushButton(QStringLiteral("暂停"), bottom);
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

    rootLayout->addWidget(bottom);
}

void MainWindow::buildNav()
{
    clearLayout(m_navLayout);

    auto *title = new QLabel(QStringLiteral("副本"), m_navBox);
    title->setObjectName("NavTitle");
    m_navLayout->addWidget(title);

    m_navButtons.clear();
    for (int i = 0; i < m_cfg.dungeons.size(); ++i)
    {
        const auto &d = m_cfg.dungeons[i];
        auto *b = new QPushButton(d.name, m_navBox);
        b->setObjectName("NavItem");
        b->setCheckable(true);
        b->setChecked(i == m_dungeonIndex);
        b->setCursor(Qt::PointingHandCursor);
        connect(b, &QPushButton::clicked, this, [this, i] { showDungeon(i); });
        m_navLayout->addWidget(b);
        m_navButtons.append(b);
    }

    m_navLayout->addStretch();

    auto *hint = new QLabel(QStringLiteral("更多副本可在\nconfig.json 中扩展"), m_navBox);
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
    m_dungeonIndex = index;
    m_cfg.activeDungeon = m_cfg.dungeons[index].id;
    m_catIndex = 0;
    m_subIndex = 0;
    saveConfig();

    for (int i = 0; i < m_navButtons.size(); ++i)
        m_navButtons[i]->setChecked(i == index);

    auto *page = new QWidget;
    page->setObjectName("Page");
    m_page = page;
    m_pageLayout = new QVBoxLayout(page);
    m_pageLayout->setContentsMargins(22, 18, 22, 18);
    m_pageLayout->setSpacing(16);

    auto *header = new QLabel(m_cfg.dungeons[index].name, page);
    header->setObjectName("PageTitle");
    m_pageLayout->addWidget(header);

    const auto &d = m_cfg.dungeons[index];

    if (!d.params.isEmpty())
    {
        auto *body = new QWidget;
        auto *grid = new QGridLayout(body);
        grid->setContentsMargins(0, 4, 0, 4);
        grid->setHorizontalSpacing(14);
        grid->setVerticalSpacing(10);
        grid->setColumnStretch(1, 1);
        for (int i = 0; i < d.params.size(); ++i)
        {
            auto *lb = new QLabel(d.params[i].label, body);
            lb->setObjectName("FieldLabel");
            lb->setFixedWidth(80);
            grid->addWidget(lb, i, 0);
            grid->addWidget(makeParamRow(d.params[i], i), i, 1);
        }
        m_pageLayout->addWidget(makeCard(QStringLiteral("刷取设置"), body));
    }

    // 停止条件说明：让用户知道什么时候会停下来
    {
        auto *tip = new QLabel(
            QStringLiteral("停止条件：① 所有购买项已达标　② 循环次数跑完　③ 货币清空后离开商店　"
                           "④ 余额清不掉或没有可买商品时停在商店　⑤ 同一按钮连点 4 次界面无变化（游戏请求失败）"),
            page);
        tip->setObjectName("Hint");
        tip->setWordWrap(true);
        m_pageLayout->addWidget(tip);
    }

    if (d.hasShop)
        m_pageLayout->addWidget(makeCard(QStringLiteral("商店策略"), nullptr), 1);

    m_pageLayout->addStretch();
    m_content->setWidget(page);

    if (d.hasShop)
        rebuildShop();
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
        cb->addItems(p.options);
        cb->setCurrentText(p.value);
        cb->setFixedWidth(140);
        connect(cb, &QComboBox::currentTextChanged, this, [this, index](const QString &v) {
            m_cfg.dungeons[m_dungeonIndex].params[index].value = v;
            saveConfig();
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
                    m_capLabel->setText(QStringLiteral("等级上限 %1").arg(levelCap()));
                rebuildShop();
            }
        });
        l->addWidget(sp);

        if (key == "area")
        {
            auto *unit = new QLabel(QStringLiteral("区"), host);
            unit->setObjectName("Muted");
            l->addWidget(unit);
            m_capLabel = new QLabel(QStringLiteral("等级上限 %1").arg(levelCap()), host);
            m_capLabel->setObjectName("Muted");
            l->addWidget(m_capLabel);
        }
        else
        {
            auto *unit = new QLabel(QStringLiteral("次"), host);
            unit->setObjectName("Muted");
            l->addWidget(unit);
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

// 区域 → 装备等级上限：1~100 区每 10 区 +10（100 区 = 110），101~200 区每 10 区 +5（200 区 = 160）
int MainWindow::levelCap() const
{
    int area = 90;
    for (const auto &p : m_cfg.dungeons[m_dungeonIndex].params)
        if (p.key == "area")
            area = p.value.toInt();
    area = qBound(1, area, 200);
    if (area <= 100)
        return 10 + (area / 10) * 10;
    return 110 + ((area - 100) / 10) * 5;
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
        hnd->setToolTip(QStringLiteral("拖动调整大类优先级"));
        ccl->addWidget(hnd);

        auto *chk = new QCheckBox(cell);
        chk->setObjectName("Tiny");
        chk->setToolTip(QStringLiteral("是否刷取该大类"));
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
        auto *allChk = new QCheckBox(QStringLiteral("全选"), catRow);
        allChk->setObjectName("Tiny");
        allChk->setToolTip(QStringLiteral("全选/取消该大类下的所有商品"));
        bool allOn = true;
        if (auto *subs = currentSubs(); subs)
            for (const auto &sub : *subs)
                for (const auto &it : sub.items)
                    if (!it.enabled) { allOn = false; break; }
        allChk->setChecked(allOn);
        connect(allChk, &QCheckBox::toggled, this, [this](bool on) {
            if (auto *subs = currentSubs(); subs)
                for (auto &sub : *subs)
                    for (auto &it : sub.items) it.enabled = on;
            saveConfig();
            rebuildShop();
        });
        cl->addWidget(allChk);
    }

    auto *order = new QLabel(QStringLiteral("拖动 ⠿ 调整优先级"), catRow);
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
        auto *tag = new QLabel(QStringLiteral("子类"), subRow);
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
            hnd->setToolTip(QStringLiteral("拖动调整子类优先级"));
            scl->addWidget(hnd);

            auto *chk = new QCheckBox(cell);
            chk->setObjectName("Tiny");
            chk->setToolTip(QStringLiteral("是否刷取该子类"));
            chk->setChecked((*subs)[i].enabled);
            connect(chk, &QCheckBox::toggled, this, [this, i](bool on) {
                if (auto *v = currentSubs(); v && i < v->size())
                {
                    (*v)[i].enabled = on;
                    saveConfig();
                }
            });
            scl->addWidget(chk);

            auto *b = new QPushButton((*subs)[i].name, cell);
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
            auto *allChk = new QCheckBox(QStringLiteral("全选"), subRow);
            allChk->setObjectName("Tiny");
            allChk->setToolTip(QStringLiteral("全选/取消该子类的所有商品"));
            bool allOn = true;
            if (m_subIndex < subs->size())
                for (const auto &it : (*subs)[m_subIndex].items)
                    if (!it.enabled) { allOn = false; break; }
            allChk->setChecked(allOn);
            connect(allChk, &QCheckBox::toggled, this, [this](bool on) {
                auto *v = currentSubs();
                if (!v || m_subIndex >= v->size()) return;
                for (auto &it : (*v)[m_subIndex].items) it.enabled = on;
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
        auto *empty = new QLabel(QStringLiteral("这个子类还没有配置商品"), m_itemsHost);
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
        auto *c1 = new QLabel(QStringLiteral("优先级"), head);
        c1->setObjectName("Muted");
        c1->setFixedWidth(62);
        auto *c2 = new QLabel(QStringLiteral("刷 / 商品"), head);
        c2->setObjectName("Muted");
        auto *c3 = new QLabel(dailyCat ? QStringLiteral("当前持有")
                                       : QStringLiteral("当前等级 / 持有"), head);
        c3->setObjectName("Muted");
        c3->setFixedWidth(120);
        auto *c4 = new QLabel(dailyCat ? QStringLiteral("占比") : QStringLiteral("目标"), head);
        c4->setObjectName("Muted");
        c4->setFixedWidth(84);
        auto *c5 = new QLabel(dailyCat ? QString() : QStringLiteral("满级"), head);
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

    auto *row = new DragRow(m_itemsHost);
    row->setObjectName("ItemRow");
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
    hnd->setToolTip(QStringLiteral("拖动调整商品优先级"));
    l->addWidget(hnd);

    auto *en = new QCheckBox(row);
    en->setObjectName("Tiny");
    en->setToolTip(QStringLiteral("是否刷取该商品"));
    en->setChecked(it.enabled);
    connect(en, &QCheckBox::toggled, this, [this, index](bool on) {
        if (auto *vec = currentItems(); vec && index < vec->size())
        {
            (*vec)[index].enabled = on;
            saveConfig();
        }
    });
    l->addWidget(en);

    auto *name = new QLabel(it.name, row);
    name->setObjectName("ItemName");
    name->setToolTip(QStringLiteral("双击可重命名"));
    l->addWidget(name, 1);

    // 属性备注（类型装备/圣遗物）
    {
        QString note;
        if (it.name.contains(QStringLiteral("传感器")) || it.name.contains(QStringLiteral("驱动器")))
            note = QStringLiteral("HP + 攻击");
        else if (it.name.contains(QStringLiteral("喷气发动机")) || it.name.contains(QStringLiteral("专用电池")))
            note = QStringLiteral("HP + 防御");
        if (!note.isEmpty())
        {
            auto *noteLbl = new QLabel(note, row);
            noteLbl->setObjectName("Note");
            l->addWidget(noteLbl);
        }
    }

    const int cap = levelCap();

    if (daily)
    {
        auto *meta = new QLabel(m_status.itemMeta.value(it.name, QStringLiteral("—")), row);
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
        auto *cur = new QLabel(m_status.itemMeta.value(it.name, QStringLiteral("—")), row);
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

        auto *maxCb = new QCheckBox(QStringLiteral("满级"), row);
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
        m_statusPill->setText(QStringLiteral("● 未连接"));
        m_statusPill->setProperty("state", "off");
    }
    else if (!armed)
    {
        m_statusPill->setText(QStringLiteral("○ 已停止"));
        m_statusPill->setProperty("state", "off");
    }
    else if (paused)
    {
        m_statusPill->setText(QStringLiteral("○ 已暂停"));
        m_statusPill->setProperty("state", "paused");
    }
    else
    {
        m_statusPill->setText(QStringLiteral("● 运行中"));
        m_statusPill->setProperty("state", "running");
    }
    m_statusPill->style()->unpolish(m_statusPill);
    m_statusPill->style()->polish(m_statusPill);

    m_btnRun->setText(armed ? QStringLiteral("停止") : QStringLiteral("开始"));
    m_btnPause->setText(paused ? QStringLiteral("继续") : QStringLiteral("暂停"));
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
            box.setWindowTitle(QStringLiteral("自动化已停止"));
            box.setIcon(QMessageBox::Information);
            box.setText(m_status.stop);
            box.setInformativeText(QStringLiteral("时间：%1\n请到游戏里手动处理；处理完可以再点「开始」。")
                                       .arg(m_status.stopAt.isEmpty() ? QStringLiteral("-") : m_status.stopAt));
            box.exec();
        }
    }
    else if (m_status.stop.isEmpty())
    {
        m_lastStop.clear();
    }
    m_firstStatus = false;

    // 提醒（不停止自动化）：比如迷宫没打完就结算了，但会照常购买
    if (!shotMode && !m_status.notice.isEmpty() && m_status.notice != m_lastNotice)
    {
        m_lastNotice = m_status.notice;
        QApplication::alert(this, 0);
        auto *box = new QMessageBox(this);
        box->setAttribute(Qt::WA_DeleteOnClose);
        box->setWindowTitle(QStringLiteral("提醒"));
        box->setIcon(QMessageBox::Warning);
        box->setText(m_status.notice);
        box->setInformativeText(QStringLiteral("时间：%1\n自动化会继续执行，无需干预。")
                                    .arg(m_status.noticeAt.isEmpty() ? QStringLiteral("-") : m_status.noticeAt));
        box->setStandardButtons(QMessageBox::Ok);
        box->open();   // 非模态，不阻塞自动化
    }
    else if (m_status.notice.isEmpty())
    {
        m_lastNotice.clear();
    }

    m_lbOre->setText(QStringLiteral("龙宫矿 %1").arg(m_status.ore));
    int remain = 0;
    for (auto v : m_status.dailyRemaining)
        remain += v;
    m_lbDaily->setText(remain > 0 ? QStringLiteral("今日剩余 %1").arg(remain) : QStringLiteral("今日剩余 —"));
    m_lbLoop->setText(m_status.loops > 0 ? QStringLiteral("轮次 %1/%2").arg(m_status.loop).arg(m_status.loops)
                                         : QStringLiteral("轮次 —"));
    if (!m_status.stop.isEmpty() && !armed)
        m_lbScreen->setText(QStringLiteral("已停止：%1").arg(m_status.stop));
    else
        m_lbScreen->setText(m_status.screen.isEmpty() ? QStringLiteral("当前 —")
                                                      : QStringLiteral("当前 %1").arg(m_status.screen));
}

void MainWindow::mousePressEvent(QMouseEvent *e)
{
    if (e->button() == Qt::LeftButton && e->pos().y() < 52)
    {
        m_dragging = true;
        m_dragOffset = e->globalPosition().toPoint() - frameGeometry().topLeft();
    }
    QMainWindow::mousePressEvent(e);
}

void MainWindow::mouseMoveEvent(QMouseEvent *e)
{
    if (m_dragging && (e->buttons() & Qt::LeftButton))
        move(e->globalPosition().toPoint() - m_dragOffset);
    QMainWindow::mouseMoveEvent(e);
}

void MainWindow::mouseReleaseEvent(QMouseEvent *e)
{
    m_dragging = false;
    QMainWindow::mouseReleaseEvent(e);
}




