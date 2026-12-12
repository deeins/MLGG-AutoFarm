#pragma once

#include <QString>
#include <QStringList>

class QApplication;

// 界面语言：中文（源语言）/ 日本語 / English。
// 只影响配置器自身的界面，和 config.json 里游戏的「文本适配表」是两件事。
namespace I18n
{
// 支持的语言代码，按菜单顺序
QStringList languages();

// 用该语言自己的写法显示（中文 / 日本語 / English）
QString displayName(const QString &code);

// 标题栏按钮上的短标签（中 / 日 / EN）
QString shortLabel(const QString &code);

// 跟随系统；不认识的语言回落中文
QString systemDefault();

// 读设置；没设置过就用 systemDefault()
QString current();

// 写设置（重启后生效）
void setCurrent(const QString &code);

// 安装 .qm（配置器文案 + Qt 自带按钮文案）并设置界面字体。
// 必须在创建窗口之前调用。
void apply(QApplication &app, const QString &code);
}
