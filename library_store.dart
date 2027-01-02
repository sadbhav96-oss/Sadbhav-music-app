import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';

class LibraryStore {
  static const _songsKey = 'pp_songs_v1';
  static const _playlistsKey = 'pp_playlists_v1';

  Future<List<Song>> loadSongs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_songsKey);
    if (raw == null || raw.isEmpty) return [];

    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final seen = <String>{};
      final cleaned = <Song>[];
      bool removedAny = false;

      for (final item in list) {
        try {
          final song = Song.fromJson(item as Map<String, dynamic>);
          if (song.path.isEmpty || seen.contains(song.path)) {
            removedAny = true;
            continue;
          }
          if (!File(song.path).existsSync()) {
            removedAny = true;
            continue;
          }
          seen.add(song.path);
          cleaned.add(song);
        } catch (_) {
          removedAny = true;
        }
      }

      if (removedAny) {
        await saveSongs(cleaned);
      }
      return cleaned;
    } catch (_) {
      // Auto-recover from corrupted local cache
      await prefs.remove(_songsKey);
      return [];
    }
  }

  Future<void> saveSongs(List<Song> songs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _songsKey,
      jsonEncode(songs.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<CustomPlaylist>> loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_playlistsKey);
    if (raw == null || raw.isEmpty) return [];

    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final cleaned = <CustomPlaylist>[];
      bool removedAny = false;

      for (final item in list) {
        try {
          cleaned.add(CustomPlaylist.fromJson(item as Map<String, dynamic>));
        } catch (_) {
          removedAny = true;
        }
      }

      if (removedAny) {
        await savePlaylists(cleaned);
      }
      return cleaned;
    } catch (_) {
      await prefs.remove(_playlistsKey);
      return [];
    }
  }

  Future<void> savePlaylists(List<CustomPlaylist> playlists) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _playlistsKey,
      jsonEncode(playlists.map((p) => p.toJson()).toList()),
    );
  }
}
