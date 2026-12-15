#pragma once

#include <QDialog>
#include <QJsonObject>
#include <QString>

class QLabel;
class QCheckBox;
class QPushButton;
class QPlainTextEdit;
class QProcess;
class QTimer;

// 「检查更新」：调用 update.ps1 -Check -Json，展示版本与更新说明；
// 启动时静默检查（有新版才弹出），也可从左侧「工具 → 检查更新」手动打开。
// 选项存在 exe 同目录 update-prefs.json（不写注册表）。
class UpdateDialog : public QDialog
{
    Q_OBJECT

public:
    struct Prefs
    {
        bool prerelease = false;      // 启用预发布版（抢先体验）
        bool autoCheck = true;        // 启动时自动检查
        QString skippedVersion;       // 自动提示里跳过的版本
    };

    explicit UpdateDialog(QWidget *parent = nullptr);
    ~UpdateDialog() override;

    // silent=true：只在发现新版本且没被跳过时显示；无更新/失败时静默退出。
    void startCheck(bool silent);

    static Prefs loadPrefs();
    static void savePrefs(const Prefs &p);
    static bool autoCheckEnabled();

signals:
    void updateLaunched();

private:
    void buildUi();
    void onCheckFinished();
    void onCheckFailed(const QString &message);
    void applyResult(const QJsonObject &root);
    void launchUpdate();
    void setStatus(const QString &text, const char *state = nullptr);
    void refreshButtons();

    QString findUpdateScript() const;
    QString findAppDir() const;
    QString currentVersion() const;
    QString channel() const;
    bool canApplyUpdate() const;

    QLabel *m_title = nullptr;
    QLabel *m_currentLabel = nullptr;
    QLabel *m_latestLabel = nullptr;
    QLabel *m_status = nullptr;
    QLabel *m_notesTitle = nullptr;
    QCheckBox *m_chkPre = nullptr;
    QCheckBox *m_chkAuto = nullptr;
    QPlainTextEdit *m_notes = nullptr;
    QPushButton *m_btnCheck = nullptr;
    QPushButton *m_btnUpdate = nullptr;
    QPushButton *m_btnSkip = nullptr;
    QPushButton *m_btnRelease = nullptr;
    QPushButton *m_btnClose = nullptr;

    QProcess *m_proc = nullptr;
    QTimer *m_timeout = nullptr;
    QByteArray m_out;
    bool m_silent = false;
    bool m_checking = false;

    bool m_updateAvailable = false;
    bool m_latestPrerelease = false;
    QString m_latestVersion;
    QString m_htmlUrl;
};
