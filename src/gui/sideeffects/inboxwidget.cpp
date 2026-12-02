// SPDX-License-Identifier: GPL-3.0-or-later
#include "inboxwidget.h"
#include "intakecontroller.h"
#include <QCheckBox>
#include <QDesktopServices>
#include <QDialog>
#include <QDialogButtonBox>
#include <QFileDialog>
#include <QFileInfo>
#include <QFormLayout>
#include <QHeaderView>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QSpinBox>
#include <QStandardPaths>
#include <QTreeWidget>
#include <QVBoxLayout>

using namespace Qt::StringLiterals;

namespace Fooyin::SideEffects {
namespace {
QLabel* plainLabel(const QString& text, QWidget* parent)
{
    auto* label = new QLabel(text, parent);
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    return label;
}
} // namespace
InboxWidget::InboxWidget(IntakeController* intake, QWidget* parent)
    : QWidget{parent}
    , m_intake{intake}
{
    auto* layout  = new QVBoxLayout(this);
    auto* actions = new QHBoxLayout;
    for(const auto& entry :
        QList<QPair<QString, void (InboxWidget::*)()>>{{tr("Add files…"), &InboxWidget::addFiles},
                                                       {tr("Add folder…"), &InboxWidget::addFolder},
                                                       {tr("Add video URL…"), &InboxWidget::addUrl},
                                                       {tr("Inbox settings…"), &InboxWidget::showSettings}}) {
        auto* button = new QPushButton(entry.first, this);
        connect(button, &QPushButton::clicked, this, entry.second);
        actions->addWidget(button);
    }
    m_cancelDiscovery = new QPushButton(tr("Cancel discovery"), this);
    actions->addWidget(m_cancelDiscovery);
    connect(m_cancelDiscovery, &QPushButton::clicked, intake, &IntakeController::cancelDiscovery);
    connect(intake, &IntakeController::discoveryFailed, this,
            [this](const QString& error) { QMessageBox::information(this, tr("Music Inbox"), error); });
    actions->addStretch();
    layout->addLayout(actions);
    m_status = plainLabel({}, this);
    layout->addWidget(m_status);
    m_jobs = new QTreeWidget(this);
    m_jobs->setHeaderLabels({tr("Item"), tr("Source"), tr("State"), tr("Progress")});
    m_jobs->setRootIsDecorated(false);
    m_jobs->setAlternatingRowColors(true);
    m_jobs->setSelectionMode(QAbstractItemView::SingleSelection);
    m_jobs->header()->setSectionResizeMode(0, QHeaderView::Stretch);
    m_jobs->setColumnWidth(1, 160);
    m_jobs->setColumnWidth(2, 110);
    m_jobs->setColumnWidth(3, 80);
    layout->addWidget(m_jobs, 1);
    m_detail = plainLabel(
        tr("Audio, folders, local videos, and video URLs share this Inbox. Your source files stay untouched."), this);
    m_detail->setTextInteractionFlags(Qt::TextSelectableByMouse);
    layout->addWidget(m_detail);
    m_review   = new QWidget(this);
    auto* form = new QFormLayout(m_review);
    m_title    = new QLineEdit(m_review);
    m_artist   = new QLineEdit(m_review);
    m_album    = new QLineEdit(m_review);
    m_stream   = new QSpinBox(m_review);
    m_stream->setRange(0, 99);
    m_stream->setToolTip(tr("Zero-based audio stream number. Usually 0; choose another for a multi-audio video."));
    m_convert = new QCheckBox(tr("Convert to AAC for compatibility (changes the audio encoding)"), m_review);
    form->addRow(tr("Title"), m_title);
    form->addRow(tr("Artist"), m_artist);
    form->addRow(tr("Album"), m_album);
    form->addRow(tr("Audio stream"), m_stream);
    form->addRow(m_convert);
    auto* approve = new QPushButton(tr("Approve and import"), m_review);
    form->addRow(approve);
    connect(approve, &QPushButton::clicked, this, [this]() {
        m_intake->approve(selectedId(), m_title->text(), m_artist->text(), m_album->text(), m_stream->value(),
                          m_convert->isChecked());
    });
    layout->addWidget(m_review);
    m_review->hide();
    auto* row = new QHBoxLayout;
    m_retry   = new QPushButton(tr("Retry"), this);
    m_cancel  = new QPushButton(tr("Cancel job"), this);
    m_reveal  = new QPushButton(tr("Open containing folder"), this);
    m_show    = new QPushButton(tr("Show in Songs"), this);
    for(auto* button : {m_retry, m_cancel, m_reveal, m_show})
        row->addWidget(button);
    row->addStretch();
    layout->addLayout(row);
    connect(m_retry, &QPushButton::clicked, this, [this]() { m_intake->retry(selectedId()); });
    connect(m_cancel, &QPushButton::clicked, this, [this]() { m_intake->cancel(selectedId()); });
    connect(m_reveal, &QPushButton::clicked, this, [this]() {
        for(const auto& job : m_intake->jobs())
            if(job.id == selectedId()) {
                const auto path = job.destination.isEmpty() ? (job.remote ? job.staged : job.source) : job.destination;
                if(QFileInfo::exists(path))
                    QDesktopServices::openUrl(QUrl::fromLocalFile(QFileInfo{path}.absolutePath()));
            }
    });
    connect(m_show, &QPushButton::clicked, this, [this]() {
        for(const auto& job : m_intake->jobs())
            if(job.id == selectedId() && job.trackId >= 0)
                Q_EMIT showInLibrary(job.trackId);
    });
    connect(m_jobs, &QTreeWidget::itemSelectionChanged, this, &InboxWidget::showSelection);
    connect(intake, &IntakeController::changed, this, &InboxWidget::refresh);
    connect(intake, &IntakeController::previewReady, this, &InboxWidget::preview);
    connect(intake, &IntakeController::previewFailed, this,
            [this](const QString& error) { QMessageBox::information(this, tr("Video import"), error); });
    refresh();
}
QString InboxWidget::selectedId() const
{
    return m_jobs->currentItem() ? m_jobs->currentItem()->data(0, Qt::UserRole).toString() : QString{};
}
void InboxWidget::refresh()
{
    m_cancelDiscovery->setVisible(m_intake->isDiscovering());
    const auto selected = selectedId();
    const QSignalBlocker blocker{m_jobs};
    m_jobs->clear();
    int pending = 0;
    for(auto it = m_intake->jobs().crbegin(); it != m_intake->jobs().crend(); ++it) {
        const auto& job = *it;
        auto* item = new QTreeWidgetItem(m_jobs,
                                         {job.title.isEmpty() ? job.sourceLabel : job.title, job.sourceLabel, job.state,
                                          job.progress < 0 ? QString{} : QString::number(job.progress) + u'%'});
        item->setData(0, Qt::UserRole, job.id);
        item->setToolTip(0, job.remote ? persistentUrl(QUrl{job.source}) : job.source);
        if(job.id == selected)
            m_jobs->setCurrentItem(item);
        if(job.state == u"Needs Review"_s)
            ++pending;
    }
    m_status->setText(m_intake->storageError().isEmpty()
                          ? tr("%1 items · %2 need review · Downloads watching %3\n%4")
                                .arg(m_jobs->topLevelItemCount())
                                .arg(pending)
                                .arg(m_intake->settings().value(u"watchEnabled"_s).toBool()
                                         ? tr("on while the app is open")
                                         : tr("off"))
                                .arg(m_intake->toolsStatus())
                          : m_intake->storageError());
    if(m_intake->isDiscovering())
        m_status->setText(tr("Finding media files… ") + m_status->text());
    // Do not overwrite an in-progress metadata edit when another job advances.
    if(!m_review->isVisible() || selected != selectedId())
        showSelection();
    else {
        for(const auto& job : m_intake->jobs())
            if(job.id == selected && job.state != u"Needs Review"_s)
                showSelection();
    }
}
void InboxWidget::showSelection()
{
    const IntakeJob* selected = nullptr;
    for(const auto& job : m_intake->jobs())
        if(job.id == selectedId()) {
            selected = &job;
            break;
        }
    m_review->setVisible(selected && selected->state == u"Needs Review"_s);
    m_retry->setEnabled(selected && (selected->state == u"Failed"_s || selected->state == u"Cancelled"_s));
    m_cancel->setEnabled(selected && selected->state != u"Complete"_s && selected->state != u"Cancelled"_s);
    m_reveal->setEnabled(selected
                         && (!selected->remote || !selected->destination.isEmpty() || !selected->staged.isEmpty()));
    m_show->setEnabled(selected && selected->state == u"Complete"_s && selected->trackId >= 0);
    if(!selected)
        return;
    const auto& j = *selected;
    m_detail->setText(
        j.message + u'\n'
        + (j.destination.isEmpty() ? (j.remote ? persistentUrl(QUrl{j.source}) : j.source) : j.destination)
        + (j.duration > 0 ? tr("\n%1 seconds · %2").arg(j.duration, 0, u'f', 1).arg(j.conversion) : QString{}));
    if(j.state == u"Needs Review"_s) {
        m_title->setText(j.title);
        m_artist->setText(j.artist);
        m_album->setText(j.album);
        m_stream->setValue(j.audioStream);
        m_convert->setChecked(j.convert);
    }
}
void InboxWidget::addFiles()
{
    const auto files
        = QFileDialog::getOpenFileNames(this, tr("Add audio or video"), {},
                                        tr("Media (*.mp3 *.m4a *.aac *.flac *.wav *.aif *.aiff *.opus *.ogg *.oga *.wv "
                                           "*.ape *.mp4 *.mkv *.mov *.webm *.avi *.m4v);;All files (*)"));
    if(!files.isEmpty())
        m_intake->addFiles(files, m_intake->settings().value(u"copy"_s).toBool(true));
}
void InboxWidget::addFolder()
{
    const auto path = QFileDialog::getExistingDirectory(
        this, tr("Add a media folder"), QStandardPaths::writableLocation(QStandardPaths::MusicLocation));
    if(!path.isEmpty())
        m_intake->addFiles({path}, m_intake->settings().value(u"copy"_s).toBool(true));
}
void InboxWidget::addUrl()
{
    const auto value = QInputDialog::getText(
        this, tr("Add video URL"), tr("Single video URL (publicly downloadable media you are allowed to save):"));
    if(!value.trimmed().isEmpty()) {
        m_status->setText(tr("Fetching video details…"));
        m_intake->previewUrl(QUrl::fromUserInput(value.trimmed()));
    }
}
void InboxWidget::preview(const QJsonObject& metadata)
{
    QDialog dialog(this);
    dialog.setWindowTitle(tr("Review video import"));
    dialog.setMinimumWidth(500);
    auto* layout = new QFormLayout(&dialog);
    layout->addRow(plainLabel(tr("Source: %1\nDuration: %2 seconds\nUploader is source information, not an artist tag.")
                                  .arg(metadata.value(u"uploader"_s).toString())
                                  .arg(metadata.value(u"duration"_s).toDouble(), 0, u'f', 1),
                              &dialog));
    QLineEdit title(metadata.value(u"title"_s).toString(), &dialog),
        artist(metadata.value(u"artist"_s).toString(), &dialog), album(metadata.value(u"album"_s).toString(), &dialog);
    QCheckBox convert(tr("Convert to AAC for compatibility"), &dialog);
    layout->addRow(tr("Title"), &title);
    layout->addRow(tr("Artist"), &artist);
    layout->addRow(tr("Album"), &album);
    layout->addRow(&convert);
    layout->addRow(plainLabel(tr("Original audio is preserved when compatible. AAC conversion is not a quality "
                                 "upgrade. No album art is inferred from the video thumbnail."),
                              &dialog));
    QDialogButtonBox buttons(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, &dialog);
    buttons.button(QDialogButtonBox::Ok)->setText(tr("Download to Inbox"));
    layout->addRow(&buttons);
    connect(&buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
    connect(&buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    if(dialog.exec() == QDialog::Accepted) {
        auto values = metadata;
        values.insert(u"title"_s, title.text());
        values.insert(u"artist"_s, artist.text());
        values.insert(u"album"_s, album.text());
        values.insert(u"convert"_s, convert.isChecked());
        m_intake->acceptUrl(values);
    }
}
void InboxWidget::showSettings()
{
    QDialog dialog(this);
    dialog.setWindowTitle(tr("Music Inbox settings"));
    dialog.setMinimumWidth(620);
    auto* form          = new QFormLayout(&dialog);
    const auto settings = m_intake->settings();
    QCheckBox copy(tr("Copy imported files into the managed music folder"), &dialog);
    copy.setChecked(settings.value(u"copy"_s).toBool(true));
    form->addRow(&copy);
    form->addRow(plainLabel(tr("With copying off, audio stays at its current path. Moving it later breaks playback. "
                               "Video audio and URL downloads always go into the managed folder."),
                            &dialog));
    auto folderRow = [&dialog, form](const QString& label, const QString& path) {
        auto* row    = new QWidget(&dialog);
        auto* layout = new QHBoxLayout(row);
        layout->setContentsMargins(0, 0, 0, 0);
        auto* edit   = new QLineEdit(path, row);
        auto* browse = new QPushButton(QObject::tr("Choose…"), row);
        layout->addWidget(edit);
        layout->addWidget(browse);
        form->addRow(label, row);
        QObject::connect(browse, &QPushButton::clicked, &dialog, [&dialog, edit]() {
            const auto selected
                = QFileDialog::getExistingDirectory(&dialog, QObject::tr("Choose folder"), edit->text());
            if(!selected.isEmpty())
                edit->setText(selected);
        });
        return edit;
    };
    auto* managed = folderRow(tr("Managed music"), settings.value(u"managedFolder"_s).toString());
    QCheckBox watch(tr("Watch a Downloads folder while Side Effects is open"), &dialog);
    watch.setChecked(settings.value(u"watchEnabled"_s).toBool());
    form->addRow(&watch);
    auto* watched = folderRow(tr("Watched folder"), settings.value(u"watchFolder"_s).toString());
    QCheckBox automatic(tr("Automatically import stable files with complete tags"), &dialog);
    automatic.setChecked(settings.value(u"automatic"_s).toBool());
    form->addRow(&automatic);
    form->addRow(plainLabel(tr("Watching starts only when enabled. Files must be unchanged across three checks. "
                               "Existing files are reconciled on launch; partial downloads and symlinks are ignored."),
                            &dialog));
    QList<QLineEdit*> tools;
    for(const QString& tool : {QString{u"ffprobe"_s}, QString{u"ffmpeg"_s}, QString{u"yt-dlp"_s}}) {
        auto* edit = new QLineEdit(settings.value(tool + u"Path"_s).toString(), &dialog);
        edit->setPlaceholderText(m_intake->toolPath(tool).isEmpty() ? tr("Executable path (not found)")
                                                                    : m_intake->toolPath(tool));
        form->addRow(tool, edit);
        tools.append(edit);
    }
    form->addRow(plainLabel(tr("Blank tool paths use automatic detection. On macOS, install tools with: brew install "
                               "ffmpeg yt-dlp. Some video sites also need a JavaScript runtime supported by yt-dlp."),
                            &dialog));
    QDialogButtonBox buttons(QDialogButtonBox::Save | QDialogButtonBox::Cancel, &dialog);
    form->addRow(&buttons);
    connect(&buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    connect(&buttons, &QDialogButtonBox::accepted, &dialog, [&]() {
        auto values = settings;
        values.insert(u"copy"_s, copy.isChecked());
        values.insert(u"managedFolder"_s, managed->text().trimmed());
        values.insert(u"watchFolder"_s, watched->text().trimmed());
        values.insert(u"watchEnabled"_s, watch.isChecked());
        values.insert(u"automatic"_s, automatic.isChecked());
        const QStringList names{u"ffprobe"_s, u"ffmpeg"_s, u"yt-dlp"_s};
        for(int i = 0; i < 3; ++i)
            values.insert(names[i] + u"Path"_s, tools[i]->text().trimmed());
        if(m_intake->setSettings(values))
            dialog.accept();
        else
            QMessageBox::information(&dialog, tr("Settings not saved"),
                                     tr("Use absolute folder paths, keep managed music outside the watched folder, and "
                                        "check that the Inbox journal is writable."));
    });
    dialog.exec();
}
} // namespace Fooyin::SideEffects
