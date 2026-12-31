import 'dart:io';

class LyricLine {
  final Duration time;
  final String text;
  const LyricLine(this.time, this.text);
}

class LrcParser {
  static final RegExp _lineRegex = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)');

  static Future<List<LyricLine>> loadFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return [];
    final content = await file.readAsString();
    return parse(content);
  }

  static List<LyricLine> parse(String content) {
    final lines = <LyricLine>[];
    for (final raw in content.split(RegExp(r'\r?\n'))) {
      final matches = _lineRegex.allMatches(raw);
      if (matches.isEmpty) continue;
      final text = raw.replaceAll(_lineRegex, '').trim();
      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracRaw = match.group(3) ?? '0';
        final millis = int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0;
        lines.add(LyricLine(
          Duration(minutes: minutes, seconds: seconds, milliseconds: millis),
          text.isEmpty ? '♪' : text,
        ));
      }
    }
    lines.sort((a, b) => a.time.compareTo(b.time));
    return lines;
  }

  static int activeIndexFor(List<LyricLine> lines, Duration position) {
    if (lines.isEmpty) return -1;
    var index = 0;
    for (var i = 0; i < lines.length; i++) {
      if (position >= lines[i].time) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }
}
