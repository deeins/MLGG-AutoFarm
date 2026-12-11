#pragma once

#include <QAbstractTableModel>
#include <QJsonArray>
#include <QJsonObject>
#include <QSortFilterProxyModel>
#include <QStringList>
#include <QVariantMap>
#include <QVector>

// 一列的定义，来自 scoring_api.py dump 返回的 schema。
struct ScoreColumn
{
    QString key;          // 稳定英文标识
    QString title;        // 显示名
    QString type;         // text / int / number / bool / enum
    bool readonly = true;
    QStringList enumValues;
    QVariantMap rank;     // enum 的语义排序权重
    int width = 100;      // Excel 字符宽，UI 里换算成像素
    bool hidden = false;  // 默认不在表格里展示（ID 之类内部列）
    QString derived;      // 非空 = 派生列（例如 "tier"），只读且不写回
    bool hasMin = false;
    bool hasMax = false;
    double min = 0;
    double max = 0;
};

struct ScoreSheet
{
    QString name;
    QString key;
    QString note;                 // 页面顶部提示（可为空）
    QString defaultSortKey;       // 默认排序列（可为空）
    Qt::SortOrder defaultSortOrder = Qt::DescendingOrder;
    QVector<ScoreColumn> columns;
    QVector<QJsonObject> rows;
};

class ScoringModel : public QAbstractTableModel
{
    Q_OBJECT

public:
    enum Roles
    {
        RawRole = Qt::UserRole + 1,  // 原始值（QVariant）
        SortRole,                    // 排序用：数值→double、枚举→rank、文本→QString
        ReadonlyRole
    };

    explicit ScoringModel(QObject *parent = nullptr);

    bool setDump(const QJsonObject &dump, QString *error);
    void clear();

    // ---- 编辑（P2） ----
    bool isDirty() const;
    int dirtyCount() const;
    void revert();
    void clearDirty();
    QJsonObject payload() const;   // 构造 preview/apply 请求
    QString keyField() const;      // 当前页的行身份字段（name/mid/kind/param/key）

    QString tableId() const { return m_table; }
    QString tableTitle() const { return m_title; }
    QString xlsxPath() const { return m_xlsx; }
    qint64 mtimeNs() const { return m_mtimeNs; }
    QString mtimeNsText() const { return m_mtimeNsText; }

    int sheetCount() const { return m_sheets.size(); }
    QString sheetName(int index) const;
    QString sheetNote() const;
    QString defaultSortKey() const;
    Qt::SortOrder defaultSortOrder() const;
    int sheetIndex() const { return m_sheet; }
    bool setSheet(int index);

    const QVector<ScoreColumn> &columns() const;
    const QVector<QJsonObject> &rows() const;
    const QJsonObject &rowObject(int row) const;
    int columnByKey(const QString &key) const;
    QString displayValue(const QJsonValue &value, const ScoreColumn &column) const;

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    int columnCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role = Qt::DisplayRole) const override;
    QVariant headerData(int section, Qt::Orientation orientation,
                        int role = Qt::DisplayRole) const override;
    Qt::ItemFlags flags(const QModelIndex &index) const override;
    bool setData(const QModelIndex &index, const QVariant &value,
                 int role = Qt::EditRole) override;

signals:
    void dirtyChanged();

private:
    QVariant sortValue(const QJsonValue &value, const ScoreColumn &column) const;
    const ScoreSheet *currentSheet() const;
    ScoreSheet *currentSheet();
    QHash<QString, int> tierScores() const;
    bool cellDiffers(int sheet, int row, const ScoreColumn &col) const;

    QString m_table;
    QString m_title;
    QString m_xlsx;
    qint64 m_mtimeNs = 0;
    QString m_mtimeNsText;                 // 协议里的精确值（字符串，避免 double 丢精度）
    QVector<ScoreSheet> m_sheets;
    QVector<QVector<QJsonObject>> m_baseline;   // 加载时的行快照，用于 diff/撤销
    int m_sheet = 0;
};

// 搜索 + 单列等值筛选（评级/定位/启用…），值都走 DisplayRole 的文本。
class ScoringFilterProxy : public QSortFilterProxyModel
{
    Q_OBJECT

public:
    explicit ScoringFilterProxy(QObject *parent = nullptr);

    void setSearchText(const QString &text);
    void setColumnFilter(const QString &key, const QString &value);
    void clearColumnFilter();

protected:
    bool filterAcceptsRow(int row, const QModelIndex &parent) const override;

private:
    QString m_search;
    QString m_key;
    QString m_value;
};
