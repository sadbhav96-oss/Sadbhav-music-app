import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import '../models/song.dart';
import '../services/library_store.dart';
import '../theme.dart';
import 'audio_studio_screen.dart';
import 'now_playing_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const MethodChannel _mediaChannel =
      MethodChannel('com.purpleplayer/media_scanner');

  final AudioPlayer _player = AudioPlayer();
  final LibraryStore _store = LibraryStore();

  List<Song> _songs = [];
  List<CustomPlaylist> _playlists = [];
  List<Song> _activeQueue = [];
  int _activeIndex = 0;
  int _tabIndex = 0;
  final List<int> _tabHistory = [];

  bool _isSearching = false;
  String _searchQuery = '';
  String? _selectedFolder;

  Timer? _sleepTimer;
  DateTime? _sleepEnd;

  Song? get _currentSong =>
      _activeQueue.isNotEmpty && _activeIndex < _activeQueue.length
          ? _activeQueue[_activeIndex]
          : null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initData();
    AudioFxSettings.instance.onNotificationNext = () {
      AudioFxSettings.instance.switchTrack(_player, next: true);
    };
    AudioFxSettings.instance.onNotificationPrev = () {
      AudioFxSettings.instance.switchTrack(_player, next: false);
    };
    AudioFxSettings.instance.onNativeTrackFinished = () {
      if (_activeQueue.isNotEmpty) {
        final next = (_activeIndex + 1) % _activeQueue.length;
        _playQueue(_activeQueue, next);
      }
    };
    AudioFxSettings.instance.loadAndAttach(_player);
    _player.currentIndexStream.listen((i) {
      if (i != null && mounted) setState(() => _activeIndex = i);
    });
  }

  Future<void> _initData() async {
    final songs = await _store.loadSongs();
    final playlists = await _store.loadPlaylists();
    if (!mounted) return;
    setState(() {
      _songs = songs;
      _playlists = playlists;
    });
    await _scanDeviceSongs(silent: true);
  }

  Future<void> _scanDeviceSongs({bool silent = false}) async {
    try {
      final result =
          await _mediaChannel.invokeMethod<List<dynamic>>('scanAudio');
      if (result == null) {
        if (mounted && !silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not access music files yet')),
          );
        }
        return;
      }

      final existingById = {for (final s in _songs) s.id: s};
      final scanned = <Song>[];
      for (final raw in result) {
        final map = Map<String, dynamic>.from(raw as Map);
        final path = map['path'] as String;
        final prev = existingById[path];
        scanned.add(
          Song(
            id: path,
            title: map['title'] as String,
            artist: map['artist'] as String,
            album: map['album'] as String,
            path: path,
            isFavorite: prev?.isFavorite ?? false,
            lyricsPath: prev?.lyricsPath,
          ),
        );
      }

      if (!mounted) return;
      if (scanned.isEmpty) {
        if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No audio files found on phone')),
          );
        }
        return;
      }
      setState(() => _songs = scanned);
      await _store.saveSongs(_songs);
    } catch (e) {
      if (!mounted || silent) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Permission needed to load music')),
      );
    }
  }

  String _folderPath(String filePath) {
    final idx = filePath.lastIndexOf('/');
    return idx > 0 ? filePath.substring(0, idx) : 'Storage';
  }

  String _folderName(String folderPath) {
    final parts = folderPath.split('/');
    return parts.isNotEmpty && parts.last.isNotEmpty ? parts.last : 'Storage';
  }

  List<Song> _filterSongs(List<Song> list) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list
        .where((s) =>
            s.title.toLowerCase().contains(q) ||
            s.artist.toLowerCase().contains(q) ||
            s.album.toLowerCase().contains(q) ||
            _folderName(_folderPath(s.path)).toLowerCase().contains(q))
        .toList();
  }

  Future<void> _importSongs() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.audio,
      allowMultiple: true,
    );
    if (result == null) return;

    final existingPaths = _songs.map((s) => s.path).toSet();
    final added = <Song>[];
    for (final f in result.files) {
      if (f.path != null && !existingPaths.contains(f.path!)) {
        added.add(Song.fromFileName(f.path!, f.name));
      }
    }
    if (added.isEmpty) return;

    setState(() => _songs.addAll(added));
    await _store.saveSongs(_songs);
  }

  Future<void> _playQueue(List<Song> queue, int startIndex) async {
    if (queue.isEmpty) return;
    setState(() {
      _activeQueue = List<Song>.from(queue);
      _activeIndex = startIndex;
    });

    final sources = queue
        .map(
          (song) => AudioSource.file(
            song.path,
            tag: MediaItem(
              id: song.id,
              title: song.title,
              artist: song.artist,
              album: song.album,
            ),
          ),
        )
        .toList();

    await _player.setAudioSources(sources, initialIndex: startIndex);
    final selectedSong = queue[startIndex];
    AudioFxSettings.instance.currentPath = selectedSong.path;
    if (AudioFxSettings.instance.enabled &&
        AudioFxSettings.instance.spatialMode != 'Off') {
      await AudioFxSettings.instance.playWithEngine(_player, selectedSong.path);
    } else {
      await AudioFxSettings.instance.stopNativeIfActive();
      await _player.play();
      await AudioFxSettings.instance.pushNotificationMeta(_player, isPlaying: true);
    }
  }

  Future<void> _toggleFavorite(Song song) async {
    final updated = song.copyWith(isFavorite: !song.isFavorite);
    setState(() {
      _songs = _songs.map((s) => s.id == song.id ? updated : s).toList();
      _activeQueue =
          _activeQueue.map((s) => s.id == song.id ? updated : s).toList();
    });
    await _store.saveSongs(_songs);
  }

  Future<void> _attachLyrics(Song song, String lyricsPath) async {
    final updated = song.copyWith(lyricsPath: lyricsPath);
    setState(() {
      _songs = _songs.map((s) => s.id == song.id ? updated : s).toList();
      _activeQueue =
          _activeQueue.map((s) => s.id == song.id ? updated : s).toList();
    });
    await _store.saveSongs(_songs);
  }

  String? get _sleepTimerLabel {
    if (_sleepEnd == null) return null;
    final rem = _sleepEnd!.difference(DateTime.now());
    if (rem.isNegative) return null;
    return '${rem.inMinutes}m ${(rem.inSeconds % 60).toString().padLeft(2, '0')}s';
  }

  void _openSleepTimerSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceHigh,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            const ListTile(
              title: Text('Sleep Timer',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            for (final mins in [10, 20, 30, 45, 60])
              ListTile(
                leading:
                    const Icon(Icons.bedtime_rounded, color: AppColors.accent),
                title: Text('$mins minutes'),
                onTap: () {
                  _sleepTimer?.cancel();
                  setState(() =>
                      _sleepEnd = DateTime.now().add(Duration(minutes: mins)));
                  _sleepTimer = Timer(Duration(minutes: mins), () async {
                    await _player.pause();
                    if (mounted) setState(() => _sleepEnd = null);
                  });
                  Navigator.pop(context);
                },
              ),
            if (_sleepEnd != null)
              ListTile(
                leading: const Icon(Icons.cancel_outlined,
                    color: Colors.redAccent),
                title: const Text('Cancel timer'),
                onTap: () {
                  _sleepTimer?.cancel();
                  setState(() => _sleepEnd = null);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surfaceHigh,
        title: const Text('New Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Playlist name'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final p = CustomPlaylist(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        name: name,
        songIds: []);
    setState(() => _playlists.add(p));
    await _store.savePlaylists(_playlists);
  }

  Future<void> _addToPlaylist(Song song) async {
    if (_playlists.isEmpty) {
      await _createPlaylist();
      if (_playlists.isEmpty) return;
    }
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceHigh,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
                title: Text('Add to playlist',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            for (final pl in _playlists)
              ListTile(
                leading: const Icon(Icons.queue_music_rounded,
                    color: AppColors.accent),
                title: Text(pl.name),
                onTap: () async {
                  if (!pl.songIds.contains(song.id)) {
                    final updated =
                        pl.copyWith(songIds: [...pl.songIds, song.id]);
                    setState(() {
                      _playlists = _playlists
                          .map((p) => p.id == pl.id ? updated : p)
                          .toList();
                    });
                    await _store.savePlaylists(_playlists);
                  }
                  if (context.mounted) Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _songs.isEmpty) {
      _scanDeviceSongs(silent: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleepTimer?.cancel();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildSongsTab(_filterSongs(_songs),
          emptyText: 'No songs loaded yet'),
      _buildFoldersTab(),
      _buildSongsTab(_filterSongs(_songs.where((s) => s.isFavorite).toList()),
          emptyText: 'No favorite songs yet'),
      _buildPlaylistsTab(),
    ];

    final showBackFromFolder =
        _tabIndex == 1 && _selectedFolder != null && !_isSearching;

    final canExitApp = !_isSearching &&
        !(_tabIndex == 1 && _selectedFolder != null) &&
        _tabHistory.isEmpty &&
        _tabIndex == 0;

    return PopScope(
      canPop: canExitApp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          if (_isSearching) {
            _isSearching = false;
            _searchQuery = '';
          } else if (_tabIndex == 1 && _selectedFolder != null) {
            _selectedFolder = null;
          } else if (_tabHistory.isNotEmpty) {
            _tabIndex = _tabHistory.removeLast();
            if (_tabIndex != 1) _selectedFolder = null;
          } else if (_tabIndex != 0) {
            _tabIndex = 0;
            _selectedFolder = null;
          }
        });
      },
      child: Scaffold(
      appBar: AppBar(
        leading: showBackFromFolder
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => _selectedFolder = null),
              )
            : null,
        title: _isSearching
            ? TextField(
                autofocus: true,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Search songs, artists, folders...',
                  hintStyle: TextStyle(color: AppColors.textMuted),
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _searchQuery = value),
              )
            : Text(
                showBackFromFolder
                    ? _folderName(_selectedFolder!)
                    : 'Sadbhav music',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
        actions: [
          IconButton(
            tooltip: 'Advanced Audio Studio',
            icon: const Icon(Icons.graphic_eq_rounded, color: AppColors.accent),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => AudioStudioScreen(player: _player)),
              );
            },
          ),
          IconButton(
            tooltip: _isSearching ? 'Close search' : 'Search',
            onPressed: () {
              setState(() {
                _isSearching = !_isSearching;
                if (!_isSearching) _searchQuery = '';
              });
            },
            icon: Icon(
              _isSearching ? Icons.close_rounded : Icons.search_rounded,
              color: AppColors.accent,
            ),
          ),
          IconButton(
            tooltip: 'Import songs',
            onPressed: _importSongs,
            icon: const Icon(Icons.add_circle_outline_rounded,
                color: AppColors.accent),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: pages[_tabIndex]),
          if (_currentSong != null) _buildMiniPlayer(_currentSong!),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) {
          setState(() {
            if (i != _tabIndex) {
              _tabHistory.add(_tabIndex);
              if (_tabHistory.length > 20) _tabHistory.removeAt(0);
              _tabIndex = i;
            }
            if (i != 1) _selectedFolder = null;
          });
        },
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.music_note_rounded), label: 'Songs'),
          NavigationDestination(
              icon: Icon(Icons.folder_rounded), label: 'Folders'),
          NavigationDestination(
              icon: Icon(Icons.favorite_rounded), label: 'Favorites'),
          NavigationDestination(
              icon: Icon(Icons.queue_music_rounded), label: 'Playlists'),
        ],
      ),
      ),
    );
  }

  Widget _buildFoldersTab() {
    final folderMap = <String, List<Song>>{};
    for (final s in _songs) {
      final fp = _folderPath(s.path);
      folderMap.putIfAbsent(fp, () => []).add(s);
    }

    if (_selectedFolder != null) {
      final tracks = _filterSongs(folderMap[_selectedFolder!] ?? []);
      return _buildSongsTab(tracks, emptyText: 'No songs in this folder');
    }

    final q = _searchQuery.trim().toLowerCase();
    final folderKeys = folderMap.keys
        .where((fp) => q.isEmpty || _folderName(fp).toLowerCase().contains(q))
        .toList()
      ..sort((a, b) =>
          _folderName(a).toLowerCase().compareTo(_folderName(b).toLowerCase()));

    if (folderKeys.isEmpty) {
      return RefreshIndicator(
        color: AppColors.accent,
        onRefresh: () => _scanDeviceSongs(silent: false),
        child: ListView(
          children: const [
            SizedBox(height: 160),
            Center(
              child: Text(
                'No folders loaded yet',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
            SizedBox(height: 8),
            Center(
              child: Text(
                'Allow audio access when prompted, then pull down to refresh.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _scanDeviceSongs,
      child: ListView.builder(
        itemCount: folderKeys.length,
        itemBuilder: (context, i) {
          final fp = folderKeys[i];
          final tracks = folderMap[fp]!;
          return ListTile(
            leading: const CircleAvatar(
              backgroundColor: AppColors.surfaceHigh,
              child: Icon(Icons.folder_rounded, color: AppColors.accent),
            ),
            title: Text(
              _folderName(fp),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${tracks.length} song(s)',
              style: const TextStyle(color: AppColors.textMuted),
            ),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: AppColors.textMuted),
            onTap: () => setState(() => _selectedFolder = fp),
          );
        },
      ),
    );
  }

  Widget _buildSongsTab(List<Song> items, {required String emptyText}) {
    return RefreshIndicator(
      color: AppColors.accent,
      onRefresh: _scanDeviceSongs,
      child: items.isEmpty
          ? ListView(
              children: [
                const SizedBox(height: 140),
                Center(
                  child: Text(emptyText,
                      style: const TextStyle(color: AppColors.textMuted)),
                ),
                const SizedBox(height: 8),
                const Center(
                  child: Text(
                    'Pull down to refresh after allowing permission.',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                  ),
                ),
              ],
            )
          : ListView.builder(
              itemCount: items.length,
              itemBuilder: (context, i) {
                final song = items[i];
                final isActive = _currentSong?.id == song.id;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                        isActive ? AppColors.primary : AppColors.surfaceHigh,
                    child: Icon(
                      isActive
                          ? Icons.equalizer_rounded
                          : Icons.music_note_rounded,
                      color: Colors.white,
                    ),
                  ),
                  title: Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color:
                          isActive ? AppColors.accent : AppColors.textPrimary,
                      fontWeight:
                          isActive ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                  subtitle: Text(
                    '${song.artist} • ${song.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textMuted),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        onPressed: () => _toggleFavorite(song),
                        icon: Icon(
                          song.isFavorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: song.isFavorite
                              ? AppColors.accent
                              : AppColors.textMuted,
                          size: 20,
                        ),
                      ),
                      IconButton(
                        onPressed: () => _addToPlaylist(song),
                        icon: const Icon(Icons.playlist_add_rounded,
                            color: AppColors.textMuted, size: 22),
                      ),
                    ],
                  ),
                  onTap: () => _playQueue(items, i),
                );
              },
            ),
    );
  }

  Widget _buildPlaylistsTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _createPlaylist,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Create playlist'),
            ),
          ),
        ),
        Expanded(
          child: _playlists.isEmpty
              ? const Center(
                  child: Text('No custom playlists yet',
                      style: TextStyle(color: AppColors.textMuted)),
                )
              : ListView.builder(
                  itemCount: _playlists.length,
                  itemBuilder: (context, i) {
                    final pl = _playlists[i];
                    final plSongs = _songs
                        .where((s) => pl.songIds.contains(s.id))
                        .toList();
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: AppColors.surfaceHigh,
                        child: Icon(Icons.queue_music_rounded,
                            color: AppColors.accent),
                      ),
                      title: Text(pl.name),
                      subtitle: Text('${plSongs.length} song(s)',
                          style: const TextStyle(color: AppColors.textMuted)),
                      onTap: () => _playQueue(plSongs, 0),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMiniPlayer(Song song) {
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NowPlayingScreen(
            player: _player,
            song: song,
            onToggleFavorite: () => _toggleFavorite(song),
            onAttachLyrics: (path) => _attachLyrics(song, path),
            onOpenSleepTimer: _openSleepTimerSheet,
            sleepTimerLabel: _sleepTimerLabel,
          ),
        ),
      ),
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const Icon(Icons.graphic_eq_rounded, color: AppColors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: AudioFxSettings.instance.nativePlayingNotifier,
              builder: (context, nativePlaying, _) {
                return StreamBuilder<PlayerState>(
                  stream: _player.playerStateStream,
                  builder: (context, snap) {
                    final fx = AudioFxSettings.instance;
                    final playing = fx.nativeActive ? nativePlaying : (snap.data?.playing ?? false);
                    return IconButton(
                      onPressed: () => fx.togglePlayPause(_player),
                      icon: Icon(
                        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        color: AppColors.textPrimary,
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
