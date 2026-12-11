#pragma once

#include <QJsonObject>
#include <QObject>
#include <QStringList>

class QProcess;
class QTimer;

// 调 bot/tools/scoring/scoring_api.py 的薄封装：找 Python、跑子进程、解析 JSON。
class ScoringClient : public QObject
{
    Q_OBJECT

public:
    struct Result
    {
        bool ok = false;
        QJsonObject json;
        QString error;
        QString log;
        int exitCode = -1;
        qint64 elapsedMs = 0;
    };

    explicit ScoringClient(const QString &repoRoot, QObject *parent = nullptr);

    QString repoRoot() const { return m_root; }
    QString pythonPath() const { return m_python; }
    bool pythonReady() const { return !m_python.isEmpty(); }
    QString diagnose() const { return m_diag; }

    // 触发一次探测（会启动候选解释器验证 openpyxl），结果缓存。
    bool ensurePython();

    // 同步调用（自测/命令行用）；正常 UI 走下面的异步 dump。
    Result runSync(const QString &mode, const QString &table,
                   const QJsonObject &payload = QJsonObject(),
                   int timeoutMs = 20000, bool sync = false,
                   const QStringList &extraArgs = QStringList());

    void dump(const QString &table);
    void check();          // 校验三张表（结构 + 重复键 + 范围 + 评分一致性）
    void cancel();
    bool busy() const;

signals:
    void finished(const QString &table, const ScoringClient::Result &result);
    void checkFinished(const ScoringClient::Result &result);

private:
    void detectPython();
    void logLine(const QString &line);
    QString scriptPath() const;
    QString scratchDir();
    QString tempFile(const QString &suffix);
    bool probePython(const QString &exe, const QStringList &prefix, QString *detail);
    void startRun(const QStringList &args, const QString &mode, const QString &table);
    Result finishProcess(QProcess *proc, const QString &table, qint64 startedMs);

    QString m_root;
    QString m_python;
    QStringList m_pythonPrefix;   // 例如用 py 启动器时是 {"-3"}
    QString m_diag;
    QString m_scratchDir;         // 实测可写的临时目录
    bool m_detected = false;
    QProcess *m_proc = nullptr;
    QTimer *m_timeout = nullptr;
    QString m_pendingTable;
    QString m_pendingMode;        // dump / check
    qint64 m_pendingSince = 0;
    bool m_timedOut = false;
    bool m_usingPipes = false;    // 重定向不可用时退回管道
    // QProcess 默认用管道收输出；在受限环境里管道会被拒绝，所以统一重定向到临时文件。
    QString m_outPath;
    QString m_errPath;
};
