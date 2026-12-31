class Song {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String path;
  final bool isFavorite;
  final String? lyricsPath;

  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.path,
    this.isFavorite = false,
    this.lyricsPath,
  });

  Song copyWith({
    String? title,
    String? artist,
    String? album,
    bool? isFavorite,
    String? lyricsPath,
  }) {
    return Song(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      path: path,
      isFavorite: isFavorite ?? this.isFavorite,
      lyricsPath: lyricsPath ?? this.lyricsPath,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'artist': artist,
        'album': album,
        'path': path,
        'isFavorite': isFavorite,
        'lyricsPath': lyricsPath,
      };

  factory Song.fromJson(Map<String, dynamic> json) => Song(
        id: json['id'] as String,
        title: json['title'] as String,
        artist: (json['artist'] as String?) ?? 'Unknown Artist',
        album: (json['album'] as String?) ?? 'Single',
        path: json['path'] as String,
        isFavorite: (json['isFavorite'] as bool?) ?? false,
        lyricsPath: json['lyricsPath'] as String?,
      );

  /// Derives a clean title & artist from filenames like "Artist - Title.mp3".
  factory Song.fromFileName(String path, String fileName) {
    final cleaned = fileName.replaceAll(RegExp(r'\.(mp3|m4a|wav|flac|ogg|aac)$', caseSensitive: false), '').trim();
    final parts = cleaned.split(' - ');
    if (parts.length >= 2) {
      return Song(
        id: path,
        artist: parts.first.trim(),
        title: parts.sublist(1).join(' - ').trim(),
        album: 'Offline Library',
        path: path,
      );
    }
    return Song(
      id: path,
      title: cleaned.isEmpty ? fileName : cleaned,
      artist: 'Unknown Artist',
      album: 'Offline Library',
      path: path,
    );
  }
}

class CustomPlaylist {
  final String id;
  final String name;
  final List<String> songIds;

  const CustomPlaylist({
    required this.id,
    required this.name,
    required this.songIds,
  });

  CustomPlaylist copyWith({String? name, List<String>? songIds}) => CustomPlaylist(
        id: id,
        name: name ?? this.name,
        songIds: songIds ?? this.songIds,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'songIds': songIds,
      };

  factory CustomPlaylist.fromJson(Map<String, dynamic> json) => CustomPlaylist(
        id: json['id'] as String,
        name: json['name'] as String,
        songIds: List<String>.from(json['songIds'] as List? ?? const []),
      );
}
