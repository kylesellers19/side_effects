// SPDX-License-Identifier: GPL-3.0-or-later
#include "intakecontroller.h"

#include <QCoreApplication>
#include <QDateTime>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QStandardPaths>
#include <QUuid>
#include <QtConcurrentRun>

using namespace Qt::StringLiterals;

namespace Fooyin::SideEffects {
QJsonObject IntakeJob::json() const
{
    return {{u"id"_s, id},
            {u"source"_s, remote ? persistentUrl(QUrl{source}) : source},
            {u"state"_s, state},
            {u"title"_s, title},
            {u"artist"_s, artist},
            {u"album"_s, album},
            {u"message"_s, message},
            {u"destination"_s, destination},
            {u"hash"_s, hash},
            {u"sourceHash"_s, sourceHash},
            {u"sourceId"_s, sourceId},
            {u"sourceLabel"_s, sourceLabel},
            {u"staged"_s, staged},
            {u"conversion"_s, conversion},
            {u"duration"_s, duration},
            {u"trackId"_s, trackId},
            {u"copy"_s, copy},
            {u"reviewed"_s, reviewed},
            {u"remote"_s, remote},
            {u"convert"_s, convert},
            {u"requireReview"_s, requireReview},
            {u"audioStream"_s, audioStream},
            {u"created"_s, created}};
}

IntakeJob IntakeJob::fromJson(const QJsonObject& object)
{
    IntakeJob j;
    j.id            = object.value(u"id"_s).toString();
    j.source        = object.value(u"source"_s).toString();
    j.state         = object.value(u"state"_s).toString(u"Queued"_s);
    j.progress      = j.state == u"Complete"_s ? 100 : -1;
    j.title         = object.value(u"title"_s).toString();
    j.artist        = object.value(u"artist"_s).toString();
    j.album         = object.value(u"album"_s).toString();
    j.message       = object.value(u"message"_s).toString();
    j.destination   = object.value(u"destination"_s).toString();
    j.hash          = object.value(u"hash"_s).toString();
    j.sourceHash    = object.value(u"sourceHash"_s).toString();
    j.sourceId      = object.value(u"sourceId"_s).toString();
    j.sourceLabel   = object.value(u"sourceLabel"_s).toString();
    j.staged        = object.value(u"staged"_s).toString();
    j.duration      = object.value(u"duration"_s).toDouble();
    j.trackId       = object.value(u"trackId"_s).toInt(-1);
    j.copy          = object.value(u"copy"_s).toBool(true);
    j.reviewed      = object.value(u"reviewed"_s).toBool();
    j.remote        = object.value(u"remote"_s).toBool();
    j.convert       = object.value(u"convert"_s).toBool();
    j.audioStream   = object.value(u"audioStream"_s).toInt();
    j.requireReview = object.value(u"requireReview"_s).toBool();
    j.conversion    = object.value(u"conversion"_s).toString(u"original"_s);
    j.created       = object.value(u"created"_s).toInteger();
    return j;
}

IntakeController::IntakeController(MusicLibrary* library, QString directory,
                                   std::function<bool(const Track&)> retainTrack, QObject* parent)
    : QObject{parent}
    , m_library{library}
    , m_retainTrack{std::move(retainTrack)}
    , m_directory{std::move(directory)}
{
    const auto music = QStandardPaths::writableLocation(QStandardPaths::MusicLocation);
    m_settings       = {{u"managedFolder"_s, QString{music + u"/Side Effects/Media"_s}},
                        {u"watchFolder"_s,
                         QString{QStandardPaths::writableLocation(QStandardPaths::DownloadLocation) + u"/Side Effects"_s}},
                        {u"watchEnabled"_s, false},
                        {u"automatic"_s, false},
                        {u"copy"_s, true}};
    QFile file{m_directory + u"/inbox.json"_s};
    if(file.exists()) {
        if(!file.open(QIODevice::ReadOnly))
            m_storageError = u"Cannot read the Music Inbox journal."_s;
        else {
            QJsonParseError error;
            const auto doc = QJsonDocument::fromJson(file.readAll(), &error);
            if(error.error != QJsonParseError::NoError || !doc.isObject()
               || doc.object().value(u"version"_s).toInt() != 1)
                m_storageError
                    = u"The Music Inbox journal is unreadable or from a newer version. It has not been overwritten."_s;
            else {
                const auto root     = doc.object();
                const auto settings = root.value(u"settings"_s).toObject();
                for(auto it = settings.begin(); it != settings.end(); ++it)
                    m_settings.insert(it.key(), it.value());
                for(const auto& value : root.value(u"jobs"_s).toArray()) {
                    auto j = IntakeJob::fromJson(value.toObject());
                    if(j.id.isEmpty() || j.source.isEmpty())
                        continue;
                    if(!QStringList{u"Complete"_s, u"Failed"_s, u"Cancelled"_s, u"Needs Review"_s, u"Queued"_s}
                            .contains(j.state)) {
                        j.state   = u"Queued"_s;
                        j.message = u"Recovering an interrupted import."_s;
                    }
                    m_jobs.append(j);
                }
                const auto seen = root.value(u"seen"_s).toObject();
                for(auto it = seen.begin(); it != seen.end(); ++it)
                    m_seen.insert(it.key(), it.value().toString());
            }
        }
    }
    m_poll.setInterval(2500);
    connect(&m_poll, &QTimer::timeout, this, &IntakeController::pollFolder);
    m_next.setSingleShot(true);
    connect(&m_next, &QTimer::timeout, this, &IntakeController::advance);
    connect(m_library, &MusicLibrary::tracksScanned, this, [this](int id, const TrackList& tracks) {
        if(id == m_scanId)
            m_scanned = tracks;
    });
    connect(m_library, &MusicLibrary::scanFinished, this, [this](int id, ScanRequest::Type, bool cancelled) {
        if(id == m_scanId)
            completeScan(id, cancelled);
    });
    connect(m_library, &MusicLibrary::tracksLoaded, this, [this]() { start(); });
}

IntakeController::~IntakeController()
{
    m_stopping->store(true);
    cancelDiscovery();
    if(m_cancel)
        m_cancel->store(true);
    if(m_process) {
        m_process->disconnect(this);
        m_process->kill();
        m_process->waitForFinished(1500);
    }
    if(m_worker)
        m_worker->waitForFinished();
    save();
}

const QList<IntakeJob>& IntakeController::jobs() const
{
    return m_jobs;
}
QJsonObject IntakeController::settings() const
{
    return m_settings;
}
QString IntakeController::storageError() const
{
    return m_storageError;
}

bool IntakeController::setSettings(const QJsonObject& settings)
{
    const auto managed = settings.value(u"managedFolder"_s).toString().trimmed();
    const auto watch   = settings.value(u"watchFolder"_s).toString().trimmed();
    if(!QDir::isAbsolutePath(managed) || (settings.value(u"watchEnabled"_s).toBool() && !QDir::isAbsolutePath(watch)))
        return false;
    // A managed destination inside the watched tree would ingest its own output.
    const auto cleanWatch   = QDir::cleanPath(watch);
    const auto cleanManaged = QDir::cleanPath(managed);
    if(settings.value(u"watchEnabled"_s).toBool()
       && (cleanManaged == cleanWatch || cleanManaged.startsWith(cleanWatch + u'/')))
        return false;
    if(settings.value(u"watchEnabled"_s).toBool() && QDir{watch}.isRoot())
        return false;
    if(m_settings.value(u"watchFolder"_s) != settings.value(u"watchFolder"_s))
        m_stable.clear();
    m_settings        = settings;
    const bool result = save();
    Q_EMIT changed();
    return result;
}

QString IntakeController::toolPath(const QString& tool) const
{
    if(const QString configured = m_settings.value(tool + u"Path"_s).toString(); !configured.isEmpty()) {
        return QFileInfo{configured}.isExecutable() ? configured : QString{};
    }
    QStringList paths{QCoreApplication::applicationDirPath() + u"/../Helpers"_s, u"/opt/homebrew/bin"_s,
                      u"/usr/local/bin"_s, u"/usr/bin"_s};
    const auto fromPath = QStandardPaths::findExecutable(tool);
    return fromPath.isEmpty() ? QStandardPaths::findExecutable(tool, paths) : fromPath;
}

QString IntakeController::toolsStatus() const
{
    QStringList status;
    for(const QString& tool : {QString{u"ffprobe"_s}, QString{u"ffmpeg"_s}, QString{u"yt-dlp"_s}})
        status.append(tool + (toolPath(tool).isEmpty() ? u": unavailable"_s : u": ready"_s));
    return status.join(u"  ·  "_s);
}

IntakeJob* IntakeController::job(const QString& id)
{
    for(auto& j : m_jobs)
        if(j.id == id)
            return &j;
    return nullptr;
}

bool IntakeController::save()
{
    if(!m_storageError.isEmpty())
        return false;
    QJsonArray jobs;
    for(const auto& j : m_jobs)
        jobs.append(j.json());
    QJsonObject seen;
    for(auto it = m_seen.begin(); it != m_seen.end(); ++it)
        seen.insert(it.key(), it.value());
    QDir{}.mkpath(m_directory);
    QSaveFile file{m_directory + u"/inbox.json"_s};
    const auto bytes
        = QJsonDocument{QJsonObject{
                            {u"version"_s, 1}, {u"jobs"_s, jobs}, {u"settings"_s, m_settings}, {u"seen"_s, seen}}}
              .toJson();
    if(!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
        m_storageError
            = u"Cannot save the Music Inbox journal. Check disk space and folder permissions; intake is paused."_s;
        Q_EMIT changed();
        return false;
    }
    return true;
}

void IntakeController::start()
{
    if(m_started)
        return;
    m_started = true;
    m_poll.start();
    m_next.start(0);
}

bool IntakeController::isDiscovering() const
{
    return !m_discovery.empty();
}
void IntakeController::cancelDiscovery()
{
    for(const auto& cancel : m_discovery)
        cancel->store(true);
}
void IntakeController::addFiles(const QStringList& paths, bool copy)
{
    for(const auto& path : paths) {
        if(QFileInfo{path}.isDir() && QDir{path}.isRoot()) {
            Q_EMIT discoveryFailed(u"Choose a specific media folder instead of the filesystem root."_s);
            return;
        }
    }
    const auto cancelled = std::make_shared<std::atomic_bool>(false);
    const auto stopping  = m_stopping;
    m_discovery.append(cancelled);
    Q_EMIT changed();
    auto* watcher = new QFutureWatcher<QStringList>{this};
    connect(watcher, &QFutureWatcher<QStringList>::finished, this, [this, watcher, copy, cancelled]() {
        const auto files = cancelled->load() ? QStringList{} : watcher->result();
        watcher->deleteLater();
        m_discovery.removeOne(cancelled);
        appendFiles(files, copy, false);
        Q_EMIT filesDiscovered(files.size());
    });
    watcher->setFuture(QtConcurrent::run([paths, cancelled, stopping]() {
        QStringList files;
        for(const auto& path : paths) {
            if(cancelled->load() || stopping->load())
                return QStringList{};
            const QFileInfo input{path};
            if(input.isSymLink())
                continue;
            if(input.isDir()) {
                QDirIterator it{path, QDir::Files | QDir::NoSymLinks, QDirIterator::Subdirectories};
                while(!cancelled->load() && !stopping->load() && it.hasNext()) {
                    const QString file = it.next();
                    if(isMediaFile(file))
                        files.append(QFileInfo{file}.absoluteFilePath());
                }
            }
            else if(isMediaFile(path))
                files.append(input.absoluteFilePath());
        }
        if(cancelled->load() || stopping->load())
            return QStringList{};
        files.removeDuplicates();
        return files;
    }));
}

void IntakeController::appendFiles(const QStringList& paths, bool copy, bool watched)
{
    if(!m_storageError.isEmpty())
        return;
    for(const auto& path : paths) {
        bool pending{false};
        for(const auto& existing : m_jobs) {
            if(existing.source == path
               && !QStringList{u"Complete"_s, u"Cancelled"_s, u"Failed"_s}.contains(existing.state))
                pending = true;
        }
        if(pending)
            continue;
        IntakeJob j;
        j.id          = QUuid::createUuid().toString(QUuid::WithoutBraces);
        j.source      = path;
        j.copy        = copy;
        j.created     = QDateTime::currentMSecsSinceEpoch();
        j.sourceLabel = QFileInfo{path}.fileName();
        if(watched && !m_settings.value(u"automatic"_s).toBool()) {
            j.requireReview = true;
        }
        m_jobs.append(j);
    }
    save();
    Q_EMIT changed();
    if(m_started)
        m_next.start(0);
}

void IntakeController::advance()
{
    if(m_busy || m_previewing || !m_started || !m_storageError.isEmpty())
        return;
    for(const auto& j : std::as_const(m_jobs)) {
        if(j.state == u"Queued"_s) {
            m_active = j.id;
            m_busy   = true;
            m_cancel = std::make_shared<std::atomic_bool>(false);
            processJob();
            return;
        }
    }
}

void IntakeController::finish(const QString& state, const QString& message)
{
    if(auto* j = job(m_active)) {
        j->state    = state;
        j->message  = message;
        j->progress = state == u"Complete"_s ? 100 : -1;
    }
    m_active.clear();
    m_scanId = -1;
    m_scanned.clear();
    m_busy = false;
    save();
    Q_EMIT changed();
    m_next.start(0);
}

void IntakeController::run(const QString& executable, const QStringList& arguments, int timeoutMs,
                           std::function<void(int, QByteArray, QByteArray)> callback)
{
    auto* process = new QProcess{this};
    m_process     = process;
    auto* timer   = new QTimer{process};
    timer->setSingleShot(true);
    auto out           = std::make_shared<QByteArray>();
    auto err           = std::make_shared<QByteArray>();
    auto done          = std::make_shared<bool>(false);
    auto finishProcess = [this, process, timer, out, err, done, callback](int code) {
        if(std::exchange(*done, true))
            return;
        timer->stop();
        out->append(process->readAllStandardOutput());
        err->append(process->readAllStandardError());
        if(m_process == process)
            m_process = nullptr;
        process->deleteLater();
        callback(code, *out, err->right(4000));
    };
    connect(process, &QProcess::readyReadStandardOutput, this, [this, process, out]() {
        const auto chunk = process->readAllStandardOutput();
        out->append(chunk);
        if(auto* j = job(m_active); j && j->state == u"Downloading"_s) {
            const auto lines = chunk.split('\n');
            for(const auto& line : lines)
                if(line.startsWith("SE_PROGRESS:")) {
                    bool ok{false};
                    const auto value = line.mid(12).trimmed().replace("%", "").toDouble(&ok);
                    if(ok) {
                        j->progress = std::clamp(static_cast<int>(value), 0, 100);
                        Q_EMIT changed();
                    }
                }
        }
        if(out->size() > 2 * 1024 * 1024)
            process->kill();
    });
    connect(process, &QProcess::readyReadStandardError, this, [process, err]() {
        err->append(process->readAllStandardError());
        if(err->size() > 8192)
            *err = err->right(8192);
    });
    connect(process, &QProcess::finished, this, [finishProcess](int code, QProcess::ExitStatus status) {
        finishProcess(status == QProcess::NormalExit ? code : -1);
    });
    connect(process, &QProcess::errorOccurred, this, [process, finishProcess, err](QProcess::ProcessError error) {
        if(error == QProcess::FailedToStart) {
            *err = process->errorString().toUtf8();
            finishProcess(-1);
        }
    });
    connect(timer, &QTimer::timeout, this, [process, err]() {
        *err = "The operation timed out. Retry when the source is available.";
        process->kill();
    });
    process->setProcessChannelMode(QProcess::SeparateChannels);
    process->start(executable, arguments, QIODevice::ReadOnly);
    timer->start(timeoutMs);
}

void IntakeController::processJob()
{
    auto* j = job(m_active);
    if(!j)
        return;
    if(!j->destination.isEmpty() && QFileInfo::exists(j->destination) && !j->hash.isEmpty()) {
        const auto path     = j->destination;
        const auto expected = j->hash;
        m_worker            = new QFutureWatcher<FileResult>{this};
        auto* worker        = m_worker;
        connect(worker, &QFutureWatcher<FileResult>::finished, this, [this, worker, expected]() {
            const auto result = worker->result();
            m_worker          = nullptr;
            worker->deleteLater();
            if(m_cancel->load()) {
                finish(u"Cancelled"_s);
                return;
            }
            if(result.hash != expected) {
                finish(u"Failed"_s, u"The saved output changed. It was not overwritten."_s);
                return;
            }
            registerFile();
        });
        const auto cancel = m_cancel;
        worker->setFuture(
            QtConcurrent::run([path, cancel]() { return FileResult{path, fileHash(path, cancel), {}, false}; }));
        return;
    }
    if(j->remote) {
        if(toolPath(u"yt-dlp"_s).isEmpty()) {
            finish(u"Failed"_s, u"URL imports need yt-dlp. Set up the tool in Inbox settings, then retry."_s);
            return;
        }
        const QString dir = m_directory + u"/staging/"_s + j->id;
        QDir{}.mkpath(dir);
        j->state = u"Downloading"_s;
        j->message.clear();
        save();
        Q_EMIT changed();
        run(toolPath(u"yt-dlp"_s),
            {u"--ignore-config"_s, u"--no-playlist"_s, u"--no-overwrites"_s, u"--newline"_s, u"--progress-template"_s,
             u"download:SE_PROGRESS:%(progress._percent_str)s"_s, u"--print"_s, u"after_move:SE_FILE:%(filepath)s"_s,
             u"-f"_s, u"bestaudio/best"_s, u"-o"_s, dir + u"/source.%(ext)s"_s, u"--"_s, j->source},
            30 * 60 * 1000, [this, dir](int code, const QByteArray& out, const QByteArray&) {
                if(m_cancel->load()) {
                    finish(u"Cancelled"_s);
                    return;
                }
                if(code != 0) {
                    finish(
                        u"Failed"_s,
                        u"Download failed. Check the URL, network, site support, and downloader/runtime versions in Inbox settings."_s);
                    return;
                }
                QString path;
                for(const auto& line : out.split('\n'))
                    if(line.startsWith("SE_FILE:"))
                        path = QString::fromUtf8(line.mid(8)).trimmed();
                const auto canonical = QFileInfo{path}.canonicalFilePath();
                if(canonical.isEmpty() || !canonical.startsWith(QFileInfo{dir}.canonicalFilePath() + u'/')) {
                    finish(u"Failed"_s, u"The downloader did not produce a valid file in its staging folder."_s);
                    return;
                }
                job(m_active)->staged = canonical;
                save();
                inspect(canonical);
            });
        return;
    }
    const auto source = j->source;
    if(!QFileInfo{source}.isFile()) {
        finish(u"Failed"_s, u"Source is missing. Reconnect its drive or restore the file, then retry."_s);
        return;
    }
    j->state = u"Inspecting"_s;
    j->message.clear();
    save();
    Q_EMIT changed();
    m_worker     = new QFutureWatcher<FileResult>{this};
    auto* worker = m_worker;
    connect(worker, &QFutureWatcher<FileResult>::finished, this, [this, worker, source]() {
        const auto result = worker->result();
        m_worker          = nullptr;
        worker->deleteLater();
        if(m_cancel->load()) {
            finish(u"Cancelled"_s);
            return;
        }
        if(result.hash.isEmpty()) {
            finish(u"Failed"_s, u"Cannot read the source file."_s);
            return;
        }
        auto* current       = job(m_active);
        current->sourceHash = result.hash;
        for(const auto& existing : std::as_const(m_jobs)) {
            if(existing.id != current->id && existing.state == u"Complete"_s && existing.sourceHash == result.hash
               && QFileInfo::exists(existing.destination) && m_library->trackForId(existing.trackId).isValid()) {
                current->destination = existing.destination;
                current->hash        = existing.hash;
                current->trackId     = existing.trackId;
                finish(u"Complete"_s, u"Already in the library. No additional copy was created."_s);
                return;
            }
        }
        save();
        inspect(source);
    });
    const auto cancel = m_cancel;
    worker->setFuture(
        QtConcurrent::run([source, cancel]() { return FileResult{source, fileHash(source, cancel), {}, false}; }));
}

void IntakeController::inspect(const QString& path)
{
    if(toolPath(u"ffprobe"_s).isEmpty()) {
        finish(u"Failed"_s, u"Import inspection needs ffprobe. Set up FFmpeg in Inbox settings, then retry."_s);
        return;
    }
    job(m_active)->state = u"Inspecting"_s;
    save();
    Q_EMIT changed();
    run(toolPath(u"ffprobe"_s),
        {u"-v"_s, u"error"_s, u"-print_format"_s, u"json"_s, u"-show_format"_s, u"-show_streams"_s, u"-i"_s, path},
        60000, [this, path](int code, const QByteArray& out, const QByteArray&) {
            if(m_cancel->load()) {
                finish(u"Cancelled"_s);
                return;
            }
            const auto info = probeInfo(out);
            if(code != 0 || !info.error.isEmpty()) {
                finish(u"Failed"_s, info.error.isEmpty()
                                        ? u"Cannot read this media file. It may still be downloading or damaged."_s
                                        : info.error);
                return;
            }
            auto* j     = job(m_active);
            j->duration = info.duration;
            if(!j->reviewed) {
                if(j->title.isEmpty())
                    j->title = info.title;
                if(j->artist.isEmpty())
                    j->artist = info.artist;
                if(j->album.isEmpty())
                    j->album = info.album;
            }
            const bool extraction = info.video || isVideoFile(path) || j->remote;
            if(!j->reviewed
               && (j->requireReview || j->title.isEmpty() || j->artist.isEmpty() || info.audioStreams > 1
                   || (extraction && audioContainer(info.codec).isEmpty()))) {
                if(j->title.isEmpty()) {
                    const auto suggested = suggestDetails(QFileInfo{path}.completeBaseName());
                    j->title             = suggested.title;
                    if(j->artist.isEmpty())
                        j->artist = suggested.artist;
                }
                finish(u"Needs Review"_s,
                       QString{u"Check title and artist. Audio streams: %1. %2"_s}
                           .arg(info.audioStreams)
                           .arg(audioContainer(info.codec).isEmpty()
                                    ? u"Select AAC compatibility conversion for this codec."_s
                                    : u"Details are saved in the library and its copy; originals stay unchanged."_s));
                return;
            }
            if(j->audioStream < 0 || j->audioStream >= info.audioStreams) {
                finish(u"Needs Review"_s,
                       u"The selected audio stream does not exist. Use a zero-based stream number."_s);
                return;
            }
            if(extraction)
                extract(path, info);
            else
                prepareFile(path);
        });
}

void IntakeController::extract(const QString& path, const MediaInfo& info)
{
    auto* j           = job(m_active);
    QString extension = j->convert ? u"m4a"_s : audioContainer(info.codecs.value(j->audioStream));
    if(extension.isEmpty()) {
        finish(u"Needs Review"_s, u"Select AAC compatibility conversion for this audio codec."_s);
        return;
    }
    if(toolPath(u"ffmpeg"_s).isEmpty()) {
        finish(u"Failed"_s, u"Audio extraction needs the ffmpeg executable. Set it up in Inbox settings."_s);
        return;
    }
    const QString dir = m_directory + u"/staging/"_s + j->id;
    QDir{}.mkpath(dir);
    const QString output = dir + u"/audio."_s + extension;
    j->state             = u"Extracting"_s;
    j->conversion        = j->convert ? u"AAC compatibility conversion"_s : u"Original audio stream"_s;
    save();
    Q_EMIT changed();
    QStringList args{u"-nostdin"_s,
                     u"-v"_s,
                     u"error"_s,
                     u"-y"_s,
                     u"-i"_s,
                     path,
                     u"-map"_s,
                     u"0:a:"_s + QString::number(j->audioStream),
                     u"-vn"_s,
                     u"-c:a"_s,
                     j->convert ? u"aac"_s : u"copy"_s};
    if(j->convert)
        args << u"-b:a"_s << u"256k"_s;
    args << output;
    run(toolPath(u"ffmpeg"_s), args, 20 * 60 * 1000, [this, output](int code, const QByteArray&, const QByteArray&) {
        if(m_cancel->load()) {
            finish(u"Cancelled"_s);
            return;
        }
        if(code != 0 || QFileInfo{output}.size() == 0) {
            finish(u"Needs Review"_s,
                   u"Extraction failed. Try AAC compatibility conversion, or select another audio stream."_s);
            return;
        }
        run(toolPath(u"ffprobe"_s),
            {u"-v"_s, u"error"_s, u"-print_format"_s, u"json"_s, u"-show_format"_s, u"-show_streams"_s, u"-i"_s,
             output},
            60000, [this, output](int result, const QByteArray& data, const QByteArray&) {
                if(m_cancel->load()) {
                    finish(u"Cancelled"_s);
                    return;
                }
                if(result != 0 || !probeInfo(data).error.isEmpty()) {
                    finish(u"Failed"_s, u"The extracted audio did not validate."_s);
                    return;
                }
                prepareFile(output);
            });
    });
}

void IntakeController::prepareFile(const QString& path)
{
    auto* j            = job(m_active);
    const bool managed = j->copy || j->remote || path != j->source;
    if(j->destination.isEmpty()) {
        j->destination = managed
                           ? m_settings.value(u"managedFolder"_s).toString() + u'/'
                                 + safeName(j->artist.isEmpty() ? u"Unknown Artist"_s : j->artist) + u'/'
                                 + safeName(j->album.isEmpty() ? u"Singles"_s : j->album) + u'/' + safeName(j->title)
                                 + u" - "_s + j->id.left(8) + u'.' + QFileInfo{path}.suffix().toLower()
                           : path;
    }
    j->state   = u"Importing"_s;
    j->message = managed ? u"Copying and verifying audio…"_s : u"Verifying the original file…"_s;
    if(!save()) {
        finish(u"Failed"_s, m_storageError);
        return;
    }
    Q_EMIT changed();
    const auto destination = j->destination;
    const auto cancel      = m_cancel;
    m_worker               = new QFutureWatcher<FileResult>{this};
    auto* worker           = m_worker;
    connect(worker, &QFutureWatcher<FileResult>::finished, this, [this, worker]() {
        const auto result = worker->result();
        m_worker          = nullptr;
        worker->deleteLater();
        if(result.cancelled || m_cancel->load()) {
            finish(u"Cancelled"_s);
            return;
        }
        if(!result.error.isEmpty()) {
            finish(u"Failed"_s, result.error);
            return;
        }
        auto* j        = job(m_active);
        j->hash        = result.hash;
        j->destination = result.path;
        if(!save()) {
            finish(u"Failed"_s, m_storageError);
            return;
        }
        registerFile();
    });
    worker->setFuture(
        QtConcurrent::run([path, destination, cancel]() { return copyMedia(path, destination, cancel); }));
}

void IntakeController::registerFile()
{
    auto* j    = job(m_active);
    j->state   = u"Importing"_s;
    j->message = u"Registering in your music library…"_s;
    save();
    Q_EMIT changed();
    for(const auto& track : m_library->tracks()) {
        if(track.filepath() == j->destination) {
            m_scanned = {track};
            m_scanId  = -2;
            completeScan(-2, false);
            return;
        }
    }
    m_scanned.clear();
    const auto request = m_library->scanFiles({QUrl::fromLocalFile(j->destination)});
    m_scanId           = request.id;
    if(m_scanId < 0)
        finish(u"Failed"_s,
               u"The file is ready, but the library could not start registration. Retry to register it."_s);
}

void IntakeController::completeScan(int id, bool cancelled)
{
    if(id != m_scanId || m_active.isEmpty())
        return;
    if(cancelled || (m_cancel && m_cancel->load())) {
        finish(u"Cancelled"_s, u"The file was preserved. Retry to finish registration."_s);
        return;
    }
    auto* j = job(m_active);
    Track imported;
    for(const auto& track : m_scanned)
        if(track.filepath() == j->destination) {
            imported = track;
            break;
        }
    if(!imported.isValid()) {
        for(const auto& track : m_library->tracks())
            if(track.filepath() == j->destination) {
                imported = track;
                break;
            }
    }
    if(!imported.isValid()) {
        finish(u"Failed"_s,
               u"The file was preserved, but the library could not read it. Retry after checking its format."_s);
        return;
    }
    j->trackId = imported.id();
    // Reviewed metadata goes to the library and the managed copy, never to source files.
    const bool corrected = (!j->title.isEmpty() && j->title != imported.title())
                        || (!j->artist.isEmpty() && QStringList{j->artist} != imported.artists())
                        || (!j->album.isEmpty() && j->album != imported.album());
    if(!j->title.isEmpty())
        imported.setTitle(j->title);
    if(!j->artist.isEmpty())
        imported.setArtists({j->artist});
    if(!j->album.isEmpty())
        imported.setAlbum(j->album);
    m_library->updateTrackMetadata({imported});
    const bool managedCopy = j->destination != j->source;
    // Unmanaged tracks without a playlist reference are pruned by the core on restart.
    if(!m_retainTrack || !m_retainTrack(imported)) {
        finish(u"Failed"_s,
               u"The file is safe, but its Imported Music playlist reference could not be saved. Retry to finish."_s);
        return;
    }
    // Keep the details with the managed copy, so reloading tags or moving the file doesn't lose them.
    // Last, because it changes the file's hash. Referenced originals are never written.
    if(managedCopy && corrected)
        m_library->writeTrackMetadata({imported});
    finish(u"Complete"_s, u"Added to your library. Original file preserved."_s);
}

void IntakeController::approve(const QString& id, const QString& title, const QString& artist, const QString& album,
                               int audioStream, bool convert)
{
    auto* j = job(id);
    if(!j || j->state != u"Needs Review"_s)
        return;
    j->title       = title.trimmed().left(1000);
    j->artist      = artist.trimmed().left(1000);
    j->album       = album.trimmed().left(1000);
    j->audioStream = audioStream;
    j->convert     = convert;
    j->reviewed    = true;
    j->state       = u"Queued"_s;
    j->message.clear();
    save();
    Q_EMIT changed();
    m_next.start(0);
}

void IntakeController::retry(const QString& id)
{
    auto* j = job(id);
    if(!j || !QStringList{u"Failed"_s, u"Cancelled"_s}.contains(j->state))
        return;
    j->state = u"Queued"_s;
    j->message.clear();
    save();
    Q_EMIT changed();
    m_next.start(0);
}

void IntakeController::cancel(const QString& id)
{
    auto* j = job(id);
    if(!j || j->state == u"Complete"_s)
        return;
    if(id == m_active) {
        m_cancel->store(true);
        if(m_process)
            m_process->kill();
        else if(m_scanId >= 0)
            m_library->cancelScan(m_scanId);
        else if(!m_worker)
            finish(u"Cancelled"_s);
    }
    else {
        j->state = u"Cancelled"_s;
        j->message.clear();
        save();
        Q_EMIT changed();
    }
}

void IntakeController::previewUrl(const QUrl& url)
{
    if(m_busy || m_previewing) {
        Q_EMIT previewFailed(u"Finish or cancel the current intake job before previewing a URL."_s);
        return;
    }
    if(!isPermittedUrl(url)) {
        Q_EMIT previewFailed(u"Enter a valid HTTP or HTTPS video URL without embedded credentials."_s);
        return;
    }
    if(toolPath(u"yt-dlp"_s).isEmpty()) {
        Q_EMIT previewFailed(u"URL imports need yt-dlp. Configure it in Inbox settings."_s);
        return;
    }
    m_previewing = true;
    run(toolPath(u"yt-dlp"_s),
        {u"--ignore-config"_s, u"--no-playlist"_s, u"--flat-playlist"_s, u"--skip-download"_s, u"--dump-single-json"_s,
         u"--"_s, url.toString()},
        120000, [this, url](int code, const QByteArray& data, const QByteArray&) {
            m_previewing    = false;
            const auto doc  = QJsonDocument::fromJson(data);
            const auto info = doc.object();
            if(code != 0 || !doc.isObject() || info.contains(u"entries"_s) || info.value(u"is_live"_s).toBool())
                Q_EMIT previewFailed(
                    u"Could not preview this single video. Check site support, network, and downloader/runtime versions. Live streams and playlists are not supported."_s);
            else
                Q_EMIT previewReady(QJsonObject{{u"url"_s, url.toString()},
                                                {u"title"_s, info.value(u"title"_s).toString().left(1000)},
                                                {u"uploader"_s, info.value(u"uploader"_s).toString().left(1000)},
                                                {u"duration"_s, info.value(u"duration"_s)},
                                                {u"sourceId"_s, QString{info.value(u"extractor_key"_s).toString() + u':'
                                                                        + info.value(u"id"_s).toString()}},
                                                {u"artist"_s, info.value(u"artist"_s).toString().left(1000)},
                                                {u"album"_s, info.value(u"album"_s).toString().left(1000)}});
            m_next.start(0);
        });
}

void IntakeController::acceptUrl(const QJsonObject& preview)
{
    if(!isPermittedUrl(QUrl{preview.value(u"url"_s).toString()}) || !m_storageError.isEmpty())
        return;
    const auto sourceId = preview.value(u"sourceId"_s).toString();
    for(const auto& j : m_jobs) {
        if(!sourceId.isEmpty() && j.sourceId == sourceId && j.state != u"Cancelled"_s && j.state != u"Failed"_s
           && (j.state != u"Complete"_s || QFileInfo::exists(j.destination))) {
            Q_EMIT previewFailed(
                u"This video is already in the Inbox or library. Use the existing item's retry action if needed."_s);
            return;
        }
    }
    IntakeJob j;
    j.id          = QUuid::createUuid().toString(QUuid::WithoutBraces);
    j.created     = QDateTime::currentMSecsSinceEpoch();
    j.source      = preview.value(u"url"_s).toString();
    j.remote      = true;
    j.copy        = true;
    j.title       = preview.value(u"title"_s).toString();
    j.artist      = preview.value(u"artist"_s).toString();
    j.album       = preview.value(u"album"_s).toString();
    j.sourceLabel = preview.value(u"uploader"_s).toString();
    j.duration    = preview.value(u"duration"_s).toDouble();
    j.sourceId    = sourceId;
    j.convert     = preview.value(u"convert"_s).toBool();
    m_jobs.append(j);
    save();
    Q_EMIT changed();
    m_next.start(0);
}

void IntakeController::pollFolder()
{
    if(m_polling || !m_settings.value(u"watchEnabled"_s).toBool() || !m_storageError.isEmpty())
        return;
    m_polling         = true;
    const auto folder = m_settings.value(u"watchFolder"_s).toString();
    auto* watcher     = new QFutureWatcher<QMap<QString, QString>>{this};
    connect(watcher, &QFutureWatcher<QMap<QString, QString>>::finished, this, [this, watcher, folder]() {
        const auto files = watcher->result();
        watcher->deleteLater();
        m_polling = false;
        if(!m_settings.value(u"watchEnabled"_s).toBool() || m_settings.value(u"watchFolder"_s).toString() != folder)
            return;
        QStringList ready;
        for(auto it = m_stable.begin(); it != m_stable.end();) {
            const auto split = it.key().lastIndexOf(u'\n');
            if(files.value(it.key().left(split)) != it.key().mid(split + 1))
                it = m_stable.erase(it);
            else
                ++it;
        }
        for(auto it = files.begin(); it != files.end(); ++it) {
            const QString key = it.key() + u'\n' + it.value();
            if(m_seen.value(it.key()) == it.value())
                continue;
            if(++m_stable[key] >= 3) {
                ready.append(it.key());
                m_seen[it.key()] = it.value();
                m_stable.remove(key);
            }
        }
        if(m_stable.size() > 20000)
            m_stable.clear();
        if(!ready.isEmpty())
            appendFiles(ready, m_settings.value(u"copy"_s).toBool(true), true);
    });
    watcher->setFuture(QtConcurrent::run([folder, stopping = m_stopping]() {
        QMap<QString, QString> files;
        QDirIterator it{folder, QDir::Files | QDir::NoSymLinks, QDirIterator::Subdirectories};
        while(!stopping->load() && it.hasNext()) {
            const auto path = it.next();
            const QFileInfo file{path};
            if(isMediaFile(path) && file.size() > 0)
                files.insert(file.absoluteFilePath(), QString::number(file.size()) + u':'
                                                          + QString::number(file.lastModified().toMSecsSinceEpoch()));
        }
        return files;
    }));
}
} // namespace Fooyin::SideEffects
