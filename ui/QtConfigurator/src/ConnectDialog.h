#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QStringList>
#include <QVector>

class QLabel;
class QLineEdit;
class QPushButton;
class QRadioButton;
class QButtonGroup;
class QPlainTextEdit;
class QProcess;
class QTimer;
class QVBoxLayout;

// 「连接游戏」：列出检测到的游戏（Steam / DMM / 本目录），e服/免安装版手输根目录，
// 点「安装」后调 install.ps1（-Json 事件流）准备 BepInEx 并建立插件联接。
class ConnectDialog : public QDialog
{
    Q_OBJECT

public:
    explicit ConnectDialog(QWidget *parent = nullptr);

    // 发布布局：<exe 目录>\install.ps1；开发布局：往上找 packaging\install.ps1
    static QString findInstallScript();
    // 卸载脚本同上：<exe 目录>\uninstall.ps1 或 packaging\uninstall.ps1
    static QString findUninstallScript();

protected:
    void reject() override;

private:
    struct Candidate
    {
        QString platform;   // steam / dmm / local / manual
        QString path;
        QString source;
        QString dataDir;
        bool bepinex = false;
        bool linked = false;    // 联接指向本工具的 bot\dist
        bool running = false;
        bool marker = false;    // .bepinex-installed.json 记录的就是它
    };

    void buildUi();
    void clearRows();
    void startDetect();
    void onDetectFinished(int exitCode);
    void applyCandidates(const QJsonObject &root);
    QWidget *makeCandidateRow(const Candidate &c);
    void addManualRow();
    void updateManualState();
    void updateInstallButton();
    void selectDefault();
    void startInstall();
    void startRemoveLink();
    void startUninstall();
    // 安装 / 删除联接 / 卸载共用的执行器：kind 决定进度文案与完成提示
    void startJob(const QString &kind, const QString &script, const QStringList &extraArgs);
    void onJobFinished(int exitCode);
    void handleLine(const QString &line);
    void appendLog(const QString &text);
    void setBusy(bool busy);
    void showFailure(const QString &message, const QString &title = QString());
    void setHint(const QString &text, const char *state = nullptr);
    QString newTempLog(const QString &tag);
    QByteArray takeOutputChunk();
    void drainInstallOutput();

    QString selectedPath() const;
    bool manualSelected() const;
    QString platformLabel(const QString &platform) const;
    QString candidateStatus(const Candidate &c, QString *state = nullptr) const;
    QString manualValidation(const QString &path, QString *dataDir = nullptr) const;

    QString m_script;
    QString m_uninstallScript;
    QString m_appDir;
    QString m_distDir;
    QString m_preferred;
    QVector<Candidate> m_cands;
    QVector<QRadioButton *> m_radios;

    QWidget *m_rowsHost = nullptr;
    QVBoxLayout *m_rowsLayout = nullptr;
    QButtonGroup *m_group = nullptr;
    QRadioButton *m_manualRadio = nullptr;
    QLineEdit *m_manualPath = nullptr;
    QPushButton *m_btnBrowse = nullptr;
    QLabel *m_manualStatus = nullptr;
    QLabel *m_manualError = nullptr;
    QLabel *m_hint = nullptr;
    QLabel *m_progress = nullptr;
    QPlainTextEdit *m_log = nullptr;
    QPushButton *m_btnDetect = nullptr;
    QPushButton *m_btnInstall = nullptr;
    QPushButton *m_btnRemoveLink = nullptr;
    QPushButton *m_btnUninstall = nullptr;
    QPushButton *m_btnCancel = nullptr;

    QProcess *m_proc = nullptr;
    QTimer *m_timeout = nullptr;
    QTimer *m_poll = nullptr;
    QString m_logFile;
    qint64 m_logPos = 0;
    QByteArray m_buf;
    bool m_detecting = false;
    bool m_installing = false;
    bool m_done = false;
    QString m_error;
    QString m_gameDir;
    QString m_jobKind;      // install / remove-link / uninstall
    QString m_jobTitle;     // 完成/失败对话框标题
    QString m_manualText;   // 重新检测时保留用户输入的 e服 路径
};
