#include "ScoringClient.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonParseError>
#include <QProcess>
#include <QProcessEnvironment>
#include <QStandardPaths>
#include <QStringConverter>
#include <QTextStream>
#include <QTimer>

namespace
{

QString readAllAndRemove(const QString &path)
{
    QFile file(path);
    QString text;
    if (file.open(QIODevice::ReadOnly))
        text = QString::fromUtf8(file.readAll());
    file.close();
    QFile::remove(path);
    return text;
}

// 扫描一个目录下的 Python3* 子目录（python.org / 商店版常见布局）。
void addInstalledPythons(const QString &parent, QStringList *out)
{
    QDir dir(parent);
    if (!dir.exists())
        return;
    const QStringList subs = dir.entryList(QStringList{QStringLiteral("Python3*")},
                                           QDir::Dirs | QDir::NoDotAndDotDot,
                                           QDir::Name | QDir::Reversed);
    for (const QString &sub : subs)
    {
        const QString exe = dir.filePath(sub + QStringLiteral("/python.exe"));
        if (QFileInfo::exists(exe) && !out->contains(exe))
            out->append(exe);
    }
}

} // namespace

ScoringClient::ScoringClient(const QString &repoRoot, QObject *parent)
    : QObject(parent)
    , m_root(repoRoot)
{
    // 传入的根目录不对时（例如程序被拷到别处、按 bot/dist 推出来的层级不对），
    // 从 exe 所在目录往上找 bot/tools/scoring/scoring_api.py 纠正一次。
    const QString marker = QStringLiteral("bot/tools/scoring/scoring_api.py");
    if (!QFileInfo::exists(QDir(m_root).filePath(marker)))
    {
        QDir dir(QCoreApplication::applicationDirPath());
        for (int i = 0; i < 8; ++i)
        {
            if (QFileInfo::exists(dir.filePath(marker)))
            {
                m_root = dir.absolutePath();
                break;
            }
            if (!dir.cdUp())
                break;
        }
    }
}

QString ScoringClient::scriptPath() const
{
    return QDir(m_root).filePath(QStringLiteral("bot/tools/scoring/scoring_api.py"));
}

void ScoringClient::logLine(const QString &line)
{
    // 检测/失败信息落盘，排查时不用让用户抄 tooltip
    QFile file(QDir(QCoreApplication::applicationDirPath())
                   .filePath(QStringLiteral("scoring.log")));
    if (!file.open(QIODevice::WriteOnly | QIODevice::Append | QIODevice::Text))
        return;
    QTextStream out(&file);
    out.setEncoding(QStringConverter::Utf8);
    out << QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd HH:mm:ss "))
        << line << '\n';
}

// 找一个「真的能写」的临时目录：TEMP 可能没设、被策略限制或指向不存在的路径。
QString ScoringClient::scratchDir()
{
    if (!m_scratchDir.isEmpty())
        return m_scratchDir;

    QStringList candidates;
    candidates << QStandardPaths::writableLocation(QStandardPaths::TempLocation)
               << QDir::tempPath()
               << QCoreApplication::applicationDirPath()
               << QDir::homePath()
               << QDir::currentPath();

    for (const QString &candidate : candidates)
    {
        if (candidate.isEmpty())
            continue;
        QDir dir(candidate);
        if (!dir.exists())
            continue;
        const QString probe = dir.filePath(
            QStringLiteral(".af-write-test-%1").arg(QCoreApplication::applicationPid()));
        QFile test(probe);
        if (test.open(QIODevice::WriteOnly))
        {
            test.close();
            QFile::remove(probe);
            m_scratchDir = dir.absolutePath();
            break;
        }
    }
    if (m_scratchDir.isEmpty())
        m_scratchDir = QDir::currentPath();

    logLine(QStringLiteral("scratch = %1").arg(m_scratchDir));
    return m_scratchDir;
}

QString ScoringClient::tempFile(const QString &suffix)
{
    static int counter = 0;
    return QDir(scratchDir()).filePath(QStringLiteral("afscoring-%1-%2.%3")
                                           .arg(QCoreApplication::applicationPid())
                                           .arg(++counter)
                                           .arg(suffix));
}

// 跑一次 `import openpyxl`。先试文件重定向；重定向打不开时退回管道。
bool ScoringClient::probePython(const QString &exe, const QStringList &prefix, QString *detail)
{
    *detail = QString();

    QStringList args = prefix;
    args << QStringLiteral("-c") << QStringLiteral("import openpyxl");

    const QString outPath = tempFile(QStringLiteral("probe.txt"));
    const QString errPath = tempFile(QStringLiteral("probe.txt"));
    {
        QProcess probe;
        probe.setStandardInputFile(QProcess::nullDevice());
        probe.setStandardOutputFile(outPath);
        probe.setStandardErrorFile(errPath);
        probe.setProcessEnvironment(QProcessEnvironment::systemEnvironment());
        probe.start(exe, args);
        if (probe.waitForStarted(5000))
        {
            if (!probe.waitForFinished(15000))
            {
                probe.kill();
                probe.waitForFinished(1000);
                readAllAndRemove(outPath);
                readAllAndRemove(errPath);
                *detail = QStringLiteral("超时（15 秒）");
                return false;
            }
            const QString output =
                (readAllAndRemove(outPath) + readAllAndRemove(errPath)).trimmed();
            if (probe.exitCode() != 0)
            {
                *detail = QStringLiteral("退出码 %1：%2").arg(probe.exitCode()).arg(output.left(200));
                return false;
            }
            *detail = QStringLiteral("OK");
            return true;
        }
        logLine(QStringLiteral("  redirect failed: %1 (%2)")
                    .arg(probe.errorString(), outPath));
        readAllAndRemove(outPath);
        readAllAndRemove(errPath);
    }

    // 文件重定向不可用（TEMP 不可写/为空）→ 用管道再试一次
    QProcess pipe;
    pipe.setProcessChannelMode(QProcess::MergedChannels);
    pipe.setProcessEnvironment(QProcessEnvironment::systemEnvironment());
    pipe.start(exe, args);
    if (!pipe.waitForStarted(5000))
    {
        *detail = QStringLiteral("启动失败：") + pipe.errorString();
        return false;
    }
    if (!pipe.waitForFinished(15000))
    {
        pipe.kill();
        pipe.waitForFinished(1000);
        *detail = QStringLiteral("超时（15 秒）");
        return false;
    }
    const QString output = QString::fromUtf8(pipe.readAll()).trimmed();
    if (pipe.exitCode() != 0)
    {
        *detail = QStringLiteral("退出码 %1：%2").arg(pipe.exitCode()).arg(output.left(200));
        return false;
    }
    *detail = QStringLiteral("OK(pipe)");
    return true;
}

void ScoringClient::detectPython()
{
    if (m_detected)
        return;
    m_detected = true;
    m_python.clear();
    m_pythonPrefix.clear();
    m_diag.clear();

    // ---- 候选列表（按优先级） ----
    QStringList candidates;
    const auto add = [&candidates](const QString &path) {
        if (path.isEmpty())
            return;
        const QString clean = QDir::cleanPath(path);
        if (!candidates.contains(clean))
            candidates.append(clean);
    };

    add(qEnvironmentVariable("AF_PYTHON"));
    add(QDir(m_root).filePath(QStringLiteral("bot/tools/python/python.exe")));
    add(QDir(m_root).filePath(QStringLiteral("tools/python/python.exe")));
    add(QDir(m_root).filePath(QStringLiteral(".venv/Scripts/python.exe")));
    addInstalledPythons(qEnvironmentVariable("LOCALAPPDATA") + QStringLiteral("/Programs/Python"),
                        &candidates);
    addInstalledPythons(qEnvironmentVariable("ProgramFiles") + QStringLiteral("/Python"),
                        &candidates);
    addInstalledPythons(qEnvironmentVariable("ProgramFiles(x86)") + QStringLiteral("/Python"),
                        &candidates);
    addInstalledPythons(QStringLiteral("C:/"), &candidates);
    const QDir dsh(QDir::homePath() + QStringLiteral("/.dsh/dsh-runtimes"));
    for (const QString &name : dsh.entryList(QDir::Dirs | QDir::NoDotAndDotDot))
        add(dsh.filePath(name + QStringLiteral("/dependencies/python/python.exe")));
    for (const QString &name : QStringList{QStringLiteral("python"), QStringLiteral("python3")})
    {
        const QString found = QStandardPaths::findExecutable(name);
        if (!found.isEmpty())
            add(found);
    }

    QStringList tried;
    logLine(QStringLiteral("== detect =="));
    logLine(QStringLiteral("  root    = %1").arg(m_root));
    logLine(QStringLiteral("  script  = %1 (exists=%2)")
                .arg(scriptPath(),
                     QFileInfo::exists(scriptPath()) ? QStringLiteral("true")
                                                     : QStringLiteral("false")));
    logLine(QStringLiteral("  scratch = %1").arg(scratchDir()));

    // py 启动器：解析成真实解释器再加进候选
    const QString pyExe = QStandardPaths::findExecutable(QStringLiteral("py"));
    if (!pyExe.isEmpty())
    {
        const QString outPath = tempFile(QStringLiteral("py.txt"));
        const QString errPath = tempFile(QStringLiteral("py.txt"));
        QProcess probe;
        probe.setStandardInputFile(QProcess::nullDevice());
        probe.setStandardOutputFile(outPath);
        probe.setStandardErrorFile(errPath);
        probe.start(pyExe, QStringList{QStringLiteral("-3"), QStringLiteral("-c"),
                                       QStringLiteral("import sys;print(sys.executable)")});
        if (probe.waitForStarted(5000) && probe.waitForFinished(10000) && probe.exitCode() == 0)
        {
            const QString real = readAllAndRemove(outPath).trimmed();
            readAllAndRemove(errPath);
            if (!real.isEmpty() && QFileInfo::exists(real))
                add(real);
        }
        else
        {
            readAllAndRemove(outPath);
            readAllAndRemove(errPath);
        }
    }

    for (const QString &candidate : candidates)
    {
        const QFileInfo info(candidate);
        if (!info.exists() || !info.isFile())
        {
            logLine(QStringLiteral("  skip   %1 (missing)").arg(candidate));
            continue;
        }
        QString detail;
        if (probePython(candidate, QStringList(), &detail))
        {
            m_python = candidate;
            tried << candidate + QStringLiteral("  -> ") + detail;
            logLine(QStringLiteral("  OK     %1 (%2)").arg(candidate, detail));
            break;
        }
        tried << candidate + QStringLiteral("  -> ") + detail;
        logLine(QStringLiteral("  fail   %1 : %2").arg(candidate, detail));
    }

    if (m_python.isEmpty())
    {
        // 没找到就不缓存：用户装完 Python 后点「刷新」可以重试
        m_detected = false;
        m_diag = QStringLiteral("没找到带 openpyxl 的 Python。\n试过：\n");
        m_diag += tried.isEmpty() ? QStringLiteral("（没有候选解释器）")
                                  : tried.join(QLatin1Char('\n'));
        m_diag += QStringLiteral("\n\n修法（任选其一）：\n"
                                 "  1. 放好随包运行时：bot\\tools\\python\\python.exe\n"
                                 "  2. 自己装：python -m pip install openpyxl\n"
                                 "  3. 用环境变量指定：set AF_PYTHON=<python.exe 的完整路径>\n"
                                 "装好后点页面上的「刷新」重试。\n"
                                 "详情见同目录 scoring.log。");
        logLine(QStringLiteral("  => none found"));
        logLine(QStringLiteral("  PATH=%1").arg(qEnvironmentVariable("PATH")));
        logLine(QStringLiteral("  TEMP=%1").arg(qEnvironmentVariable("TEMP")));
        logLine(QStringLiteral("  TMP =%1").arg(qEnvironmentVariable("TMP")));
    }
    else
    {
        logLine(QStringLiteral("  chosen = %1").arg(m_python));
    }
}

bool ScoringClient::ensurePython()
{
    detectPython();
    return !m_python.isEmpty();
}

ScoringClient::Result ScoringClient::runSync(const QString &mode, const QString &table,
                                             const QJsonObject &payload, int timeoutMs,
                                             bool sync, const QStringList &extraArgs)
{
    Result result;
    detectPython();
    if (m_python.isEmpty())
    {
        result.error = m_diag;
        return result;
    }

    QStringList args = m_pythonPrefix;
    args << scriptPath() << mode;
    if (mode != QLatin1String("check"))
        args << QStringLiteral("--table") << table;
    QString payloadPath;
    if (mode == QLatin1String("preview") || mode == QLatin1String("apply"))
    {
        payloadPath = tempFile(QStringLiteral("json"));
        QFile payloadFile(payloadPath);
        if (payloadFile.open(QIODevice::WriteOnly | QIODevice::Truncate))
        {
            payloadFile.write(QJsonDocument(payload).toJson(QJsonDocument::Compact));
            payloadFile.close();
        }
        args << QStringLiteral("--json") << payloadPath;
    }
    if (sync)
    {
        args << QStringLiteral("--sync");
    }

    args << extraArgs;

    const QString outPath = tempFile(QStringLiteral("out"));
    const QString errPath = tempFile(QStringLiteral("err"));

    QProcess proc;
    proc.setWorkingDirectory(m_root);
    proc.setStandardInputFile(QProcess::nullDevice());
    proc.setStandardOutputFile(outPath);
    proc.setStandardErrorFile(errPath);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    env.insert(QStringLiteral("PYTHONIOENCODING"), QStringLiteral("utf-8"));
    proc.setProcessEnvironment(env);

    QElapsedTimer timer;
    timer.start();
    proc.start(m_python, args);
    if (!proc.waitForStarted(5000))
    {
        result.error = QStringLiteral("无法启动 Python：%1").arg(proc.errorString());
        readAllAndRemove(outPath);
        readAllAndRemove(errPath);
        if (!payloadPath.isEmpty())
            QFile::remove(payloadPath);
        return result;
    }
    if (!proc.waitForFinished(timeoutMs))
    {
        proc.kill();
        proc.waitForFinished(1000);
        result.error = QStringLiteral("Python 超时（%1 秒）").arg(timeoutMs / 1000);
        readAllAndRemove(outPath);
        readAllAndRemove(errPath);
        if (!payloadPath.isEmpty())
            QFile::remove(payloadPath);
        return result;
    }

    result.elapsedMs = timer.elapsed();
    result.exitCode = proc.exitCode();
    result.log = readAllAndRemove(errPath).trimmed();
    const QByteArray out = readAllAndRemove(outPath).toUtf8();
    if (!payloadPath.isEmpty())
        QFile::remove(payloadPath);

    QJsonParseError parseError;
    const QJsonDocument doc = QJsonDocument::fromJson(out, &parseError);
    if (doc.isObject())
        result.json = doc.object();

    result.ok = (result.exitCode == 0) && !result.json.isEmpty()
                && result.json.value(QStringLiteral("ok")).toBool();
    if (!result.ok)
    {
        result.error = result.json.value(QStringLiteral("error")).toString();
        if (result.error.isEmpty())
        {
            const QJsonObject syncInfo = result.json.value(QStringLiteral("sync")).toObject();
            const QString syncLog = syncInfo.value(QStringLiteral("log")).toString().trimmed();
            if (!syncLog.isEmpty())
                result.error = syncLog;
        }
        if (result.error.isEmpty())
            result.error = result.log.isEmpty()
                               ? QStringLiteral("退出码 %1").arg(result.exitCode)
                               : result.log;
    }
    return result;
}

void ScoringClient::dump(const QString &table)
{
    QStringList args;
    args << scriptPath() << QStringLiteral("dump") << QStringLiteral("--table") << table;
    startRun(args, QStringLiteral("dump"), table);
}

void ScoringClient::check()
{
    QStringList args;
    args << scriptPath() << QStringLiteral("check");
    startRun(args, QStringLiteral("check"), QString());
}

void ScoringClient::startRun(const QStringList &args, const QString &mode, const QString &table)
{
    detectPython();
    if (m_python.isEmpty())
    {
        Result result;
        result.error = m_diag;
        const QString pendingMode = mode;
        QTimer::singleShot(0, this, [this, pendingMode, result] {
            if (pendingMode == QLatin1String("check"))
                emit checkFinished(result);
            else
                emit finished(QString(), result);
        });
        return;
    }

    cancel();

    m_pendingMode = mode;
    m_pendingTable = table;
    m_pendingSince = QDateTime::currentMSecsSinceEpoch();
    m_timedOut = false;
    m_usingPipes = false;
    m_outPath.clear();
    m_errPath.clear();

    const auto prepare = [this]() {
        m_proc->setWorkingDirectory(m_root);
        QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
        env.insert(QStringLiteral("PYTHONIOENCODING"), QStringLiteral("utf-8"));
        m_proc->setProcessEnvironment(env);
    };

    // 先试文件重定向
    m_proc = new QProcess(this);
    prepare();
    m_proc->setStandardInputFile(QProcess::nullDevice());
    m_outPath = tempFile(QStringLiteral("out"));
    m_errPath = tempFile(QStringLiteral("err"));
    m_proc->setStandardOutputFile(m_outPath);
    m_proc->setStandardErrorFile(m_errPath);
    m_proc->start(m_python, QStringList(m_pythonPrefix) + args);

    if (!m_proc->waitForStarted(5000))
    {
        logLine(QStringLiteral("dump start(redirect) failed: %1").arg(m_proc->errorString()));
        delete m_proc;
        m_proc = nullptr;
        QFile::remove(m_outPath);
        QFile::remove(m_errPath);
        // 退回管道（TEMP 不可写时）
        m_usingPipes = true;
        m_proc = new QProcess(this);
        prepare();
        m_proc->setProcessChannelMode(QProcess::MergedChannels);
        m_proc->start(m_python, QStringList(m_pythonPrefix) + args);
        if (!m_proc->waitForStarted(5000))
        {
            const QString err = m_proc->errorString();
            m_proc->deleteLater();
            m_proc = nullptr;
            Result result;
            result.error = QStringLiteral("无法启动 Python：%1").arg(err);
            if (m_pendingMode == QLatin1String("check"))
                emit checkFinished(result);
            else
                emit finished(table, result);
            return;
        }
    }

    m_timeout = new QTimer(this);
    m_timeout->setSingleShot(true);
    connect(m_timeout, &QTimer::timeout, this, [this] {
        if (m_proc)
        {
            m_timedOut = true;
            m_proc->kill();
        }
    });
    m_timeout->start(mode == QLatin1String("check") ? 90000 : 20000);

    connect(m_proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this](int, QProcess::ExitStatus) {
                QProcess *proc = m_proc;
                if (!proc)
                    return;
                m_proc = nullptr;
                if (m_timeout)
                {
                    m_timeout->stop();
                    m_timeout->deleteLater();
                    m_timeout = nullptr;
                }
                const QString table = m_pendingTable;
                Result result;
                result.elapsedMs = QDateTime::currentMSecsSinceEpoch() - m_pendingSince;
                result.exitCode = proc->exitCode();

                QByteArray out;
                if (m_usingPipes)
                {
                    out = proc->readAllStandardOutput();
                }
                else
                {
                    result.log = readAllAndRemove(m_errPath).trimmed();
                    out = readAllAndRemove(m_outPath).toUtf8();
                }
                proc->deleteLater();

                if (m_timedOut)
                {
                    result.error = QStringLiteral("读取超时（20 秒）");
                    logLine(QStringLiteral("dump %1: timeout").arg(table));
                }
                else
                {
                    QJsonParseError parseError;
                    const QJsonDocument doc = QJsonDocument::fromJson(out, &parseError);
                    if (doc.isObject())
                        result.json = doc.object();
                    result.ok = (result.exitCode == 0) && !result.json.isEmpty()
                                && result.json.value(QStringLiteral("ok")).toBool();
                    if (!result.ok)
                    {
                        result.error = result.json.value(QStringLiteral("error")).toString();
                        if (result.error.isEmpty())
                            result.error = result.log.isEmpty()
                                               ? QString::fromUtf8(out).trimmed().left(500)
                                               : result.log;
                        if (result.error.isEmpty())
                            result.error = QStringLiteral("退出码 %1").arg(result.exitCode);
                        logLine(QStringLiteral("dump %1: exit=%2 err=%3")
                                    .arg(table)
                                    .arg(result.exitCode)
                                    .arg(result.error.left(500)));
                    }
                }
                if (m_pendingMode == QLatin1String("check"))
                    emit checkFinished(result);
                else
                    emit finished(table, result);
            });

    connect(m_proc, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart || !m_proc)
            return;
        QProcess *proc = m_proc;
        m_proc = nullptr;
        if (m_timeout)
        {
            m_timeout->stop();
            m_timeout->deleteLater();
            m_timeout = nullptr;
        }
        Result result;
        result.error = QStringLiteral("无法启动 Python：%1").arg(proc->errorString());
        proc->deleteLater();
        readAllAndRemove(m_outPath);
        readAllAndRemove(m_errPath);
        logLine(QStringLiteral("start error: %1").arg(result.error));
        if (m_pendingMode == QLatin1String("check"))
            emit checkFinished(result);
        else
            emit finished(m_pendingTable, result);
    });
}

void ScoringClient::cancel()
{
    if (m_proc)
    {
        m_proc->disconnect(this);
        m_proc->kill();
        m_proc->deleteLater();
        m_proc = nullptr;
    }
    if (m_timeout)
    {
        m_timeout->stop();
        m_timeout->deleteLater();
        m_timeout = nullptr;
    }
    if (!m_outPath.isEmpty())
    {
        QFile::remove(m_outPath);
        m_outPath.clear();
    }
    if (!m_errPath.isEmpty())
    {
        QFile::remove(m_errPath);
        m_errPath.clear();
    }
}

bool ScoringClient::busy() const
{
    return m_proc != nullptr;
}
