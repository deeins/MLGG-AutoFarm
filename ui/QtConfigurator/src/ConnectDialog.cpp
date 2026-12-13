#include "ConnectDialog.h"

#include <QButtonGroup>
#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QFontMetrics>
#include <QFrame>
#include <QHBoxLayout>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QRadioButton>
#include <QScrollArea>
#include <QStandardPaths>
#include <QStyle>
#include <QTimer>
#include <QVBoxLayout>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace
{

QString powershellPath()
{
    const QString root = qEnvironmentVariable("SystemRoot", QStringLiteral("C:/Windows"));
    const QString exe =
        QDir::toNativeSeparators(root + QStringLiteral("/System32/WindowsPowerShell/v1.0/powershell.exe"));
    if (QFileInfo::exists(exe))
        return exe;
    return QStringLiteral("powershell.exe");
}

QString readMarkerGameDir(const QString &distDir)
{
    const QString path = QDir::cleanPath(QDir(distDir).filePath(QStringLiteral("../../.bepinex-installed.json")));
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return QString();
    QByteArray data = f.readAll();
    // install.ps1 写的是带 BOM 的 UTF-8；QJsonDocument 不一定吃 BOM，先去掉
    if (data.startsWith("\xEF\xBB\xBF"))
        data.remove(0, 3);
    QJsonParseError err{};
    const QJsonDocument doc = QJsonDocument::fromJson(data, &err);
    if (err.error != QJsonParseError::NoError || !doc.isObject())
        return QString();
    return doc.object().value(QStringLiteral("gameDir")).toString();
}

bool hasBepInEx(const QString &gameDir)
{
    return QFileInfo::exists(QDir(gameDir).filePath(QStringLiteral("BepInEx/core/BepInEx.Core.dll")));
}

QString elidedPath(const QString &path, const QFont &font, int width)
{
    return QFontMetrics(font).elidedText(path, Qt::ElideMiddle, width);
}

// 资源管理器「复制为路径」会带一层引号；统一去掉再校验
QString cleanPathText(QString path)
{
    path = path.trimmed();
    if (path.size() >= 2 && path.startsWith(QLatin1Char('"')) && path.endsWith(QLatin1Char('"')))
        path = path.mid(1, path.size() - 2).trimmed();
    return QDir::cleanPath(path);
}

} // namespace

ConnectDialog::ConnectDialog(QWidget *parent)
    : QDialog(parent)
{
    setWindowTitle(tr("连接游戏"));
    setWindowFlag(Qt::WindowContextHelpButtonHint, false);
    setMinimumSize(640, 460);
    resize(760, 600);

    m_script = findInstallScript();
    m_uninstallScript = findUninstallScript();
    m_appDir = QCoreApplication::applicationDirPath();

    QDir dir(m_appDir);
    for (int i = 0; i < 8; ++i)
    {
        if (QDir(dir.filePath(QStringLiteral("bot/dist"))).exists())
        {
            m_distDir = QDir::cleanPath(dir.filePath(QStringLiteral("bot/dist")));
            break;
        }
        if (!dir.cdUp())
            break;
    }
    if (m_distDir.isEmpty())
        m_distDir = m_appDir;

    m_timeout = new QTimer(this);
    m_timeout->setSingleShot(true);
    connect(m_timeout, &QTimer::timeout, this, [this] {
        if (m_proc && m_proc->state() != QProcess::NotRunning)
            m_proc->kill();
        setHint(tr("操作超时，请重试。"), "bad");
        setBusy(false);
    });

    // 输出走临时文件而不是管道：受限环境（沙箱/权限收紧）里 QProcess 的管道可能建不起来。
    m_poll = new QTimer(this);
    m_poll->setInterval(150);
    connect(m_poll, &QTimer::timeout, this, &ConnectDialog::drainInstallOutput);

    buildUi();

    if (m_script.isEmpty())
    {
        setHint(tr("找不到 install.ps1。请把配置器放在 AutoFarm 文件夹里运行。"), "bad");
        m_btnDetect->setEnabled(false);
        m_btnInstall->setEnabled(false);
        addManualRow();
        if (m_manualRadio)
            m_manualRadio->setChecked(true);
        updateManualState();
        return;
    }

    startDetect();
}

QString ConnectDialog::findInstallScript()
{
    QDir dir(QCoreApplication::applicationDirPath());
    const QString direct = dir.filePath(QStringLiteral("install.ps1"));
    if (QFileInfo::exists(direct))
        return QDir::cleanPath(direct);

    // 开发布局：exe 在 ui\QtConfigurator\build*，脚本在仓库的 packaging\install.ps1
    for (int i = 0; i < 8; ++i)
    {
        if (!dir.cdUp())
            break;
        const QString dev = dir.filePath(QStringLiteral("packaging/install.ps1"));
        if (QFileInfo::exists(dev))
            return QDir::cleanPath(dev);
    }
    return QString();
}

QString ConnectDialog::findUninstallScript()
{
    QDir dir(QCoreApplication::applicationDirPath());
    const QString direct = dir.filePath(QStringLiteral("uninstall.ps1"));
    if (QFileInfo::exists(direct))
        return QDir::cleanPath(direct);

    for (int i = 0; i < 8; ++i)
    {
        if (!dir.cdUp())
            break;
        const QString dev = dir.filePath(QStringLiteral("packaging/uninstall.ps1"));
        if (QFileInfo::exists(dev))
            return QDir::cleanPath(dev);
    }
    return QString();
}

void ConnectDialog::buildUi()
{
    auto *root = new QVBoxLayout(this);
    root->setContentsMargins(20, 18, 20, 16);
    root->setSpacing(10);

    auto *desc = new QLabel(
        tr("选择要连接的游戏版本。安装会在游戏目录里准备 BepInEx，并在 BepInEx\\plugins 下建立插件联接；"
           "不会修改游戏本体文件。"),
        this);
    desc->setObjectName("Muted");
    desc->setWordWrap(true);
    root->addWidget(desc);

    auto *scroll = new QScrollArea(this);
    scroll->setObjectName("ConnectScroll");
    scroll->setWidgetResizable(true);
    scroll->setFrameShape(QFrame::NoFrame);
    m_rowsHost = new QWidget;
    m_rowsHost->setObjectName("ConnectRows");
    m_rowsLayout = new QVBoxLayout(m_rowsHost);
    m_rowsLayout->setContentsMargins(0, 0, 0, 0);
    m_rowsLayout->setSpacing(8);
    m_rowsLayout->addStretch();
    scroll->setWidget(m_rowsHost);
    root->addWidget(scroll, 1);

    m_hint = new QLabel(this);
    m_hint->setObjectName("DialogHint");
    m_hint->setWordWrap(true);
    m_hint->setVisible(false);
    root->addWidget(m_hint);

    m_progress = new QLabel(this);
    m_progress->setObjectName("Muted");
    m_progress->setWordWrap(true);
    m_progress->setVisible(false);
    root->addWidget(m_progress);

    m_log = new QPlainTextEdit(this);
    m_log->setObjectName("LogView");
    m_log->setReadOnly(true);
    m_log->setMaximumBlockCount(4000);
    m_log->setFixedHeight(120);
    m_log->setVisible(false);
    root->addWidget(m_log);

    auto *footer = new QHBoxLayout;
    footer->setSpacing(8);
    m_btnDetect = new QPushButton(tr("重新检测"), this);
    m_btnDetect->setObjectName("Ghost");
    m_btnDetect->setCursor(Qt::PointingHandCursor);
    connect(m_btnDetect, &QPushButton::clicked, this, &ConnectDialog::startDetect);
    footer->addWidget(m_btnDetect);
    footer->addStretch();

    m_btnRemoveLink = new QPushButton(tr("删除联接"), this);
    m_btnRemoveLink->setObjectName("Ghost");
    m_btnRemoveLink->setCursor(Qt::PointingHandCursor);
    m_btnRemoveLink->setEnabled(false);
    m_btnRemoveLink->setToolTip(tr("只删除游戏目录里的 BepInEx\\plugins\\AutoFarm 联接；"
                                   "保留 bot\\dist、config.json、rules.txt 和 BepInEx。"));
    connect(m_btnRemoveLink, &QPushButton::clicked, this, &ConnectDialog::startRemoveLink);
    footer->addWidget(m_btnRemoveLink);

    m_btnUninstall = new QPushButton(tr("卸载"), this);
    m_btnUninstall->setObjectName("Ghost");
    m_btnUninstall->setCursor(Qt::PointingHandCursor);
    m_btnUninstall->setEnabled(false);
    m_btnUninstall->setToolTip(tr("删除联接和桌面快捷方式，并按安装记录移除安装包放进游戏目录的 BepInEx 文件；"
                                  "汉化补丁等第三方插件会保留。"));
    connect(m_btnUninstall, &QPushButton::clicked, this, &ConnectDialog::startUninstall);
    footer->addWidget(m_btnUninstall);

    m_btnCancel = new QPushButton(tr("取消"), this);
    m_btnCancel->setObjectName("Ghost");
    m_btnCancel->setCursor(Qt::PointingHandCursor);
    connect(m_btnCancel, &QPushButton::clicked, this, &ConnectDialog::reject);
    footer->addWidget(m_btnCancel);

    m_btnInstall = new QPushButton(tr("安装"), this);
    m_btnInstall->setObjectName("Primary");
    m_btnInstall->setCursor(Qt::PointingHandCursor);
    m_btnInstall->setEnabled(false);
    m_btnInstall->setMinimumWidth(110);
    connect(m_btnInstall, &QPushButton::clicked, this, &ConnectDialog::startInstall);
    footer->addWidget(m_btnInstall);
    root->addLayout(footer);

    m_group = new QButtonGroup(this);
    m_group->setExclusive(true);
}

void ConnectDialog::clearRows()
{
    m_cands.clear();
    m_radios.clear();
    m_manualRadio = nullptr;
    m_manualPath = nullptr;
    m_btnBrowse = nullptr;
    m_manualStatus = nullptr;
    m_manualError = nullptr;

    if (!m_rowsLayout)
        return;
    while (m_rowsLayout->count() > 0)
    {
        QLayoutItem *item = m_rowsLayout->takeAt(0);
        if (QWidget *w = item->widget())
        {
            w->hide();
            w->deleteLater();
        }
        delete item;
    }
    m_rowsLayout->addStretch();
}

void ConnectDialog::setHint(const QString &text, const char *state)
{
    m_hint->setText(text);
    m_hint->setVisible(!text.isEmpty());
    if (state)
        m_hint->setProperty("state", state);
    else
        m_hint->setProperty("state", QVariant());
    m_hint->style()->unpolish(m_hint);
    m_hint->style()->polish(m_hint);
}

void ConnectDialog::startDetect()
{
    if (m_script.isEmpty() || m_installing)
        return;
    if (m_proc)
    {
        disconnect(m_proc, nullptr, this, nullptr);
        m_proc->kill();
        m_proc->deleteLater();
        m_proc = nullptr;
    }

    m_detecting = true;
    m_buf.clear();
    clearRows();
    m_logFile = newTempLog(QStringLiteral("detect"));
    m_logPos = 0;

    m_proc = new QProcess(this);
    QProcess *proc = m_proc;
    proc->setProgram(powershellPath());
    proc->setArguments({QStringLiteral("-NoProfile"), QStringLiteral("-NonInteractive"),
                        QStringLiteral("-ExecutionPolicy"), QStringLiteral("Bypass"),
                        QStringLiteral("-File"), m_script,
                        QStringLiteral("-Detect"), QStringLiteral("-Json")});
    proc->setProcessChannelMode(QProcess::MergedChannels);
    proc->setStandardInputFile(QProcess::nullDevice());
    proc->setStandardOutputFile(m_logFile);
    proc->setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *args) {
        args->flags |= CREATE_NO_WINDOW;
    });
    connect(proc, &QProcess::errorOccurred, this, [this, proc](QProcess::ProcessError e) {
        if (proc != m_proc)
            return;
        if (e == QProcess::FailedToStart && m_detecting)
        {
            m_detecting = false;
            m_timeout->stop();
            QFile::remove(m_logFile);
            m_logFile.clear();
            setBusy(false);
            appendLog(proc->program() + QStringLiteral(": ") + proc->errorString());
            m_log->setVisible(true);
            setHint(tr("无法启动 PowerShell：%1").arg(proc->errorString()), "bad");
            addManualRow();
            if (m_manualRadio)
                m_manualRadio->setChecked(true);
            updateManualState();
            proc->deleteLater();
            if (m_proc == proc)
                m_proc = nullptr;
        }
    });
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int code, QProcess::ExitStatus) {
                if (proc != m_proc)
                    return;
                onDetectFinished(code);
            });

    setBusy(true);
    setHint(tr("检测中…"));
    m_progress->setVisible(false);
    m_timeout->start(30000);
    proc->start();
}

void ConnectDialog::onDetectFinished(int exitCode)
{
    m_timeout->stop();
    m_detecting = false;
    if (!m_proc)
        return;

    {
        QFile f(m_logFile);
        if (f.open(QIODevice::ReadOnly))
        {
            f.seek(m_logPos);
            m_buf += f.readAll();
        }
        QFile::remove(m_logFile);
        m_logFile.clear();
        m_logPos = 0;
    }
    m_proc->deleteLater();
    m_proc = nullptr;

    QJsonObject root;
    const QList<QByteArray> lines = m_buf.split('\n');
    for (int i = lines.size() - 1; i >= 0; --i)
    {
        const QByteArray line = lines[i].trimmed();
        if (!line.startsWith('{'))
            continue;
        QJsonParseError err{};
        const QJsonDocument doc = QJsonDocument::fromJson(line, &err);
        if (err.error == QJsonParseError::NoError && doc.isObject())
        {
            root = doc.object();
            break;
        }
    }

    if (root.isEmpty())
    {
        const QString detail = QString::fromUtf8(m_buf).trimmed();
        setHint(tr("检测失败。可手动填写 e服的游戏根目录。"), "bad");
        if (!detail.isEmpty())
            appendLog(detail);
        addManualRow();
        if (m_manualRadio)
            m_manualRadio->setChecked(true);
        updateManualState();
        setBusy(false);
        return;
    }

    applyCandidates(root);
    setBusy(false);
}

void ConnectDialog::applyCandidates(const QJsonObject &root)
{
    clearRows();

    m_preferred = root.value(QStringLiteral("preferred")).toString();
    const QJsonArray arr = root.value(QStringLiteral("candidates")).toArray();
    for (const QJsonValue &v : arr)
    {
        const QJsonObject o = v.toObject();
        Candidate c;
        c.platform = o.value(QStringLiteral("platform")).toString();
        c.path = QDir::cleanPath(o.value(QStringLiteral("path")).toString());
        c.source = o.value(QStringLiteral("source")).toString();
        c.dataDir = o.value(QStringLiteral("dataDir")).toString();
        c.bepinex = o.value(QStringLiteral("bepinex")).toBool();
        c.linked = o.value(QStringLiteral("linked")).toBool();
        c.running = o.value(QStringLiteral("running")).toBool();
        c.marker = o.value(QStringLiteral("marker")).toBool();
        if (c.path.isEmpty())
            continue;
        m_cands.append(c);
        m_rowsLayout->insertWidget(m_rowsLayout->count() - 1, makeCandidateRow(c));
    }

    addManualRow();
    selectDefault();
    updateManualState();
    updateInstallButton();

    if (m_cands.isEmpty())
        setHint(tr("没有检测到 Steam / DMM 安装，请手动填写 e服的游戏根目录。"));
    else
        setHint(QString());
}

QWidget *ConnectDialog::makeCandidateRow(const Candidate &c)
{
    auto *row = new QFrame(m_rowsHost);
    row->setObjectName("ConnectRow");
    auto *lay = new QVBoxLayout(row);
    lay->setContentsMargins(12, 9, 12, 9);
    lay->setSpacing(2);

    auto *top = new QHBoxLayout;
    top->setSpacing(8);
    auto *radio = new QRadioButton(platformLabel(c.platform), row);
    radio->setCursor(Qt::PointingHandCursor);
    m_group->addButton(radio);
    m_radios.append(radio);
    top->addWidget(radio);
    top->addStretch();

    QString state;
    auto *status = new QLabel(candidateStatus(c, &state), row);
    status->setObjectName("RowStatus");
    if (!state.isEmpty())
        status->setProperty("state", state);
    top->addWidget(status);
    lay->addLayout(top);

    auto *path = new QLabel(elidedPath(QDir::toNativeSeparators(c.path), row->font(), 620), row);
    path->setObjectName("RowPath");
    path->setToolTip(QDir::toNativeSeparators(c.path));
    path->setContentsMargins(24, 0, 0, 0);
    path->setTextInteractionFlags(Qt::TextSelectableByMouse);
    lay->addWidget(path);

    connect(radio, &QRadioButton::toggled, this, [this](bool) { updateInstallButton(); });
    return row;
}

void ConnectDialog::addManualRow()
{
    auto *row = new QFrame(m_rowsHost);
    row->setObjectName("ConnectRow");
    auto *lay = new QVBoxLayout(row);
    lay->setContentsMargins(12, 9, 12, 9);
    lay->setSpacing(4);

    auto *top = new QHBoxLayout;
    top->setSpacing(8);
    m_manualRadio = new QRadioButton(tr("其他 / 免安装版（e服）"), row);
    m_manualRadio->setCursor(Qt::PointingHandCursor);
    m_group->addButton(m_manualRadio);
    top->addWidget(m_manualRadio);
    top->addStretch();
    m_manualStatus = new QLabel(tr("未安装"), row);
    m_manualStatus->setObjectName("RowStatus");
    top->addWidget(m_manualStatus);
    lay->addLayout(top);

    auto *line = new QHBoxLayout;
    line->setSpacing(8);
    line->setContentsMargins(24, 0, 0, 0);
    m_manualPath = new QLineEdit(row);
    m_manualPath->setPlaceholderText(tr("游戏根目录（包含 muv_luv_girlsgarden*_Data）"));
    line->addWidget(m_manualPath, 1);
    m_btnBrowse = new QPushButton(tr("浏览…"), row);
    m_btnBrowse->setObjectName("Ghost");
    m_btnBrowse->setCursor(Qt::PointingHandCursor);
    line->addWidget(m_btnBrowse);
    lay->addLayout(line);

    m_manualError = new QLabel(row);
    m_manualError->setObjectName("RowPath");
    m_manualError->setContentsMargins(24, 0, 0, 0);
    m_manualError->setWordWrap(true);
    lay->addWidget(m_manualError);

    connect(m_manualPath, &QLineEdit::textChanged, this, [this](const QString &text) {
        m_manualText = text;
        // 用户开始输入 e服 路径时自动选中这一行
        if (!text.trimmed().isEmpty() && m_manualRadio && !m_manualRadio->isChecked())
            m_manualRadio->setChecked(true);
        updateManualState();
        updateInstallButton();
    });
    connect(m_manualRadio, &QRadioButton::toggled, this, [this] {
        updateManualState();
        updateInstallButton();
    });
    connect(m_btnBrowse, &QPushButton::clicked, this, [this] {
        QString start = m_manualPath->text().trimmed();
        if (start.isEmpty() || !QFileInfo::exists(start))
            start = QDir::rootPath();
        const QString picked = QFileDialog::getExistingDirectory(this, tr("选择游戏目录"), start);
        if (picked.isEmpty())
            return;
        m_manualPath->setText(QDir::toNativeSeparators(QDir::cleanPath(picked)));
        m_manualRadio->setChecked(true);
    });

    // 已安装记录指向的目录不在候选里（例如 e服被移动过），直接填到输入框
    const QString markerDir = readMarkerGameDir(m_distDir);
    if (!markerDir.isEmpty())
    {
        bool inCands = false;
        for (const Candidate &c : m_cands)
            if (c.path.compare(QDir::cleanPath(markerDir), Qt::CaseInsensitive) == 0)
                inCands = true;
        if (!inCands && m_manualPath->text().isEmpty())
            m_manualPath->setText(QDir::toNativeSeparators(QDir::cleanPath(markerDir)));
    }
    // 重新检测前用户手输的路径要保留
    if (!m_manualText.isEmpty() && m_manualPath->text().isEmpty())
        m_manualPath->setText(m_manualText);

    m_rowsLayout->insertWidget(m_rowsLayout->count() - 1, row);
}

void ConnectDialog::selectDefault()
{
    if (m_radios.isEmpty())
    {
        if (m_manualRadio)
            m_manualRadio->setChecked(true);
        return;
    }

    // 1) 工具所在游戏（preferred） 2) 已联接本工具的 3) 第一个
    QString target = m_preferred;
    if (target.isEmpty())
    {
        for (const Candidate &c : m_cands)
            if (c.linked)
            {
                target = c.path;
                break;
            }
    }
    if (target.isEmpty())
        target = m_cands.first().path;

    for (int i = 0; i < m_cands.size() && i < m_radios.size(); ++i)
    {
        if (m_cands[i].path.compare(QDir::cleanPath(target), Qt::CaseInsensitive) == 0)
        {
            m_radios[i]->setChecked(true);
            return;
        }
    }
    m_radios.first()->setChecked(true);
}

QString ConnectDialog::platformLabel(const QString &platform) const
{
    if (platform == QLatin1String("steam"))
        return tr("Steam 版");
    if (platform == QLatin1String("dmm"))
        return tr("DMM 版");
    if (platform == QLatin1String("local"))
        return tr("当前目录所在的游戏");
    return tr("其他");
}

QString ConnectDialog::candidateStatus(const Candidate &c, QString *state) const
{
    const auto set = [state](const char *s) {
        if (state)
            *state = QString::fromLatin1(s);
    };
    if (c.running && c.linked)
    {
        set("warn");
        return tr("已安装 · 游戏运行中");
    }
    if (c.running)
    {
        set("bad");
        return tr("游戏运行中，请先退出");
    }
    if (c.linked)
    {
        set("ok");
        return tr("已安装（本工具）");
    }
    if (c.bepinex)
    {
        set("warn");
        return tr("已安装（其他副本）");
    }
    set("muted");
    return tr("未安装");
}

QString ConnectDialog::manualValidation(const QString &path, QString *dataDir) const
{
    if (path.isEmpty())
        return QString();
    const QDir dir(path);
    if (!dir.exists())
        return tr("路径不存在");
    const QStringList data =
        dir.entryList({QStringLiteral("muv_luv_girlsgarden*_Data")}, QDir::Dirs | QDir::NoDotAndDotDot);
    if (data.isEmpty())
        return tr("这个目录里没有 muv_luv_girlsgarden*_Data");
    if (dataDir)
        *dataDir = data.first();
    return QString();
}

void ConnectDialog::updateManualState()
{
    if (!m_manualPath || !m_manualError || !m_manualStatus)
        return;

    const QString path = cleanPathText(m_manualPath->text());
    QString dataDir;
    const QString error = manualValidation(path, &dataDir);

    QString state = QStringLiteral("muted");
    if (path.isEmpty())
    {
        m_manualError->setText(QString());
        m_manualError->setVisible(false);
        m_manualStatus->setText(tr("未安装"));
    }
    else if (!error.isEmpty())
    {
        m_manualError->setText(error);
        m_manualError->setVisible(true);
        state = QStringLiteral("bad");
        m_manualStatus->setText(tr("路径无效"));
    }
    else
    {
        m_manualError->setText(tr("检测到 %1").arg(dataDir));
        m_manualError->setVisible(true);
        state = QStringLiteral("ok");
        const bool installed = readMarkerGameDir(m_distDir).compare(path, Qt::CaseInsensitive) == 0
                               || hasBepInEx(path);
        m_manualStatus->setText(installed ? tr("已安装") : tr("未安装"));
    }
    m_manualStatus->setProperty("state", state);
    m_manualStatus->style()->unpolish(m_manualStatus);
    m_manualStatus->style()->polish(m_manualStatus);
    m_manualError->setProperty("state", state);
    m_manualError->style()->unpolish(m_manualError);
    m_manualError->style()->polish(m_manualError);
}

bool ConnectDialog::manualSelected() const
{
    return m_manualRadio && m_manualRadio->isChecked();
}

QString ConnectDialog::selectedPath() const
{
    if (manualSelected())
    {
        if (!m_manualPath)
            return QString();
        return cleanPathText(m_manualPath->text());
    }
    for (int i = 0; i < m_radios.size() && i < m_cands.size(); ++i)
        if (m_radios[i]->isChecked())
            return m_cands[i].path;
    return QString();
}

void ConnectDialog::updateInstallButton()
{
    if (!m_btnInstall)
        return;
    if (m_installing || m_detecting || m_script.isEmpty())
    {
        m_btnInstall->setEnabled(false);
        if (m_btnRemoveLink)
            m_btnRemoveLink->setEnabled(false);
        if (m_btnUninstall)
            m_btnUninstall->setEnabled(false);
        return;
    }

    const QString path = selectedPath();
    bool ok = !path.isEmpty();

    if (manualSelected())
    {
        ok = ok && manualValidation(path).isEmpty();
    }
    else
    {
        for (int i = 0; i < m_radios.size() && i < m_cands.size(); ++i)
            if (m_radios[i]->isChecked() && m_cands[i].running)
                ok = false;
    }
    m_btnInstall->setEnabled(ok);
    if (m_btnRemoveLink)
        m_btnRemoveLink->setEnabled(ok);
    if (m_btnUninstall)
        m_btnUninstall->setEnabled(ok && !m_uninstallScript.isEmpty());

    if (m_manualPath)
        m_manualPath->setEnabled(!m_installing && !m_detecting);
    if (m_btnBrowse)
        m_btnBrowse->setEnabled(!m_installing && !m_detecting);
}

void ConnectDialog::startInstall()
{
    const QString path = selectedPath();
    if (path.isEmpty() || m_script.isEmpty() || m_installing || m_detecting)
        return;

    if (manualSelected())
    {
        const QString error = manualValidation(path);
        if (!error.isEmpty())
        {
            showFailure(error);
            return;
        }
    }

    m_gameDir = path;
    startJob(QStringLiteral("install"), m_script,
             {QStringLiteral("-GameDir"), m_gameDir,
              QStringLiteral("-NoShortcut"), QStringLiteral("-Json")});
}

void ConnectDialog::startRemoveLink()
{
    const QString path = selectedPath();
    if (path.isEmpty() || m_script.isEmpty() || m_installing || m_detecting)
        return;

    const auto answer = QMessageBox::question(
        this, tr("删除联接"),
        tr("只删除这个游戏目录里的插件联接？\n\n%1\n\n"
           "保留 bot\\dist、config.json、rules.txt 和 BepInEx；不会动游戏本体文件。\n"
           "游戏需要先退出。")
            .arg(path),
        QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
    if (answer != QMessageBox::Yes)
        return;

    m_gameDir = path;
    startJob(QStringLiteral("remove-link"), m_script,
             {QStringLiteral("-RemoveLink"),
              QStringLiteral("-GameDir"), m_gameDir,
              QStringLiteral("-NoShortcut"), QStringLiteral("-Json")});
}

void ConnectDialog::startUninstall()
{
    const QString path = selectedPath();
    if (path.isEmpty() || m_installing || m_detecting)
        return;
    if (m_uninstallScript.isEmpty())
    {
        showFailure(tr("找不到 uninstall.ps1。请把配置器放在 AutoFarm 文件夹里运行。"));
        return;
    }

    const auto answer = QMessageBox::question(
        this, tr("卸载"),
        tr("卸载这个游戏里的 AutoFarm？\n\n%1\n\n"
           "会删除：插件联接、桌面快捷方式，以及安装包放进游戏目录的 BepInEx 文件"
           "（按安装记录逐个校验哈希）。\n"
           "会保留：汉化补丁等第三方插件、游戏本体；AutoFarm 文件夹本身也不删。\n\n"
           "游戏需要先退出。")
            .arg(path),
        QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
    if (answer != QMessageBox::Yes)
        return;

    m_gameDir = path;
    startJob(QStringLiteral("uninstall"), m_uninstallScript,
             {QStringLiteral("-GameDir"), m_gameDir, QStringLiteral("-Json")});
}

void ConnectDialog::startJob(const QString &kind, const QString &script, const QStringList &extraArgs)
{
    m_jobKind = kind;
    m_jobTitle = kind == QLatin1String("remove-link") ? tr("删除联接")
               : kind == QLatin1String("uninstall")   ? tr("卸载")
                                                      : tr("安装");
    m_installing = true;
    m_done = false;
    m_error.clear();
    m_buf.clear();
    m_log->clear();
    m_log->setVisible(true);
    m_progress->setVisible(true);
    m_progress->setText(kind == QLatin1String("install")     ? tr("安装中…")
                       : kind == QLatin1String("remove-link") ? tr("正在删除联接…")
                                                              : tr("卸载中…"));
    setHint(QString());
    setBusy(true);
    m_btnCancel->setEnabled(false);

    m_logFile = newTempLog(kind);
    m_logPos = 0;

    m_proc = new QProcess(this);
    QProcess *proc = m_proc;
    proc->setProgram(powershellPath());

    QStringList args{QStringLiteral("-NoProfile"), QStringLiteral("-NonInteractive"),
                     QStringLiteral("-ExecutionPolicy"), QStringLiteral("Bypass"),
                     QStringLiteral("-File"), script};
    args += extraArgs;
    proc->setArguments(args);
    proc->setProcessChannelMode(QProcess::MergedChannels);
    proc->setStandardInputFile(QProcess::nullDevice());
    proc->setStandardOutputFile(m_logFile);
    proc->setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *args) {
        args->flags |= CREATE_NO_WINDOW;
    });
    connect(proc, &QProcess::errorOccurred, this, [this, proc](QProcess::ProcessError e) {
        if (proc != m_proc)
            return;
        if (e == QProcess::FailedToStart && m_installing)
        {
            m_installing = false;
            m_poll->stop();
            QFile::remove(m_logFile);
            m_logFile.clear();
            m_logPos = 0;
            setBusy(false);
            m_btnCancel->setEnabled(true);
            showFailure(tr("无法启动 PowerShell：%1").arg(proc->errorString()), m_jobTitle);
            proc->deleteLater();
            if (m_proc == proc)
                m_proc = nullptr;
        }
    });
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int code, QProcess::ExitStatus) {
                if (proc != m_proc)
                    return;
                onJobFinished(code);
            });

    m_timeout->start(600000);
    m_poll->start();
    proc->start();
}

QString ConnectDialog::newTempLog(const QString &tag)
{
    QStringList dirs;
    const QString temp = QStandardPaths::writableLocation(QStandardPaths::TempLocation);
    if (!temp.isEmpty())
        dirs << temp;
    dirs << QDir::tempPath() << m_appDir;
    for (const QString &dir : dirs)
    {
        if (dir.isEmpty())
            continue;
        QDir().mkpath(dir);
        const QString path = QDir(dir).filePath(
            QStringLiteral("mlgg-connect-%1-%2.log").arg(tag).arg(QCoreApplication::applicationPid()));
        QFile probe(path);
        if (probe.open(QIODevice::WriteOnly | QIODevice::Truncate))
        {
            probe.close();
            return path;
        }
    }
    return QDir(m_appDir).filePath(QStringLiteral("mlgg-connect.log"));
}

QByteArray ConnectDialog::takeOutputChunk()
{
    if (m_logFile.isEmpty())
        return QByteArray();
    QFile f(m_logFile);
    if (!f.open(QIODevice::ReadOnly))
        return QByteArray();
    // PowerShell 先把整个文件截断再写；文件变短说明是新一轮，重置读取位置
    if (m_logPos > f.size())
    {
        m_logPos = 0;
        m_buf.clear();
    }
    f.seek(m_logPos);
    const QByteArray chunk = f.readAll();
    m_logPos = f.pos();
    return chunk;
}

void ConnectDialog::drainInstallOutput()
{
    const QByteArray chunk = takeOutputChunk();
    if (chunk.isEmpty())
        return;
    m_buf += chunk;
    int idx = -1;
    while ((idx = m_buf.indexOf('\n')) >= 0)
    {
        handleLine(QString::fromUtf8(m_buf.left(idx)).trimmed());
        m_buf.remove(0, idx + 1);
    }
}

void ConnectDialog::handleLine(const QString &line)
{
    if (line.isEmpty())
        return;

    bool isEvent = false;
    if (line.startsWith(QLatin1Char('{')))
    {
        QJsonParseError err{};
        const QJsonDocument doc = QJsonDocument::fromJson(line.toUtf8(), &err);
        if (err.error == QJsonParseError::NoError && doc.isObject())
        {
            const QJsonObject o = doc.object();
            const QString type = o.value(QStringLiteral("type")).toString();
            if (type == QLatin1String("step"))
            {
                isEvent = true;
                m_progress->setText(tr("正在：%1").arg(o.value(QStringLiteral("text")).toString()));
            }
            else if (type == QLatin1String("error"))
            {
                isEvent = true;
                m_error = o.value(QStringLiteral("message")).toString();
            }
            else if (type == QLatin1String("done"))
            {
                isEvent = true;
                m_done = true;
                m_progress->setText(tr("%1完成").arg(m_jobTitle));
            }
        }
    }

    if (!isEvent)
        appendLog(line);
}

void ConnectDialog::onJobFinished(int exitCode)
{
    m_timeout->stop();
    m_poll->stop();
    if (!m_proc)
        return;

    drainInstallOutput();
    if (!m_buf.trimmed().isEmpty())
    {
        handleLine(QString::fromUtf8(m_buf).trimmed());
        m_buf.clear();
    }
    QFile::remove(m_logFile);
    m_logFile.clear();
    m_logPos = 0;
    m_proc->deleteLater();
    m_proc = nullptr;

    const QString kind = m_jobKind;
    m_jobKind.clear();
    m_installing = false;
    m_btnCancel->setEnabled(true);

    if (exitCode == 0 && m_done)
    {
        QMessageBox box(this);
        box.setWindowTitle(m_jobTitle + tr("完成"));
        box.setIcon(QMessageBox::Information);
        box.setTextFormat(Qt::RichText);

        if (kind == QLatin1String("install"))
        {
            box.setText(tr("<b style='font-size:14px'>已连接游戏</b><br/><br/>"
                           "<span style='color:#c9d6e4'>游戏目录：</span>%1")
                            .arg(m_gameDir.toHtmlEscaped()));
            box.setInformativeText(tr("请启动游戏。插件加载后，标题栏状态会变为「已连接」。\n"
                                      "第一次启动要生成 interop，可能需要 1–5 分钟。"));
            box.setStandardButtons(QMessageBox::Ok);
            box.exec();
            accept();
            return;
        }

        if (kind == QLatin1String("remove-link"))
        {
            box.setText(tr("<b style='font-size:14px'>已删除插件联接</b><br/><br/>"
                           "<span style='color:#c9d6e4'>游戏目录：</span>%1")
                            .arg(m_gameDir.toHtmlEscaped()));
            box.setInformativeText(tr("bot\\dist、config.json、rules.txt 都还在；"
                                      "重新点「安装」即可再连上。"));
        }
        else
        {
            box.setText(tr("<b style='font-size:14px'>卸载完成</b><br/><br/>"
                           "<span style='color:#c9d6e4'>游戏目录：</span>%1")
                            .arg(m_gameDir.toHtmlEscaped()));
            box.setInformativeText(tr("安装包放进游戏目录的 BepInEx 已按安装记录清理；"
                                      "汉化补丁等第三方插件保留。\n"
                                      "AutoFarm 文件夹本身没有删，不需要时手动删掉即可。"));
        }
        box.setStandardButtons(QMessageBox::Ok);
        box.exec();
        startDetect();   // 刷新联接/安装状态
        return;
    }

    setBusy(false);
    const QString msg = !m_error.isEmpty()
                            ? m_error
                            : tr("%1脚本退出码：%2").arg(m_jobTitle, QString::number(exitCode));
    m_progress->setText(m_jobTitle + tr("失败"));
    showFailure(msg, m_jobTitle);
}

void ConnectDialog::showFailure(const QString &message, const QString &title)
{
    setHint(message, "bad");
    QMessageBox box(this);
    box.setWindowTitle(title.isEmpty() ? tr("安装失败") : (title + tr("失败")));
    box.setIcon(QMessageBox::Warning);
    box.setText(message);
    box.setInformativeText(tr("详细输出在下面的日志里。"));
    box.setStandardButtons(QMessageBox::Ok);
    box.exec();
}

void ConnectDialog::appendLog(const QString &text)
{
    if (!m_log)
        return;
    m_log->appendPlainText(text);
}

void ConnectDialog::setBusy(bool busy)
{
    m_btnDetect->setEnabled(!busy);
    m_btnInstall->setEnabled(!busy);
    if (m_btnRemoveLink)
        m_btnRemoveLink->setEnabled(!busy);
    if (m_btnUninstall)
        m_btnUninstall->setEnabled(!busy);
    for (QRadioButton *r : m_radios)
        r->setEnabled(!busy);
    if (m_manualRadio)
        m_manualRadio->setEnabled(!busy);
    if (m_manualPath)
        m_manualPath->setEnabled(!busy);
    if (m_btnBrowse)
        m_btnBrowse->setEnabled(!busy);
    m_btnCancel->setEnabled(true);
    if (!busy)
        updateInstallButton();
}

void ConnectDialog::reject()
{
    // 安装中不允许关窗：PowerShell 被强行结束会留下半套 BepInEx/联接。
    if (m_installing)
        return;
    QDialog::reject();
}
