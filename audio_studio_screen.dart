import 'dart:async';
import 'dart:math' as math;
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
  List<int> freqs = [60, 230, 910, 3600, 14000];
  int minDb = -1500;
  int maxDb = 1500;
  List<int> bandLevels = [350, 180, 0, 240, 320];

  Timer? _motionTimer;
  double _phase = 0.0;

  static final AudioFxSettings instance = AudioFxSettings._();
  AudioFxSettings._();

  Future<void> loadAndAttach(AudioPlayer player) async {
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
      if (id != null && id > 0) {
        await _attachSession(id);
        await applyAll(player);
      }
    });
  }

  Future<void> _attachSession(int sessionId) async {
    try {
      final res = await _ch.invokeMethod<dynamic>('attachSession', {
        'sessionId': sessionId,
      });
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

  void _updateMotionTimer() {
    _motionTimer?.cancel();
    _motionTimer = null;
    if (!enabled || spatialMode == 'Off') return;

    final double step;
    final int depth;
    final int eqSweep;
    switch (spatialMode) {
      case '8D':
        step = 0.22;
        depth = 420;
        eqSweep = 220;
        break;
      case '12D':
        step = 0.28;
        depth = 520;
        eqSweep = 280;
        break;
      case '16D':
        step = 0.34;
        depth = 600;
        eqSweep = 340;
        break;
      case '24D':
        step = 0.42;
        depth = 680;
        eqSweep = 400;
        break;
      case '32D':
        step = 0.50;
        depth = 760;
        eqSweep = 450;
        break;
      default:
        return;
    }

    _motionTimer = Timer.periodic(const Duration(milliseconds: 140), (_) async {
      if (!enabled || spatialMode == 'Off') return;
      _phase += step;
      final waveA = (math.sin(_phase) + 1.0) / 2.0; // 0..1
      final waveB = (math.cos(_phase * 0.7) + 1.0) / 2.0; // 0..1

      final virtTarget = (300 + waveA * depth).round().clamp(0, 1000);
      final bassTarget =
          (bass + ((waveB - 0.5) * 260)).round().clamp(0, 1000);

      try {
        await _ch.invokeMethod('setVirtualizer', {'strength': virtTarget});
        await _ch.invokeMethod('setBass', {'strength': bassTarget});
        if (bandLevels.length >= 2) {
          final last = bandLevels.length - 1;
          final lowOffset = ((waveA - 0.5) * eqSweep).round();
          final hiOffset = ((0.5 - waveA) * eqSweep).round();
          await _ch.invokeMethod('setBandLevel', {
            'band': 0,
            'level': (bandLevels[0] + lowOffset).clamp(minDb, maxDb),
          });
          await _ch.invokeMethod('setBandLevel', {
            'band': last,
            'level': (bandLevels[last] + hiOffset).clamp(minDb, maxDb),
          });
        }
      } catch (_) {}
    });
  }

  Future<void> applyAll(AudioPlayer? player) async {
    try {
      await _ch.invokeMethod('setEnabled', {'enabled': enabled});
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
      if (player != null) {
        await player.setSpeed(speed);
        await player.setPitch(pitch);
      }
      _updateMotionTimer();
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
                _applyAndSave();
              },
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
                const SizedBox(height: 10),
                const Text(
                  'Uses Android native AudioEffect processing on every song automatically. If your phone has Dolby Atmos in Settings, turn it on too.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11),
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
                  '8D / 12D / 16D / 24D / 32D Motion',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Global real-time spatial width, bass depth & shimmer sweep on every song',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11),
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
                        _applyAndSave();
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
