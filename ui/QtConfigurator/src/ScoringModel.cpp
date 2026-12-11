#include "ScoringModel.h"

#include <QJsonValue>

#include <cmath>

namespace
{
const QVector<ScoreColumn> kEmptyColumns;
const QVector<QJsonObject> kEmptyRows;
const QJsonObject kEmptyObject;
} // namespace

ScoringModel::ScoringModel(QObject *parent)
    : QAbstractTableModel(parent)
{
}

const ScoreSheet *ScoringModel::currentSheet() const
{
    if (m_sheet < 0 || m_sheet >= m_sheets.size())
        return nullptr;
    return &m_sheets[m_sheet];
}

void ScoringModel::clear()
{
    beginResetModel();
    m_table.clear();
    m_title.clear();
    m_xlsx.clear();
    m_mtimeNs = 0;
    m_sheets.clear();
    m_sheet = 0;
    endResetModel();
}

bool ScoringModel::setDump(const QJsonObject &dump, QString *error)
{
    if (!dump.value(QStringLiteral("ok")).toBool())
    {
        if (error)
            *error = dump.value(QStringLiteral("error")).toString(
                QStringLiteral("接口返回失败"));
        return false;
    }
    const QJsonArray sheetArray = dump.value(QStringLiteral("sheets")).toArray();
    if (sheetArray.isEmpty())
    {
        if (error)
            *error = QStringLiteral("没有表格数据");
        return false;
    }

    QVector<ScoreSheet> sheets;
    for (const QJsonValue &sv : sheetArray)
    {
        const QJsonObject so = sv.toObject();
        ScoreSheet sheet;
        sheet.name = so.value(QStringLiteral("name")).toString();
        sheet.key = so.value(QStringLiteral("key")).toString();
        sheet.note = so.value(QStringLiteral("note")).toString();
        const QJsonObject sortObj = so.value(QStringLiteral("default_sort")).toObject();
        if (!sortObj.isEmpty())
        {
            sheet.defaultSortKey = sortObj.value(QStringLiteral("key")).toString();
            sheet.defaultSortOrder = sortObj.value(QStringLiteral("order")).toString()
                                             == QLatin1String("asc")
                                         ? Qt::AscendingOrder
                                         : Qt::DescendingOrder;
        }
        for (const QJsonValue &cv : so.value(QStringLiteral("columns")).toArray())
        {
            const QJsonObject co = cv.toObject();
            ScoreColumn col;
            col.key = co.value(QStringLiteral("key")).toString();
            col.title = co.value(QStringLiteral("title")).toString(col.key);
            col.type = co.value(QStringLiteral("type")).toString(QStringLiteral("text"));
            col.readonly = co.value(QStringLiteral("readonly")).toBool(true);
            for (const QJsonValue &ev : co.value(QStringLiteral("enum")).toArray())
                col.enumValues << ev.toString();
            const QJsonObject rankObj = co.value(QStringLiteral("rank")).toObject();
            for (auto it = rankObj.begin(); it != rankObj.end(); ++it)
                col.rank.insert(it.key(), it.value().toDouble());
            col.width = co.value(QStringLiteral("width")).toInt(100);
            col.hidden = co.value(QStringLiteral("hidden")).toBool(false);
            col.derived = co.value(QStringLiteral("derived")).toString();
            if (co.contains(QStringLiteral("min")))
            {
                col.hasMin = true;
                col.min = co.value(QStringLiteral("min")).toDouble();
            }
            if (co.contains(QStringLiteral("max")))
            {
                col.hasMax = true;
                col.max = co.value(QStringLiteral("max")).toDouble();
            }
            sheet.columns.push_back(col);
        }
        for (const QJsonValue &rv : so.value(QStringLiteral("rows")).toArray())
            sheet.rows.push_back(rv.toObject());
        sheets.push_back(sheet);
    }

    beginResetModel();
    m_table = dump.value(QStringLiteral("table")).toString();
    m_title = dump.value(QStringLiteral("title")).toString();
    m_xlsx = dump.value(QStringLiteral("xlsx")).toString();
    const QJsonValue mtime = dump.value(QStringLiteral("mtime_ns"));
    m_mtimeNsText = mtime.isString() ? mtime.toString()
                                     : QString::number(mtime.toDouble(), 'f', 0);
    m_mtimeNs = m_mtimeNsText.toLongLong();
    m_sheets = sheets;
    m_sheet = 0;
    m_baseline.clear();
    for (const ScoreSheet &sheet : m_sheets)
        m_baseline.append(sheet.rows);
    endResetModel();
    return true;
}

QString ScoringModel::sheetName(int index) const
{
    if (index < 0 || index >= m_sheets.size())
        return QString();
    return m_sheets[index].name;
}

QString ScoringModel::sheetNote() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->note : QString();
}

QString ScoringModel::defaultSortKey() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->defaultSortKey : QString();
}

Qt::SortOrder ScoringModel::defaultSortOrder() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->defaultSortOrder : Qt::DescendingOrder;
}

bool ScoringModel::setSheet(int index)
{
    if (index < 0 || index >= m_sheets.size() || index == m_sheet)
        return false;
    beginResetModel();
    m_sheet = index;
    endResetModel();
    return true;
}

const QVector<ScoreColumn> &ScoringModel::columns() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->columns : kEmptyColumns;
}

const QVector<QJsonObject> &ScoringModel::rows() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->rows : kEmptyRows;
}

const QJsonObject &ScoringModel::rowObject(int row) const
{
    const QVector<QJsonObject> &list = rows();
    if (row < 0 || row >= list.size())
        return kEmptyObject;
    return list[row];
}

int ScoringModel::columnByKey(const QString &key) const
{
    const QVector<ScoreColumn> &cols = columns();
    for (int i = 0; i < cols.size(); ++i)
        if (cols[i].key == key)
            return i;
    return -1;
}

QString ScoringModel::displayValue(const QJsonValue &value, const ScoreColumn &column) const
{
    if (value.isUndefined() || value.isNull())
        return QString();
    if (column.type == QLatin1String("bool"))
        return value.toBool() ? QStringLiteral("是") : QStringLiteral("否");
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
}

QVariant ScoringModel::sortValue(const QJsonValue &value, const ScoreColumn &column) const
{
    if (column.type == QLatin1String("enum"))
    {
        const QString s = value.toString();
        if (column.rank.contains(s))
            return column.rank.value(s).toDouble();
        const int idx = column.enumValues.indexOf(s);
        return idx < 0 ? 1e9 : static_cast<double>(idx);
    }
    if (column.type == QLatin1String("bool"))
        return value.toBool() ? 1.0 : 0.0;
    if (column.type == QLatin1String("int") || column.type == QLatin1String("number"))
        return value.toDouble();
    if (value.isDouble())
        return value.toDouble();
    return value.toVariant().toString();
}

int ScoringModel::rowCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return rows().size();
}

int ScoringModel::columnCount(const QModelIndex &parent) const
{
    if (parent.isValid())
        return 0;
    return columns().size();
}

QVariant ScoringModel::data(const QModelIndex &index, int role) const
{
    if (!index.isValid())
        return QVariant();
    const QVector<ScoreColumn> &cols = columns();
    if (index.column() < 0 || index.column() >= cols.size())
        return QVariant();
    const ScoreColumn &col = cols[index.column()];
    const QJsonObject &row = rowObject(index.row());
    const QJsonValue value = row.value(col.key);

    switch (role)
    {
    case Qt::DisplayRole:
        return displayValue(value, col);
    case Qt::EditRole:
        if (col.type == QLatin1String("int") || col.type == QLatin1String("number"))
            return value.toVariant();
        return displayValue(value, col);
    case Qt::ToolTipRole:
    {
        QString tip = displayValue(value, col);
        if (tip.size() > 24)
            tip += QStringLiteral("\n\n");
        else
            tip.clear();
        if (!col.derived.isEmpty())
            tip += QStringLiteral("派生字段：由「%1」换算，只读").arg(
                col.derived == QLatin1String("tier") ? QStringLiteral("评级")
                                                     : col.derived);
        else if (col.readonly)
            tip += QStringLiteral("只读：由开发者维护；修改或新增行请改源表 xlsx");
        else
            tip += QStringLiteral("可编辑列（保存时会校验并写回 xlsx）");
        return tip;
    }
    case Qt::TextAlignmentRole:
        if (col.type == QLatin1String("int") || col.type == QLatin1String("number"))
            return static_cast<int>(Qt::AlignRight | Qt::AlignVCenter);
        return static_cast<int>(Qt::AlignLeft | Qt::AlignVCenter);
    case RawRole:
        return value.toVariant();
    case SortRole:
        return sortValue(value, col);
    case ReadonlyRole:
        return col.readonly;
    default:
        return QVariant();
    }
}

QVariant ScoringModel::headerData(int section, Qt::Orientation orientation, int role) const
{
    if (orientation != Qt::Horizontal)
        return QAbstractTableModel::headerData(section, orientation, role);
    if (role != Qt::DisplayRole && role != Qt::ToolTipRole)
        return QVariant();
    const QVector<ScoreColumn> &cols = columns();
    if (section < 0 || section >= cols.size())
        return QVariant();
    const ScoreColumn &col = cols[section];
    if (role == Qt::ToolTipRole)
    {
        if (!col.derived.isEmpty())
            return QStringLiteral("派生列：值由评级查「评分规则」得到");
        return col.readonly ? QStringLiteral("只读列：由开发者维护")
                            : QStringLiteral("可编辑列");
    }
    return (col.readonly || !col.derived.isEmpty()) ? col.title
                                         : QStringLiteral("✎ ") + col.title;
}

Qt::ItemFlags ScoringModel::flags(const QModelIndex &index) const
{
    if (!index.isValid())
        return Qt::NoItemFlags;
    Qt::ItemFlags result = Qt::ItemIsSelectable | Qt::ItemIsEnabled;
    const QVector<ScoreColumn> &cols = columns();
    if (index.column() >= 0 && index.column() < cols.size())
    {
        const ScoreColumn &col = cols[index.column()];
        if (!col.readonly && col.derived.isEmpty())
            result |= Qt::ItemIsEditable;
    }
    return result;
}

ScoreSheet *ScoringModel::currentSheet()
{
    if (m_sheet < 0 || m_sheet >= m_sheets.size())
        return nullptr;
    return &m_sheets[m_sheet];
}

QHash<QString, int> ScoringModel::tierScores() const
{
    QHash<QString, int> out;
    for (const ScoreSheet &sheet : m_sheets)
    {
        if (sheet.name != QStringLiteral("评分规则"))
            continue;
        for (const QJsonObject &row : sheet.rows)
        {
            if (row.value(QStringLiteral("group")).toString() == QStringLiteral("评级"))
                out.insert(row.value(QStringLiteral("key")).toString(),
                           row.value(QStringLiteral("value")).toInt());
        }
    }
    return out;
}

bool ScoringModel::setData(const QModelIndex &index, const QVariant &value, int role)
{
    if (role != Qt::EditRole || !index.isValid())
        return false;
    ScoreSheet *sheet = currentSheet();
    if (!sheet || index.row() < 0 || index.row() >= sheet->rows.size())
        return false;
    const QVector<ScoreColumn> &cols = sheet->columns;
    if (index.column() < 0 || index.column() >= cols.size())
        return false;
    const ScoreColumn &col = cols[index.column()];
    if (col.readonly || !col.derived.isEmpty())
        return false;

    QJsonObject &row = sheet->rows[index.row()];
    QJsonValue newValue;
    if (col.type == QLatin1String("int") || col.type == QLatin1String("number"))
    {
        bool ok = false;
        double number = value.toDouble(&ok);
        if (!ok)
            return false;
        if (col.hasMin && number < col.min)
            number = col.min;
        if (col.hasMax && number > col.max)
            number = col.max;
        newValue = (col.type == QLatin1String("int")) ? QJsonValue(static_cast<int>(qRound(number)))
                                                      : QJsonValue(number);
    }
    else if (col.type == QLatin1String("bool"))
    {
        const QString text = value.toString();
        newValue = (text == QStringLiteral("是") || text.compare(QStringLiteral("true"),
                                                                Qt::CaseInsensitive) == 0
                    || text == QLatin1String("1"));
    }
    else if (col.type == QLatin1String("enum"))
    {
        const QString text = value.toString();
        if (!col.enumValues.isEmpty() && !col.enumValues.contains(text))
            return false;
        newValue = text;
    }
    else
    {
        newValue = value.toString();
    }

    if (row.value(col.key) == newValue)
        return false;
    row[col.key] = newValue;

    // 评级变了 → 同步派生的「评分」
    int changedTo = index.column();
    if (col.key == QLatin1String("tier"))
    {
        const QHash<QString, int> scores = tierScores();
        if (scores.contains(newValue.toString()))
        {
            row[QStringLiteral("rating")] = scores.value(newValue.toString());
            const int ratingCol = columnByKey(QStringLiteral("rating"));
            if (ratingCol >= 0)
                changedTo = qMax(changedTo, ratingCol);
        }
    }

    // 总分 = 评分 + 特殊加成（xlsx 里是公式，这里同步一份给 UI）
    for (int i = 0; i < cols.size(); ++i)
    {
        if (cols[i].title != QStringLiteral("总分"))
            continue;
        if (col.key == QLatin1String("rating") || col.key == QLatin1String("special")
            || col.key == QLatin1String("tier"))
        {
            const double rating = row.value(QStringLiteral("rating")).toDouble();
            const double special = row.value(QStringLiteral("special")).toDouble();
            row[cols[i].key] = rating + special;
            changedTo = qMax(changedTo, i);
        }
        break;
    }

    emit dataChanged(this->index(index.row(), index.column()),
                     this->index(index.row(), changedTo),
                     {Qt::DisplayRole, Qt::EditRole, RawRole, SortRole});
    emit dirtyChanged();
    return true;
}

bool ScoringModel::cellDiffers(int sheetIndex, int rowIndex, const ScoreColumn &col) const
{
    if (sheetIndex < 0 || sheetIndex >= m_baseline.size())
        return false;
    const QVector<QJsonObject> &base = m_baseline[sheetIndex];
    if (rowIndex < 0 || rowIndex >= base.size())
        return false;
    const QJsonObject &baseRow = base[rowIndex];
    const QJsonObject &row = m_sheets[sheetIndex].rows[rowIndex];
    return baseRow.value(col.key) != row.value(col.key);
}

bool ScoringModel::isDirty() const
{
    return dirtyCount() > 0;
}

int ScoringModel::dirtyCount() const
{
    int count = 0;
    for (int s = 0; s < m_sheets.size(); ++s)
    {
        const ScoreSheet &sheet = m_sheets[s];
        for (int r = 0; r < sheet.rows.size(); ++r)
        {
            for (const ScoreColumn &col : sheet.columns)
            {
                if (col.readonly || !col.derived.isEmpty())
                    continue;
                if (cellDiffers(s, r, col))
                    ++count;
            }
        }
    }
    return count;
}

void ScoringModel::revert()
{
    if (m_baseline.size() != m_sheets.size())
        return;
    beginResetModel();
    for (int s = 0; s < m_sheets.size(); ++s)
        m_sheets[s].rows = m_baseline[s];
    endResetModel();
    emit dirtyChanged();
}

void ScoringModel::clearDirty()
{
    m_baseline.clear();
    for (const ScoreSheet &sheet : m_sheets)
        m_baseline.append(sheet.rows);
    emit dirtyChanged();
}

QJsonObject ScoringModel::payload() const
{
    QJsonObject out;
    out.insert(QStringLiteral("table"), m_table);
    out.insert(QStringLiteral("mtime_ns"), m_mtimeNsText);

    QJsonObject sheets;
    for (int s = 0; s < m_sheets.size(); ++s)
    {
        const ScoreSheet &sheet = m_sheets[s];
        QJsonArray rows;
        for (int r = 0; r < sheet.rows.size(); ++r)
        {
            QJsonObject edited;
            bool any = false;
            for (const ScoreColumn &col : sheet.columns)
            {
                if (col.readonly || !col.derived.isEmpty())
                    continue;
                if (!cellDiffers(s, r, col))
                    continue;
                edited.insert(col.key, sheet.rows[r].value(col.key));
                any = true;
            }
            if (!any)
                continue;
            const QJsonObject &row = sheet.rows[r];
            edited.insert(QStringLiteral("__row"), row.value(QStringLiteral("__row")));
            if (!sheet.key.isEmpty())
                edited.insert(sheet.key, row.value(sheet.key));
            rows.append(edited);
        }
        if (!rows.isEmpty())
            sheets.insert(sheet.name, rows);
    }
    out.insert(QStringLiteral("sheets"), sheets);
    return out;
}

QString ScoringModel::keyField() const
{
    const ScoreSheet *sheet = currentSheet();
    return sheet ? sheet->key : QString();
}

// ---------------------------------------------------------------- proxy

ScoringFilterProxy::ScoringFilterProxy(QObject *parent)
    : QSortFilterProxyModel(parent)
{
}

void ScoringFilterProxy::setSearchText(const QString &text)
{
    if (m_search == text)
        return;
    m_search = text;
    invalidateFilter();
}

void ScoringFilterProxy::setColumnFilter(const QString &key, const QString &value)
{
    if (m_key == key && m_value == value)
        return;
    m_key = key;
    m_value = value;
    invalidateFilter();
}

void ScoringFilterProxy::clearColumnFilter()
{
    m_key.clear();
    m_value.clear();
    invalidateFilter();
}

bool ScoringFilterProxy::filterAcceptsRow(int row, const QModelIndex &parent) const
{
    Q_UNUSED(parent);
    auto *model = qobject_cast<ScoringModel *>(sourceModel());
    if (!model)
        return true;
    const QJsonObject &obj = model->rowObject(row);

    if (!m_key.isEmpty() && !m_value.isEmpty()
        && m_value != QStringLiteral("（全部）"))
    {
        const int col = model->columnByKey(m_key);
        if (col >= 0)
        {
            const QString text = model->displayValue(
                obj.value(m_key), model->columns()[col]);
            if (text != m_value)
                return false;
        }
    }

    if (!m_search.isEmpty())
    {
        bool hit = false;
        for (const ScoreColumn &col : model->columns())
        {
            // 隐藏列（ID 等）不参与搜索，否则会出现「看不见的匹配」
            if (col.hidden)
                continue;
            if (model->displayValue(obj.value(col.key), col)
                    .contains(m_search, Qt::CaseInsensitive))
            {
                hit = true;
                break;
            }
        }
        if (!hit)
            return false;
    }
    return true;
}
