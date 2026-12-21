import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/vinyl.dart';
import 'album_json.dart';
import 'fetch_bytes.dart';
import 'koofr_settings.dart';

/// Letra de un tema: texto plano y, si existe, sincronizada (LRC).
class Lyrics {
  const Lyrics(this.plain, this.synced);
  final String plain;
  final List<({Duration at, String text})> synced;
  bool get hasSynced => synced.isNotEmpty;
  bool get isEmpty => plain.trim().isEmpty && synced.isEmpty;

  Map<String, dynamic> toJson() => {
        'plain': plain,
        'synced': [
          for (final l in synced) [l.at.inMilliseconds, l.text],
        ],
      };

  static Lyrics fromJson(Map<String, dynamic> j) => Lyrics(
        j['plain'] as String? ?? '',
        [
          for (final e in (j['synced'] as List? ?? const []))
            (at: Duration(milliseconds: (e[0] as num).toInt()), text: e[1] as String),
        ],
      );
}

/// Letras desde LRCLIB (gratis, sin cuenta) con caché local para uso sin internet.
class LyricsService {
  static const _ua = {
    'User-Agent': 'VinylSolutions/1.0 (https://github.com/pytngdfv1-ai/vinyl-solutions)',
  };
  static const _missDays = 7;

  static Future<File> _file(String artist, String title) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/lyrics');
    await dir.create(recursive: true);
    return File('${dir.path}/${_hash('${artist.toLowerCase()}|${title.toLowerCase()}')}.json');
  }

  static String _hash(String s) {
    var a = 0x811c9dc5;
    var b = 0x811c9dc5;
    final u = s.codeUnits;
    for (var i = 0; i < u.length; i++) {
      a = ((a ^ u[i]) * 0x01000193) & 0xFFFFFFFF;
      b = ((b ^ u[u.length - 1 - i]) * 0x01000193) & 0xFFFFFFFF;
    }
    return '${a.toRadixString(16)}${b.toRadixString(16)}';
  }

  /// Guarda una letra puesta a mano (pegada o subida) como la de este tema: pisa la caché y la de LRCLIB.
  static Future<void> save(String artist, String title, Lyrics l) async {
    final f = await _file(artist, title);
    await f.writeAsString(jsonEncode(l.toJson()));
  }

  /// Lee un .md/.lrc/.txt: usa la sección «## Letra» si existe. Si trae [mm:ss.xx] es sincronizada.
  /// Devuelve (letra, texto para guardar en la nube, es .lrc).
  static (Lyrics, String, bool) parseText(String raw) {
    var t = raw.replaceAll('\r', '');
    final h = RegExp(r'^#{1,6}\s*letra\s*$', caseSensitive: false, multiLine: true).firstMatch(t);
    if (h != null) {
      t = t.substring(h.end);
      final fin = RegExp(r'^#{1,6}\s', multiLine: true).firstMatch(t);
      if (fin != null) t = t.substring(0, fin.start);
    }
    t = t.replaceAll(RegExp(r'^\s*```\w*\s*$', multiLine: true), '').trim();
    final l = _parse({'syncedLyrics': t, 'plainLyrics': ''}) ?? const Lyrics('', []);
    if (l.synced.isNotEmpty) return (l, t, true);
    return (Lyrics(t, const []), t, false);
  }

  /// Letra del tema [i] del disco [v]: primero la de la nube (Letras/<tema>.lrc o .txt),
  /// que queda copiada en el móvil; si no hay (o sin conexión), la caché local o LRCLIB.
  static Future<Lyrics?> forTrack(Vinyl v, int i, {int? seconds}) async {
    if (i < 0 || i >= v.tracks.length) return null;
    final title = v.tracks[i];
    try {
      final aj = AlbumJson.of(v);
      if (aj != null && i < v.trackUrls.length) {
        final file = aj.client.relSegments(v.trackUrls[i]).last;
        final stem = file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file;
        for (final ext in const ['lrc', 'txt']) {
          try {
            final url = KoofrSettings.tag(aj.client.urlOf([...aj.dir, 'Letras', '$stem.$ext']), aj.account.id);
            final raw = utf8.decode(await fetchBytes(url).timeout(const Duration(seconds: 8)), allowMalformed: true);
            if (raw.trim().isEmpty) continue;
            final (l, _, _) = parseText(raw);
            if (l.isEmpty) continue;
            await save(v.artist, title, l);
            return l;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return get(v.artist, title, album: v.single ? null : v.title, seconds: seconds);
  }

  /// Letra del tema, de la caché o de LRCLIB. null si no hay (o sin internet).
  static Future<Lyrics?> get(String artist, String title, {String? album, int? seconds}) async {
    File? f;
    try {
      f = await _file(artist, title);
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (j['miss'] == true) {
          final t = DateTime.tryParse(j['at'] as String? ?? '');
          if (t != null && DateTime.now().difference(t).inDays < _missDays) return null;
        } else {
          return Lyrics.fromJson(j);
        }
      }
    } catch (_) {}

    Lyrics? found;
    var reached = false;
    try {
      final res = await http
          .get(
            Uri.https('lrclib.net', '/api/get', {
              'artist_name': artist,
              'track_name': title,
              if (album != null && album.isNotEmpty) 'album_name': album,
              if (seconds != null && seconds > 0) 'duration': '$seconds',
            }),
            headers: _ua,
          )
          .timeout(const Duration(seconds: 10));
      reached = true;
      if (res.statusCode == 200) {
        found = _parse(jsonDecode(utf8.decode(res.bodyBytes)));
      } else if (res.statusCode == 404) {
        final s = await http
            .get(
              Uri.https('lrclib.net', '/api/search', {'artist_name': artist, 'track_name': title}),
              headers: _ua,
            )
            .timeout(const Duration(seconds: 10));
        if (s.statusCode == 200) {
          final list = jsonDecode(utf8.decode(s.bodyBytes));
          if (list is List && list.isNotEmpty) found = _parse(list.first);
        }
      }
    } catch (_) {}

    if (found == null || found.isEmpty) {
      final t = await _letrasCom(artist, title);
      if (t != null) {
        found = Lyrics(t, const []);
        reached = true;
      }
    }

    try {
      if (f != null) {
        if (found != null && !found.isEmpty) {
          await f.writeAsString(jsonEncode(found.toJson()));
        } else if (reached) {
          await f.writeAsString(jsonEncode({'miss': true, 'at': DateTime.now().toIso8601String()}));
        }
      }
    } catch (_) {}
    return found == null || found.isEmpty ? null : found;
  }

  static String _slug(String t) {
    const de = 'áàäâãéèëêíìïîóòöôõúùüûñç';
    const a = 'aaaaaeeeeiiiiooooouuuunc';
    var o = t.toLowerCase();
    for (var i = 0; i < de.length; i++) {
      o = o.replaceAll(de[i], a[i]);
    }
    o = o.replaceAll(RegExp("[\u2019'`]"), '');
    return o.replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  }

  /// Segunda fuente: letras.com (texto plano). null si no está.
  static Future<String?> _letrasCom(String artist, String title) async {
    try {
      final r = await http
          .get(Uri.parse('https://www.letras.com/${_slug(artist)}/${_slug(title)}/'), headers: _ua)
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final body = utf8.decode(r.bodyBytes);
      final m = RegExp(r'<div[^>]+class="[^"]*(?:lyric-original|cnt-letra)[^"]*"[^>]*>(.*?)</div>', dotAll: true).firstMatch(body);
      if (m == null) return null;
      var t = m[1]!.replaceAll(RegExp(r'</p>\s*<p[^>]*>'), '\n\n').replaceAll(RegExp(r'<br\s*/?>'), '\n').replaceAll(RegExp(r'<[^>]+>'), '');
      t = t.replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>').trim();
      return t.length > 40 ? t : null;
    } catch (_) {
      return null;
    }
  }

  static Lyrics? _parse(dynamic j) {
    if (j is! Map) return null;
    final plain = (j['plainLyrics'] as String?) ?? '';
    final lrc = (j['syncedLyrics'] as String?) ?? '';
    final synced = <({Duration at, String text})>[];
    final re = RegExp(r'^\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)$');
    for (final line in const LineSplitter().convert(lrc)) {
      final m = re.firstMatch(line.trim());
      if (m == null) continue;
      final ms = ((int.parse(m[1]!) * 60 + double.parse(m[2]!)) * 1000).round();
      synced.add((at: Duration(milliseconds: ms), text: m[3]!));
    }
    final text = plain.isNotEmpty ? plain : synced.map((e) => e.text).join('\n');
    return Lyrics(text, synced);
  }
}
