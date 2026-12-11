#pragma once

#include <QWidget>

#include "ScoringClient.h"

class QComboBox;
class QLabel;
class QLineEdit;
class QPushButton;
class QTableView;
class Spinner;
class ScoringFilterProxy;
class ScoringModel;

// 评分表页（P1：只读）。
// 顶部：表 / 页 / 筛选 / 搜索 / 刷新；中间：QTableView；底部：状态。
class ScoringPage : public QWidget
{
    Q_OBJECT

public:
    explicit ScoringPage(const QString &repoRoot, QWidget *parent = nullptr);

    QString currentTable() const;
    void setTable(const QString &table);
    void selectSheet(int index);
    void reload();

signals:
    void statusMessage(const QString &text);

private:
    void buildUi();
    void requestDump();
    void onFinished(const QString &table, const ScoringClient::Result &result);
    void rebuildSheets();
    void rebuildFilterKeys();
    void rebuildFilterValues();
    void applyFilter();
    void applyColumnWidths();
    void applyDefaultSort();
    void updateNote();
    void runCheck();
    void onCheckFinished(const ScoringClient::Result &result);
    void save();
    void revertEdits();
    void updateStatus();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;
    void setBusy(bool busy);
    void setError(const QString &message);

    ScoringClient *m_client = nullptr;
    ScoringModel *m_model = nullptr;
    ScoringFilterProxy *m_proxy = nullptr;

    QComboBox *m_tableBox = nullptr;
    QComboBox *m_sheetBox = nullptr;
    QComboBox *m_filterKeyBox = nullptr;
    QComboBox *m_filterValueBox = nullptr;
    QLineEdit *m_search = nullptr;
    QPushButton *m_refresh = nullptr;
    QPushButton *m_check = nullptr;
    QPushButton *m_save = nullptr;
    QPushButton *m_revert = nullptr;
    QLabel *m_note = nullptr;     // 表级提示（例如「权重暂未实装」）
    QLabel *m_legend = nullptr;   // 可写/只读列的图例
    QLabel *m_status = nullptr;
    QTableView *m_view = nullptr;
    Spinner *m_spinner = nullptr;

    int m_pendingSheet = -1;
    qint64 m_lastElapsed = 0;
    bool m_busy = false;
};
