import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import '../models/song.dart';
import '../services/lrc_parser.dart';
import '../theme.dart';
import 'audio_studio_screen.dart';

class NowPlayingScreen extends StatefulWidget {
  final AudioPlayer player;
  final Song song;
  final VoidCallback onToggleFavorite;
  final ValueChanged<String> onAttachLyrics;
  final VoidCallback onOpenSleepTimer;
  final String? sleepTimerLabel;

  const NowPlayingScreen({
    super.key,
    required this.player,
    required this.song,
    required this.onToggleFavorite,
    required this.onAttachLyrics,
    required this.onOpenSleepTimer,
    required this.sleepTimerLabel,
  });

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _showLyrics = false;
  List<LyricLine> _lyrics = [];

  @override
  void initState() {
    super.initState();
    _loadLyrics();
  }

  @override
  void didUpdateWidget(covariant NowPlayingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.lyricsPath != widget.song.lyricsPath) {
      _loadLyrics();
    }
  }

  Future<void> _loadLyrics() async {
    final path = widget.song.lyricsPath;
    if (path == null) {
      if (mounted) setState(() => _lyrics = []);
      return;
    }
    final parsed = await LrcParser.loadFromFile(path);
    if (mounted) setState(() => _lyrics = parsed);
  }

  Future<void> _pickLrc() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['lrc', 'txt'],
    );
    final path = res?.files.single.path;
    if (path == null) return;
    widget.onAttachLyrics(path);
    final parsed = await LrcParser.loadFromFile(path);
    if (mounted) {
      setState(() {
        _lyrics = parsed;
        _showLyrics = true;
      });
    }
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _cycleLoopMode() async {
    final mode = widget.player.loopMode;
    final next = mode == LoopMode.off
        ? LoopMode.all
        : mode == LoopMode.all
            ? LoopMode.one
            : LoopMode.off;
    await widget.player.setLoopMode(next);
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Now Playing', style: TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: 'Bluetooth / Audio output',
            onPressed: () => AudioFxSettings.instance.openOutputSwitcher(),
            icon: const Icon(
              Icons.bluetooth_audio_rounded,
              color: AppColors.textPrimary,
            ),
          ),
          IconButton(
            tooltip: 'Synced lyrics',
            onPressed: () => setState(() => _showLyrics = !_showLyrics),
            icon: Icon(
              _showLyrics ? Icons.album_rounded : Icons.lyrics_rounded,
              color: _showLyrics ? AppColors.accent : AppColors.textPrimary,
            ),
          ),
          IconButton(
            tooltip: 'Sleep timer',
            onPressed: widget.onOpenSleepTimer,
            icon: Icon(
              Icons.bedtime_rounded,
              color: widget.sleepTimerLabel != null ? AppColors.accent : AppColors.textPrimary,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Column(
            children: [
              // Artwork or Synced Lyrics
              Expanded(
                child: _showLyrics ? _buildLyricsView() : _buildArtworkView(),
              ),
              const SizedBox(height: 16),

              // Title, Artist & Favorite
              Row(
                children: [
                  Expanded(
                    child: StreamBuilder<SequenceState?>(
                      stream: widget.player.sequenceStateStream,
                      builder: (context, snap) {
                        final tag = snap.data?.currentSource?.tag;
                        final media = tag is MediaItem ? tag : null;
                        final liveTitle = media?.title ?? song.title;
                        final liveArtist = media?.artist ?? song.artist;
                        final liveAlbum = media?.album ?? song.album;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              liveTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$liveArtist • $liveAlbum',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: AppColors.textMuted),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  IconButton(
                    iconSize: 28,
                    onPressed: widget.onToggleFavorite,
                    icon: Icon(
                      song.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      color: song.isFavorite ? AppColors.accent : AppColors.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Seek Slider
              StreamBuilder<Duration>(
                stream: widget.player.positionStream,
                builder: (context, snap) {
                  final pos = snap.data ?? Duration.zero;
                  final dur = widget.player.duration ?? Duration.zero;
                  final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
                  final curMs = pos.inMilliseconds.toDouble().clamp(0.0, maxMs);

                  return Column(
                    children: [
                      Slider(
                        value: curMs,
                        max: maxMs,
                        onChanged: (v) => AudioFxSettings.instance.seekToMs(widget.player, v.toInt()),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(_fmt(pos), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                          if (widget.sleepTimerLabel != null)
                            Text(
                              'Sleep: ${widget.sleepTimerLabel}',
                              style: const TextStyle(color: AppColors.accent, fontSize: 12),
                            ),
                          Text(_fmt(dur), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                        ],
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),

              // Transport Controls (unified for both just_audio & native 8D engine + 10s skip)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Back 10s',
                    iconSize: 30,
                    color: AppColors.textPrimary,
                    onPressed: () => AudioFxSettings.instance.skipSeconds(widget.player, -10),
                    icon: const Icon(Icons.replay_10_rounded),
                  ),
                  IconButton(
                    iconSize: 38,
                    onPressed: widget.player.hasPrevious
                        ? () => AudioFxSettings.instance.switchTrack(widget.player, next: false)
                        : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: AudioFxSettings.instance.nativePlayingNotifier,
                    builder: (context, nativePlaying, _) {
                      return StreamBuilder<PlayerState>(
                        stream: widget.player.playerStateStream,
                        builder: (context, snap) {
                          final fx = AudioFxSettings.instance;
                          final playing = fx.nativeActive ? nativePlaying : (snap.data?.playing ?? false);
                          final done = !fx.nativeActive && snap.data?.processingState == ProcessingState.completed;
                          return Container(
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [AppColors.primary, AppColors.accent],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: IconButton(
                              iconSize: 44,
                              color: Colors.white,
                              onPressed: () => fx.togglePlayPause(widget.player),
                              icon: Icon(playing && !done ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            ),
                          );
                        },
                      );
                    },
                  ),
                  IconButton(
                    iconSize: 38,
                    onPressed: widget.player.hasNext
                        ? () => AudioFxSettings.instance.switchTrack(widget.player, next: true)
                        : null,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                  IconButton(
                    tooltip: 'Forward 10s',
                    iconSize: 30,
                    color: AppColors.textPrimary,
                    onPressed: () => AudioFxSettings.instance.skipSeconds(widget.player, 10),
                    icon: const Icon(Icons.forward_10_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  StreamBuilder<bool>(
                    stream: widget.player.shuffleModeEnabledStream,
                    builder: (context, snap) {
                      final enabled = snap.data ?? false;
                      return IconButton(
                        onPressed: () => widget.player.setShuffleModeEnabled(!enabled),
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: enabled ? AppColors.accent : AppColors.textMuted,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 24),
                  StreamBuilder<LoopMode>(
                    stream: widget.player.loopModeStream,
                    builder: (context, snap) {
                      final mode = snap.data ?? LoopMode.off;
                      return IconButton(
                        onPressed: _cycleLoopMode,
                        icon: Icon(
                          mode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                          color: mode == LoopMode.off ? AppColors.textMuted : AppColors.accent,
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildArtworkView() {
    return Center(
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(
              colors: [Color(0xFF1F1138), Color(0xFF0A0612)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.35),
                blurRadius: 40,
                spreadRadius: 4,
              ),
            ],
          ),
          child: const Center(
            child: Icon(Icons.graphic_eq_rounded, size: 112, color: AppColors.accent),
          ),
        ),
      ),
    );
  }

  Widget _buildLyricsView() {
    if (_lyrics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lyrics_outlined, size: 56, color: AppColors.textMuted),
            const SizedBox(height: 12),
            const Text('No synced lyrics attached', style: TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickLrc,
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Attach .lrc file'),
            ),
          ],
        ),
      );
    }

    return StreamBuilder<Duration>(
      stream: widget.player.positionStream,
      builder: (context, snap) {
        final pos = snap.data ?? Duration.zero;
        final active = LrcParser.activeIndexFor(_lyrics, pos);
        return ListView.builder(
          itemCount: _lyrics.length,
          padding: const EdgeInsets.symmetric(vertical: 24),
          itemBuilder: (context, i) {
            final isCurrent = i == active;
            return InkWell(
              onTap: () => widget.player.seek(_lyrics[i].time),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  _lyrics[i].text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: isCurrent ? 20 : 15,
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                    color: isCurrent ? AppColors.accent : AppColors.textMuted,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
