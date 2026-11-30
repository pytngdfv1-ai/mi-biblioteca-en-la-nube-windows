import 'dart:convert';

import 'package:http/http.dart' as http;

/// Datos de un disco encontrados en internet (cualquiera puede faltar).
class DiscData {
  DiscData({this.year, this.label, this.genres = const [], this.sources = const []});
  int? year;
  String? label;
  List<String> genres;
  List<String> sources;
  bool get isEmpty => year == null && (label ?? '').isEmpty && genres.isEmpty;
}

/// Agente local: completa año, sello y géneros de UN disco, bajo demanda.
/// Rápido primero (iTunes, Deezer); MusicBrainz solo si aún falta el sello.
/// Toma el año más antiguo que dicen las fuentes (el de la edición original).
class DiscLookup {
  static final http.Client _c = http.Client();
  static final Map<String, DiscData> _cache = {}; // no repite consultas del mismo disco

  static String _n(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[áàä]'), 'a')
      .replaceAll(RegExp(r'[éèë]'), 'e')
      .replaceAll(RegExp(r'[íìï]'), 'i')
      .replaceAll(RegExp(r'[óòö]'), 'o')
      .replaceAll(RegExp(r'[úùü]'), 'u')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  static bool _same(String a, String b) {
    final x = _n(a), y = _n(b);
    return x.isNotEmpty && y.isNotEmpty && (x == y || x.contains(y) || y.contains(x));
  }

  static int? _year(Object? s) {
    final m = RegExp(r'(19|20)\d{2}').firstMatch('${s ?? ''}');
    return m == null ? null : int.parse(m.group(0)!);
  }

  static Future<dynamic> _json(Uri u, {Map<String, String>? h}) async {
    try {
      final r = await _c.get(u, headers: h).timeout(const Duration(seconds: 8));
      return r.statusCode == 200 ? jsonDecode(utf8.decode(r.bodyBytes)) : null;
    } catch (_) {
      return null;
    }
  }

  /// Álbum al que pertenece un tema (iTunes, por canción). null si no hay coincidencia clara.
  /// Portadas candidatas en línea (iTunes, Deezer, Cover Art Archive): [{fuente, url}] en alta resolución.
  static Future<List<Map<String, String>>> coverCandidates(String artist, String album) async {
    final out = <Map<String, String>>[];
    final it = await _json(Uri.https('itunes.apple.com', '/search', {'term': '$artist $album', 'entity': 'album', 'limit': '8'}));
    for (final r in ((it?['results'] as List?) ?? const [])) {
      if (r is Map && r['artworkUrl100'] != null && _same('${r['artistName']}', artist)) {
        out.add({'fuente': 'iTunes · ${r['collectionName']}', 'url': '${r['artworkUrl100']}'.replaceAll('100x100bb', '1200x1200bb')});
      }
    }
    final dz = await _json(Uri.https('api.deezer.com', '/search/album', {'q': 'artist:"$artist" album:"$album"', 'limit': '6'}));
    for (final r in ((dz?['data'] as List?) ?? const [])) {
      if (r is Map && _same('${(r['artist'] as Map?)?['name']}', artist)) {
        final u = r['cover_xl'] ?? r['cover_big'];
        if (u != null) out.add({'fuente': 'Deezer · ${r['title']}', 'url': '$u'});
      }
    }
    final mb = await _json(Uri.https('musicbrainz.org', '/ws/2/release-group', {'query': 'releasegroup:"$album" AND artist:"$artist"', 'fmt': 'json', 'limit': '3'}),
        h: {'User-Agent': 'MiBiblioteca/2 (app)'});
    for (final r in ((mb?['release-groups'] as List?) ?? const [])) {
      if (r is Map && _same('${r['title']}', album)) {
        out.add({'fuente': 'Cover Art Archive · ${r['title']}', 'url': 'https://coverartarchive.org/release-group/${r['id']}/front-500'});
      }
    }
    return out;
  }

  static Future<String?> albumOfTrack(String artist, String track) async {
    final it = await _json(Uri.https('itunes.apple.com', '/search', {'term': '$artist $track', 'entity': 'song', 'limit': '10'}));
    for (final r in ((it?['results'] as List?) ?? const [])) {
      if (r is Map && _same('${r['artistName']}', artist) && _same('${r['trackName']}'.replaceAll(RegExp(r'\s*[\(\[].*'), ''), track)) {
        final a = '${r['collectionName'] ?? ''}'.replaceAll(RegExp(r'\s*[\(\[].*'), '').trim();
        if (a.isNotEmpty) return a;
      }
    }
    return null;
  }

  static Future<DiscData> find(String artist, String album, {void Function(String)? onStep}) async {
    final key = '${_n(artist)}|${_n(album)}';
    final hit = _cache[key];
    if (hit != null) return hit;
    final out = DiscData();
    final years = <int>[];
    final genres = <String>{};
    final src = <String>[];

    onStep?.call('iTunes…');
    final it = await _json(Uri.https('itunes.apple.com', '/search', {'term': '$artist $album', 'entity': 'album', 'limit': '10'}));
    for (final r in ((it?['results'] as List?) ?? const [])) {
      if (r is Map && _same('${r['artistName']}', artist) && _same('${r['collectionName']}'.replaceAll(RegExp(r'\s*[\(\[].*'), ''), album)) {
        final y = _year(r['releaseDate']);
        if (y != null) years.add(y);
        final g = '${r['primaryGenreName'] ?? ''}';
        if (g.isNotEmpty && g != 'Music') genres.add(g);
        src.add('iTunes');
        break;
      }
    }

    onStep?.call('Deezer…');
    final dz = await _json(Uri.https('api.deezer.com', '/search/album', {'q': 'artist:"$artist" album:"$album"', 'limit': '5'}));
    for (final r in ((dz?['data'] as List?) ?? const [])) {
      if (r is Map && _same('${(r['artist'] as Map?)?['name']}', artist) && _same('${r['title']}', album)) {
        final d = await _json(Uri.https('api.deezer.com', '/album/${r['id']}'));
        if (d is Map) {
          final y = _year(d['release_date']);
          if (y != null) years.add(y);
          for (final g in ((d['genres']?['data'] as List?) ?? const [])) {
            final nm = '${(g as Map)['name']}';
            if (nm.isNotEmpty && nm != 'Música') genres.add(nm);
          }
          final l = '${d['label'] ?? ''}'.trim();
          if (l.isNotEmpty) out.label = l;
          src.add('Deezer');
        }
        break;
      }
    }

    if ((out.label ?? '').isEmpty || years.isEmpty) {
      onStep?.call('MusicBrainz…');
      final mb = await _json(
          Uri.https('musicbrainz.org', '/ws/2/release', {'query': 'release:"$album" AND artist:"$artist"', 'fmt': 'json', 'limit': '8'}),
          h: {'User-Agent': 'MiBiblioteca/2 (app)'});
      for (final r in ((mb?['releases'] as List?) ?? const [])) {
        if (r is! Map || !_same('${r['title']}', album)) continue;
        final y = _year(r['date']);
        if (y != null) years.add(y);
        for (final li in ((r['label-info'] as List?) ?? const [])) {
          final nm = '${((li as Map)['label'] as Map?)?['name'] ?? ''}'.trim();
          if (nm.isNotEmpty && (out.label ?? '').isEmpty) out.label = nm;
        }
        src.add('MusicBrainz');
        if ((out.label ?? '').isNotEmpty) break;
      }
    }

    if (years.isNotEmpty) {
      years.sort();
      out.year = years.first;
    }
    out.genres = genres.take(4).toList();
    out.sources = src;
    if (!out.isEmpty) _cache[key] = out;
    return out;
  }
}
