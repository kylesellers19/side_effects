// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "libraryquery.h"
#include <QTimer>
#include <gui/fywidget.h>
class QListWidget;
class QListWidgetItem;
class QLineEdit;
class QComboBox;
class QLabel;
class QSplitter;
class QStackedWidget;
class QToolButton;
namespace Fooyin {
class Application;
class GuiApplication;
class CoverProvider;
class PlaylistInteractor;
class PlaylistWidget;
class QueueViewer;
namespace SideEffects {
class IntakeController;
class InboxWidget;
// Fixed workspace: playback and table widgets are implementation details, not editable layout slots.
class SideEffectsLibrary : public FyWidget
{
    Q_OBJECT
public:
    SideEffectsLibrary(Application* core, GuiApplication* gui, CoverProvider* covers, PlaylistInteractor* interactor,
                       IntakeController* intake, QWidget* parent = nullptr);
    QString name() const override;
    QString layoutName() const override;
    void saveLayoutData(QJsonObject& layout) override;
    void loadLayoutData(const QJsonObject& layout) override;
    void finalise() override;
    void focusSearch();
    void importFiles();
    void importFolder();

protected:
    bool eventFilter(QObject* watched, QEvent* event) override;
    void dragEnterEvent(QDragEnterEvent* event) override;
    void dropEvent(QDropEvent* event) override;

private:
    void updateSidebar();
    void navigate(const QString& collection);
    void refresh();
    void query();
    void nowPlaying();
    void selectTrack(int id);
    TrackList actionTracks() const;
    void updateActions();
    void updateUpcoming();
    void playUpcoming(QListWidgetItem* item);
    void restoreSelection();
    Application* m_core;
    GuiApplication* m_gui;
    CoverProvider* m_covers;
    IntakeController* m_intake;
    QListWidget* m_sidebar;
    QLineEdit* m_search;
    QComboBox* m_scope;
    QLabel *m_heading, *m_count, *m_art, *m_playing;
    QSplitter *m_horizontal, *m_vertical;
    QStackedWidget *m_pages, *m_tables;
    QWidget *m_browsePage, *m_facetsPanel, *m_queuePanel;
    std::array<QListWidget*, 3> m_facets;
    FacetSelection m_selected;
    QToolButton *m_browserToggle, *m_queueToggle;
    PlaylistWidget *m_libraryTable, *m_playlistTable;
    QueueViewer* m_queue;
    QToolButton *m_edit, *m_favorite;
    QLabel* m_upcomingHeading;
    QListWidget* m_upcoming;
    InboxWidget* m_inbox;
    QList<FyWidget*> m_controls;
    QTimer m_refresh, m_upcomingRefresh;
    QString m_collection{QStringLiteral("songs")};
    int m_revision{0}, m_revealId{-1};
    QList<int> m_savedSelection;
    int m_savedScroll{0};
    bool m_restoreSelection{false};
    bool m_querying{false}, m_finalised{false};
};
} // namespace SideEffects
} // namespace Fooyin
