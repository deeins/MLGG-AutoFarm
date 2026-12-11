#include "ScoringPage.h"

#include "ScoringDelegate.h"
#include "ScoringModel.h"

#include <QApplication>
#include <QComboBox>
#include <QJsonArray>
#include <QJsonObject>
#include <QMessageBox>
#include <QPainter>
#include <QMouseEvent>

#include <cmath>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QPushButton>
#include <QSignalBlocker>
#include <QTimer>
#include <QTableView>
#include <QVBoxLayout>

// 简单的自绘转圈：深色半透明遮罩 + 12 段旋转弧线，避免加载时看到旧表。
class Spinner : public QWidget
{
public:
    explicit Spinner(QWidget *parent = nullptr)
        : QWidget(parent)
    {
        setAttribute(Qt::WA_TransparentForMouseEvents);
        m_timer.setInterval(16);
        connect(&m_timer, &QTimer::timeout, this, [this] {
            m_angle = (m_angle + 8) % 360;
            update();
        });
    }

    void start()
    {
        m_timer.start();
        raise();
        show();
    }

    void stop()
    {
        m_timer.stop();
        hide();
    }

protected:
    void paintEvent(QPaintEvent *) override
    {
        QPainter painter(this);
        painter.setRenderHint(QPainter::Antialiasing);
        painter.fillRect(rect(), QColor(15, 20, 26, 232));

        const double size = 34.0;
        const QRectF box((width() - size) / 2.0, (height() - size) / 2.0 - 12.0, size, size);
        painter.setPen(Qt::NoPen);
        for (int i = 0; i < 12; ++i)
        {
            const int alpha = 40 + (i * 190) / 12;
            painter.setBrush(QColor(122, 173, 235, alpha));
            painter.save();
            painter.translate(box.center());
            painter.rotate(m_angle + i * 30.0);
            painter.drawRoundedRect(QRectF(-1.7, -size / 2.0, 3.4, size / 4.2), 1.7, 1.7);
            painter.restore();
        }

        painter.setPen(QColor("#8fa3b8"));
        painter.drawText(QRectF(0, box.bottom() + 14, width(), 22),
                         Qt::AlignHCenter | Qt::AlignTop, QStringLiteral("加载中…"));
    }

private:
    QTimer m_timer;
    int m_angle = 0;
};

ScoringPage::ScoringPage(const QString &repoRoot, QWidget *parent)
    : QWidget(parent)
{
    m_client = new ScoringClient(repoRoot, this);
    m_model = new ScoringModel(this);
    m_proxy = new ScoringFilterProxy(this);
    m_proxy->setSourceModel(m_model);
    m_proxy->setSortRole(ScoringModel::SortRole);

    buildUi();

    m_view->viewport()->installEventFilter(this);
    connect(m_client, &ScoringClient::finished, this, &ScoringPage::onFinished);
    connect(m_tableBox, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
            [this](int) { requestDump(); });
    connect(m_sheetBox, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
            [this](int index) {
                if (m_model->setSheet(index))
                {
                    rebuildFilterKeys();
                    applyColumnWidths();
                    applyDefaultSort();
                    updateNote();
                    updateStatus();
                }
            });
    connect(m_filterKeyBox, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
            [this](int) {
                rebuildFilterValues();
                applyFilter();
            });
    connect(m_filterValueBox, QOverload<int>::of(&QComboBox::currentIndexChanged), this,
            [this](int) { applyFilter(); });
    connect(m_search, &QLineEdit::textChanged, this, [this](const QString &text) {
        m_proxy->setSearchText(text);
        updateStatus();
    });
    connect(m_refresh, &QPushButton::clicked, this, &ScoringPage::reload);
    connect(m_check, &QPushButton::clicked, this, &ScoringPage::runCheck);
    connect(m_save, &QPushButton::clicked, this, &ScoringPage::save);
    connect(m_revert, &QPushButton::clicked, this, &ScoringPage::revertEdits);
    connect(m_model, &ScoringModel::dirtyChanged, this, [this] {
        const int count = m_model->dirtyCount();
        m_save->setEnabled(count > 0 && !m_busy);
        m_revert->setEnabled(count > 0 && !m_busy);
        updateStatus();
    });
    connect(m_client, &ScoringClient::checkFinished, this, &ScoringPage::onCheckFinished);

    reload();
}

void ScoringPage::buildUi()
{
    auto *root = new QVBoxLayout(this);
    root->setContentsMargins(18, 14, 18, 14);
    root->setSpacing(10);

    auto *bar = new QHBoxLayout;
    bar->setSpacing(8);

    m_tableBox = new QComboBox(this);
    m_tableBox->addItem(QStringLiteral("遗物"), QStringLiteral("relics"));
    m_tableBox->addItem(QStringLiteral("路线"), QStringLiteral("routes"));
    m_tableBox->addItem(QStringLiteral("角色"), QStringLiteral("chars"));
    m_tableBox->setFixedWidth(86);
    bar->addWidget(new QLabel(QStringLiteral("表"), this));
    bar->addWidget(m_tableBox);

    m_sheetBox = new QComboBox(this);
    m_sheetBox->setMinimumWidth(150);
    bar->addWidget(new QLabel(QStringLiteral("页"), this));
    bar->addWidget(m_sheetBox);

    bar->addSpacing(8);
    m_filterKeyBox = new QComboBox(this);
    m_filterKeyBox->setMinimumWidth(110);
    m_filterValueBox = new QComboBox(this);
    m_filterValueBox->setMinimumWidth(100);
    bar->addWidget(new QLabel(QStringLiteral("筛选"), this));
    bar->addWidget(m_filterKeyBox);
    bar->addWidget(m_filterValueBox);

    bar->addSpacing(8);
    m_search = new QLineEdit(this);
    m_search->setObjectName(QStringLiteral("Search"));
    m_search->setPlaceholderText(QStringLiteral("搜索（所有列）"));
    m_search->setClearButtonEnabled(true);
    m_search->setMinimumWidth(180);
    bar->addWidget(m_search);

    m_refresh = new QPushButton(QStringLiteral("刷新"), this);
    m_refresh->setObjectName(QStringLiteral("Ghost"));
    bar->addWidget(m_refresh);
    bar->addStretch(1);

    m_check = new QPushButton(QStringLiteral("校验"), this);
    m_check->setObjectName(QStringLiteral("Ghost"));
    m_check->setToolTip(QStringLiteral("检查三张表：结构、重复键、数值范围、评分与评级是否一致"));
    m_revert = new QPushButton(QStringLiteral("撤销"), this);
    m_revert->setObjectName(QStringLiteral("Ghost"));
    m_revert->setEnabled(false);
    m_save = new QPushButton(QStringLiteral("保存"), this);
    m_save->setEnabled(false);
    m_save->setToolTip(QStringLiteral("预览改动 → 写回 xlsx → 重建 dist"));

    m_view = new QTableView(this);
    m_view->setModel(m_proxy);
    m_view->setSortingEnabled(true);
    m_view->setSelectionBehavior(QAbstractItemView::SelectRows);
    m_view->setSelectionMode(QAbstractItemView::SingleSelection);
    m_view->setEditTriggers(QAbstractItemView::DoubleClicked
                            | QAbstractItemView::SelectedClicked
                            | QAbstractItemView::EditKeyPressed);
    m_view->setItemDelegate(new ScoringDelegate(this));
    m_view->setWordWrap(false);
    m_view->setShowGrid(false);
    m_view->verticalHeader()->setVisible(false);
    m_view->verticalHeader()->setDefaultSectionSize(26);
    m_view->horizontalHeader()->setStretchLastSection(true);
    m_view->horizontalHeader()->setDefaultAlignment(Qt::AlignLeft | Qt::AlignVCenter);

    m_spinner = new Spinner(m_view->viewport());
    m_spinner->setGeometry(m_view->viewport()->rect());
    m_spinner->hide();

    m_status = new QLabel(this);
    m_status->setObjectName(QStringLiteral("Hint"));
    m_status->setTextInteractionFlags(Qt::TextSelectableByMouse);

    m_legend = new QLabel(
        QStringLiteral("✎ = 可编辑列（保存时会校验）；其余列由开发者维护，"
                       "新增行或修改只读数据请到源表 xlsx。"), this);
    m_legend->setObjectName(QStringLiteral("Hint"));
    m_legend->setWordWrap(true);

    m_note = new QLabel(this);
    m_note->setObjectName(QStringLiteral("Hint"));
    m_note->setWordWrap(true);
    m_note->hide();

    auto *actions = new QHBoxLayout;
    actions->addWidget(m_legend, 1);
    actions->addWidget(m_check);
    actions->addWidget(m_revert);
    actions->addWidget(m_save);

    root->addLayout(bar);
    root->addLayout(actions);
    root->addWidget(m_note);
    root->addWidget(m_view, 1);
    root->addWidget(m_status);
}

QString ScoringPage::currentTable() const
{
    return m_tableBox->currentData().toString();
}

void ScoringPage::setTable(const QString &table)
{
    const int index = m_tableBox->findData(table);
    if (index >= 0 && index != m_tableBox->currentIndex())
    {
        m_tableBox->setCurrentIndex(index); // 触发 requestDump
        return;
    }
    if (m_model->tableId().isEmpty())
        reload();
}

void ScoringPage::reload()
{
    requestDump();
}

void ScoringPage::requestDump()
{
    if (m_model->isDirty())
    {
        const auto answer = QMessageBox::question(
            this, QStringLiteral("未保存的改动"),
            QStringLiteral("「%1」还有 %2 处未保存的改动，加载新表会丢弃它们。继续？")
                .arg(m_model->tableTitle())
                .arg(m_model->dirtyCount()),
            QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
        if (answer != QMessageBox::Yes)
        {
            const int index = m_tableBox->findData(m_model->tableId());
            if (index >= 0)
            {
                const QSignalBlocker blocker(m_tableBox);
                m_tableBox->setCurrentIndex(index);
            }
            updateStatus();
            return;
        }
    }

    if (m_busy)
        m_client->cancel();

    // 先清空旧内容，避免加载期间看到上一张表
    m_model->clear();
    {
        const QSignalBlocker blockSheet(m_sheetBox);
        const QSignalBlocker blockKey(m_filterKeyBox);
        const QSignalBlocker blockValue(m_filterValueBox);
        m_sheetBox->clear();
        m_filterKeyBox->clear();
        m_filterValueBox->clear();
        m_filterValueBox->setEnabled(false);
    }
    m_note->hide();

    setBusy(true);
    m_status->setStyleSheet(QString());
    m_status->setText(QStringLiteral("加载中…"));
    m_client->dump(currentTable());
}

void ScoringPage::setBusy(bool busy)
{
    m_busy = busy;
    if (m_spinner)
    {
        if (busy)
        {
            m_spinner->setGeometry(m_view->viewport()->rect());
            m_spinner->start();
        }
        else
        {
            m_spinner->stop();
        }
    }
    m_tableBox->setEnabled(!busy);
    m_sheetBox->setEnabled(!busy && m_model->sheetCount() > 1);
    m_refresh->setEnabled(!busy);
    m_check->setEnabled(!busy);
    const int dirty = m_model ? m_model->dirtyCount() : 0;
    m_save->setEnabled(!busy && dirty > 0);
    m_revert->setEnabled(!busy && dirty > 0);
    m_search->setEnabled(!busy);
    m_filterKeyBox->setEnabled(!busy);
    m_filterValueBox->setEnabled(!busy && m_filterKeyBox->currentData().toString().size() > 0);
}

void ScoringPage::setError(const QString &message)
{
    setBusy(false);
    const QString first = message.section(QLatin1Char('\n'), 0, 0);
    m_status->setText(QStringLiteral("加载失败：") + first
                      + QStringLiteral("　（点「刷新」重试，鼠标悬停看详情）"));
    m_status->setStyleSheet(QStringLiteral("color:#ff6b6b;"));
    m_status->setToolTip(message);
    emit statusMessage(first);
}

void ScoringPage::onFinished(const QString &table, const ScoringClient::Result &result)
{
    if (table != currentTable())
        return; // 切换表后回来的过期结果
    if (!result.ok)
    {
        setError(result.error.isEmpty() ? QStringLiteral("未知错误") : result.error);
        return;
    }

    QString error;
    if (!m_model->setDump(result.json, &error))
    {
        setError(error);
        return;
    }

    m_lastElapsed = result.elapsedMs;
    rebuildSheets();
    rebuildFilterKeys();
    applyColumnWidths();
    applyDefaultSort();
    updateNote();
    setBusy(false);
    updateStatus();
}

void ScoringPage::selectSheet(int index)
{
    if (m_model->sheetCount() == 0)
    {
        m_pendingSheet = index;
        return;
    }
    if (index >= 0 && index < m_sheetBox->count())
        m_sheetBox->setCurrentIndex(index);
}

void ScoringPage::rebuildSheets()
{
    const int pending = m_pendingSheet;
    m_pendingSheet = -1;
    {
        const QSignalBlocker blocker(m_sheetBox);
        m_sheetBox->clear();
        for (int i = 0; i < m_model->sheetCount(); ++i)
            m_sheetBox->addItem(m_model->sheetName(i));
        m_sheetBox->setCurrentIndex(m_model->sheetIndex());
        m_sheetBox->setEnabled(m_model->sheetCount() > 1);
    }
    if (pending >= 0 && pending < m_sheetBox->count())
        m_sheetBox->setCurrentIndex(pending);   // 触发切页（信号没被挡）
}

void ScoringPage::rebuildFilterKeys()
{
    const QString keep = m_filterKeyBox->currentData().toString();
    const QSignalBlocker blocker(m_filterKeyBox);
    m_filterKeyBox->clear();
    m_filterKeyBox->addItem(QStringLiteral("（不筛选）"), QString());
    for (const ScoreColumn &col : m_model->columns())
    {
        if (col.type == QLatin1String("enum") || col.type == QLatin1String("bool"))
            m_filterKeyBox->addItem(col.title, col.key);
    }
    const int index = m_filterKeyBox->findData(keep);
    m_filterKeyBox->setCurrentIndex(index >= 0 ? index : 0);
    rebuildFilterValues();
}

void ScoringPage::rebuildFilterValues()
{
    const QString key = m_filterKeyBox->currentData().toString();
    const QSignalBlocker blocker(m_filterValueBox);
    m_filterValueBox->clear();
    if (key.isEmpty())
    {
        m_filterValueBox->setEnabled(false);
        m_proxy->clearColumnFilter();
        return;
    }

    const int col = m_model->columnByKey(key);
    if (col < 0)
        return;
    const ScoreColumn &column = m_model->columns()[col];
    m_filterValueBox->addItem(QStringLiteral("（全部）"));
    if (column.type == QLatin1String("bool"))
    {
        m_filterValueBox->addItem(QStringLiteral("是"));
        m_filterValueBox->addItem(QStringLiteral("否"));
    }
    else
    {
        for (const QString &value : column.enumValues)
            m_filterValueBox->addItem(value);
    }
    m_filterValueBox->setEnabled(!m_busy);
}

void ScoringPage::applyFilter()
{
    const QString key = m_filterKeyBox->currentData().toString();
    const QString value = m_filterValueBox->currentText();
    if (key.isEmpty() || value.isEmpty())
        m_proxy->clearColumnFilter();
    else
        m_proxy->setColumnFilter(key, value);
    updateStatus();
}

void ScoringPage::applyColumnWidths()
{
    // 先按内容自适应，再夹到合理区间：太窄会截断名称，太宽会把「评级/备注」挤到屏幕外。
    const QVector<ScoreColumn> &cols = m_model->columns();
    for (int i = 0; i < cols.size(); ++i)
    {
        m_view->setColumnHidden(i, cols[i].hidden);
        if (cols[i].hidden)
            continue;
        m_view->resizeColumnToContents(i);
        const int cap = (cols[i].key == QLatin1String("desc")) ? 160 : 220;
        const int width = qBound(70, m_view->columnWidth(i), cap);
        m_view->setColumnWidth(i, width);
    }
}

void ScoringPage::applyDefaultSort()
{
    // 有 default_sort 就按它排（角色页 = 总分降序），否则保持 Excel 源顺序
    const QString key = m_model->defaultSortKey();
    const int col = key.isEmpty() ? -1 : m_model->columnByKey(key);
    if (col < 0)
    {
        m_view->horizontalHeader()->setSortIndicator(-1, Qt::AscendingOrder);
        m_proxy->sort(-1);
        return;
    }
    m_view->sortByColumn(col, m_model->defaultSortOrder());
}

void ScoringPage::updateNote()
{
    const QString note = m_model->sheetNote();
    m_note->setText(note);
    m_note->setVisible(!note.isEmpty());
}

void ScoringPage::runCheck()
{
    if (m_busy)
        return;
    setBusy(true);
    m_status->setStyleSheet(QString());
    m_status->setText(QStringLiteral("正在校验三张表…"));
    m_client->check();
}

void ScoringPage::onCheckFinished(const ScoringClient::Result &result)
{
    setBusy(false);
    if (result.json.isEmpty() || !result.json.contains(QStringLiteral("tables")))
    {
        setError(result.error.isEmpty() ? QStringLiteral("校验失败") : result.error);
        return;
    }

    const QJsonObject tables = result.json.value(QStringLiteral("tables")).toObject();
    const bool ok = result.json.value(QStringLiteral("ok")).toBool();
    const QHash<QString, QString> names{{QStringLiteral("relics"), QStringLiteral("遗物")},
                                        {QStringLiteral("routes"), QStringLiteral("路线")},
                                        {QStringLiteral("chars"), QStringLiteral("角色")}};
    QStringList lines;
    for (auto it = tables.begin(); it != tables.end(); ++it)
    {
        const QJsonObject table = it.value().toObject();
        const QJsonArray errors = table.value(QStringLiteral("errors")).toArray();
        const QJsonArray warnings = table.value(QStringLiteral("warnings")).toArray();
        lines << QStringLiteral("【%1】%2 个问题，%3 条提示")
                     .arg(names.value(it.key(), it.key()))
                     .arg(errors.size())
                     .arg(warnings.size());
        for (const QJsonValue &e : errors)
            lines << QStringLiteral("  ✗ ") + e.toString();
        for (const QJsonValue &w : warnings)
            lines << QStringLiteral("  ⚠ ") + w.toString();
    }

    m_status->setText(ok ? QStringLiteral("校验通过")
                         : QStringLiteral("校验发现问题（详见弹窗 / 悬停）"));
    m_status->setStyleSheet(ok ? QString()
                               : QStringLiteral("color:#ff6b6b;"));
    m_status->setToolTip(lines.join(QLatin1Char('\n')));

    QMessageBox box(this);
    box.setWindowTitle(QStringLiteral("校验结果"));
    box.setIcon(ok ? QMessageBox::Information : QMessageBox::Warning);
    box.setText(ok ? QStringLiteral("三张表都通过校验。")
                   : QStringLiteral("校验发现问题："));
    box.setInformativeText(lines.join(QLatin1Char('\n')));
    box.exec();
}

bool ScoringPage::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == m_view->viewport() && event->type() == QEvent::Resize && m_spinner)
        m_spinner->setGeometry(m_view->viewport()->rect());

    // 枚举/布尔列：单击直接进入编辑（编辑器出现时会自动展开下拉）
    if (watched == m_view->viewport() && event->type() == QEvent::MouseButtonPress)
    {
        auto *mouse = static_cast<QMouseEvent *>(event);
        if (mouse->button() == Qt::LeftButton)
        {
            const QModelIndex proxyIndex = m_view->indexAt(mouse->pos());
            const QModelIndex sourceIndex = m_proxy->mapToSource(proxyIndex);
            if (sourceIndex.isValid()
                && sourceIndex.column() < m_model->columns().size())
            {
                const ScoreColumn &col = m_model->columns()[sourceIndex.column()];
                if ((col.type == QLatin1String("enum") || col.type == QLatin1String("bool"))
                    && !col.readonly && col.derived.isEmpty())
                {
                    m_view->setCurrentIndex(proxyIndex);
                    m_view->edit(proxyIndex);
                    return true;
                }
            }
        }
    }
    return QWidget::eventFilter(watched, event);
}

void ScoringPage::save()
{
    if (m_busy || !m_model->isDirty())
        return;

    const QJsonObject payload = m_model->payload();
    setBusy(true);
    m_status->setStyleSheet(QString());
    m_status->setText(QStringLiteral("正在预览改动…"));

    QApplication::setOverrideCursor(Qt::WaitCursor);
    const ScoringClient::Result preview =
        m_client->runSync(QStringLiteral("preview"), m_model->tableId(), payload, 60000);
    QApplication::restoreOverrideCursor();

    if (!preview.ok)
    {
        setBusy(false);
        setError(preview.error);
        return;
    }

    const QJsonArray changes = preview.json.value(QStringLiteral("changes")).toArray();
    if (changes.isEmpty())
    {
        m_model->clearDirty();
        setBusy(false);
        updateStatus();
        return;
    }

    const auto showValue = [](const QJsonValue &value) {
        if (value.isBool())
            return value.toBool() ? QStringLiteral("是") : QStringLiteral("否");
        if (value.isDouble())
        {
            const double d = value.toDouble();
            if (d == std::floor(d))
                return QString::number(static_cast<qlonglong>(d));
            return QString::number(d, 'g', 10);
        }
        return value.toVariant().toString();
    };

    QStringList lines;
    for (const QJsonValue &item : changes)
    {
        const QJsonObject c = item.toObject();
        lines << QStringLiteral("%1 · 第%2行 · %3：%4 → %5")
                     .arg(c.value(QStringLiteral("sheet")).toString())
                     .arg(c.value(QStringLiteral("row")).toInt())
                     .arg(c.value(QStringLiteral("title")).toString(),
                          showValue(c.value(QStringLiteral("old"))),
                          showValue(c.value(QStringLiteral("new"))));
    }

    QMessageBox box(this);
    box.setWindowTitle(QStringLiteral("保存改动"));
    box.setIcon(QMessageBox::Question);
    box.setText(QStringLiteral("将修改 %1 处，写回 xlsx 并重建 dist：").arg(changes.size()));
    box.setInformativeText(lines.join(QLatin1Char('\n')));
    box.setStandardButtons(QMessageBox::Save | QMessageBox::Cancel);
    box.setDefaultButton(QMessageBox::Save);
    if (box.exec() != QMessageBox::Save)
    {
        setBusy(false);
        updateStatus();
        return;
    }

    m_status->setText(QStringLiteral("正在写回并重建 dist…"));
    QApplication::setOverrideCursor(Qt::WaitCursor);
    const ScoringClient::Result applied = m_client->runSync(
        QStringLiteral("apply"), m_model->tableId(), payload, 180000, true);
    QApplication::restoreOverrideCursor();

    if (!applied.ok)
    {
        setBusy(false);
        const QString err = applied.error;
        const bool canDrop = err.contains(QStringLiteral("--allow-drop"))
                             || err.contains(QStringLiteral("已没有"))
                             || err.contains(QStringLiteral("已删除"));

        QMessageBox box(this);
        box.setWindowTitle(QStringLiteral("保存失败"));
        box.setIcon(QMessageBox::Warning);
        box.setText(QStringLiteral("改动已写回 xlsx，但重建脚本失败。"));
        box.setInformativeText(err.left(800));
        box.setDetailedText(err);
        if (canDrop)
        {
            box.setStandardButtons(QMessageBox::Yes | QMessageBox::Cancel);
            box.button(QMessageBox::Yes)->setText(QStringLiteral("允许删除并重建"));
            box.button(QMessageBox::Cancel)->setText(QStringLiteral("先不处理"));
        }
        else
        {
            box.setStandardButtons(QMessageBox::Close);
        }
        const int choice = box.exec();

        // 改动已经在 xlsx 里了，清掉脏标记，避免再弹「未保存」
        m_model->clearDirty();
        if (canDrop && choice == QMessageBox::Yes)
        {
            setBusy(true);
            m_status->setText(QStringLiteral("正在重建（允许删除）…"));
            QApplication::setOverrideCursor(Qt::WaitCursor);
            const ScoringClient::Result retry = m_client->runSync(
                QStringLiteral("sync"), m_model->tableId(), QJsonObject(), 180000, false,
                QStringList{QStringLiteral("--allow-drop")});
            QApplication::restoreOverrideCursor();
            if (retry.ok)
            {
                reload();
                return;
            }
            setBusy(false);
            setError(retry.error);
            return;
        }
        reload();
        return;
    }

    m_model->clearDirty();
    setBusy(false);
    reload();
}

void ScoringPage::revertEdits()
{
    if (m_busy)
        return;
    m_model->revert();
    updateStatus();
}

void ScoringPage::updateStatus()
{
    const QString sheet = m_model->sheetName(m_model->sheetIndex());
    QString text = sheet.isEmpty() ? QString() : sheet + QStringLiteral(" · ");
    text += QStringLiteral("%1 行").arg(m_proxy->rowCount());
    if (m_lastElapsed > 0)
        text += QStringLiteral(" · %1 ms").arg(m_lastElapsed);
    if (!m_search->text().isEmpty() || !m_filterKeyBox->currentData().toString().isEmpty())
        text += QStringLiteral("（已筛选）");
    const int dirty = m_model->dirtyCount();
    if (dirty > 0)
        text += QStringLiteral(" · 未保存 %1 处").arg(dirty);

    m_status->setStyleSheet(QString());
    m_status->setText(text);
    m_status->setToolTip(QStringLiteral("xlsx: %1\nPython: %2")
                             .arg(m_model->xlsxPath(),
                                  m_client->pythonReady() ? m_client->pythonPath()
                                                          : QStringLiteral("未找到")));
    emit statusMessage(text);
}
