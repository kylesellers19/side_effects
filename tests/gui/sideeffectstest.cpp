// SPDX-License-Identifier: GPL-3.0-or-later
#include "gui/sideeffects/intakecontroller.h"
#include "gui/sideeffects/libraryquery.h"
#include "gui/sideeffects/upnext.h"
#include "testutils.h"
#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QJsonArray>
#include <QJsonDocument>
#include <QProcess>
#include <QSignalSpy>
#include <QStandardPaths>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTest>
#include <QThreadPool>
#include <gtest/gtest.h>
#include <iostream>
#include <utils/settings/settingsmanager.h>

using namespace Qt::StringLiterals;
using namespace Fooyin;
using namespace Fooyin::SideEffects;
namespace {
bool write(const QString& path, const QByteArray& data)
{
    QDir{}.mkpath(QFileInfo{path}.absolutePath());
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(data) == data.size();
}
QString executable(const QString& tool)
{
    const auto found = QStandardPaths::findExecutable(tool);
    return found.isEmpty() ? QStandardPaths::findExecutable(tool, {u"/opt/homebrew/bin"_s, u"/usr/local/bin"_s})
                           : found;
}
bool media(const QString& output, bool video = false)
{
    QProcess process;
    QStringList args{u"-v"_s, u"error"_s, u"-f"_s, u"lavfi"_s, u"-i"_s, u"sine=frequency=440:duration=0.25"_s};
    if(video)
        args << u"-f"_s << u"lavfi"_s << u"-i"_s << u"color=c=blue:s=32x32:d=0.25"_s << u"-c:v"_s << u"mpeg4"_s
             << u"-c:a"_s << u"aac"_s << u"-shortest"_s;
    args << u"-metadata"_s << u"title=Fixture Tone"_s << u"-metadata"_s << u"artist=Test Artist"_s << u"-metadata"_s
         << u"album=Test Album"_s << output;
    process.start(executable(u"ffmpeg"_s), args);
    return process.waitForFinished(10000) && process.exitCode() == 0;
}
class Library : public Testing::StubMusicLibrary
{
public:
    int scans{0};
    bool reject{false};
    ScanRequest scanFiles(const QList<QUrl>& files) override
    {
        const int id = ++scans;
        QTimer::singleShot(0, this, [this, files, id]() {
            TrackList added;
            if(!reject) {
                auto existing = tracks();
                for(const auto& url : files) {
                    Track track{url.toLocalFile()};
                    track.setId(static_cast<int>(existing.size()) + 1);
                    existing.push_back(track);
                    added.push_back(track);
                }
                setTracks(existing);
            }
            Q_EMIT tracksScanned(id, added);
            Q_EMIT scanFinished(id, ScanRequest::Files, false);
        });
        return {.type = ScanRequest::Files, .id = id, .cancel = []() {
                }};
    }
    TrackList written;
    WriteRequest writeTrackMetadata(const TrackList& tracks) override
    {
        written = tracks;
        return {};
    }
    void updateTrackMetadata(const TrackList& updated) override
    {
        auto existing = tracks();
        for(auto& track : existing)
            for(const auto& item : updated)
                if(track.id() == item.id())
                    track = item;
        setTracks(existing);
    }
};
void configure(IntakeController& intake, const QString& root)
{
    auto settings = intake.settings();
    settings.insert(u"managedFolder"_s, QString{root + u"/managed"_s});
    settings.insert(u"ffprobePath"_s, executable(u"ffprobe"_s));
    settings.insert(u"ffmpegPath"_s, executable(u"ffmpeg"_s));
    ASSERT_TRUE(intake.setSettings(settings));
}
bool state(IntakeController& intake, const QString& wanted, int timeout = 12000)
{
    return QTest::qWaitFor([&]() { return !intake.jobs().empty() && intake.jobs().back().state == wanted; }, timeout);
}
Track track(int id, const QString& artist, const QString& genre, const QString& album, bool loved = false)
{
    Track item{u"/fixtures/%1.wav"_s.arg(id)};
    item.setId(id);
    item.setTitle(u"Track %1"_s.arg(id));
    item.setArtists({artist});
    item.setGenres({genre});
    item.setAlbum(album);
    item.setLoved(loved);
    item.setAddedTime(id * 100);
    return item;
}
} // namespace
TEST(SideEffectsQuery, FacetsCombineOrWithinAndBetweenAndPreserveChoices)
{
    const TrackList input{track(1, u"A"_s, u"Jazz"_s, u"One"_s), track(2, u"B"_s, u"Jazz"_s, u"Two"_s),
                          track(3, u"C"_s, u"Rock"_s, u"Two"_s)};
    FacetSelection selected{{{u"Jazz"_s}, {u"A"_s, u"B"_s}, {u"Two"_s}}};
    auto result = queryLibrary(input, {}, selected, u"songs"_s);
    ASSERT_EQ(result.tracks.size(), 1);
    EXPECT_EQ(result.tracks.front().id(), 2);
    EXPECT_TRUE(result.choices[2].contains(u"One"_s));
    selected[2].clear();
    result = queryLibrary(input, {}, selected, u"songs"_s);
    EXPECT_EQ(result.tracks.size(), 2);
    selected = {};
    result   = queryLibrary(input, {}, selected, u"songs"_s);
    EXPECT_EQ(result.tracks.size(), 3);
}
TEST(SideEffectsQuery, FavoritesRecentAndSearchUseLibraryInput)
{
    const TrackList input{track(1, u"A"_s, u"Jazz"_s, u"One"_s, true), track(2, u"B"_s, u"Rock"_s, u"Two"_s)};
    auto result = queryLibrary(input, {}, {}, u"favorites"_s);
    ASSERT_EQ(result.tracks.size(), 1);
    EXPECT_EQ(result.tracks[0].id(), 1);
    result = queryLibrary(input, {}, {}, u"recent"_s);
    ASSERT_EQ(result.tracks.size(), 2);
    EXPECT_EQ(result.tracks[0].id(), 2);
    result = queryLibrary(input, u"artist:B"_s, {}, u"songs"_s);
    ASSERT_EQ(result.tracks.size(), 1);
    EXPECT_EQ(result.tracks[0].id(), 2);
}
TEST(SideEffectsQuery, FiftyThousandTracksKeepFacetResultsCorrect)
{
    TrackList tracks;
    tracks.reserve(50000);
    for(int i = 0; i < 50000; ++i)
        tracks.push_back(
            track(i + 1, u"Artist %1"_s.arg(i % 100), i % 2 ? u"Rock"_s : u"Jazz"_s, u"Album %1"_s.arg(i % 500)));
    QElapsedTimer timer;
    timer.start();
    const auto result = queryLibrary(tracks, u"Track"_s,
                                     {{{u"Jazz"_s}, {u"Artist 0"_s, u"Artist 2"_s, u"Artist 4"_s}, {}}}, u"songs"_s);
    EXPECT_EQ(result.tracks.size(), 1500);
    std::cout << "50,000-track search and facets: " << timer.elapsed() << " ms\n";
}
TEST(SideEffectsMedia, ProbeRejectsNoAudioAndIgnoresCoverAsVideo)
{
    EXPECT_FALSE(probeInfo("{}").error.isEmpty());
    EXPECT_FALSE(probeInfo("broken").error.isEmpty());
    const auto result = probeInfo(
        R"({"streams":[{"codec_type":"audio","codec_name":"aac"},{"codec_type":"audio","codec_name":"opus"},{"codec_type":"video","disposition":{"attached_pic":1}}],"format":{"duration":"4.5","tags":{"TITLE":"Title","ARTIST":"Artist"}}})");
    EXPECT_EQ(result.audioStreams, 2);
    EXPECT_EQ(result.codecs[1], u"opus"_s);
    EXPECT_FALSE(result.video);
    EXPECT_EQ(result.title, u"Title"_s);
    EXPECT_EQ(result.duration, 4.5);
}
TEST(SideEffectsMedia, PathsUrlsAndPartialDownloads)
{
    EXPECT_FALSE(isMediaFile(u"song.mp3.part"_s));
    EXPECT_FALSE(isMediaFile(u".hidden.wav"_s));
    EXPECT_TRUE(isMediaFile(u"video.MP4"_s));
    EXPECT_EQ(safeName(u"../a:b/track"_s), u"_a_b_track"_s);
    EXPECT_FALSE(isPermittedUrl(QUrl{u"file:///tmp/a"_s}));
    EXPECT_FALSE(isPermittedUrl(QUrl{u"https://u:p@example.test/v"_s}));
    EXPECT_EQ(persistentUrl(QUrl{u"https://example.test/watch?v=123&token=secret#secret"_s}),
              u"https://example.test/watch?v=123"_s);
}
TEST(SideEffectsMedia, AtomicCopyPreservesOriginalAndRejectsCollision)
{
    QTemporaryDir dir;
    const QString source = dir.filePath(u"source.wav"_s), target = dir.filePath(u"music/target.wav"_s);
    ASSERT_TRUE(write(source, "source audio"));
    const auto hash = fileHash(source);
    auto result     = copyMedia(source, target, {});
    ASSERT_TRUE(result.error.isEmpty());
    EXPECT_EQ(result.hash, hash);
    EXPECT_EQ(fileHash(source), hash);
    EXPECT_TRUE(copyMedia(source, target, {}).error.isEmpty());
    ASSERT_TRUE(write(target, "different audio"));
    EXPECT_FALSE(copyMedia(source, target, {}).error.isEmpty());
    EXPECT_EQ(fileHash(source), hash);
    auto cancelled = std::make_shared<std::atomic_bool>(true);
    EXPECT_TRUE(copyMedia(source, dir.filePath(u"cancelled.wav"_s), cancelled).cancelled);
    EXPECT_FALSE(QFileInfo::exists(dir.filePath(u"cancelled.wav"_s)));
}
TEST(SideEffectsMedia, FileNamesSuggestArtistAndTitle)
{
    const auto song = suggestDetails(u"LGP QUA - Ruthless ft. Zah Sosaa Produced by Jahlil beats"_s);
    EXPECT_EQ(song.artist, u"LGP QUA"_s);
    EXPECT_EQ(song.title, u"Ruthless ft. Zah Sosaa"_s);
    EXPECT_EQ(suggestDetails(u"Artist - Song (Prod. by Someone)"_s).title, u"Song"_s);
    EXPECT_EQ(suggestDetails(u"01 - Song"_s).title, u"Song"_s);
    EXPECT_TRUE(suggestDetails(u"01 - Song"_s).artist.isEmpty());
    EXPECT_EQ(suggestDetails(u"Just a title"_s).title, u"Just a title"_s);
    EXPECT_EQ(suggestDetails(u"Produced by Someone"_s).title, u"Produced by Someone"_s);
}
TEST(SideEffectsUpNext, FollowsThePlayingListAndWrapsOnlyWhenRepeating)
{
    SettingsManager settings{QDir::tempPath() + u"/sideeffects-upnext.ini"_s};
    auto playlist = Testing::PlaylistTestUtils::createPlaylist(u"List"_s, &settings);
    TrackList tracks;
    for(int i = 0; i < 5; ++i)
        tracks.push_back(track(i + 1, u"A"_s, u"G"_s, u"B"_s));
    Testing::PlaylistTestUtils::replaceTracks(*playlist, tracks);
    EXPECT_TRUE(upcomingIndexes(nullptr, Playlist::Default, 50).empty());
    Testing::PlaylistTestUtils::changeCurrentIndex(*playlist, 2);
    EXPECT_EQ(upcomingIndexes(playlist.get(), Playlist::Default, 50), (std::vector<int>{3, 4}));
    EXPECT_EQ(upcomingIndexes(playlist.get(), Playlist::Default, 1), (std::vector<int>{3}));
    EXPECT_EQ(upcomingIndexes(playlist.get(), Playlist::RepeatPlaylist, 50), (std::vector<int>{3, 4, 0, 1}));
    EXPECT_TRUE(upcomingIndexes(playlist.get(), Playlist::RepeatTrack, 50).empty());
    EXPECT_TRUE(upcomingIndexes(playlist.get(), Playlist::Random, 50).empty());
    const auto shuffled = upcomingIndexes(playlist.get(), Playlist::ShuffleTracks, 50);
    ASSERT_EQ(shuffled.size(), 4U);
    // What the panel shows must be what actually plays.
    for(const int expected : shuffled) {
        playlist->nextTrackChange(1, Playlist::ShuffleTracks);
        EXPECT_EQ(playlist->currentTrackIndex(), expected);
    }
}
TEST(SideEffectsIntake, ReviewedDetailsAreWrittenToTheManagedCopyOnly)
{
    if(executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "Media executables unavailable";
    QTemporaryDir dir;
    const auto source = dir.filePath(u"Some Artist - Some Song.wav"_s);
    QProcess process;
    process.start(executable(u"ffmpeg"_s),
                  {u"-v"_s, u"error"_s, u"-f"_s, u"lavfi"_s, u"-i"_s, u"sine=frequency=440:duration=0.25"_s, source});
    ASSERT_TRUE(process.waitForFinished(10000) && process.exitCode() == 0);
    const auto original = fileHash(source);
    for(const bool copy : {true, false}) {
        Library library;
        IntakeController intake(&library, dir.filePath(copy ? u"journal-copy"_s : u"journal-reference"_s),
                                [](const Track&) { return true; });
        configure(intake, dir.path());
        intake.start();
        intake.addFiles({source}, copy);
        ASSERT_TRUE(state(intake, u"Needs Review"_s));
        EXPECT_EQ(intake.jobs().back().title, u"Some Song"_s);
        EXPECT_EQ(intake.jobs().back().artist, u"Some Artist"_s);
        intake.approve(intake.jobs().back().id, u"Fixed"_s, u"Someone"_s, {}, 0, false);
        ASSERT_TRUE(state(intake, u"Complete"_s));
        EXPECT_EQ(fileHash(source), original);
        ASSERT_EQ(library.written.size(), copy ? 1U : 0U);
        if(copy) {
            EXPECT_EQ(library.written.front().title(), u"Fixed"_s);
            EXPECT_NE(library.written.front().filepath(), source);
        }
    }
}
TEST(SideEffectsIntake, AudioImportDeduplicatesAndPersistsJournal)
{
    if(executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "Media executables unavailable";
    QTemporaryDir dir;
    Library library;
    int retained      = 0;
    const auto source = dir.filePath(u"tone.wav"_s);
    ASSERT_TRUE(media(source));
    const auto original = fileHash(source);
    {
        IntakeController intake(&library, dir.filePath(u"journal"_s), [&](const Track&) {
            ++retained;
            return true;
        });
        configure(intake, dir.path());
        intake.start();
        intake.addFiles({source}, true);
        ASSERT_TRUE(state(intake, u"Complete"_s));
        EXPECT_EQ(retained, 1);
        EXPECT_EQ(fileHash(source), original);
        EXPECT_NE(intake.jobs().back().destination, source);
        EXPECT_EQ(library.tracks().front().title(), u"Fixture Tone"_s);
        intake.addFiles({source}, true);
        ASSERT_TRUE(QTest::qWaitFor(
            [&]() { return intake.jobs().size() == 2 && intake.jobs().back().state == u"Complete"_s; }, 10000));
        EXPECT_EQ(library.scans, 1);
        EXPECT_EQ(retained, 1);
    }
    IntakeController reopened(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    ASSERT_EQ(reopened.jobs().size(), 2);
    EXPECT_EQ(reopened.jobs().front().state, u"Complete"_s);
    EXPECT_EQ(fileHash(source), original);
}
TEST(SideEffectsIntake, LocalVideoExtractsAudioAndLeavesVideoUntouched)
{
    if(executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "Media executables unavailable";
    QTemporaryDir dir;
    Library library;
    const auto source = dir.filePath(u"video.mp4"_s);
    ASSERT_TRUE(media(source, true));
    const auto original = fileHash(source);
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    configure(intake, dir.path());
    intake.start();
    intake.addFiles({source}, false);
    ASSERT_TRUE(state(intake, u"Complete"_s));
    EXPECT_EQ(fileHash(source), original);
    EXPECT_TRUE(intake.jobs().back().destination.endsWith(u".m4a"_s));
    EXPECT_EQ(intake.jobs().back().conversion, u"Original audio stream"_s);
    QProcess probe;
    probe.start(executable(u"ffprobe"_s), {u"-v"_s, u"error"_s, u"-print_format"_s, u"json"_s, u"-show_streams"_s,
                                           u"-i"_s, intake.jobs().back().destination});
    ASSERT_TRUE(probe.waitForFinished(10000));
    const auto info = probeInfo(probe.readAllStandardOutput());
    EXPECT_FALSE(info.video);
    EXPECT_EQ(info.codec, u"aac"_s);
}
TEST(SideEffectsIntake, FailedRegistrationRetriesExistingVerifiedCopy)
{
    if(executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "Media executables unavailable";
    QTemporaryDir dir;
    Library library;
    library.reject    = true;
    const auto source = dir.filePath(u"tone.wav"_s);
    ASSERT_TRUE(media(source));
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    configure(intake, dir.path());
    intake.start();
    intake.addFiles({source}, true);
    ASSERT_TRUE(state(intake, u"Failed"_s));
    const auto destination = intake.jobs().back().destination;
    ASSERT_TRUE(QFileInfo::exists(destination));
    library.reject = false;
    ASSERT_TRUE(QFile::remove(source));
    intake.retry(intake.jobs().back().id);
    ASSERT_TRUE(state(intake, u"Complete"_s));
    EXPECT_EQ(intake.jobs().back().destination, destination);
}
TEST(SideEffectsIntake, InterruptedCopyRecoversAndReferenceKeepsLocation)
{
    QTemporaryDir dir;
    Library library;
    const auto source = dir.filePath(u"tone.wav"_s);
    ASSERT_TRUE(write(source, "verified fixture"));
    IntakeJob job;
    job.id          = u"12345678-0000-0000-0000-000000000000"_s;
    job.source      = source;
    job.destination = source;
    job.hash        = fileHash(source);
    job.state       = u"Importing"_s;
    job.copy        = false;
    QJsonObject root{{u"version"_s, 1}, {u"jobs"_s, QJsonArray{job.json()}}};
    ASSERT_TRUE(write(dir.filePath(u"journal/inbox.json"_s), QJsonDocument(root).toJson()));
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    ASSERT_EQ(intake.jobs().front().state, u"Queued"_s);
    intake.start();
    ASSERT_TRUE(state(intake, u"Complete"_s));
    EXPECT_EQ(intake.jobs().front().destination, source);
}
TEST(SideEffectsIntake, CorruptJournalIsNotOverwritten)
{
    QTemporaryDir dir;
    Library library;
    const auto path = dir.filePath(u"journal/inbox.json"_s);
    ASSERT_TRUE(write(path, "not json"));
    {
        IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
        EXPECT_FALSE(intake.storageError().isEmpty());
        EXPECT_FALSE(intake.setSettings(intake.settings()));
    }
    QFile file(path);
    ASSERT_TRUE(file.open(QIODevice::ReadOnly));
    EXPECT_EQ(file.readAll(), QByteArray{"not json"});
}
TEST(SideEffectsIntake, WatchFolderIsOptInAndRejectsManagedRecursion)
{
    QTemporaryDir dir;
    Library library;
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    EXPECT_FALSE(intake.settings().value(u"watchEnabled"_s).toBool());
    auto settings = intake.settings();
    settings.insert(u"watchEnabled"_s, true);
    settings.insert(u"watchFolder"_s, dir.path());
    settings.insert(u"managedFolder"_s, dir.filePath(u"output"_s));
    EXPECT_FALSE(intake.setSettings(settings));
}
TEST(SideEffectsIntake, DiscoveryCanBeCancelledAndStopsOnDestruction)
{
    QTemporaryDir dir;
    Library library;
    for(int i = 0; i < 300; ++i)
        ASSERT_TRUE(write(dir.filePath(u"tree/%1/fixture.wav"_s.arg(i)), "synthetic"));
    {
        IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
        QSignalSpy discovered(&intake, &IntakeController::filesDiscovered);
        intake.addFiles({dir.filePath(u"tree"_s)}, true);
        EXPECT_TRUE(intake.isDiscovering());
        intake.cancelDiscovery();
        ASSERT_TRUE(QTest::qWaitFor([&]() { return !discovered.empty(); }, 2000));
        EXPECT_TRUE(intake.jobs().empty());
        EXPECT_FALSE(intake.isDiscovering());
        intake.addFiles({dir.filePath(u"tree"_s)}, true);
        // Destruction must cancel a pending enumerator instead of hanging Qt's pool at exit.
    }
    EXPECT_TRUE(QThreadPool::globalInstance()->waitForDone(2000));
}
TEST(SideEffectsIntake, FilesystemRootIsNotTreatedAsAMediaFolder)
{
    QTemporaryDir dir;
    Library library;
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    QSignalSpy error(&intake, &IntakeController::discoveryFailed);
    intake.addFiles({QDir::rootPath()}, true);
    EXPECT_EQ(error.size(), 1);
    EXPECT_FALSE(intake.isDiscovering());
    EXPECT_TRUE(intake.jobs().empty());
}
TEST(SideEffectsIntake, WatchReconcilesStableFilesForReviewAndIgnoresPartialFiles)
{
    if(executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "Media executables unavailable";
    QTemporaryDir dir;
    Library library;
    QDir{}.mkpath(dir.filePath(u"downloads"_s));
    ASSERT_TRUE(media(dir.filePath(u"downloads/tone.wav"_s)));
    ASSERT_TRUE(write(dir.filePath(u"downloads/partial.mp3.part"_s), "incomplete"));
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    configure(intake, dir.path());
    auto settings = intake.settings();
    settings.insert(u"watchEnabled"_s, true);
    settings.insert(u"watchFolder"_s, dir.filePath(u"downloads"_s));
    ASSERT_TRUE(intake.setSettings(settings));
    intake.start();
    ASSERT_TRUE(state(intake, u"Needs Review"_s, 15000));
    ASSERT_EQ(intake.jobs().size(), 1);
    EXPECT_EQ(intake.jobs()[0].title, u"Fixture Tone"_s);
    EXPECT_TRUE(library.tracks().empty());
    const auto job = intake.jobs()[0];
    intake.approve(job.id, job.title, job.artist, job.album, 0, false);
    ASSERT_TRUE(state(intake, u"Complete"_s));
}
TEST(SideEffectsIntake, MissingToolFailsActionablyAndCancelledJobsStayCancelled)
{
    QTemporaryDir dir;
    Library library;
    const auto source = dir.filePath(u"tone.wav"_s);
    ASSERT_TRUE(write(source, "fixture"));
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    configure(intake, dir.path());
    auto settings = intake.settings();
    settings.insert(u"ffprobePath"_s, dir.filePath(u"not-installed"_s));
    ASSERT_TRUE(intake.setSettings(settings));
    intake.start();
    intake.addFiles({source}, false);
    ASSERT_TRUE(state(intake, u"Failed"_s));
    EXPECT_TRUE(intake.jobs().back().message.contains(u"ffprobe"_s));
    intake.cancel(intake.jobs().back().id);
    EXPECT_EQ(intake.jobs().back().state, u"Cancelled"_s);
    EXPECT_TRUE(QFileInfo::exists(source));
}
TEST(SideEffectsIntake, VideoUrlRunsPreviewDownloadExtractionAndRegistration)
{
    if(executable(u"yt-dlp"_s).isEmpty() || executable(u"ffmpeg"_s).isEmpty() || executable(u"ffprobe"_s).isEmpty())
        GTEST_SKIP() << "URL/media executables unavailable";
    QTemporaryDir dir;
    Library library;
    const auto source = dir.filePath(u"fixture.mp4"_s);
    ASSERT_TRUE(media(source, true));
    QFile file(source);
    ASSERT_TRUE(file.open(QIODevice::ReadOnly));
    const auto bytes = file.readAll();
    QTcpServer server;
    ASSERT_TRUE(server.listen(QHostAddress::LocalHost));
    QObject::connect(&server, &QTcpServer::newConnection, &server, [&]() {
        while(auto* socket = server.nextPendingConnection()) {
            QObject::connect(socket, &QTcpSocket::disconnected, socket, &QObject::deleteLater);
            auto request = std::make_shared<QByteArray>();
            QObject::connect(socket, &QTcpSocket::readyRead, socket, [socket, bytes, request]() {
                request->append(socket->readAll());
                if(!request->contains("\r\n\r\n"))
                    return;
                const bool head = request->startsWith("HEAD ");
                socket->write(QByteArray{"HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nContent-Length: "}
                              + QByteArray::number(bytes.size()) + "\r\nConnection: close\r\n\r\n");
                if(!head)
                    socket->write(bytes);
                socket->disconnectFromHost();
            });
        }
    });
    IntakeController intake(&library, dir.filePath(u"journal"_s), [](const Track&) { return true; });
    configure(intake, dir.path());
    auto settings = intake.settings();
    settings.insert(u"yt-dlpPath"_s, executable(u"yt-dlp"_s));
    ASSERT_TRUE(intake.setSettings(settings));
    QSignalSpy preview(&intake, &IntakeController::previewReady), failure(&intake, &IntakeController::previewFailed);
    intake.start();
    intake.previewUrl(QUrl{u"http://127.0.0.1:%1/fixture.mp4"_s.arg(server.serverPort())});
    ASSERT_TRUE(QTest::qWaitFor([&]() { return !preview.empty() || !failure.empty(); }, 20000));
    ASSERT_TRUE(failure.empty());
    ASSERT_EQ(preview.size(), 1);
    auto metadata = preview.front().front().toJsonObject();
    metadata.insert(u"artist"_s, u"Test Artist"_s);
    intake.acceptUrl(metadata);
    ASSERT_TRUE(state(intake, u"Complete"_s, 30000));
    EXPECT_EQ(library.scans, 1);
    EXPECT_TRUE(intake.jobs().back().remote);
    EXPECT_TRUE(intake.jobs().back().destination.endsWith(u".m4a"_s));
    intake.acceptUrl(metadata);
    EXPECT_EQ(intake.jobs().size(), 1);
    EXPECT_EQ(failure.size(), 1);
}
int main(int argc, char** argv)
{
    QCoreApplication app(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
