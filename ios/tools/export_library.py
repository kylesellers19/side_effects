#!/usr/bin/env python3
"""Export the Side Effects Mac library to a folder the iPhone app can import.

Uses only the Python standard library. The Mac library and its music are only read.

    python3 export_library.py                     # writes ~/Desktop/Side Effects Library
    python3 export_library.py --out /some/folder
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

FORMAT_VERSION = 1
FOLDER_NAME = "Side Effects Library"
DEFAULT_DB = Path.home() / "Library/Application Support/Side Effects/fooyin.db"
PLAYABLE = {"mp3", "m4a", "aac", "alac", "flac", "wav", "aif", "aiff"}
SEPARATOR = "\x1f"
COVERS = ("cover.jpg", "cover.jpeg", "folder.jpg", "folder.jpeg", "front.jpg")


class ExportError(Exception):
    pass


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as file:
        for block in iter(lambda: file.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def split_values(value):
    return [part for part in (value or "").split(SEPARATOR) if part.strip()]


def leading_int(value):
    match = re.match(r"\s*(\d+)", str(value or ""))
    return int(match.group(1)) if match else None


def app_is_running():
    try:
        return subprocess.run(["pgrep", "-x", "Side Effects"], capture_output=True).returncode == 0
    except OSError:
        return False


def read_library(database):
    """Read everything from a private copy, so the app's own database is never opened."""
    if not database.is_file():
        raise ExportError(f"No Side Effects library at {database}. Use --db to point to fooyin.db.")
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / "library.db"
        shutil.copyfile(database, copy)
        for suffix in ("-wal", "-journal"):
            extra = Path(str(database) + suffix)
            if extra.exists():
                shutil.copyfile(extra, str(copy) + suffix)
        connection = sqlite3.connect(copy)
        connection.row_factory = sqlite3.Row
        try:
            tracks = connection.execute(
                """SELECT t.TrackID, t.FilePath, t.Title, t.Artists, t.AlbumArtist, t.Album, t.Genres,
                          t.TrackNumber, t.DiscNumber, t.Date, t.Duration, t.CuePath, t.Offset, t.Subsong,
                          s.AddedDate, s.LastPlayed, s.PlayCount, s.Rating, s.Loved
                   FROM Tracks t LEFT JOIN TrackStats s ON s.TrackHash = t.TrackHash
                   ORDER BY t.TrackID"""
            ).fetchall()
            playlists = connection.execute(
                "SELECT PlaylistID, Name FROM Playlists ORDER BY PlaylistIndex, PlaylistID"
            ).fetchall()
            entries = connection.execute(
                "SELECT PlaylistID, TrackID FROM PlaylistTracks ORDER BY PlaylistID, TrackIndex"
            ).fetchall()
        except sqlite3.DatabaseError as error:
            raise ExportError(f"This library can't be read ({error}). Open it once in the latest Mac app.") from error
        finally:
            connection.close()
    return tracks, playlists, entries


def copy_atomically(source, destination):
    partial = destination.with_name(destination.name + ".partial")
    shutil.copyfile(source, partial)
    os.replace(partial, destination)


def convert(source, destination, ffmpeg):
    partial = destination.with_name("converting-" + destination.name)
    result = subprocess.run(
        [ffmpeg, "-nostdin", "-v", "error", "-y", "-i", str(source), "-map", "0:a:0", "-vn", "-c:a", "aac", "-b:a",
         "256k", str(partial)],
        capture_output=True,
    )
    if result.returncode != 0:
        partial.unlink(missing_ok=True)
        return False
    os.replace(partial, destination)
    return True


def multi_song_files(tracks):
    counts = {}
    for row in tracks:
        counts[row["FilePath"]] = counts.get(row["FilePath"], 0) + 1
    return {path for path, count in counts.items() if count > 1}


def skip_reason(row, shared, can_convert):
    path = row["FilePath"]
    if path.startswith("unpack://") or "|" in path and not os.path.exists(path):
        return "inside an archive"
    if row["CuePath"] or (row["Offset"] or 0) > 0 or (row["Subsong"] or 0) > 0 or path in shared:
        return "part of a CUE sheet or multi-song file"
    if not os.path.isfile(path):
        return "file is missing"
    if Path(path).suffix.lower().lstrip(".") not in PLAYABLE and not can_convert:
        return "format not supported on iPhone (try --convert)"
    return None


def load_cache(path):
    """Remembers file hashes and conversions between runs."""
    try:
        cache = json.loads(path.read_text("utf-8"))
        return cache if isinstance(cache, dict) else {}
    except (OSError, ValueError):
        return {}


def export(database, out, ffmpeg=None, prune=False, log=print):
    tracks, playlists, entries = read_library(database)
    audio, artwork = out / "audio", out / "artwork"
    audio.mkdir(parents=True, exist_ok=True)
    artwork.mkdir(exist_ok=True)
    cache_path = out / ".export-cache.json"
    old_cache, cache = load_cache(cache_path), {}
    shared = multi_song_files(tracks)
    songs, skipped, ids, copied = {}, [], {}, 0

    for number, row in enumerate(tracks, 1):
        path = row["FilePath"]
        reason = skip_reason(row, shared, bool(ffmpeg))
        if reason:
            skipped.append({"file": path, "reason": reason})
            continue
        source = Path(path)
        extension = source.suffix.lower().lstrip(".")
        try:
            stat = source.stat()
            stamp = f"{stat.st_size}:{stat.st_mtime_ns}"
            known = old_cache.get(path, {})
            reusable = known.get("stamp") == stamp and (audio / known.get("name", "?")).is_file()
            if reusable:
                song_id, name = known["id"], known["name"]
            elif extension in PLAYABLE:
                song_id = sha256(source)
                name = f"{song_id}.{extension}"
                if not (audio / name).is_file():
                    copy_atomically(source, audio / name)
                    copied += 1
            else:
                temporary = audio / "converted.m4a"
                if not convert(source, temporary, ffmpeg):
                    skipped.append({"file": path, "reason": "could not be converted"})
                    continue
                song_id = sha256(temporary)
                name = f"{song_id}.m4a"
                os.replace(temporary, audio / name)
                copied += 1
        except OSError as error:
            skipped.append({"file": path, "reason": f"could not be read ({error.strerror})"})
            continue
        cache[path] = {"stamp": stamp, "id": song_id, "name": name}
        ids[row["TrackID"]] = song_id
        if song_id in songs:
            # The same audio twice in the library: keep one song and combine what was recorded about it.
            songs[song_id]["loved"] = songs[song_id]["loved"] or bool(row["Loved"])
            songs[song_id]["playCount"] = max(songs[song_id]["playCount"], row["PlayCount"] or 0)
            continue

        cover = next((source.parent / item for item in COVERS if (source.parent / item).is_file()), None)
        if cover:
            shutil.copyfile(cover, artwork / f"{song_id}.jpg")
        rating = row["Rating"] if row["Rating"] is not None else -1
        songs[song_id] = {
            "id": song_id,
            "file": f"audio/{name}",
            "artwork": f"artwork/{song_id}.jpg" if cover else None,
            "title": row["Title"] or source.stem,
            "artists": split_values(row["Artists"]),
            "albumArtists": split_values(row["AlbumArtist"]),
            "album": row["Album"] or "",
            "genres": split_values(row["Genres"]),
            "trackNumber": leading_int(row["TrackNumber"]),
            "discNumber": leading_int(row["DiscNumber"]),
            "year": leading_int(row["Date"]),
            "duration": (row["Duration"] or 0) / 1000,
            "size": (audio / name).stat().st_size,
            "addedAt": (row["AddedDate"] or 0) / 1000 or None,
            "lastPlayedAt": (row["LastPlayed"] or 0) / 1000 or None,
            "playCount": max(row["PlayCount"] or 0, 0),
            "rating": min(rating, 1) if rating > 0 else None,
            "loved": bool(row["Loved"]),
        }
        if number % 100 == 0:
            log(f"{number} of {len(tracks)} songs checked")

    lists = {row["PlaylistID"]: {"id": str(row["PlaylistID"]), "name": row["Name"], "tracks": []} for row in playlists}
    for row in entries:
        if row["PlaylistID"] in lists and row["TrackID"] in ids:
            lists[row["PlaylistID"]]["tracks"].append(ids[row["TrackID"]])
    # "Default" and "Imported Music" exist only to keep songs in the Mac library.
    result = [item for item in lists.values() if item["tracks"] and item["name"] not in ("Default", "Imported Music")]

    manifest = {
        "formatVersion": FORMAT_VERSION,
        "exportedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "tracks": list(songs.values()),
        "playlists": result,
    }
    # The manifest goes last, so an interrupted export never describes files that are not there.
    for path, data in ((cache_path, cache), (out / "manifest.json", manifest)):
        partial = path.with_name(path.name + ".partial")
        partial.write_text(json.dumps(data, ensure_ascii=False, indent=1), "utf-8")
        os.replace(partial, path)

    if prune:
        wanted = {song["file"] for song in songs.values()} | {song["artwork"] for song in songs.values()}
        for folder in (audio, artwork):
            for file in folder.iterdir():
                if f"{folder.name}/{file.name}" not in wanted:
                    file.unlink()
    return {"songs": len(songs), "playlists": len(result), "copied": copied, "skipped": skipped,
            "bytes": sum(song["size"] for song in songs.values())}


def main():
    parser = argparse.ArgumentParser(description="Export the Side Effects Mac library for the iPhone app.")
    parser.add_argument("--db", type=Path, default=DEFAULT_DB, help="path to fooyin.db")
    parser.add_argument("--out", type=Path, default=Path.home() / "Desktop" / FOLDER_NAME)
    parser.add_argument("--convert", action="store_true", help="convert unsupported formats to AAC with ffmpeg")
    parser.add_argument("--prune", action="store_true", help="remove songs that are no longer in the library")
    options = parser.parse_args()
    if app_is_running():
        sys.exit("Quit Side Effects on the Mac first, then run this again.")
    ffmpeg = shutil.which("ffmpeg") or shutil.which("ffmpeg", path="/opt/homebrew/bin:/usr/local/bin")
    if options.convert and not ffmpeg:
        sys.exit("--convert needs ffmpeg. Install it with: brew install ffmpeg")
    try:
        result = export(options.db, options.out, ffmpeg if options.convert else None, options.prune)
    except ExportError as error:
        sys.exit(str(error))
    print(f"\n{result['songs']} songs and {result['playlists']} playlists, {result['bytes'] / 1e6:.1f} MB")
    print(f"{result['copied']} new files copied to {options.out}")
    if result["skipped"]:
        print(f"\nSkipped {len(result['skipped'])}:")
        for item in result["skipped"]:
            print(f"  {item['file']}: {item['reason']}")


if __name__ == "__main__":
    main()
