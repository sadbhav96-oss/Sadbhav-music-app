import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';

class LibraryStore {
  static const _songsKey = 'pp_songs_v1';
  static const _playlistsKey = 'pp_playlists_v1';

  Future<List<Song>> loadSongs() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_songsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => Song.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> saveSongs(List<Song> songs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_songsKey, jsonEncode(songs.map((s) => s.toJson()).toList()));
  }

  Future<List<CustomPlaylist>> loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_playlistsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list.map((e) => CustomPlaylist.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> savePlaylists(List<CustomPlaylist> playlists) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _playlistsKey,
      jsonEncode(playlists.map((p) => p.toJson()).toList()),
    );
  }
}
