// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "fygui_export.h"
#include <QJsonObject>
#include <QStringList>
#include <QUrl>
#include <atomic>
#include <memory>

namespace Fooyin::SideEffects {
struct FYGUI_EXPORT MediaInfo
{
    QString title, artist, album, codec, error;
    QStringList codecs;
    double duration{0};
    int audioStreams{0};
    bool video{false};
};

struct FYGUI_EXPORT FileResult
{
    QString path, hash, error;
    bool cancelled{false};
};

struct FYGUI_EXPORT SuggestedDetails
{
    QString title, artist;
};
// Best guess from an "Artist - Title" file name. Always shown for confirmation, never applied silently.
FYGUI_EXPORT SuggestedDetails suggestDetails(const QString& fileName);
FYGUI_EXPORT bool isMediaFile(const QString& path);
FYGUI_EXPORT bool isVideoFile(const QString& path);
FYGUI_EXPORT bool isPermittedUrl(const QUrl& url);
FYGUI_EXPORT QString safeName(QString name);
FYGUI_EXPORT QString persistentUrl(const QUrl& url);
FYGUI_EXPORT MediaInfo probeInfo(const QByteArray& json);
FYGUI_EXPORT QString audioContainer(const QString& codec);
FYGUI_EXPORT QString fileHash(const QString& path, const std::shared_ptr<std::atomic_bool>& cancelled = {});
FYGUI_EXPORT FileResult copyMedia(const QString& source, const QString& destination,
                                  const std::shared_ptr<std::atomic_bool>& cancelled);
} // namespace Fooyin::SideEffects
