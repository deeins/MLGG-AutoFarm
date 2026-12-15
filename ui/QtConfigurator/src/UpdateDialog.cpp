#include "UpdateDialog.h"

#include <QApplication>
#include <QCheckBox>
#include <QCoreApplication>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonParseError>
#include <QLabel>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QStyle>
#include <QTimer>
#include <QUrl>
#include <QUuid>
#include <QVBoxLayout>
#include <QVariant>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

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

// 从 exe 目录往上找含 bot/dist 的目录（发布布局 = exe 目录；开发布局 = 仓库根）。
QString dirWithBotDist()
{
    QDir dir(QCoreApplication::applicationDirPath());
    for (int i = 0; i < 8; ++i)
    {
        if (QDir(dir.filePath(QStringLiteral("bot/dist"))).exists())
            return dir.absolutePath();
        if (!dir.cdUp())
            break;
    }
    return QString();
}

QString findScriptFile(const QString &name)
{
    QDir dir(QCoreApplication::applicationDirPath());
    const QString direct = dir.filePath(name);
    if (QFileInfo::exists(direct))
        return QDir::cleanPath(direct);
    for (int i = 0; i < 8; ++i)
    {
        if (!dir.cdUp())
            break;
        const QString dev = dir.filePath(QStringLiteral("packaging/") + name);
        if (QFileInfo::exists(dev))
            return QDir::cleanPath(dev);
    }
    return QString();
}

QString prefsPath()
{
    return QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral("update-prefs.json"));
}

} // namespace

UpdateDialog::UpdateDialog(QWidget *parent)
    : QDialog(parent)
{
    setWindowTitle(tr("检查更新"));
    setWindowFlag(Qt::WindowContextHelpButtonHint, false);
    setMinimumSize(560, 420);
    resize(700, 540);

    m_timeout = new QTimer(this);
    m_timeout->setSingleShot(true);
    connect(m_timeout, &QTimer::timeout, this, [this] {
        if (m_proc)
            m_proc->kill();
        // 被杀掉的进程会触发 finished → onCheckFinished，按“没有结果”处理。
    });

    buildUi();
}

UpdateDialog::~UpdateDialog()
{
    if (m_proc)
    {
        m_proc->kill();
        m_proc->waitForFinished(1000);
    }
}

void UpdateDialog::buildUi()
{
    auto *root = new QVBoxLayout(this);
    root->setContentsMargins(22, 18, 22, 16);
    root->setSpacing(10);

    m_title = new QLabel(tr("版本更新"), this);
    m_title->setObjectName("PageTitle");
    root->addWidget(m_title);

    m_currentLabel = new QLabel(tr("当前版本：v%1").arg(currentVersion()), this);
    m_currentLabel->setObjectName("Muted");
    root->addWidget(m_currentLabel);

    m_latestLabel = new QLabel(this);
    m_latestLabel->setObjectName("Muted");
    m_latestLabel->setVisible(false);
    root->addWidget(m_latestLabel);

    m_status = new QLabel(this);
    m_status->setObjectName("DialogHint");
    m_status->setWordWrap(true);
    m_status->setVisible(false);
    root->addWidget(m_status);

    m_chkPre = new QCheckBox(tr("启用预发布版（抢先体验）"), this);
    m_chkPre->setToolTip(tr("同时检测 vX.Y.Z-rc.N 这类预发布版本；预发布版可能不稳定。\n"
                            "开启后会取“版本号最大”的候选（正式版仍然优先于同号预发布）。"));
    root->addWidget(m_chkPre);

    m_chkAuto = new QCheckBox(tr("启动配置器时自动检查更新"), this);
    m_chkAuto->setToolTip(tr("默认开启。发现新版本时弹窗提示；只是提示，不会自动下载或安装。"));
    root->addWidget(m_chkAuto);

    auto *notesTitle = new QLabel(tr("更新说明"), this);
    notesTitle->setObjectName("CardTitle");
    notesTitle->setVisible(false);
    m_notes = new QPlainTextEdit(this);
    m_notes->setObjectName("LogView");
    m_notes->setReadOnly(true);
    m_notes->setMaximumHeight(190);
    m_notes->setVisible(false);
    root->addWidget(notesTitle);
    root->addWidget(m_notes);
    m_notesTitle = notesTitle;

    auto *footer = new QHBoxLayout;
    footer->setSpacing(8);

    m_btnCheck = new QPushButton(tr("检查更新"), this);
    m_btnCheck->setObjectName("Ghost");
    m_btnCheck->setCursor(Qt::PointingHandCursor);
    connect(m_btnCheck, &QPushButton::clicked, this, [this] { startCheck(false); });
    footer->addWidget(m_btnCheck);
    footer->addStretch();

    m_btnSkip = new QPushButton(tr("跳过此版本"), this);
    m_btnSkip->setObjectName("Ghost");
    m_btnSkip->setCursor(Qt::PointingHandCursor);
    m_btnSkip->setToolTip(tr("自动提示里不再提醒这个版本；手动检查仍会显示。"));
    connect(m_btnSkip, &QPushButton::clicked, this, [this] {
        if (!m_updateAvailable)
            return;
        Prefs p = loadPrefs();
        p.skippedVersion = m_latestVersion;
        savePrefs(p);
        setStatus(tr("已跳过 v%1（启动时不再自动提示）").arg(m_latestVersion));
    });
    footer->addWidget(m_btnSkip);

    m_btnRelease = new QPushButton(tr("打开发布页"), this);
    m_btnRelease->setObjectName("Ghost");
    m_btnRelease->setCursor(Qt::PointingHandCursor);
    connect(m_btnRelease, &QPushButton::clicked, this, [this] {
        if (!m_htmlUrl.isEmpty())
            QDesktopServices::openUrl(QUrl(m_htmlUrl));
    });
    footer->addWidget(m_btnRelease);

    m_btnClose = new QPushButton(tr("关闭"), this);
    m_btnClose->setObjectName("Ghost");
    m_btnClose->setCursor(Qt::PointingHandCursor);
    connect(m_btnClose, &QPushButton::clicked, this, &QDialog::reject);
    footer->addWidget(m_btnClose);

    m_btnUpdate = new QPushButton(tr("立即更新"), this);
    m_btnUpdate->setObjectName("Primary");
    m_btnUpdate->setCursor(Qt::PointingHandCursor);
    m_btnUpdate->setMinimumWidth(110);
    connect(m_btnUpdate, &QPushButton::clicked, this, &UpdateDialog::launchUpdate);
    footer->addWidget(m_btnUpdate);

    root->addLayout(footer);

    const Prefs p = loadPrefs();
    m_chkPre->setChecked(p.prerelease);
    m_chkAuto->setChecked(p.autoCheck);

    connect(m_chkPre, &QCheckBox::toggled, this, [this](bool on) {
        Prefs np = loadPrefs();
        np.prerelease = on;
        savePrefs(np);
        if (m_checking)
            return;
        startCheck(false);
    });
    connect(m_chkAuto, &QCheckBox::toggled, this, [this](bool on) {
        Prefs np = loadPrefs();
        np.autoCheck = on;
        savePrefs(np);
    });

    refreshButtons();
}

void UpdateDialog::setStatus(const QString &text, const char *state)
{
    m_status->setText(text);
    m_status->setVisible(!text.isEmpty());
    if (state)
        m_status->setProperty("state", state);
    else
        m_status->setProperty("state", QVariant());
    m_status->style()->unpolish(m_status);
    m_status->style()->polish(m_status);
}

void UpdateDialog::refreshButtons()
{
    if (m_btnCheck)
        m_btnCheck->setEnabled(!m_checking);
    if (m_chkPre)
        m_chkPre->setEnabled(!m_checking);
    if (m_chkAuto)
        m_chkAuto->setEnabled(!m_checking);
    if (m_btnUpdate)
        m_btnUpdate->setEnabled(!m_checking && m_updateAvailable && canApplyUpdate());
    if (m_btnSkip)
        m_btnSkip->setEnabled(!m_checking && m_updateAvailable);
    if (m_btnRelease)
        m_btnRelease->setEnabled(!m_checking && !m_htmlUrl.isEmpty());
}

QString UpdateDialog::channel() const
{
    return m_chkPre && m_chkPre->isChecked() ? QStringLiteral("beta") : QStringLiteral("stable");
}

QString UpdateDialog::findUpdateScript() const
{
    return findScriptFile(QStringLiteral("update.ps1"));
}

QString UpdateDialog::findAppDir() const
{
    return dirWithBotDist();
}

QString UpdateDialog::currentVersion() const
{
    const QString appDir = findAppDir();
    if (appDir.isEmpty())
        return QStringLiteral("?");
    const QFileInfo bi(QDir(appDir).filePath(QStringLiteral("build-info.json")));
    if (bi.exists())
    {
        QFile f(bi.absoluteFilePath());
        if (f.open(QIODevice::ReadOnly))
        {
            const QJsonDocument doc = QJsonDocument::fromJson(f.readAll());
            const QString v = doc.object().value(QStringLiteral("version")).toString();
            if (!v.isEmpty())
                return v;
        }
    }
    QFile f(QDir(appDir).filePath(QStringLiteral("VERSION")));
    if (f.open(QIODevice::ReadOnly))
        return QString::fromUtf8(f.readAll()).trimmed();
    return QStringLiteral("?");
}

bool UpdateDialog::canApplyUpdate() const
{
    if (findUpdateScript().isEmpty())
        return false;
    const QString appDir = findAppDir();
    if (appDir.isEmpty())
        return false;
    return QFileInfo::exists(QDir(appDir).filePath(QStringLiteral("build-info.json")));
}

UpdateDialog::Prefs UpdateDialog::loadPrefs()
{
    Prefs p;
    QFile f(prefsPath());
    if (!f.open(QIODevice::ReadOnly))
        return p;
    QJsonParseError err{};
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (err.error != QJsonParseError::NoError || !doc.isObject())
        return p;
    const QJsonObject o = doc.object();
    p.prerelease = o.value(QStringLiteral("prerelease")).toBool(false);
    p.autoCheck = o.value(QStringLiteral("autoCheck")).toBool(true);
    p.skippedVersion = o.value(QStringLiteral("skippedVersion")).toString();
    return p;
}

void UpdateDialog::savePrefs(const Prefs &p)
{
    QJsonObject o;
    o.insert(QStringLiteral("prerelease"), p.prerelease);
    o.insert(QStringLiteral("autoCheck"), p.autoCheck);
    o.insert(QStringLiteral("skippedVersion"), p.skippedVersion);
    QFile f(prefsPath());
    if (f.open(QIODevice::WriteOnly | QIODevice::Truncate))
        f.write(QJsonDocument(o).toJson(QJsonDocument::Indented));
}

bool UpdateDialog::autoCheckEnabled()
{
    return loadPrefs().autoCheck;
}

void UpdateDialog::startCheck(bool silent)
{
    if (m_checking)
        return;
    m_silent = silent;

    const QString script = findUpdateScript();
    const QString appDir = findAppDir();
    if (script.isEmpty() || appDir.isEmpty())
    {
        onCheckFailed(tr("找不到 update.ps1 或 AutoFarm 目录，无法检查更新。"));
        return;
    }

    m_currentLabel->setText(tr("当前版本：v%1").arg(currentVersion()));
    m_updateAvailable = false;
    m_latestVersion.clear();
    m_latestPrerelease = false;
    m_htmlUrl.clear();
    m_latestLabel->setVisible(false);
    m_notes->setVisible(false);
    m_notesTitle->setVisible(false);
    m_checking = true;
    setStatus(tr("正在检查更新…"));
    refreshButtons();

    m_out.clear();

    m_proc = new QProcess(this);
    QProcess *proc = m_proc;
    proc->setProgram(powershellPath());
    proc->setArguments({QStringLiteral("-NoProfile"), QStringLiteral("-NonInteractive"),
                        QStringLiteral("-ExecutionPolicy"), QStringLiteral("Bypass"),
                        QStringLiteral("-File"), script,
                        QStringLiteral("-Check"), QStringLiteral("-Json"),
                        QStringLiteral("-Channel"), channel(),
                        QStringLiteral("-AppDir"), appDir});
    proc->setProcessChannelMode(QProcess::MergedChannels);
    proc->setStandardInputFile(QProcess::nullDevice());
    proc->setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *args) {
#ifdef Q_OS_WIN
        args->flags |= CREATE_NO_WINDOW;
#endif
    });
    connect(proc, &QProcess::readyReadStandardOutput, this, [this, proc] {
        if (proc == m_proc)
            m_out += proc->readAllStandardOutput();
    });

    connect(proc, &QProcess::errorOccurred, this, [this, proc](QProcess::ProcessError e) {
        if (proc != m_proc)
            return;
        if (e == QProcess::FailedToStart)
        {
            m_checking = false;
            m_timeout->stop();
            proc->deleteLater();
            m_proc = nullptr;
            onCheckFailed(tr("无法启动 PowerShell：%1").arg(proc->errorString()));
        }
    });
    connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, proc](int, QProcess::ExitStatus) {
                if (proc != m_proc)
                    return;
                onCheckFinished();
            });
    m_timeout->start(60000);
    proc->start();
}

void UpdateDialog::onCheckFinished()
{
    m_timeout->stop();
    if (!m_proc)
        return;
    m_proc->deleteLater();
    m_proc = nullptr;
    m_checking = false;

    // 结果从 stdout 的事件流里取（最后一条 type=result 的 JSON）；脚本同时会输出
    // 人类可读的日志行，解析不了的行只当错误详情。
    QJsonObject root;
    const QList<QByteArray> lines = m_out.split('\n');
    for (int i = lines.size() - 1; i >= 0; --i)
    {
        const QByteArray line = lines[i].trimmed();
        if (!line.startsWith('{'))
            continue;
        QJsonParseError err{};
        const QJsonDocument doc = QJsonDocument::fromJson(line, &err);
        if (err.error != QJsonParseError::NoError || !doc.isObject())
            continue;
        const QJsonObject o = doc.object();
        const QString type = o.value(QStringLiteral("type")).toString();
        if (type == QLatin1String("result"))
        {
            root = o;
            break;
        }
        if (type == QLatin1String("error") && root.isEmpty())
            root = o;
    }
    QString logTail = QString::fromUtf8(m_out.right(800)).trimmed();
    m_out.clear();

    if (root.value(QStringLiteral("ok")).toBool(false) || root.contains(QStringLiteral("updateAvailable")))
    {
        applyResult(root);
        return;
    }
    QString msg = root.value(QStringLiteral("message")).toString();
    if (msg.isEmpty())
        msg = root.value(QStringLiteral("error")).toString();
    if (msg.isEmpty())
        msg = logTail.isEmpty() ? tr("检查更新失败（没有返回结果）。") : logTail;
    onCheckFailed(msg);
}

void UpdateDialog::onCheckFailed(const QString &message)
{
    m_checking = false;
    m_updateAvailable = false;
    refreshButtons();
    setStatus(message, "bad");
    if (m_silent)
    {
        m_silent = false;
        deleteLater();
    }
}

void UpdateDialog::applyResult(const QJsonObject &root)
{
    const QString latest = root.value(QStringLiteral("latest")).toString();
    const QString current = root.value(QStringLiteral("current")).toString();
    if (!current.isEmpty())
        m_currentLabel->setText(tr("当前版本：v%1").arg(current));

    m_updateAvailable = root.value(QStringLiteral("updateAvailable")).toBool();
    m_latestVersion = latest;
    m_latestPrerelease = root.value(QStringLiteral("prerelease")).toBool();
    m_htmlUrl = root.value(QStringLiteral("htmlUrl")).toString();
    const QString notes = root.value(QStringLiteral("notes")).toString().trimmed();

    QString latestText = tr("最新版本：v%1").arg(latest.isEmpty() ? QStringLiteral("?") : latest);
    if (m_latestPrerelease)
        latestText += tr("（预发布）");
    m_latestLabel->setText(latestText);
    m_latestLabel->setVisible(true);

    if (!notes.isEmpty())
    {
        m_notes->setPlainText(notes);
        m_notes->setVisible(true);
        m_notesTitle->setVisible(true);
    }
    else
    {
        m_notes->clear();
        m_notes->setVisible(false);
        m_notesTitle->setVisible(false);
    }

    if (m_updateAvailable)
        setStatus(tr("发现新版本 v%1").arg(latest), "ok");
    else
        setStatus(tr("当前已是最新版本"));
    refreshButtons();

    if (m_silent)
    {
        m_silent = false;
        const Prefs p = loadPrefs();
        if (m_updateAvailable && m_latestVersion != p.skippedVersion)
        {
            show();
            raise();
            activateWindow();
        }
        else
        {
            deleteLater();
        }
    }
}

void UpdateDialog::launchUpdate()
{
    if (m_checking || !m_updateAvailable)
        return;
    const QString script = findUpdateScript();
    const QString appDir = findAppDir();
    if (script.isEmpty() || !canApplyUpdate())
    {
        QMessageBox::warning(this, tr("无法更新"),
                             tr("当前目录不是完整的 AutoFarm 安装（缺少 build-info.json 或 update.ps1），无法自动更新。"));
        return;
    }

    Prefs p = loadPrefs();
    p.prerelease = m_chkPre->isChecked();
    p.autoCheck = m_chkAuto->isChecked();
    savePrefs(p);

    const auto answer = QMessageBox::question(
        this, tr("立即更新"),
        tr("将关闭配置器并更新到 v%1。\n\n请确认游戏已经退出；更新期间不要启动游戏。\n\n继续？")
            .arg(m_latestVersion),
        QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
    if (answer != QMessageBox::Yes)
        return;

    const QStringList args{QStringLiteral("-NoProfile"), QStringLiteral("-ExecutionPolicy"), QStringLiteral("Bypass"),
                           QStringLiteral("-File"), script,
                           QStringLiteral("-Channel"), channel(),
                           QStringLiteral("-AppDir"), appDir,
                           QStringLiteral("-WaitPid"), QString::number(QCoreApplication::applicationPid()),
                           QStringLiteral("-Yes")};
    if (!QProcess::startDetached(powershellPath(), args, QCoreApplication::applicationDirPath()))
    {
        QMessageBox::warning(this, tr("无法更新"), tr("无法启动更新程序（powershell / update.ps1）。"));
        return;
    }
    emit updateLaunched();
    accept();
}
