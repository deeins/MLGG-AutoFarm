#pragma once

#include <QStyledItemDelegate>

// 评分表的编辑控件：枚举/布尔 → 下拉；整数/小数 → 数字框（带 min/max）；文本 → 单行框。
class ScoringDelegate : public QStyledItemDelegate
{
    Q_OBJECT

public:
    explicit ScoringDelegate(QObject *parent = nullptr);

    QWidget *createEditor(QWidget *parent, const QStyleOptionViewItem &option,
                          const QModelIndex &index) const override;
    void setEditorData(QWidget *editor, const QModelIndex &index) const override;
    void setModelData(QWidget *editor, QAbstractItemModel *model,
                      const QModelIndex &index) const override;
    void updateEditorGeometry(QWidget *editor, const QStyleOptionViewItem &option,
                              const QModelIndex &index) const override;
};
