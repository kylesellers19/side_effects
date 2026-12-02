// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "intakeutils.h"
#include <QFutureWatcher>
#include <QMap>
#include <QObject>
#include <QProcess>
#include <QTimer>
#include <core/library/musiclibrary.h>
#include <functional>

namespace Fooyin::SideEffects {
struct FYGUI_EXPORT IntakeJob
{
    QString id, source, state{QStringLiteral("Queued")}, title, artist, album, message, destination, hash, sourceHash,
        sourceId, staged;
    QString sourceLabel, conversion{QStringLiteral("original")};
    double duration{0};
    int progress{-1}, trackId{-1}, audioStream{0};
    bool copy{true}, reviewed{false}, remote{false}, convert{false}, requireReview{false};
    qint64 created{0};
    QJsonObject json() const;
    static IntakeJob fromJson(const QJsonObject& object);
};

// A journal of jobs only. Tracks and playlists remain in MusicLibrary's database.
class FYGUI_EXPORT IntakeController : public QObject
{
    Q_OBJECT
public:
    explicit IntakeController(MusicLibrary* library, QString directory, std::function<bool(const Track&)> retainTrack,
                              QObject* parent = nullptr);
    ~IntakeController() override;
    const QList<IntakeJob>& jobs() const;
    QJsonObject settings() const;
    bool setSettings(const QJsonObject& settings);
    QString storageError() const;
    void addFiles(const QStringList& paths, bool copy);
    bool isDiscovering() const;
    void cancelDiscovery();
    void previewUrl(const QUrl& url);
    void acceptUrl(const QJsonObject& preview);
    void approve(const QString& id, const QString& title, const QString& artist, const QString& album, int audioStream,
                 bool convert);
    void retry(const QString& id);
    void cancel(const QString& id);
    void start();
    QString toolPath(const QString& tool) const;
    QString toolsStatus() const;
Q_SIGNALS:
    void changed();
    void previewReady(const QJsonObject& preview);
    void previewFailed(const QString& error);
    void filesDiscovered(int count);
    void discoveryFailed(const QString& error);

private:
    IntakeJob* job(const QString& id);
    bool save();
    void advance();
    void processJob();
    void inspect(const QString& path);
    void extract(const QString& path, const MediaInfo& info);
    void prepareFile(const QString& path);
    void registerFile();
    void completeScan(int id, bool cancelled);
    void finish(const QString& state, const QString& message = {});
    void run(const QString& executable, const QStringList& arguments, int timeoutMs,
             std::function<void(int, QByteArray, QByteArray)> callback);
    void pollFolder();
    void appendFiles(const QStringList& paths, bool copy, bool watched);
    MusicLibrary* m_library;
    std::function<bool(const Track&)> m_retainTrack;
    QString m_directory, m_active, m_storageError;
    QList<IntakeJob> m_jobs;
    QJsonObject m_settings;
    QProcess* m_process{nullptr};
    QTimer m_poll, m_next;
    QMap<QString, QString> m_seen;
    QMap<QString, int> m_stable;
    bool m_polling{false}, m_started{false}, m_busy{false}, m_previewing{false};
    int m_scanId{-1};
    TrackList m_scanned;
    std::shared_ptr<std::atomic_bool> m_cancel;
    QFutureWatcher<FileResult>* m_worker{nullptr};
    std::shared_ptr<std::atomic_bool> m_stopping{std::make_shared<std::atomic_bool>(false)};
    QList<std::shared_ptr<std::atomic_bool>> m_discovery;
};
} // namespace Fooyin::SideEffects
