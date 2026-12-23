import hashlib
import json
import math
import sqlite3
import struct
import tempfile
import unittest
import wave
from pathlib import Path

import export_library as exporter


def tone(path, frequency):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(8000)
        file.writeframes(b"".join(struct.pack("<h", int(9000 * math.sin(i * frequency / 1300))) for i in range(800)))


class ExportTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.music, self.out, self.database = self.root / "music", self.root / "out", self.root / "fooyin.db"
        connection = sqlite3.connect(self.database)
        connection.executescript(
            """CREATE TABLE Tracks (TrackID INTEGER PRIMARY KEY, FilePath TEXT, Subsong INTEGER, Title TEXT,
                 TrackNumber TEXT, Artists TEXT, AlbumArtist TEXT, Album TEXT, DiscNumber TEXT, Date TEXT, Genres TEXT,
                 CuePath TEXT, Offset INTEGER, Duration INTEGER, TrackHash TEXT);
               CREATE TABLE TrackStats (TrackHash TEXT PRIMARY KEY, AddedDate INTEGER, LastPlayed INTEGER,
                 PlayCount INTEGER, Rating REAL, Loved INTEGER);
               CREATE TABLE Playlists (PlaylistID INTEGER PRIMARY KEY, Name TEXT, PlaylistIndex INTEGER);
               CREATE TABLE PlaylistTracks (PlaylistID INTEGER, TrackID INTEGER, TrackIndex INTEGER);"""
        )
        for name, frequency in (("a.wav", 300), ("untitled.wav", 400), ("copy.ogg", 500)):
            tone(self.music / name, frequency)
        (self.music / "same.wav").write_bytes((self.music / "a.wav").read_bytes())
        (self.music / "cover.jpg").write_bytes(b"jpeg")
        rows = [
            (1, "a.wav", 0, "Canción", "3/10", "Uno\x1fDos", None, "Álbum", "1", "2024-05-01", "Rock\x1fPop", None, 0),
            (2, "untitled.wav", 0, None, None, None, None, None, None, None, None, None, 0),
            (3, "same.wav", 0, "Again", None, "Uno", None, None, None, None, None, None, 0),
            (4, "gone.wav", 0, "Gone", None, None, None, None, None, None, None, None, 0),
            (5, "copy.ogg", 0, "Ogg", None, None, None, None, None, None, None, None, 0),
            (6, "cue.wav", 0, "Cue", None, None, None, None, None, None, None, "x.cue", 0),
        ]
        for row in rows:
            connection.execute("INSERT INTO Tracks VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,1500,?)",
                               (row[0], str(self.music / row[1]), *row[2:], f"h{row[0]}"))
        connection.execute("INSERT INTO TrackStats VALUES ('h1', 1700000000000, NULL, 4, 0.8, 0)")
        connection.execute("INSERT INTO TrackStats VALUES ('h2', 1700000001000, NULL, 0, -1, 0)")
        connection.execute("INSERT INTO TrackStats VALUES ('h3', 1700000002000, NULL, 9, -1, 1)")
        connection.executemany("INSERT INTO Playlists VALUES (?,?,?)", [(1, "Default", 0), (2, "Mix", 1)])
        connection.executemany("INSERT INTO PlaylistTracks VALUES (?,?,?)", [(1, 1, 0), (2, 1, 1), (2, 2, 0), (2, 4, 2)])
        connection.commit()
        connection.close()

    def tearDown(self):
        self.temporary.cleanup()

    def run_export(self, **options):
        result = exporter.export(self.database, self.out, log=lambda *_: None, **options)
        return result, json.loads((self.out / "manifest.json").read_text("utf-8"))

    def test_exports_details_and_never_changes_the_source(self):
        files = [self.database, *self.music.iterdir()]
        before = [hashlib.sha256(file.read_bytes()).hexdigest() for file in files]
        result, manifest = self.run_export()
        self.assertEqual(before, [hashlib.sha256(file.read_bytes()).hexdigest() for file in files])
        first, second = manifest["tracks"]
        self.assertEqual(first["title"], "Canción")
        self.assertEqual(first["artists"], ["Uno", "Dos"])
        self.assertEqual((first["trackNumber"], first["year"], first["duration"]), (3, 2024, 1.5))
        self.assertEqual((first["rating"], first["addedAt"]), (0.8, 1700000000))
        self.assertEqual((first["loved"], first["playCount"]), (True, 9), "duplicates are combined")
        self.assertEqual(second["title"], "untitled")
        self.assertIsNone(second["rating"])
        for song in manifest["tracks"]:
            self.assertEqual(exporter.sha256(self.out / song["file"]), song["id"])
            self.assertTrue((self.out / song["artwork"]).is_file())
        self.assertEqual(manifest["playlists"], [{"id": "2", "name": "Mix", "tracks": [second["id"], first["id"]]}])
        self.assertEqual(sorted(item["reason"].split(" ")[0] for item in result["skipped"]), ["file", "format", "part"])

    def test_second_run_copies_nothing_and_prune_removes_only_unlisted_files(self):
        self.assertEqual(self.run_export()[0]["copied"], 2)
        self.assertEqual(self.run_export()[0]["copied"], 0)
        stray = self.out / "audio" / ("0" * 64 + ".mp3")
        stray.write_bytes(b"old")
        self.run_export()
        self.assertTrue(stray.exists())
        self.run_export(prune=True)
        self.assertFalse(stray.exists())
        self.assertEqual(len(list((self.out / "audio").iterdir())), 2)

    def test_missing_library_is_explained(self):
        with self.assertRaises(exporter.ExportError):
            exporter.read_library(self.root / "nothing.db")
        self.assertFalse((self.root / "nothing.db").exists())


if __name__ == "__main__":
    unittest.main()
