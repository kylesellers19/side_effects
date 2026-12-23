// SPDX-License-Identifier: GPL-3.0-or-later
#include "sideeffectslibrary.h"
#include "controls/playercontrol.h"
#include "controls/playlistcontrol.h"
#include "controls/seekbar.h"
#include "controls/volumecontrol.h"
#include "guiapplication.h"
#include "inboxwidget.h"
#include "intakecontroller.h"
#include "playlist/playlistcontroller.h"
#include "playlist/playlistitem.h"
#include "playlist/playlistview.h"
#include "playlist/playlistwidget.h"
#include "queueviewer/queueviewer.h"
#include "upnext.h"
#include <QComboBox>
#include <QDragEnterEvent>
#include <QDropEvent>
#include <QFutureWatcher>
#include <QHeaderView>
#include <QInputDialog>
#include <QJsonArray>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMenu>
#include <QMimeData>
#include <QPushButton>
#include <QScrollBar>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSplitter>
#include <QStackedWidget>
#include <QToolButton>
#include <QVBoxLayout>
#include <QtConcurrentRun>
#include <algorithm>
#include <core/application.h>
#include <core/library/musiclibrary.h>
#include <core/player/playercontroller.h>
#include <core/playlist/playlisthandler.h>
#include <gui/coverprovider.h>
#include <gui/propertiesdialog.h>
#include <gui/trackselectioncontroller.h>

using namespace Qt::StringLiterals;

namespace Fooyin::SideEffects {
SideEffectsLibrary::SideEffectsLibrary(Application* core, GuiApplication* gui, CoverProvider* covers,
                                       PlaylistInteractor* interactor, IntakeController* intake, QWidget* parent)
    : FyWidget{parent}
    , m_core{core}
    , m_gui{gui}
    , m_covers{covers}
    , m_intake{intake}
{
    setAcceptDrops(true);
    setObjectName(u"sideEffectsWorkspace"_s);
    setStyleSheet(uR"(
        QWidget#sideEffectsSidebar { background: palette(alternate-base); }
        QListWidget#sideEffectsNavigation { background: transparent; border: none; }
        QListWidget#sideEffectsNavigation::item { padding: 5px 7px; border-radius: 5px; }
        QListWidget#sideEffectsNavigation::item:selected { background: palette(highlight); color: palette(highlighted-text); }
        QWidget#sideEffectsWorkspace QToolButton { padding: 4px 7px; border: 1px solid palette(mid); border-radius: 5px; }
        QWidget#sideEffectsWorkspace QToolButton:hover { background: palette(midlight); }
        QWidget#sideEffectsWorkspace QToolButton:checked { background: palette(highlight); color: palette(highlighted-text); }
        QWidget#sideEffectsTransport { border-top: 1px solid palette(mid); }
    )"_s);
    auto* root = new QVBoxLayout(this);
    root->setContentsMargins(0, 0, 0, 0);
    root->setSpacing(0);
    m_horizontal = new QSplitter(Qt::Horizontal, this);
    root->addWidget(m_horizontal, 1);
    auto* sidebarPanel = new QWidget(m_horizontal);
    sidebarPanel->setObjectName(u"sideEffectsSidebar"_s);
    sidebarPanel->setMinimumWidth(160);
    auto* sideLayout = new QVBoxLayout(sidebarPanel);
    sideLayout->setContentsMargins(12, 16, 12, 12);
    auto* brand     = new QLabel(tr("SIDE EFFECTS"), sidebarPanel);
    QFont brandFont = brand->font();
    brandFont.setBold(true);
    brand->setFont(brandFont);
    sideLayout->addWidget(brand);
    sideLayout->addSpacing(12);
    m_sidebar = new QListWidget(sidebarPanel);
    m_sidebar->setObjectName(u"sideEffectsNavigation"_s);
    m_sidebar->setFrameShape(QFrame::NoFrame);
    m_sidebar->setSpacing(3);
    m_sidebar->setAccessibleName(tr("Library and playlists"));
    sideLayout->addWidget(m_sidebar, 1);
    auto* addPlaylist = new QPushButton(tr("+ New playlist"), sidebarPanel);
    sideLayout->addWidget(addPlaylist);
    connect(addPlaylist, &QPushButton::clicked, this, [this]() {
        const auto title = QInputDialog::getText(this, tr("New playlist"), tr("Playlist name:"));
        if(title.trimmed().isEmpty())
            return;
        if(auto* playlist = m_core->playlistHandler()->createNewPlaylist(title.trimmed())) {
            m_core->playlistHandler()->savePlaylist(playlist->id());
            navigate(u"playlist:"_s + QString::number(playlist->dbId()));
        }
    });
    auto* main       = new QWidget(m_horizontal);
    auto* mainLayout = new QVBoxLayout(main);
    mainLayout->setContentsMargins(16, 16, 16, 8);
    auto* toolbar    = new QHBoxLayout;
    m_heading        = new QLabel(tr("Songs"), main);
    auto headingFont = m_heading->font();
    headingFont.setPointSize(22);
    headingFont.setBold(true);
    m_heading->setFont(headingFont);
    m_heading->setTextFormat(Qt::PlainText);
    toolbar->addWidget(m_heading);
    toolbar->addStretch();
    m_scope = new QComboBox(main);
    m_scope->addItems({tr("Library"), tr("This Playlist")});
    m_scope->setAccessibleName(tr("Search scope"));
    m_search = new QLineEdit(main);
    m_search->setClearButtonEnabled(true);
    m_search->setPlaceholderText(tr("Search library"));
    m_search->setAccessibleName(tr("Search music"));
    m_search->setMinimumWidth(140);
    m_search->installEventFilter(this);
    toolbar->addWidget(m_scope);
    toolbar->addWidget(m_search, 1);
    auto* add = new QToolButton(main);
    add->setText(tr("Import"));
    add->setPopupMode(QToolButton::InstantPopup);
    auto* importMenu = new QMenu(add);
    add->setMenu(importMenu);
    connect(add, &QToolButton::clicked, add, &QToolButton::showMenu);
    toolbar->addWidget(add);
    mainLayout->addLayout(toolbar);
    auto* tools     = new QHBoxLayout;
    m_browserToggle = new QToolButton(main);
    m_browserToggle->setText(tr("Browse"));
    m_browserToggle->setCheckable(true);
    m_browserToggle->setChecked(true);
    tools->addWidget(m_browserToggle);
    auto* clear = new QToolButton(main);
    clear->setText(tr("Clear filters"));
    tools->addWidget(clear);
    connect(clear, &QToolButton::clicked, this, [this]() {
        m_selected = {};
        m_search->clear();
        refresh();
    });
    auto* columns = new QToolButton(main);
    columns->setText(tr("Columns"));
    columns->setPopupMode(QToolButton::InstantPopup);
    auto* columnsMenu = new QMenu(columns);
    columns->setMenu(columnsMenu);
    connect(columns, &QToolButton::clicked, columns, &QToolButton::showMenu);
    tools->addWidget(columns);
    connect(columnsMenu, &QMenu::aboutToShow, this, [this, columnsMenu]() {
        columnsMenu->clear();
        (m_collection.startsWith(u"playlist:"_s) ? m_playlistTable : m_libraryTable)->populateColumnsMenu(columnsMenu);
    });
    m_edit = new QToolButton(main);
    m_edit->setText(tr("Edit details…"));
    tools->addWidget(m_edit);
    connect(m_edit, &QToolButton::clicked, this, [this]() {
        const auto tracks = actionTracks();
        if(!tracks.empty())
            m_gui->propertiesDialog()->show(tracks);
    });
    m_favorite = new QToolButton(main);
    m_favorite->setCheckable(true);
    m_favorite->setText(tr("♡ Favorite"));
    tools->addWidget(m_favorite);
    connect(m_favorite, &QToolButton::clicked, this, [this]() {
        auto tracks     = actionTracks();
        const bool love = std::ranges::any_of(tracks, [](const Track& track) { return !track.isLoved(); });
        for(auto& track : tracks)
            track.setLoved(love);
        if(!tracks.empty())
            m_core->library()->updateTrackStats(tracks, Track::Stat::Loved);
        updateActions();
    });
    tools->addStretch();
    m_count = new QLabel(main);
    m_count->setSizePolicy(QSizePolicy::Preferred, QSizePolicy::Preferred);
    m_count->setMinimumWidth(60);
    tools->addWidget(m_count);
    m_queueToggle = new QToolButton(main);
    m_queueToggle->setText(tr("Queue"));
    m_queueToggle->setCheckable(true);
    tools->addWidget(m_queueToggle);
    mainLayout->addLayout(tools);
    m_pages = new QStackedWidget(main);
    mainLayout->addWidget(m_pages, 1);
    m_browsePage       = new QWidget(m_pages);
    auto* browseLayout = new QVBoxLayout(m_browsePage);
    browseLayout->setContentsMargins(0, 0, 0, 0);
    m_vertical = new QSplitter(Qt::Vertical, m_browsePage);
    browseLayout->addWidget(m_vertical);
    m_facetsPanel      = new QWidget(m_vertical);
    auto* facetsLayout = new QHBoxLayout(m_facetsPanel);
    facetsLayout->setContentsMargins(0, 0, 0, 0);
    const QStringList labels{tr("Genre"), tr("Artist"), tr("Album")};
    for(size_t i = 0; i < 3; ++i) {
        auto* panel  = new QWidget(m_facetsPanel);
        auto* layout = new QVBoxLayout(panel);
        layout->setContentsMargins(0, 0, 0, 0);
        auto* header = new QHBoxLayout;
        auto* label  = new QLabel(labels[static_cast<int>(i)], panel);
        auto f       = label->font();
        f.setBold(true);
        label->setFont(f);
        header->addWidget(label);
        header->addStretch();
        auto* reset = new QToolButton(panel);
        reset->setText(tr("All"));
        reset->setAccessibleName(tr("Clear %1 filter").arg(labels[static_cast<int>(i)]));
        header->addWidget(reset);
        layout->addLayout(header);
        m_facets[i] = new QListWidget(panel);
        m_facets[i]->setSelectionMode(QAbstractItemView::ExtendedSelection);
        m_facets[i]->setAccessibleName(labels[static_cast<int>(i)] + tr(" filter"));
        layout->addWidget(m_facets[i]);
        connect(reset, &QToolButton::clicked, this, [this, i]() {
            m_selected[i].clear();
            refresh();
        });
        connect(m_facets[i], &QListWidget::itemSelectionChanged, this, [this, i]() {
            m_selected[i].clear();
            for(auto* item : m_facets[i]->selectedItems())
                m_selected[i].append(item->data(Qt::UserRole).toString());
            refresh();
        });
        facetsLayout->addWidget(panel);
    }
    m_tables        = new QStackedWidget(m_vertical);
    m_libraryTable  = PlaylistWidget::createDetachedTracks(gui->actionManager(), interactor, gui->trackSelection(),
                                                           covers, core, gui->styleProvider(), {}, m_tables);
    m_playlistTable = PlaylistWidget::createMainPlaylist(gui->actionManager(), interactor, gui->trackSelection(),
                                                         covers, core, gui->styleProvider(), m_tables);
    m_tables->addWidget(m_libraryTable);
    m_tables->addWidget(m_playlistTable);
    const QJsonObject defaults{{u"Preset"_s, 0},
                               {u"SingleMode"_s, false},
                               {u"CustomColumns"_s, true},
                               {u"Columns"_s, u"8:132|0:2|1|2|5|7:2|21|6:2"_s}};
    m_libraryTable->loadLayoutData(defaults);
    m_playlistTable->loadLayoutData(defaults);
    m_libraryTable->view()->setEditTriggers(QAbstractItemView::EditKeyPressed);
    m_playlistTable->view()->setEditTriggers(QAbstractItemView::EditKeyPressed);
    for(auto* table : {m_libraryTable, m_playlistTable}) {
        table->view()->installEventFilter(this);
        table->view()->viewport()->installEventFilter(this);
        connect(table->view()->selectionModel(), &QItemSelectionModel::selectionChanged, this,
                &SideEffectsLibrary::updateActions);
    }
    connect(m_libraryTable->view()->model(), &QAbstractItemModel::modelReset, this,
            [this]() { QTimer::singleShot(0, this, &SideEffectsLibrary::restoreSelection); });
    connect(m_playlistTable->view()->model(), &QAbstractItemModel::modelReset, this,
            [this]() { QTimer::singleShot(0, this, &SideEffectsLibrary::updateActions); });
    m_pages->addWidget(m_browsePage);
    m_inbox = new InboxWidget(intake, m_pages);
    m_pages->addWidget(m_inbox);
    importMenu->addAction(tr("Audio or video files…"), m_inbox, &InboxWidget::addFiles);
    importMenu->addAction(tr("Folder…"), m_inbox, &InboxWidget::addFolder);
    importMenu->addAction(tr("Video URL…"), m_inbox, &InboxWidget::addUrl);
    importMenu->addSeparator();
    importMenu->addAction(tr("Music Inbox"), this, [this]() { navigate(u"inbox"_s); });
    importMenu->addAction(tr("Intake settings…"), m_inbox, &InboxWidget::showSettings);
    connect(m_inbox, &InboxWidget::showInLibrary, this, [this](int id) {
        m_selected = {};
        m_search->clear();
        m_revealId = id;
        navigate(u"songs"_s);
    });
    m_queuePanel       = new QWidget(m_horizontal);
    auto* queueLayout  = new QVBoxLayout(m_queuePanel);
    auto* queueHeading = new QLabel(tr("Up Next"), m_queuePanel);
    auto qfont         = queueHeading->font();
    qfont.setBold(true);
    queueHeading->setFont(qfont);
    queueLayout->addWidget(queueHeading);
    auto* explanation
        = new QLabel(tr("Songs you queue play first. Drag them to reorder, or right-click to remove."), m_queuePanel);
    explanation->setWordWrap(true);
    queueLayout->addWidget(explanation);
    m_queue     = new QueueViewer(core, gui->actionManager(), interactor, gui->trackSelection(), gui->coverRepository(),
                                  m_queuePanel);
    auto config = m_queue->defaultConfig();
    config.displayMode = QueueViewer::DisplayMode::UpcomingTracks;
    m_queue->applyConfig(config);
    queueLayout->addWidget(m_queue, 1);
    m_upcomingHeading = new QLabel(m_queuePanel);
    m_upcomingHeading->setFont(qfont);
    m_upcomingHeading->setTextFormat(Qt::PlainText);
    m_upcomingHeading->setWordWrap(true);
    queueLayout->addWidget(m_upcomingHeading);
    m_upcoming = new QListWidget(m_queuePanel);
    m_upcoming->setAccessibleName(tr("Playing next"));
    m_upcoming->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    m_upcoming->setTextElideMode(Qt::ElideRight);
    m_upcoming->setToolTip(tr("Double-click to play"));
    queueLayout->addWidget(m_upcoming, 2);
    connect(m_upcoming, &QListWidget::itemActivated, this, &SideEffectsLibrary::playUpcoming);
    m_queuePanel->setMinimumWidth(240);
    m_queuePanel->hide();
    auto* bottom = new QWidget(this);
    bottom->setObjectName(u"sideEffectsTransport"_s);
    auto* transport = new QHBoxLayout(bottom);
    transport->setContentsMargins(16, 12, 16, 12);
    m_art = new QLabel(bottom);
    m_art->setFixedSize(48, 48);
    transport->addWidget(m_art);
    m_playing = new QLabel(tr("Nothing playing"), bottom);
    m_playing->setTextFormat(Qt::PlainText);
    m_playing->setMinimumWidth(130);
    m_playing->setMaximumWidth(220);
    m_playing->setWordWrap(true);
    transport->addWidget(m_playing);
    auto* player = new PlayerControl(gui->actionManager(), core->playerController(), core->settingsManager(), bottom);
    auto* seek   = new SeekBar(gui->actionManager(), core->playerController(), core->settingsManager(), bottom);
    auto* modes  = new PlaylistControl(core->playerController(), core->settingsManager(), bottom);
    auto* volume = new VolumeControl(gui->actionManager(), core->settingsManager(), bottom);
    volume->setMaximumWidth(150);
    m_controls = {player, seek, modes, volume};
    transport->addWidget(player);
    transport->addWidget(seek, 1);
    transport->addWidget(modes);
    transport->addWidget(volume);
    root->addWidget(bottom);
    m_horizontal->setStretchFactor(0, 0);
    m_horizontal->setStretchFactor(1, 1);
    m_horizontal->setStretchFactor(2, 0);
    m_horizontal->setSizes({190, 900, 280});
    m_horizontal->setCollapsible(0, false);
    m_horizontal->setCollapsible(1, false);
    m_vertical->setStretchFactor(0, 0);
    m_vertical->setStretchFactor(1, 1);
    m_vertical->setSizes({180, 500});
    connect(m_browserToggle, &QToolButton::toggled, this,
            [this](bool shown) { m_facetsPanel->setVisible(shown && !m_collection.startsWith(u"playlist:"_s)); });
    connect(m_queueToggle, &QToolButton::toggled, this, [this](bool shown) {
        m_queuePanel->setVisible(shown);
        m_upcomingRefresh.start();
    });
    // A short delay lets the active playlist and its position settle after a track change.
    m_upcomingRefresh.setSingleShot(true);
    m_upcomingRefresh.setInterval(50);
    connect(&m_upcomingRefresh, &QTimer::timeout, this, &SideEffectsLibrary::updateUpcoming);
    auto upcomingChanged = [this]() {
        m_upcomingRefresh.start();
    };
    connect(core->playerController(), &PlayerController::playlistTrackChanged, this, upcomingChanged);
    connect(core->playerController(), &PlayerController::playlistTrackUpdated, this, upcomingChanged);
    connect(core->playerController(), &PlayerController::playModeChanged, this, upcomingChanged);
    connect(core->playerController(), &PlayerController::playStateChanged, this, upcomingChanged);
    connect(core->playerController(), &PlayerController::playbackQueueModeChanged, this, upcomingChanged);
    connect(m_search, &QLineEdit::textChanged, this, &SideEffectsLibrary::refresh);
    connect(m_scope, &QComboBox::currentIndexChanged, this, [this](int scope) {
        if(scope == 0 && m_collection.startsWith(u"playlist:"_s))
            navigate(u"songs"_s);
        else if(scope == 1) {
            if(auto* playlist = m_gui->playlistController()->currentPlaylist())
                navigate(u"playlist:"_s + QString::number(playlist->dbId()));
            else {
                const QSignalBlocker block{m_scope};
                m_scope->setCurrentIndex(0);
            }
        }
    });
    connect(m_sidebar, &QListWidget::currentItemChanged, this, [this](QListWidgetItem* item) {
        if(item && !item->data(Qt::UserRole).toString().isEmpty())
            navigate(item->data(Qt::UserRole).toString());
    });
    auto* library = core->library();
    connect(library, &MusicLibrary::tracksLoaded, this, &SideEffectsLibrary::refresh);
    connect(library, &MusicLibrary::tracksAdded, this, &SideEffectsLibrary::refresh);
    connect(library, &MusicLibrary::tracksUpdated, this, &SideEffectsLibrary::refresh);
    connect(library, &MusicLibrary::tracksMetadataChanged, this, &SideEffectsLibrary::refresh);
    connect(library, &MusicLibrary::tracksDeleted, this, &SideEffectsLibrary::refresh);
    connect(library, &MusicLibrary::tracksStatsChanged, this, &SideEffectsLibrary::refresh);
    auto* playlists = core->playlistHandler();
    connect(playlists, &PlaylistHandler::activePlaylistChanged, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::activePlaylistDeleted, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::tracksAdded, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::tracksPatched, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::tracksChanged, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::tracksUpdated, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::tracksRemoved, this, upcomingChanged);
    connect(playlists, &PlaylistHandler::playlistsPopulated, this, [this]() {
        updateSidebar();
        navigate(m_collection);
    });
    connect(playlists, &PlaylistHandler::playlistAdded, this, &SideEffectsLibrary::updateSidebar);
    connect(playlists, &PlaylistHandler::playlistRemoved, this, [this]() {
        updateSidebar();
        navigate(m_collection);
    });
    connect(playlists, &PlaylistHandler::playlistRenamed, this, [this]() {
        updateSidebar();
        navigate(m_collection);
    });
    connect(gui->playlistController(), &PlaylistController::currentPlaylistUpdated, this, &SideEffectsLibrary::refresh);
    connect(core->playerController(), &PlayerController::currentTrackChanged, this, &SideEffectsLibrary::nowPlaying);
    connect(covers, &CoverProvider::coverAdded, this, &SideEffectsLibrary::nowPlaying);
    connect(intake, &IntakeController::changed, this, &SideEffectsLibrary::updateSidebar);
    connect(intake, &IntakeController::filesDiscovered, this, [this](int count) {
        if(count > 0)
            navigate(u"inbox"_s);
    });
    m_refresh.setSingleShot(true);
    m_refresh.setInterval(120);
    connect(&m_refresh, &QTimer::timeout, this, &SideEffectsLibrary::query);
    const QStringList destinations{u"songs"_s, u"recent"_s, u"favorites"_s, u"inbox"_s};
    for(int i = 0; i < 4; ++i) {
        auto* shortcut = new QShortcut(QKeySequence(Qt::CTRL | (Qt::Key_1 + i)), this);
        shortcut->setContext(Qt::WidgetWithChildrenShortcut);
        connect(shortcut, &QShortcut::activated, this,
                [this, destination = destinations[i]]() { navigate(destination); });
    }
    updateSidebar();
    nowPlaying();
    updateUpcoming();
}
QString SideEffectsLibrary::name() const
{
    return tr("Side Effects Library");
}
QString SideEffectsLibrary::layoutName() const
{
    return u"SideEffectsLibrary"_s;
}
void SideEffectsLibrary::finalise()
{
    if(m_finalised)
        return;
    m_finalised = true;
    m_libraryTable->finalise();
    m_playlistTable->finalise();
    m_queue->finalise();
    for(auto* control : m_controls)
        control->finalise();
    navigate(m_collection);
    refresh();
}
void SideEffectsLibrary::updateSidebar()
{
    const QSignalBlocker block{m_sidebar};
    int review = 0;
    for(const auto& job : m_intake->jobs())
        if(job.state == u"Needs Review"_s || job.state == u"Failed"_s)
            ++review;
    int row  = 0;
    auto add = [this, &row](const QString& label, const QString& key) {
        auto* item = m_sidebar->item(row++);
        if(!item)
            item = new QListWidgetItem(m_sidebar);
        item->setText(label);
        item->setData(Qt::UserRole, key);
        item->setFlags(key.isEmpty() ? Qt::NoItemFlags : Qt::ItemIsEnabled | Qt::ItemIsSelectable);
        if(key == m_collection)
            m_sidebar->setCurrentItem(item);
    };
    add(tr("Songs"), u"songs"_s);
    add(tr("Recently Added"), u"recent"_s);
    add(tr("Favorites"), u"favorites"_s);
    add(review ? tr("Music Inbox (%1)").arg(review) : tr("Music Inbox"), u"inbox"_s);
    add(tr("PLAYLISTS"), {});
    for(auto* playlist : m_core->playlistHandler()->playlists()) {
        if(!playlist->isTemporary())
            add(playlist->name(), u"playlist:"_s + QString::number(playlist->dbId()));
    }
    while(m_sidebar->count() > row)
        delete m_sidebar->takeItem(row);
}
void SideEffectsLibrary::navigate(const QString& collection)
{
    m_collection            = collection;
    const bool playlistView = collection.startsWith(u"playlist:"_s);
    const QSignalBlocker block{m_scope};
    m_scope->setCurrentIndex(playlistView ? 1 : 0);
    m_search->setPlaceholderText(playlistView ? tr("Search this playlist") : tr("Search library"));
    m_search->setEnabled(collection != u"inbox"_s);
    m_scope->setEnabled(collection != u"inbox"_s);
    m_browserToggle->setEnabled(!playlistView && collection != u"inbox"_s);
    m_pages->setCurrentWidget(collection == u"inbox"_s ? static_cast<QWidget*>(m_inbox) : m_browsePage);
    m_tables->setCurrentWidget(playlistView ? m_playlistTable : m_libraryTable);
    m_facetsPanel->setVisible(!playlistView && m_browserToggle->isChecked());
    QString title = collection == u"recent"_s    ? tr("Recently Added")
                  : collection == u"favorites"_s ? tr("Favorites")
                  : collection == u"inbox"_s     ? tr("Music Inbox")
                                                 : tr("Songs");
    if(playlistView) {
        if(auto* playlist = m_core->playlistHandler()->playlistByDbId(collection.mid(9).toInt())) {
            title = playlist->name();
            m_gui->playlistController()->changeCurrentPlaylist(playlist);
        }
        else if(m_gui->playlistController()->playlistsHaveLoaded()) {
            m_collection = u"songs"_s;
            navigate(m_collection);
            return;
        }
        else
            title = tr("Playlist");
    }
    m_heading->setText(title);
    const QSignalBlocker sidebarBlock{m_sidebar};
    for(int i = 0; i < m_sidebar->count(); ++i)
        if(m_sidebar->item(i)->data(Qt::UserRole).toString() == m_collection)
            m_sidebar->setCurrentRow(i);
    updateActions();
    refresh();
}
void SideEffectsLibrary::refresh()
{
    ++m_revision;
    m_refresh.start();
}
void SideEffectsLibrary::query()
{
    if(!m_finalised || m_collection == u"inbox"_s) {
        m_count->clear();
        return;
    }
    if(m_collection.startsWith(u"playlist:"_s)) {
        m_playlistTable->searchEvent({m_search->text(), EmptySearchMode::ShowAll});
        m_count->setText(tr("Playlist"));
        return;
    }
    if(m_querying)
        return;
    m_querying         = true;
    const int revision = m_revision;
    auto* future       = new QFutureWatcher<LibraryResult>(this);
    connect(future, &QFutureWatcher<LibraryResult>::finished, this, [this, future, revision]() {
        const auto result = future->result();
        future->deleteLater();
        m_querying = false;
        if(revision != m_revision) {
            m_refresh.start();
            return;
        }
        for(size_t i = 0; i < 3; ++i) {
            const QSignalBlocker block{m_facets[i]};
            const int scroll = m_facets[i]->verticalScrollBar()->value();
            m_facets[i]->clear();
            for(const auto& value : result.choices[i]) {
                auto* item = new QListWidgetItem(value.isEmpty() ? tr("Unknown") : value, m_facets[i]);
                item->setData(Qt::UserRole, value);
                item->setSelected(m_selected[i].contains(value));
            }
            m_facets[i]->verticalScrollBar()->setValue(scroll);
        }
        if(!m_restoreSelection) {
            m_savedSelection.clear();
            for(const auto& index : m_libraryTable->view()->selectionModel()->selectedRows())
                if(index.data(PlaylistItem::Type).toInt() == PlaylistItem::Track)
                    m_savedSelection.append(index.data(PlaylistItem::TrackId).toInt());
            m_savedScroll      = m_libraryTable->view()->verticalScrollBar()->value();
            m_restoreSelection = true;
        }
        m_libraryTable->setTracks(result.tracks);
        m_count->setText(result.tracks.size() == 1 ? tr("1 song") : tr("%1 songs").arg(result.tracks.size()));
        m_libraryTable->view()->setEmptyText(m_core->library()->isEmpty()
                                                 ? tr("Import audio, folders or videos to start your library.")
                                                 : tr("No matches. Clear search or filters to see more music."));
    });
    future->setFuture(
        QtConcurrent::run([source = m_core->library()->tracks(), text = m_search->text(), selected = m_selected,
                           collection = m_collection]() { return queryLibrary(source, text, selected, collection); }));
}
void SideEffectsLibrary::restoreSelection()
{
    if(!m_restoreSelection)
        return;
    m_restoreSelection = false;
    auto* view         = m_libraryTable->view();
    auto* model        = view->model();
    for(const auto id : m_savedSelection) {
        const auto matches
            = model->match(model->index(0, 0), PlaylistItem::TrackId, id, 1, Qt::MatchExactly | Qt::MatchRecursive);
        if(!matches.empty())
            view->selectionModel()->select(matches.front(), QItemSelectionModel::Select | QItemSelectionModel::Rows);
    }
    view->verticalScrollBar()->setValue(m_savedScroll);
    updateActions();
    if(m_revealId >= 0) {
        const int id = m_revealId;
        m_revealId   = -1;
        selectTrack(id);
    }
}
void SideEffectsLibrary::selectTrack(int id)
{
    auto* view  = m_libraryTable->view();
    auto* model = view->model();
    const auto matches
        = model->match(model->index(0, 0), PlaylistItem::Role::TrackId, id, 1, Qt::MatchExactly | Qt::MatchRecursive);
    if(!matches.empty()) {
        view->setCurrentIndex(matches.front());
        view->scrollTo(matches.front(), QAbstractItemView::EnsureVisible);
        view->setFocus();
    }
}
TrackList SideEffectsLibrary::actionTracks() const
{
    // Read the visible table rather than the shared selection, which is cleared while the table refreshes.
    auto* table = m_tables->currentWidget() == m_playlistTable ? m_playlistTable : m_libraryTable;
    TrackList tracks;
    for(const auto& index : table->view()->selectionModel()->selectedRows()) {
        if(index.data(PlaylistItem::Type).toInt() == PlaylistItem::Track) {
            const auto track = m_core->library()->trackForId(index.data(PlaylistItem::TrackId).toInt());
            if(track.isValid())
                tracks.push_back(track);
        }
    }
    if(tracks.empty()) {
        const auto playing = m_core->library()->trackForId(m_core->playerController()->currentTrackId());
        if(playing.isValid())
            tracks.push_back(playing);
    }
    return tracks;
}
void SideEffectsLibrary::updateActions()
{
    const auto tracks    = m_collection == u"inbox"_s ? TrackList{} : actionTracks();
    const bool favorites = !tracks.empty() && std::ranges::all_of(tracks, &Track::isLoved);
    m_edit->setEnabled(!tracks.empty());
    m_favorite->setEnabled(!tracks.empty());
    m_favorite->setChecked(favorites);
    m_favorite->setText(favorites ? tr("♥ Favorite") : tr("♡ Favorite"));
    const QString target = tracks.size() == 1 ? tracks.front().effectiveTitle() : tr("%1 songs").arg(tracks.size());
    m_favorite->setToolTip(tracks.empty() ? tr("Select or play a song first")
                           : favorites    ? tr("Remove from Favorites: %1").arg(target)
                                          : tr("Add to Favorites: %1").arg(target));
}
void SideEffectsLibrary::updateUpcoming()
{
    auto* player = m_core->playerController();
    // The queue itself lists everything in this mode.
    const bool sourceQueue = player->playbackQueueMode() == PlaybackQueueMode::QueueAsPlaybackSource;
    m_upcomingHeading->setVisible(!sourceQueue);
    m_upcoming->setVisible(!sourceQueue);
    if(sourceQueue || !m_queueToggle->isChecked())
        return;
    m_upcoming->clear();
    auto* playlist    = m_core->playlistHandler()->activePlaylist();
    const bool active = playlist && player->playState() != Player::PlayState::Stopped;
    m_upcomingHeading->setText(!active                   ? tr("Then: nothing playing")
                               : playlist->isTemporary() ? tr("Then from your library")
                                                         : tr("Then from %1").arg(playlist->name()));
    if(!active)
        return;
    const auto mode = player->playMode();
    if(!hasPredictableOrder(mode)) {
        m_upcomingHeading->setText(mode & Playlist::RepeatTrack ? tr("Then: repeating this song")
                                                                : tr("Then: a random song"));
        return;
    }
    for(const int index : upcomingIndexes(playlist, mode, 50)) {
        const auto track = playlist->track(index);
        if(!track)
            continue;
        const QString artist = track->artists().join(u", "_s);
        auto* item           = new QListWidgetItem(
            artist.isEmpty() ? track->effectiveTitle() : track->effectiveTitle() + u" · "_s + artist, m_upcoming);
        item->setData(Qt::UserRole, index);
    }
    if(m_upcoming->count() == 0)
        m_upcomingHeading->setText(tr("Then: end of the list"));
}
void SideEffectsLibrary::playUpcoming(QListWidgetItem* item)
{
    if(auto* playlist = m_core->playlistHandler()->activePlaylist()) {
        playlist->changeCurrentIndex(item->data(Qt::UserRole).toInt());
        m_core->playerController()->startPlayback(playlist);
    }
}
void SideEffectsLibrary::nowPlaying()
{
    updateActions();
    const auto track = m_core->playerController()->currentTrack();
    m_playing->setText(track.isValid() ? track.title() + u'\n' + track.artists().join(u", "_s) : tr("Nothing playing"));
    m_playing->setToolTip(m_playing->text());
    m_art->setPixmap(m_covers->trackCover(track).scaled(48, 48, Qt::KeepAspectRatio, Qt::SmoothTransformation));
}
void SideEffectsLibrary::importFiles()
{
    navigate(u"inbox"_s);
    m_inbox->addFiles();
}
void SideEffectsLibrary::importFolder()
{
    navigate(u"inbox"_s);
    m_inbox->addFolder();
}
void SideEffectsLibrary::focusSearch()
{
    if(m_collection == u"inbox"_s)
        navigate(u"songs"_s);
    m_search->setFocus(Qt::ShortcutFocusReason);
    m_search->selectAll();
}
bool SideEffectsLibrary::eventFilter(QObject* watched, QEvent* event)
{
    if(watched == m_search && event->type() == QEvent::KeyPress
       && static_cast<QKeyEvent*>(event)->key() == Qt::Key_Escape) {
        m_search->clear();
        return true;
    }
    if(event->type() == QEvent::DragEnter || event->type() == QEvent::Drop) {
        auto* drop = static_cast<QDropEvent*>(event);
        if(drop->mimeData()->hasUrls() && !drop->mimeData()->urls().empty()) {
            if(event->type() == QEvent::Drop)
                dropEvent(drop);
            else
                drop->acceptProposedAction();
            return true;
        }
    }
    return FyWidget::eventFilter(watched, event);
}
void SideEffectsLibrary::dragEnterEvent(QDragEnterEvent* event)
{
    if(event->mimeData()->hasUrls())
        event->acceptProposedAction();
}
void SideEffectsLibrary::dropEvent(QDropEvent* event)
{
    QStringList paths;
    for(const auto& url : event->mimeData()->urls())
        if(url.isLocalFile())
            paths.append(url.toLocalFile());
    if(!paths.isEmpty()) {
        m_intake->addFiles(paths, m_intake->settings().value(u"copy"_s).toBool(true));
        navigate(u"inbox"_s);
        event->acceptProposedAction();
    }
}
void SideEffectsLibrary::saveLayoutData(QJsonObject& layout)
{
    layout.insert(u"Collection"_s, m_collection);
    layout.insert(u"Search"_s, m_search->text());
    layout.insert(u"Browse"_s, m_browserToggle->isChecked());
    layout.insert(u"Queue"_s, m_queueToggle->isChecked());
    layout.insert(u"Horizontal"_s, QString::fromLatin1(m_horizontal->saveState().toBase64()));
    layout.insert(u"Vertical"_s, QString::fromLatin1(m_vertical->saveState().toBase64()));
    QJsonArray selection;
    for(const auto& index : m_libraryTable->view()->selectionModel()->selectedRows())
        if(index.data(PlaylistItem::Type).toInt() == PlaylistItem::Track)
            selection.append(index.data(PlaylistItem::TrackId).toInt());
    layout.insert(u"Selection"_s, selection);
    layout.insert(u"Scroll"_s, m_libraryTable->view()->verticalScrollBar()->value());
    QJsonArray facets;
    for(const auto& selected : m_selected)
        facets.append(QJsonArray::fromStringList(selected));
    layout.insert(u"Facets"_s, facets);
    QJsonObject songs, playlist, queue;
    m_libraryTable->saveLayoutData(songs);
    m_playlistTable->saveLayoutData(playlist);
    m_queue->saveLayoutData(queue);
    layout.insert(u"SongsTable"_s, songs);
    layout.insert(u"PlaylistTable"_s, playlist);
    layout.insert(u"QueueView"_s, queue);
    QJsonArray controls;
    for(auto* control : m_controls) {
        QJsonObject data;
        control->saveLayoutData(data);
        controls.append(data);
    }
    layout.insert(u"Transport"_s, controls);
}
void SideEffectsLibrary::loadLayoutData(const QJsonObject& layout)
{
    m_collection = layout.value(u"Collection"_s).toString(u"songs"_s);
    m_search->setText(layout.value(u"Search"_s).toString());
    for(const auto& value : layout.value(u"Selection"_s).toArray())
        m_savedSelection.append(value.toInt());
    m_savedScroll      = layout.value(u"Scroll"_s).toInt();
    m_restoreSelection = true;
    m_browserToggle->setChecked(layout.value(u"Browse"_s).toBool(true));
    m_queueToggle->setChecked(layout.value(u"Queue"_s).toBool(false));
    if(layout.contains(u"Horizontal"_s))
        m_horizontal->restoreState(QByteArray::fromBase64(layout.value(u"Horizontal"_s).toString().toLatin1()));
    if(layout.contains(u"Vertical"_s))
        m_vertical->restoreState(QByteArray::fromBase64(layout.value(u"Vertical"_s).toString().toLatin1()));
    const auto facets = layout.value(u"Facets"_s).toArray();
    for(int i = 0; i < std::min(3, static_cast<int>(facets.size())); ++i)
        for(const auto& value : facets[i].toArray())
            m_selected[static_cast<size_t>(i)].append(value.toString());
    if(layout.contains(u"SongsTable"_s))
        m_libraryTable->loadLayoutData(layout.value(u"SongsTable"_s).toObject());
    if(layout.contains(u"PlaylistTable"_s))
        m_playlistTable->loadLayoutData(layout.value(u"PlaylistTable"_s).toObject());
    if(layout.contains(u"QueueView"_s))
        m_queue->loadLayoutData(layout.value(u"QueueView"_s).toObject());
    const auto controls = layout.value(u"Transport"_s).toArray();
    for(int i = 0; i < std::min(controls.size(), m_controls.size()); ++i)
        m_controls[i]->loadLayoutData(controls[i].toObject());
}
} // namespace Fooyin::SideEffects
