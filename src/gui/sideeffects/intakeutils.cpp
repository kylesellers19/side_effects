// SPDX-License-Identifier: GPL-3.0-or-later
#include "intakeutils.h"

#include <QCryptographicHash>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QUrlQuery>

using namespace Qt::StringLiterals;

namespace Fooyin::SideEffects {
bool isVideoFile(const QString& path)
{
    return QStringList{u"mp4"_s, u"mkv"_s, u"mov"_s, u"webm"_s, u"avi"_s, u"m4v"_s, u"mpeg"_s, u"mpg"_s}.contains(
        QFileInfo{path}.suffix().toLower());
}

bool isMediaFile(const QString& path)
{
    const QFileInfo file{path};
    if(file.fileName().startsWith(u'.'))
        return false;
    return isVideoFile(path)
        || QStringList{u"mp3"_s,  u"m4a"_s, u"aac"_s, u"flac"_s, u"wav"_s, u"aif"_s, u"aiff"_s,
                       u"opus"_s, u"ogg"_s, u"oga"_s, u"alac"_s, u"wv"_s,  u"ape"_s}
               .contains(file.suffix().toLower());
}

bool isPermittedUrl(const QUrl& url)
{
    return url.isValid() && (url.scheme() == u"https"_s || url.scheme() == u"http"_s) && !url.host().isEmpty()
        && url.userInfo().isEmpty() && !url.toString().contains(QChar::Null);
}

QString safeName(QString name)
{
    name = name.normalized(QString::NormalizationForm_C).simplified();
    name.replace(QRegularExpression{uR"([\x00-\x1f/\\:*?"<>|])"_s}, u"_"_s);
    while(name.startsWith(u'.'))
        name.remove(0, 1);
    name = name.left(100).trimmed();
    return name.isEmpty() ? QString{u"Untitled"_s} : name;
}

QString persistentUrl(const QUrl& original)
{
    QUrl url{original};
    url.setUserInfo({});
    url.setFragment({});
    // Persist identifiers, not expiring signed URLs or authentication parameters.
    QUrlQuery query;
    const QUrlQuery originalQuery{url};
    for(const auto& item : originalQuery.queryItems()) {
        if(QStringList{u"v"_s, u"id"_s}.contains(item.first))
            query.addQueryItem(item.first, item.second);
    }
    url.setQuery(query);
    return url.toString();
}

MediaInfo probeInfo(const QByteArray& json)
{
    MediaInfo result;
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(json, &error);
    if(error.error != QJsonParseError::NoError || !document.isObject()) {
        result.error = u"The media probe returned invalid data."_s;
        return result;
    }
    const auto object = document.object();
    const auto format = object.value(u"format"_s).toObject();
    result.duration   = format.value(u"duration"_s).toString().toDouble();
    auto tags         = format.value(u"tags"_s).toObject();
    for(const auto& value : object.value(u"streams"_s).toArray()) {
        const auto stream = value.toObject();
        if(stream.value(u"codec_type"_s) == u"audio"_s) {
            ++result.audioStreams;
            result.codecs.append(stream.value(u"codec_name"_s).toString());
            if(result.codec.isEmpty())
                result.codec = stream.value(u"codec_name"_s).toString();
            if(tags.isEmpty())
                tags = stream.value(u"tags"_s).toObject();
        }
        if(stream.value(u"codec_type"_s) == u"video"_s
           && stream.value(u"disposition"_s).toObject().value(u"attached_pic"_s).toInt() != 1)
            result.video = true;
    }
    QJsonObject lowerTags;
    for(auto it = tags.begin(); it != tags.end(); ++it)
        lowerTags.insert(it.key().toLower(), it.value());
    result.title  = lowerTags.value(u"title"_s).toString().left(1000);
    result.artist = lowerTags.value(u"artist"_s).toString().left(1000);
    result.album  = lowerTags.value(u"album"_s).toString().left(1000);
    if(result.audioStreams == 0)
        result.error = u"This file has no audio stream."_s;
    return result;
}

SuggestedDetails suggestDetails(const QString& fileName)
{
    QString name = fileName.simplified();
    // Credits such as "Produced by ..." belong to neither field.
    name.remove(QRegularExpression{uR"(\s*[\(\[]?\b(?:produced|prod\.?)\s+by\b.*$)"_s,
                                   QRegularExpression::CaseInsensitiveOption});
    if(name.isEmpty())
        return {fileName.simplified(), {}};
    const auto split = name.indexOf(u" - "_s);
    if(split <= 0 || name.mid(split + 3).trimmed().isEmpty())
        return {name, {}};
    const QString artist = name.left(split).trimmed();
    // "01 - Song" is a track number, not an artist.
    static const QRegularExpression number{u"^\\d{1,3}\\.?$"_s};
    if(number.match(artist).hasMatch())
        return {name.mid(split + 3).trimmed(), {}};
    return {name.mid(split + 3).trimmed(), artist};
}

QString audioContainer(const QString& codec)
{
    if(codec == u"aac"_s || codec == u"alac"_s)
        return u"m4a"_s;
    if(codec == u"opus"_s)
        return u"opus"_s;
    if(codec == u"vorbis"_s)
        return u"ogg"_s;
    if(codec == u"mp3"_s)
        return u"mp3"_s;
    if(codec == u"flac"_s)
        return u"flac"_s;
    if(codec.startsWith(u"pcm_"_s))
        return u"wav"_s;
    return {}; // Caller offers an explicit AAC compatibility conversion.
}

QString fileHash(const QString& path, const std::shared_ptr<std::atomic_bool>& cancelled)
{
    QFile file{path};
    if(!file.open(QIODevice::ReadOnly))
        return {};
    QCryptographicHash hash{QCryptographicHash::Sha256};
    while(!file.atEnd()) {
        if(cancelled && cancelled->load())
            return {};
        const QByteArray block = file.read(1024 * 1024);
        if(block.isEmpty() && file.error() != QFile::NoError)
            return {};
        hash.addData(block);
    }
    return QString::fromLatin1(hash.result().toHex());
}

FileResult copyMedia(const QString& source, const QString& destination,
                     const std::shared_ptr<std::atomic_bool>& cancelled)
{
    FileResult result;
    const QFileInfo before{source};
    result.hash = fileHash(source, cancelled);
    if(cancelled && cancelled->load()) {
        result.cancelled = true;
        return result;
    }
    if(result.hash.isEmpty()) {
        result.error = u"Cannot read the source file."_s;
        return result;
    }
    if(destination.isEmpty() || QFileInfo{destination}.absoluteFilePath() == before.absoluteFilePath()) {
        result.path = source;
        return result;
    }
    if(QFile::exists(destination)) {
        if(fileHash(destination, cancelled) == result.hash)
            result.path = destination;
        else
            result.error = u"The destination already exists with different content. Nothing was overwritten."_s;
        return result;
    }
    if(!QDir{}.mkpath(QFileInfo{destination}.absolutePath())) {
        result.error = u"Cannot create the music folder."_s;
        return result;
    }
    QFile input{source};
    QSaveFile output{destination};
    output.setDirectWriteFallback(false);
    if(!input.open(QIODevice::ReadOnly) || !output.open(QIODevice::WriteOnly)) {
        result.error = u"Cannot open the source or destination. Check folder permissions and free disk space."_s;
        return result;
    }
    QCryptographicHash copiedHash{QCryptographicHash::Sha256};
    while(!input.atEnd()) {
        if(cancelled && cancelled->load()) {
            output.cancelWriting();
            result.cancelled = true;
            return result;
        }
        const auto bytes = input.read(1024 * 1024);
        if((bytes.isEmpty() && input.error() != QFile::NoError) || output.write(bytes) != bytes.size()) {
            output.cancelWriting();
            result.error = u"Copy failed. Check free disk space and source availability."_s;
            return result;
        }
        copiedHash.addData(bytes);
    }
    const QFileInfo after{source};
    if(before.size() != after.size() || before.lastModified() != after.lastModified()
       || QString::fromLatin1(copiedHash.result().toHex()) != result.hash) {
        output.cancelWriting();
        result.error = u"The source changed during import. Retry when the download is finished."_s;
        return result;
    }
    if(!output.commit()) {
        result.error = u"Could not finalize the copy. The original is unchanged."_s;
        return result;
    }
    result.path = destination;
    return result;
}
} // namespace Fooyin::SideEffects
