#include "ScoringDelegate.h"

#include "ScoringModel.h"

#include <QComboBox>
#include <QDoubleSpinBox>
#include <QLineEdit>
#include <QSortFilterProxyModel>
#include <QSpinBox>
#include <QPointer>
#include <QTimer>


namespace
{

const char *kEditorStyle =
    "%1 { background:#0f1620; color:#e6edf6; border:1px solid #26303d; "
    "border-radius:4px; padding:2px 4px; }";

void styleEditor(QWidget *widget, const char *selector)
{
    widget->setStyleSheet(QString::fromLatin1(kEditorStyle).arg(QLatin1String(selector)));
}

} // namespace

namespace
{

QModelIndex toSource(const QModelIndex &index)
{
    if (const auto *proxy = qobject_cast<const QSortFilterProxyModel *>(index.model()))
        return proxy->mapToSource(index);
    return index;
}

const ScoreColumn *columnAt(const QModelIndex &index)
{
    const QModelIndex source = toSource(index);
    const auto *model = qobject_cast<const ScoringModel *>(source.model());
    if (!model || source.column() < 0 || source.column() >= model->columns().size())
        return nullptr;
    return &model->columns()[source.column()];
}

} // namespace

ScoringDelegate::ScoringDelegate(QObject *parent)
    : QStyledItemDelegate(parent)
{
}

QWidget *ScoringDelegate::createEditor(QWidget *parent, const QStyleOptionViewItem &option,
                                       const QModelIndex &index) const
{
    Q_UNUSED(option);
    const ScoreColumn *col = columnAt(index);
    if (!col)
        return nullptr;

    if (col->type == QLatin1String("enum") || col->type == QLatin1String("bool"))
    {
        auto *box = new QComboBox(parent);
        box->setFrame(true);
        box->setStyleSheet(QStringLiteral(
            "QComboBox { background:#0f1620; color:#e6edf6; border:1px solid #26303d; border-radius:4px; padding:2px 4px; }"
            "QComboBox QAbstractItemView { background:#141b24; color:#e6edf6; "
            "selection-background-color:#1d3a63; border:1px solid #26303d; outline:none; }"));
        if (col->type == QLatin1String("bool"))
            box->addItems({QStringLiteral("是"), QStringLiteral("否")});
        else
            box->addItems(col->enumValues);
        // 编辑器出现后展开下拉，避免「先选中再点开」的两段式交互
        QPointer<QComboBox> guard(box);
        QTimer::singleShot(50, box, [guard] {
            if (guard)
                guard->showPopup();
        });
        return box;
    }
    if (col->type == QLatin1String("int"))
    {
        auto *spin = new QSpinBox(parent);
        styleEditor(spin, "QSpinBox");
        spin->setRange(col->hasMin ? static_cast<int>(col->min) : -1000000,
                       col->hasMax ? static_cast<int>(col->max) : 1000000);
        spin->setFrame(true);
        return spin;
    }
    if (col->type == QLatin1String("number"))
    {
        auto *spin = new QDoubleSpinBox(parent);
        styleEditor(spin, "QDoubleSpinBox");
        spin->setDecimals(3);
        spin->setRange(col->hasMin ? col->min : -1000000.0,
                       col->hasMax ? col->max : 1000000.0);
        spin->setFrame(true);
        return spin;
    }
    auto *edit = new QLineEdit(parent);
    edit->setFrame(true);
    styleEditor(edit, "QLineEdit");
    return edit;
}

void ScoringDelegate::setEditorData(QWidget *editor, const QModelIndex &index) const
{
    const ScoreColumn *col = columnAt(index);
    if (!col)
        return;

    const QVariant value = index.data(Qt::EditRole);
    if (auto *box = qobject_cast<QComboBox *>(editor))
    {
        const QString text = value.toString();
        const int pos = box->findText(text);
        if (pos >= 0)
            box->setCurrentIndex(pos);
    }
    else if (auto *spin = qobject_cast<QSpinBox *>(editor))
    {
        spin->setValue(value.toInt());
    }
    else if (auto *spin = qobject_cast<QDoubleSpinBox *>(editor))
    {
        spin->setValue(value.toDouble());
    }
    else if (auto *edit = qobject_cast<QLineEdit *>(editor))
    {
        edit->setText(value.toString());
    }
}

void ScoringDelegate::setModelData(QWidget *editor, QAbstractItemModel *model,
                                   const QModelIndex &index) const
{
    if (auto *box = qobject_cast<QComboBox *>(editor))
        model->setData(index, box->currentText(), Qt::EditRole);
    else if (auto *spin = qobject_cast<QSpinBox *>(editor))
        model->setData(index, spin->value(), Qt::EditRole);
    else if (auto *spin = qobject_cast<QDoubleSpinBox *>(editor))
        model->setData(index, spin->value(), Qt::EditRole);
    else if (auto *edit = qobject_cast<QLineEdit *>(editor))
        model->setData(index, edit->text(), Qt::EditRole);
}

void ScoringDelegate::updateEditorGeometry(QWidget *editor,
                                           const QStyleOptionViewItem &option,
                                           const QModelIndex &index) const
{
    Q_UNUSED(index);
    editor->setGeometry(option.rect);
}
