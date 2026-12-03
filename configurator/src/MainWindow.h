#pragma once

#include <QMainWindow>

#include "Config.h"

class QLabel;
class QPushButton;
class QScrollArea;
class QTimer;
class QVBoxLayout;
class QHBoxLayout;

class MainWindow : public QMainWindow
{
    Q_OBJECT

public:
    explicit MainWindow(QWidget *parent = nullptr);
    void selectCategory(int index);

protected:
    void mousePressEvent(QMouseEvent *e) override;
    void mouseMoveEvent(QMouseEvent *e) override;
    void mouseReleaseEvent(QMouseEvent *e) override;

private:
    void resolvePaths();
    void buildUi();
    void buildNav();
    void showDungeon(int index);
    void rebuildShop();
    void rebuildItems();
    void updateStatus();
    void saveConfig();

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

    // data
    AppConfig m_cfg;
    RuntimeStatus m_status;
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
    QLabel *m_statusPill = nullptr;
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
    QLabel *m_capLabel = nullptr;
    QPushButton *m_btnPause = nullptr;
    QPushButton *m_btnRun = nullptr;

    QTimer *m_timer = nullptr;

    QString m_lastStop;
    QString m_lastNotice;
    bool m_noticeShown = false;
    bool m_firstStatus = true;

    bool m_dragging = false;
    QPoint m_dragOffset;

    QVector<QPushButton *> m_navButtons;
    QVector<QPushButton *> m_catButtons;

    QWidget *m_itemsHost = nullptr;
    QVBoxLayout *m_itemsLayout = nullptr;
};





