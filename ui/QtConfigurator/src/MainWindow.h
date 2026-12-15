#pragma once

#include <QMainWindow>
#include <QPointer>

#include "Catalog.h"
#include "Config.h"
#include "UpdateDialog.h"

class QLabel;
class QPushButton;
class QToolButton;
class QScrollArea;
class QTimer;
class QResizeEvent;
class QVBoxLayout;
class QHBoxLayout;
class QDialog;
class QPlainTextEdit;
class QComboBox;
class QCheckBox;
class QSpinBox;
class ScoringPage;

class MainWindow : public QMainWindow
{
    Q_OBJECT

public:
    explicit MainWindow(QWidget *parent = nullptr);
    ~MainWindow() override;
    void selectCategory(int index);
    // 打开「评分表」页；table 为空时用页面当前选择的表
    void showScoring(const QString &table = QString(), int sheet = -1);
    // 打开「连接游戏」对话框（标题栏状态灯 / 左侧「工具」入口）
    void openConnectDialog();
    // 打开「检查更新」对话框（左侧「工具」入口）
    void openUpdateDialog();
    // 启动时静默检查更新（有新版才弹窗）
    void autoCheckForUpdates();

protected:
    void mousePressEvent(QMouseEvent *e) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;
    void resizeEvent(QResizeEvent *e) override;
    bool eventFilter(QObject *obj, QEvent *ev) override;
    bool nativeEvent(const QByteArray &eventType, void *message, qintptr *result) override;

private:
    void resolvePaths();
    void buildUi();
    void buildNav();
    void toggleMaximize();
    void updateMaxButton();
    void setScreenText(const QString &text);
    void showDungeon(int index);
    void rebuildShop();
    void rebuildItems();
    void updateStatus();
    void saveConfig();
    void showLogWindow();
    void refreshLog(bool reset = false);
    QString logFilePath() const;
    void switchLanguage(const QString &code);

    QWidget *makeCard(const QString &title, QWidget *body);
    QWidget *makeParamRow(const Param &p, int index);
    QWidget *makeItemRow(int index);
    void moveItem(int from, int to);
    void moveCategory(int delta);
    void moveSub(int from, int to);
    void moveItemTo(int from, int to);
    void moveSubTo(int from, int to);
    void moveCategoryTo(int from, int to);

    Shop &currentShop();
    QVector<ShopItem> *currentItems();
    QVector<ShopSub> *currentSubs();
    int levelCap() const;
    int currentArea() const;
    // 圣遗物结晶（201 层起）有自己的等级上限：初始 20，每 10 层 +10。
    int crystalLevelCap() const;
    bool isCrystalArtifact(const ShopItem &it) const;
    int itemLevelCap(const ShopItem &it) const;
    // 200 层及以下：结晶商品仍显示，但整行置灰，提示 200 以上开放。
    bool isShopItemLocked(const ShopItem &it) const;
    bool isUnlimitedMode() const;
    void syncLoopModeUi();
    void updateLoopLabel();

    // 名称按界面语言显示；用户改过名的保留用户名字
    QString itemLabel(const ShopItem &it) const;
    QString subLabel(const ShopSub &sub) const;
    // 当前持有 / 当前等级：itemMeta 的键可能是中文、日文或英文，按目录逐个试
    QString itemMetaValue(const ShopItem &it) const;

    // data
    AppConfig m_cfg;
    RuntimeStatus m_status;
    ShopCatalog m_catalog;
    QString m_distDir;
    QString m_cfgPath;
    QString m_statusPath;
    QString m_pausePath;
    QString m_armedPath;

    int m_dungeonIndex = 0;
    int m_catIndex = 0;   // index into shop.categoryOrder
    int m_subIndex = 0;

    // widgets
    QWidget *m_center = nullptr;      // rounded root
    QPushButton *m_statusPill = nullptr;
    QLabel *m_title = nullptr;
    QWidget *m_navBox = nullptr;
    QVBoxLayout *m_navLayout = nullptr;
    QScrollArea *m_content = nullptr;
    QWidget *m_page = nullptr;
    QVBoxLayout *m_pageLayout = nullptr;

    QLabel *m_lbOre = nullptr;
    QLabel *m_lbDaily = nullptr;
    QLabel *m_lbLoop = nullptr;
    QLabel *m_lbScreen = nullptr;
    QString m_screenText;   // 底部状态栏完整文本（被窗口宽度截断时进 tooltip）
    QLabel *m_capLabel = nullptr;
    QSpinBox *m_loopsSpin = nullptr;
    QLabel *m_loopsUnit = nullptr;
    QPushButton *m_btnPause = nullptr;
    QPushButton *m_btnRun = nullptr;
    QPushButton *m_btnLog = nullptr;
    QToolButton *m_btnMax = nullptr;

    // 日志面板（非模态窗口，可一直开着）
    QDialog *m_logDialog = nullptr;
    QPlainTextEdit *m_logView = nullptr;
    QComboBox *m_logSource = nullptr;
    QCheckBox *m_logAuto = nullptr;
    QCheckBox *m_logFollow = nullptr;
    QTimer *m_logTimer = nullptr;
    QLabel *m_logPathLabel = nullptr;
    qint64 m_logPos = 0;
    QString m_logLoadedPath;

    QTimer *m_timer = nullptr;

    QString m_lastStop;
    QString m_lastNotice;
    bool m_noticeShown = false;
    bool m_firstStatus = true;

    bool m_dragging = false;
    QPoint m_dragOffset;
    // 最大化状态下按住标题栏：真正拖动时再还原，纯点击/双击不动窗口
    bool m_restoreOnDrag = false;
    QPoint m_pressGlobal;

    // 自绘标题栏的无边框窗口：最大化用 availableGeometry 手动实现，
    // 避免 WS_POPUP 窗口原生最大化时盖住任务栏。
    bool m_maximized = false;
    QRect m_normalGeometry;

    QVector<QPushButton *> m_navButtons;
    QVector<QPushButton *> m_catButtons;

    // 评分表页（懒创建，切走后保留，避免每次重建丢失状态）
    ScoringPage *m_scoringPage = nullptr;
    QPushButton *m_btnScoring = nullptr;
    QPointer<UpdateDialog> m_updateDialog;

    QWidget *m_itemsHost = nullptr;
    QVBoxLayout *m_itemsLayout = nullptr;
};





