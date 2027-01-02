import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme.dart';

class AudioFxSettings {
  static const MethodChannel _ch = MethodChannel('com.purpleplayer/audio_fx');

  bool enabled = true;
  bool autoSpatial = true;
  int bass = 520; // 0..1000
  int virtualizer = 680; // 0..1000
  int reverbPreset = 0; // 0 None, 1..6 Android presets
  int loudnessMb = 250; // 0..1200
  double speed = 1.0;
  double pitch = 1.0;
  String eqPreset = 'Atmos-Style';
  String spatialMode = 'Off'; // Off, 8D, 12D, 16D, 24D, 32D
  bool nativeActive = false;
  bool nativePlaying = false;
  final ValueNotifier<bool> nativePlayingNotifier = ValueNotifier<bool>(false);
  String? currentPath;
  List<int> freqs = [60, 230, 910, 3600, 14000];
  int minDb = -1500;
  int maxDb = 1500;
  List<int> bandLevels = [350, 180, 0, 240, 320];

  VoidCallback? onNativeTrackFinished;
  VoidCallback? onNotificationNext;
  VoidCallback? onNotificationPrev;

  static final AudioFxSettings instance = AudioFxSettings._();
  AudioFxSettings._();

  Future<void> openOutputSwitcher() async {
    try {
      await _ch.invokeMethod('openOutputSwitcher');
    } catch (_) {}
  }

  Future<void> pushNotificationMeta(
    AudioPlayer player, {
    required bool isPlaying,
  }) async {
    try {
      final meta = _readMeta(player);
      await _ch.invokeMethod('updateMeta', {
        'title': meta['title'],
        'artist': meta['artist'],
        'album': meta['album'],
        'path': currentPath ?? '',
        'isPlaying': isPlaying,
        'durationMs': player.duration?.inMilliseconds ?? 0,
        'positionMs': player.position.inMilliseconds,
      });
    } catch (_) {}
  }

  Map<String, String> _readMeta(AudioPlayer player) {
    final tag = player.sequenceState?.currentSource?.tag;
    String title = 'Sadbhav music';
    String artist = 'Offline Library';
    String album = 'Offline Library';
    if (tag is Map) {
      title = (tag['title'] as String?) ?? title;
      artist = (tag['artist'] as String?) ?? artist;
      album = (tag['album'] as String?) ?? album;
    } else if (tag != null) {
      try {
        final d = tag as dynamic;
        if (d.title is String) title = d.title as String;
        if (d.artist is String) artist = d.artist as String;
        if (d.album is String) album = d.album as String;
      } catch (_) {}
    }
    return {'title': title, 'artist': artist, 'album': album};
  }

  Future<void> loadAndAttach(AudioPlayer player) async {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onNativeComplete') {
        onNativeTrackFinished?.call();
      } else if (call.method == 'onNotificationAction') {
        final action = call.arguments as String?;
        if (action == 'next') {
          onNotificationNext?.call();
        } else if (action == 'prev') {
          onNotificationPrev?.call();
        } else if (action == 'toggle') {
          await togglePlayPause(player);
        } else if (action == 'rew10') {
          await skipSeconds(player, -10);
          await pushNotificationMeta(player, isPlaying: nativeActive ? nativePlaying : player.playing);
        } else if (action == 'fwd10') {
          await skipSeconds(player, 10);
          await pushNotificationMeta(player, isPlaying: nativeActive ? nativePlaying : player.playing);
        } else if (action == 'pause') {
          if (nativeActive) {
            nativePlaying = false;
            nativePlayingNotifier.value = false;
          } else {
            await player.pause();
            await pushNotificationMeta(player, isPlaying: false);
          }
        } else if (action == 'play') {
          if (nativeActive) {
            nativePlaying = true;
            nativePlayingNotifier.value = true;
          } else {
            await player.play();
            await pushNotificationMeta(player, isPlaying: true);
          }
        }
      }
    });

    final prefs = await SharedPreferences.getInstance();
    enabled = prefs.getBool('fx_enabled') ?? true;
    autoSpatial = prefs.getBool('fx_spatial') ?? true;
    bass = prefs.getInt('fx_bass') ?? 520;
    virtualizer = prefs.getInt('fx_virt') ?? 680;
    reverbPreset = prefs.getInt('fx_reverb') ?? 0;
    loudnessMb = prefs.getInt('fx_loud') ?? 250;
    speed = prefs.getDouble('fx_speed') ?? 1.0;
    pitch = prefs.getDouble('fx_pitch') ?? 1.0;
    eqPreset = prefs.getString('fx_eq_preset') ?? 'Atmos-Style';
    spatialMode = prefs.getString('fx_spatial_mode') ?? 'Off';

    final savedBands = prefs.getStringList('fx_bands');
    if (savedBands != null && savedBands.isNotEmpty) {
      bandLevels = savedBands.map((e) => int.tryParse(e) ?? 0).toList();
    }

    final sid = player.androidAudioSessionId;
    if (sid != null && sid > 0) {
      await _attachSession(sid);
    }
    await applyAll(player);

    player.androidAudioSessionIdStream.listen((id) async {
      if (!nativeActive && id != null && id > 0) {
        await _attachSession(id);
        await applyAll(player);
      }
    });

    player.playingStream.listen((isPlaying) {
      if (!nativeActive && currentPath != null && currentPath!.isNotEmpty) {
        pushNotificationMeta(player, isPlaying: isPlaying);
      }
    });

    player.sequenceStateStream.listen((_) {
      if (!nativeActive && currentPath != null && currentPath!.isNotEmpty) {
        pushNotificationMeta(player, isPlaying: player.playing);
      }
    });
  }

  void _readBandMap(dynamic res) {
    if (res is Map) {
      minDb = (res['minDb'] as int?) ?? -1500;
      maxDb = (res['maxDb'] as int?) ?? 1500;
      final rawFreqs = res['freqs'];
      if (rawFreqs is List && rawFreqs.isNotEmpty) {
        freqs = rawFreqs.map((e) => (e as int)).toList();
        if (bandLevels.length != freqs.length) {
          bandLevels = List<int>.filled(freqs.length, 0);
        }
      }
    }
  }

  Future<void> _attachSession(int sessionId) async {
    try {
      final res = await _ch.invokeMethod<dynamic>('attachSession', {
        'sessionId': sessionId,
      });
      _readBandMap(res);
    } catch (_) {}
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('fx_enabled', enabled);
    await prefs.setBool('fx_spatial', autoSpatial);
    await prefs.setInt('fx_bass', bass);
    await prefs.setInt('fx_virt', virtualizer);
    await prefs.setInt('fx_reverb', reverbPreset);
    await prefs.setInt('fx_loud', loudnessMb);
    await prefs.setDouble('fx_speed', speed);
    await prefs.setDouble('fx_pitch', pitch);
    await prefs.setString('fx_eq_preset', eqPreset);
    await prefs.setString('fx_spatial_mode', spatialMode);
    await prefs.setStringList(
      'fx_bands',
      bandLevels.map((e) => e.toString()).toList(),
    );
  }

  Future<void> playWithEngine(
    AudioPlayer player,
    String path, {
    int startMs = 0,
  }) async {
    currentPath = path;
    if (enabled && spatialMode != 'Off') {
      nativeActive = true;
      nativePlaying = true;
      nativePlayingNotifier.value = true;
      await player.pause();
      final meta = _readMeta(player);
      final res = await _ch.invokeMethod<dynamic>('nativePlay', {
        'path': path,
        'positionMs': startMs,
        'title': meta['title'],
        'artist': meta['artist'],
        'album': meta['album'],
      });
      _readBandMap(res);
      await applyAll(player);
    } else if (nativeActive) {
      nativeActive = false;
      await _ch.invokeMethod('nativeStop');
    }
  }

  Future<void> stopNativeIfActive() async {
    if (nativeActive) {
      nativeActive = false;
      nativePlaying = false;
      nativePlayingNotifier.value = false;
      await _ch.invokeMethod('nativeStop');
    }
  }

  Future<void> togglePlayPause(AudioPlayer player) async {
    if (nativeActive) {
      if (nativePlaying) {
        await _ch.invokeMethod('nativePause');
        nativePlaying = false;
      } else {
        await player.pause();
        await _ch.invokeMethod('nativeResume');
        nativePlaying = true;
      }
      nativePlayingNotifier.value = nativePlaying;
    } else {
      final done = player.processingState == ProcessingState.completed;
      if (done) {
        await player.seek(Duration.zero);
        await player.play();
        await pushNotificationMeta(player, isPlaying: true);
      } else if (player.playing) {
        await player.pause();
        await pushNotificationMeta(player, isPlaying: false);
      } else {
        await player.play();
        await pushNotificationMeta(player, isPlaying: true);
      }
    }
  }

  Future<void> skipSeconds(AudioPlayer player, int deltaSeconds) async {
    if (nativeActive) {
      final posMs = await _ch.invokeMethod<int>('nativePosition') ?? 0;
      final target = (posMs + deltaSeconds * 1000).clamp(0, 86400000);
      await _ch.invokeMethod('nativeSeek', {'positionMs': target});
    } else {
      final dur = player.duration ?? const Duration(hours: 2);
      final target = player.position + Duration(seconds: deltaSeconds);
      if (target < Duration.zero) {
        await player.seek(Duration.zero);
      } else if (target > dur) {
        await player.seek(dur);
      } else {
        await player.seek(target);
      }
    }
  }

  Future<void> seekToMs(AudioPlayer player, int targetMs) async {
    if (nativeActive) {
      await _ch.invokeMethod('nativeSeek', {'positionMs': targetMs < 0 ? 0 : targetMs});
    } else {
      await player.seek(Duration(milliseconds: targetMs < 0 ? 0 : targetMs));
    }
  }

  Future<void> switchTrack(AudioPlayer player, {required bool next}) async {
    if (nativeActive) {
      await stopNativeIfActive();
    }
    if (next) {
      if (player.hasNext) {
        await player.seekToNext();
      } else {
        return;
      }
    } else {
      if (player.hasPrevious) {
        await player.seekToPrevious();
      } else {
        return;
      }
    }
    final src = player.sequenceState?.currentSource;
    final tag = src?.tag;
    String? path;
    if (tag is Map && tag['id'] is String) {
      path = tag['id'] as String;
    } else if (tag != null) {
      try {
        path = (tag as dynamic).id as String?;
      } catch (_) {}
    }
    if (path != null && path.isNotEmpty) {
      currentPath = path;
    }
    if (enabled && spatialMode != 'Off' && currentPath != null && currentPath!.isNotEmpty) {
      await playWithEngine(player, currentPath!);
    } else {
      await player.play();
    }
  }

  Future<void> syncModeSwitch(AudioPlayer player) async {
    try {
      await _ch.invokeMethod('setSpatialMode', {'mode': spatialMode});
      final path = currentPath;
      if (enabled && spatialMode != 'Off') {
        if (!nativeActive && path != null && path.isNotEmpty) {
          final pos = player.position.inMilliseconds;
          await player.pause();
          nativeActive = true;
          nativePlaying = true;
          nativePlayingNotifier.value = true;
          final meta = _readMeta(player);
          final res = await _ch.invokeMethod<dynamic>('nativePlay', {
            'path': path,
            'positionMs': pos,
            'title': meta['title'],
            'artist': meta['artist'],
            'album': meta['album'],
          });
          _readBandMap(res);
        }
      } else if (nativeActive) {
        final posMs =
            await _ch.invokeMethod<int>('nativeStop') ?? 0;
        nativeActive = false;
        nativePlaying = false;
        nativePlayingNotifier.value = false;
        if (posMs > 0) {
          await player.seek(Duration(milliseconds: posMs));
        }
        await player.play();
      }
      await applyAll(player);
    } catch (_) {}
  }

  Future<void> applyAll(AudioPlayer? player) async {
    try {
      await _ch.invokeMethod('setEnabled', {'enabled': enabled});
      await _ch.invokeMethod('setSpatialMode', {'mode': spatialMode});
      await _ch.invokeMethod('setSpeedPitch', {
        'speed': speed,
        'pitch': pitch,
      });
      if (enabled) {
        await _ch.invokeMethod('setBass', {'strength': bass});
        await _ch.invokeMethod('setVirtualizer', {'strength': virtualizer});
        await _ch.invokeMethod('setReverb', {'preset': reverbPreset});
        await _ch.invokeMethod('setLoudness', {'gainMb': loudnessMb});
        for (int i = 0; i < bandLevels.length; i++) {
          await _ch.invokeMethod('setBandLevel', {
            'band': i,
            'level': bandLevels[i].clamp(minDb, maxDb),
          });
        }
      }
      if (player != null && !nativeActive) {
        await player.setSpeed(speed);
        await player.setPitch(pitch);
      }
    } catch (_) {}
  }
}

class AudioStudioScreen extends StatefulWidget {
  final AudioPlayer player;
  const AudioStudioScreen({super.key, required this.player});

  @override
  State<AudioStudioScreen> createState() => _AudioStudioScreenState();
}

class _AudioStudioScreenState extends State<AudioStudioScreen> {
  final AudioFxSettings fx = AudioFxSettings.instance;

  static const Map<String, List<double>> _presets = {
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Atmos-Style': [0.45, 0.25, 0.05, 0.30, 0.42],
    'Bass': [0.80, 0.45, 0.0, 0.10, 0.15],
    'Rock': [0.48, 0.20, -0.15, 0.30, 0.50],
    'Pop': [-0.10, 0.22, 0.38, 0.22, 0.30],
    'Vocal': [-0.20, 0.0, 0.48, 0.42, 0.15],
    'EDM': [0.75, 0.38, -0.10, 0.28, 0.52],
    'Jazz': [0.30, 0.15, -0.05, 0.20, 0.35],
    'Classical': [0.35, 0.18, 0.0, 0.22, 0.38],
  };

  static const List<String> _spatialModes = [
    'Off',
    '8D',
    '12D',
    '16D',
    '24D',
    '32D',
  ];

  static const List<String> _reverbs = [
    'Off',
    'Small Room',
    'Med Room',
    'Large Room',
    'Med Hall',
    'Large Hall',
    'Plate',
  ];

  String _fmtFreq(int hz) {
    if (hz >= 1000) {
      return '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k';
    }
    return '$hz';
  }

  void _applyAndSave() {
    setState(() {});
    fx.applyAll(widget.player);
    fx.save();
  }

  void _applyPreset(String name) {
    final norm = _presets[name];
    if (norm == null) return;
    fx.eqPreset = name;
    fx.bandLevels = List<int>.generate(fx.freqs.length, (i) {
      final pos = fx.freqs.length == 1
          ? 0
          : ((i / (fx.freqs.length - 1)) * (norm.length - 1)).round();
      return (norm[pos] * fx.maxDb).round().clamp(fx.minDb, fx.maxDb);
    });
    if (name == 'Atmos-Style') {
      fx.autoSpatial = true;
      fx.bass = 580;
      fx.virtualizer = 780;
      fx.loudnessMb = 320;
      fx.reverbPreset = 0;
    } else if (name == 'Flat') {
      fx.autoSpatial = false;
      fx.spatialMode = 'Off';
      fx.bass = 0;
      fx.virtualizer = 0;
      fx.loudnessMb = 0;
      fx.reverbPreset = 0;
      fx.syncModeSwitch(widget.player);
    }
    _applyAndSave();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: const Text(
          'Audio Studio (Global)',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: () {
              fx.enabled = true;
              fx.speed = 1.0;
              fx.pitch = 1.0;
              _applyPreset('Flat');
            },
            child: const Text('Reset', style: TextStyle(color: AppColors.accent)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          _card(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.accent,
              title: const Text(
                'Master Audio Effects',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
              subtitle: const Text(
                'Applies automatically to every song in Sadbhav music',
                style: TextStyle(color: AppColors.textMuted, fontSize: 12),
              ),
              value: fx.enabled,
              onChanged: (v) {
                fx.enabled = v;
                fx.syncModeSwitch(widget.player);
                _applyAndSave();
              },
            ),
          ),
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'REAL 8D / 12D / 16D / 24D / 32D Spinning',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),

                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _spatialModes.map((mode) {
                    final sel = fx.spatialMode == mode;
                    return ChoiceChip(
                      label: Text(mode == 'Off' ? 'Off' : '$mode Audio'),
                      selected: sel,
                      selectedColor: AppColors.primary.withValues(alpha: 0.45),
                      onSelected: (_) {
                        fx.enabled = true;
                        fx.spatialMode = mode;
                        setState(() {});
                        fx.syncModeSwitch(widget.player);
                        fx.save();
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Auto Atmos-Style 3D',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'One-tap spatial bass + surround + clarity',
                          style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                        ),
                      ],
                    ),
                    Switch(
                      activeThumbColor: AppColors.accent,
                      value: fx.enabled && fx.autoSpatial,
                      onChanged: (v) {
                        fx.enabled = true;
                        fx.autoSpatial = v;
                        if (v) {
                          _applyPreset('Atmos-Style');
                        } else {
                          fx.virtualizer = 0;
                          fx.loudnessMb = 0;
                          _applyAndSave();
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sound Enhancement',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 10),
                _sliderRow(
                  'Bass Boost',
                  '${(fx.bass / 10).round()}%',
                  fx.bass.toDouble(),
                  0,
                  1000,
                  (v) {
                    fx.bass = v.round();
                    _applyAndSave();
                  },
                ),
                _sliderRow(
                  '3D Virtualizer / Surround',
                  '${(fx.virtualizer / 10).round()}%',
                  fx.virtualizer.toDouble(),
                  0,
                  1000,
                  (v) {
                    fx.virtualizer = v.round();
                    _applyAndSave();
                  },
                ),
                _sliderRow(
                  'Loudness / Volume Boost',
                  '+${(fx.loudnessMb / 100).toStringAsFixed(1)} dB',
                  fx.loudnessMb.toDouble(),
                  0,
                  1200,
                  (v) {
                    fx.loudnessMb = v.round();
                    _applyAndSave();
                  },
                ),
                const SizedBox(height: 8),
                const Text('Reverb Space', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: List.generate(_reverbs.length, (i) {
                    final sel = fx.reverbPreset == i;
                    return ChoiceChip(
                      label: Text(_reverbs[i]),
                      selected: sel,
                      selectedColor: AppColors.primary.withValues(alpha: 0.45),
                      onSelected: (_) {
                        fx.reverbPreset = i;
                        _applyAndSave();
                      },
                    );
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Global Equalizer',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _presets.keys.map((name) {
                    final sel = fx.eqPreset == name;
                    return ChoiceChip(
                      label: Text(name),
                      selected: sel,
                      selectedColor: AppColors.primary.withValues(alpha: 0.45),
                      onSelected: (_) => _applyPreset(name),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(fx.freqs.length, (i) {
                    final db = (fx.bandLevels[i] / 100.0).toStringAsFixed(0);
                    return Column(
                      children: [
                        Text(
                          '${fx.bandLevels[i] > 0 ? '+' : ''}$db',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(
                          height: 140,
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: Slider(
                              min: fx.minDb.toDouble(),
                              max: fx.maxDb.toDouble(),
                              value: fx.bandLevels[i]
                                  .toDouble()
                                  .clamp(fx.minDb.toDouble(), fx.maxDb.toDouble()),
                              onChanged: (v) {
                                fx.eqPreset = 'Custom';
                                fx.bandLevels[i] = v.round();
                                _applyAndSave();
                              },
                            ),
                          ),
                        ),
                        Text(
                          _fmtFreq(fx.freqs[i]),
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Global Playback',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 10),
                _sliderRow(
                  'Playback Speed',
                  '${fx.speed.toStringAsFixed(2)}×',
                  fx.speed,
                  0.5,
                  2.0,
                  (v) {
                    fx.speed = v;
                    _applyAndSave();
                  },
                ),
                _sliderRow(
                  'Pitch Shift',
                  '${fx.pitch.toStringAsFixed(2)}×',
                  fx.pitch,
                  0.7,
                  1.5,
                  (v) {
                    fx.pitch = v;
                    _applyAndSave();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: child,
    );
  }

  Widget _sliderRow(
    String label,
    String valueText,
    double val,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13)),
            Text(
              valueText,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        Slider(
          min: min,
          max: max,
          value: val.clamp(min, max),
          onChanged: onChanged,
        ),
      ],
    );
  }
}
