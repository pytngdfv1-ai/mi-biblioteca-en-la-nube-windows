import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/vinyl.dart';
import 'album_builder.dart';
import 'flac_meta.dart';
import 'library_settings.dart';
import 'library_utils.dart';
import 'koofr_settings.dart';

class KoofrException implements Exception {
  const KoofrException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Movimiento de una carpeta o archivo dentro de la cuenta (rutas relativas a la carpeta raíz).
class MovePlan {
  const MovePlan(this.from, this.to, {required this.isDir});
  final List<String> from;
  final List<String> to;
  final bool isDir;
}

/// Elemento de una carpeta de la nube (para el explorador).
class CloudEntry {
  const CloudEntry(this.name, this.isDir, this.size);
  final String name;
  final bool isDir;
  final int size;
}

class _Entry {
  _Entry(this.uri, this.isDir);
  final Uri uri;
  final bool isDir;

  String get name {
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segs.isEmpty ? '' : segs.last;
  }
}

/// Lee la biblioteca por WebDAV. Busca audio en cualquier subcarpeta:
/// cada carpeta con audio es un álbum y su carpeta padre es el artista.
class KoofrClient {
  KoofrClient(this.settings);

  final KoofrSettings settings;
  final http.Client _http = http.Client();

  /// Resumen de lo que se vio en la carpeta (para diagnóstico).
  String diagnostic = '';

  static const _audioExt = ['.flac', '.mp3', '.m4a', '.mp4', '.ogg', '.opus', '.wav', '.aac'];
  static const _imageExt = ['.jpg', '.jpeg', '.png', '.webp'];
  static const _maxDepth = 6;
  static const _maxDirs = 1500;

  int _dirs = 0;
  int _filesSeen = 0;

  Uri get _root => Uri.parse(settings.baseUrl);

  Uri _musicDir() => _root.replace(pathSegments: [
        ..._root.pathSegments.where((s) => s.isNotEmpty),
        ...settings.folder.split('/').where((s) => s.isNotEmpty),
      ]);

  String _norm(Uri u) {
    var p = u.path;
    try {
      p = Uri.decodeFull(p);
    } catch (_) {}
    return p.replaceAll(RegExp(r'/+$'), '');
  }

  Future<List<_Entry>> _list(Uri dir) async {
    final req = http.Request('PROPFIND', dir)
      ..headers.addAll({
        ...settings.headers,
        'Depth': '1',
        'Content-Type': 'application/xml',
      })
      ..body = '<?xml version="1.0"?>'
          '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>';
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const KoofrException('Correo o contraseña de aplicación incorrectos');
    }
    if (res.statusCode == 404) {
      throw KoofrException('No existe la carpeta "${settings.folder}" en Koofr');
    }
    if (res.statusCode != 207 && res.statusCode != 200) {
      throw KoofrException('Error de Koofr (${res.statusCode})');
    }
    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final self = _norm(dir);
    final out = <_Entry>[];
    for (final r in doc.findAllElements('response', namespace: '*')) {
      final hrefs = r.findElements('href', namespace: '*');
      if (hrefs.isEmpty) continue;
      final uri = _root.resolve(hrefs.first.innerText.trim());
      final isDir = r.findAllElements('collection', namespace: '*').isNotEmpty;
      if (_norm(uri) == self) continue;
      out.add(_Entry(uri, isDir));
    }
    return out;
  }

  String _u(Uri u) => KoofrSettings.tag(u.toString(), settings.id);

  // ---- Mover (WebDAV MKCOL / MOVE). Nunca borra ni sobrescribe. ----

  List<String> get _rootSegs => _musicDir().pathSegments.where((s) => s.isNotEmpty).toList();

  Uri _under(List<String> segs, {bool dir = false}) =>
      _musicDir().replace(pathSegments: [..._rootSegs, ...segs, if (dir) '']);

  /// Segmentos (decodificados) de una URL de esta cuenta, relativos a la carpeta raíz.
  List<String> relSegments(String url) {
    final segs = Uri.parse(url).removeFragment().pathSegments.where((s) => s.isNotEmpty).toList();
    final root = _rootSegs;
    return segs.length >= root.length ? segs.sublist(root.length) : segs;
  }

  /// Espacio de la cuenta: (usado, disponible) en bytes, o null si el servidor no lo informa.
  Future<(int, int?)?> quota() async {
    for (final u in [_musicDir(), _root]) {
      try {
        final req = http.Request('PROPFIND', u)
          ..headers.addAll({...settings.headers, 'Depth': '0', 'Content-Type': 'application/xml'})
          ..body = '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop>'
              '<d:quota-used-bytes/><d:quota-available-bytes/></d:prop></d:propfind>';
        final res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 30)));
        if (res.statusCode != 207) continue;
        final doc = XmlDocument.parse(res.body);
        int? used, avail;
        for (final e in doc.findAllElements('quota-used-bytes', namespace: '*')) {
          used = int.tryParse(e.innerText.trim());
        }
        for (final e in doc.findAllElements('quota-available-bytes', namespace: '*')) {
          avail = int.tryParse(e.innerText.trim());
        }
        if (used != null) return (used, avail);
      } catch (_) {}
    }
    return null;
  }

  /// Carpetas de primer nivel de la carpeta raíz (destinos posibles).
  Future<List<String>> topFolders() async {
    final entries = await _list(_musicDir());
    return [
      for (final e in entries)
        if (e.isDir) e.name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Subcarpetas de la ruta [segs] (relativa a la carpeta raíz).
  Future<List<String>> subfolders(List<String> segs) async {
    final entries = await _list(_under(segs, dir: true));
    return [
      for (final e in entries)
        if (e.isDir) e.name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Renombra una carpeta (sin sobrescribir). Devuelve la ruta nueva.
  Future<List<String>> renameDir(List<String> segs, String newName) async {
    final n = _clean(newName);
    if (n.isEmpty) throw const KoofrException('Nombre vacío');
    final to = [...segs.sublist(0, segs.length - 1), n];
    if (_same(segs, to)) return segs;
    await _move(_under(segs, dir: true), _under(to, dir: true));
    return to;
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '-').trim();

  static String cleanName(String s) => _clean(s);

  bool _inCategory(Vinyl v) => v.source?.contains(':') == true;

  /// ¿Se puede mover todo el artista? (álbum con carpeta de artista identificable)
  bool hasArtistFolder(Vinyl v) {
    if (v.single || v.trackUrls.isEmpty) return false;
    final rel = relSegments(v.trackUrls.first);
    return rel.length - 1 >= (_inCategory(v) ? 3 : 2);
  }

  /// Plan para mover [v] a la carpeta [dest] (mantiene Artista/Álbum).
  MovePlan? plan(Vinyl v, String dest, {bool wholeArtist = false}) {
    if (v.trackUrls.isEmpty || dest.trim().isEmpty) return null;
    final rel = relSegments(v.trackUrls.first);
    final inCat = _inCategory(v);
    if (!v.single) {
      if (rel.length < 2) return null;
      final dirs = rel.sublist(0, rel.length - 1);
      final hasArtist = dirs.length >= (inCat ? 3 : 2);
      final artist = hasArtist ? dirs[dirs.length - 2] : _clean(v.artist);
      if (wholeArtist && hasArtist) {
        return MovePlan(dirs.sublist(0, dirs.length - 1), [dest, artist], isDir: true);
      }
      return MovePlan(dirs, [dest, artist, dirs.last], isDir: true);
    }
    if (rel.isEmpty) return null;
    // Tema suelto: se mueve la carpeta que lo contiene (la del disco), no solo el archivo.
    final dirs = rel.sublist(0, rel.length - 1);
    final d = inCat && dirs.isNotEmpty ? dirs.sublist(1) : dirs;
    if (d.isEmpty) {
      return MovePlan(rel, [dest, _clean(v.artist), rel.last], isDir: false);
    }
    if (d.length == 1) return MovePlan(dirs, [dest, d[0]], isDir: true);
    return MovePlan(dirs, [dest, d[d.length - 2], d.last], isDir: true);
  }

  /// Crea (si faltan) las carpetas de [segs] relativas a la carpeta raíz.
  Future<void> ensureDir(List<String> segs) async {
    for (var i = 1; i <= segs.length; i++) {
      await _mkcol(_under(segs.sublist(0, i), dir: true));
    }
  }

  /// URL (con la etiqueta de cuenta) de una ruta relativa a la carpeta raíz.
  String urlOf(List<String> segs) => _u(_under(segs));

  /// Sube un archivo. Con [overwrite] false no pisa uno existente (devuelve false).
  Future<bool> putBytes(List<String> dirSegs, String name, Uint8List bytes,
      {bool overwrite = true, String type = 'application/octet-stream'}) async {
    final req = http.Request('PUT', _under([...dirSegs, name]))
      ..headers.addAll({
        ...settings.headers,
        'Content-Type': type,
        if (!overwrite) 'If-None-Match': '*',
      })
      ..bodyBytes = bytes;
    final res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(seconds: 90)));
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) return true;
    if (res.statusCode == 412) return false;
    _fail(res.statusCode);
  }

  /// Sube un archivo del disco por streaming (sin cargarlo entero en memoria).
  /// No pisa: devuelve false si ya existe en la nube.
  Future<bool> putFile(List<String> dirSegs, String name, File file,
      {String type = 'application/octet-stream'}) async {
    final req = http.StreamedRequest('PUT', _under([...dirSegs, name]))
      ..headers.addAll({...settings.headers, 'Content-Type': type, 'If-None-Match': '*'})
      ..contentLength = await file.length();
    file.openRead().listen(req.sink.add, onError: req.sink.addError, onDone: req.sink.close);
    final res = await http.Response.fromStream(
        await _http.send(req).timeout(const Duration(minutes: 20)));
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) return true;
    if (res.statusCode == 412) return false;
    _fail(res.statusCode);
  }

  /// Borra un archivo o carpeta de la nube (no se puede deshacer).
  Future<void> remove(List<String> segs, {required bool isDir}) async {
    final req = http.Request('DELETE', _under(segs, dir: isDir))..headers.addAll(settings.headers);
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode == 200 || res.statusCode == 204 || res.statusCode == 404) return;
    _fail(res.statusCode);
  }

  // ---- Explorador de la nube ----

  /// Contenido de la carpeta [segs] (relativa a la carpeta raíz), con tamaños.
  Future<List<CloudEntry>> browse(List<String> segs) async {
    final dir = _under(segs, dir: true);
    final req = http.Request('PROPFIND', dir)
      ..headers.addAll({...settings.headers, 'Depth': '1', 'Content-Type': 'application/xml'})
      ..body = '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop>'
          '<d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>';
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode != 207 && res.statusCode != 200) _fail(res.statusCode);
    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final self = _norm(dir);
    final out = <CloudEntry>[];
    for (final r in doc.findAllElements('response', namespace: '*')) {
      final hrefs = r.findElements('href', namespace: '*');
      if (hrefs.isEmpty) continue;
      final uri = _root.resolve(hrefs.first.innerText.trim());
      if (_norm(uri) == self) continue;
      final isDir = r.findAllElements('collection', namespace: '*').isNotEmpty;
      final len = r.findAllElements('getcontentlength', namespace: '*');
      final e = _Entry(uri, isDir);
      out.add(CloudEntry(e.name, isDir, len.isEmpty ? 0 : int.tryParse(len.first.innerText.trim()) ?? 0));
    }
    out.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  /// Renombra un archivo o carpeta (sin sobrescribir).
  Future<void> rename(List<String> segs, String newName, {required bool isDir}) async {
    final n = _clean(newName);
    if (n.isEmpty) throw const KoofrException('Nombre vacío');
    final to = [...segs.sublist(0, segs.length - 1), n];
    if (_same(segs, to)) return;
    await _move(_under(segs, dir: isDir), _under(to, dir: isDir));
  }

  /// Mueve un archivo o carpeta dentro de la carpeta [destDir] (sin sobrescribir).
  Future<void> moveInto(List<String> from, List<String> destDir, {required bool isDir}) async {
    if (isUnder(from, destDir)) throw const KoofrException('No se puede mover una carpeta dentro de sí misma');
    await execute(MovePlan(from, [...destDir, from.last], isDir: isDir));
  }

  bool _isAudio(String name) {
    final n = name.toLowerCase();
    return _audioExt.any(n.endsWith);
  }

  /// Carpetas (las de mayor nivel) que no tienen ningún audio dentro, ni en sus subcarpetas.
  Future<List<List<String>>> foldersWithoutAudio(
    List<String> start, {
    void Function(String)? onProgress,
    int maxDirs = 800,
  }) async {
    var seen = 0;
    Future<(bool, List<List<String>>)> walk(List<String> segs, int depth) async {
      seen++;
      if (seen > maxDirs || depth > 7) return (true, <List<String>>[]);
      onProgress?.call(segs.isEmpty ? '/' : segs.join('/'));
      final items = await browse(segs);
      var has = items.any((e) => !e.isDir && _isAudio(e.name));
      final kids = <(List<String>, bool, List<List<String>>)>[];
      for (final e in items.where((e) => e.isDir && e.name != '_3d')) {
        final cs = [...segs, e.name];
        final r = await walk(cs, depth + 1);
        kids.add((cs, r.$1, r.$2));
        if (r.$1) has = true;
      }
      if (!has) return (false, <List<String>>[]);
      final out = <List<String>>[];
      for (final k in kids) {
        if (k.$2) {
          out.addAll(k.$3);
        } else {
          out.add(k.$1);
        }
      }
      return (true, out);
    }

    final r = await walk(start, 0);
    return r.$1 ? r.$2 : [start];
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  /// ¿[segs] está dentro de (o es) [prefix]?
  static bool isUnder(List<String> prefix, List<String> segs) =>
      segs.length >= prefix.length && _same(prefix, segs.sublist(0, prefix.length));

  /// Ejecuta el movimiento: crea las carpetas que falten y mueve (sin sobrescribir).
  Future<void> execute(MovePlan p) async {
    if (_same(p.from, p.to)) throw const KoofrException('Ya está en esa carpeta');
    for (var i = 1; i < p.to.length; i++) {
      await _mkcol(_under(p.to.sublist(0, i), dir: true));
    }
    await _move(_under(p.from, dir: p.isDir), _under(p.to, dir: p.isDir));
  }

  Never _fail(int code) {
    switch (code) {
      case 401:
      case 403:
        throw const KoofrException('Sin permiso de escritura en Koofr (revisa la contraseña de aplicación)');
      case 404:
        throw const KoofrException('No se encontró el origen en Koofr');
      case 409:
        throw const KoofrException('Falta una carpeta en el destino');
      case 412:
        throw const KoofrException('Ya existe en el destino; no se sobrescribe');
      default:
        throw KoofrException('Error de Koofr ($code)');
    }
  }

  Future<void> _mkcol(Uri u) async {
    final req = http.Request('MKCOL', u)..headers.addAll(settings.headers);
    final res = await http.Response.fromStream(await _http.send(req));
    // 405 = la carpeta ya existe (correcto).
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 405) return;
    _fail(res.statusCode);
  }

  Future<void> _move(Uri from, Uri to) async {
    final req = http.Request('MOVE', from)
      ..headers.addAll({
        ...settings.headers,
        'Destination': to.toString(),
        'Overwrite': 'F',
      });
    final res = await http.Response.fromStream(await _http.send(req));
    if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) return;
    _fail(res.statusCode);
  }

  Map<String, Vinyl> _reuse = const {};

  /// true si se detectó que la carpeta raíz está dividida en categorías.
  bool? detectedSplit;

  Future<ScanResult> scan({
    void Function(String)? onProgress,
    Map<String, Vinyl> reuse = const {},
  }) async {
    _reuse = reuse;
    _dirs = 0;
    _filesSeen = 0;
    _skipped = 0;
    final top = await _list(_musicDir());
    final topDirs = top.where((e) => e.isDir).length;
    final topFiles = top.where((e) => !e.isDir).length;
    final sample = top.take(4).map((e) => e.name).join(', ');

    final drafts = <AlbumDraft>[];
    await _walk(_musicDir(), top, <String>[], drafts, onProgress, split: settings.split == 'yes');
    if (settings.split == 'auto' &&
        detectSplit([for (final d in drafts) if (!d.single) d.path])) {
      // Categoría/Artista/Álbum: cada categoría es su propia biblioteca.
      drafts.clear();
      _dirs = 0;
      _filesSeen = 0;
      await _walk(_musicDir(), top, <String>[], drafts, onProgress, split: true);
      detectedSplit = true;
    }

    final result = await buildAlbums(drafts, skippedBefore: _skipped, onProgress: onProgress, reuse: _reuse);
    diagnostic = 'En "${settings.folder}" vi $topDirs carpetas y $topFiles archivos'
        '${sample.isEmpty ? '' : ' (ej.: $sample)'}. '
        'Revisé $_dirs carpetas y $_filesSeen archivos en total.';
    return result;
  }

  int _skipped = 0;

  /// Lector de rangos HTTP para leer solo el inicio de un FLAC.
  RangeReader _reader(Uri uri) => buffered((start, length) async {
        final req = http.Request('GET', uri)
          ..headers.addAll({
            ...settings.headers,
            'Range': 'bytes=$start-${start + length - 1}',
          });
        final res = await _http.send(req).timeout(const Duration(seconds: 25));
        if (res.statusCode != 206) {
          await res.stream.listen((_) {}).cancel();
          return null;
        }
        final Uint8List bytes = await res.stream.toBytes();
        return bytes;
      });

  Future<void> _walk(
    Uri dir,
    List<_Entry> entries,
    List<String> names,
    List<AlbumDraft> out,
    void Function(String)? onProgress, {
    String? group,
    bool split = false,
  }) async {
    final full = [if (group != null) group, ...names];
    final src = group == null ? settings.id : '${settings.id}:$group';
    _dirs++;
    _filesSeen += entries.where((e) => !e.isDir).length;

    final audio = entries
        .where((e) => !e.isDir && _audioExt.any((x) => e.name.toLowerCase().endsWith(x)))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));

    if (audio.isNotEmpty) {
      // Audio suelto en la carpeta elegida, o muy pocos temas: no es un álbum.
      if (names.isEmpty || audio.length < LibrarySettings.minTracks) {
        // Cada tema va al baúl de temas sueltos.
        final imgs0 = entries
            .where((e) => !e.isDir && !isAgentFileName(e.name) && _imageExt.any((x) => e.name.toLowerCase().endsWith(x)))
            .toList();
        final pref0 = RegExp(r'^(cover|folder|front|album|artwork|portada|car[aá]tula)(\s*(\d+|hd))?\.', caseSensitive: false);
        final art0 = imgs0.where((e) => pref0.hasMatch(e.name) && RegExp(r'\bhd\.', caseSensitive: false).hasMatch(e.name)).firstOrNull ?? imgs0.where((e) => pref0.hasMatch(e.name)).firstOrNull ?? imgs0.firstOrNull;
        // Libreto del tema suelto (solo si está en su propia carpeta): imágenes que no son portada ni
        // portada de otro tema, PDFs y subcarpetas «Libreto», «Booklet»…
        final sImgs = <_Entry>[];
        final sPdfs = <_Entry>[];
        if (names.isNotEmpty) {
          final stems = [for (final a in audio) a.name.toLowerCase().replaceFirst(RegExp(r'\.[^.]+$'), '')];
          bool trackCover(String n) {
            final st = n.toLowerCase().replaceFirst(RegExp(r'\.[^.]+$'), '');
            return st.length > 2 && stems.any((t) => t.contains(st));
          }
          sImgs.addAll(imgs0.where((e) => e != art0 && !pref0.hasMatch(e.name) && !trackCover(e.name)));
          sPdfs.addAll(entries.where((e) => !e.isDir && e.name.toLowerCase().endsWith('.pdf')));
          for (final d in entries.where((e) => e.isDir && isBookletDir(e.name))) {
            try {
              final sub = await _list(d.uri);
              sImgs.addAll(sub.where((e) => !e.isDir && !isAgentFileName(e.name) && _imageExt.any((x) => e.name.toLowerCase().endsWith(x))));
              sPdfs.addAll(sub.where((e) => !e.isDir && e.name.toLowerCase().endsWith('.pdf')));
            } catch (_) {}
          }
          sImgs.sort((a, b) => naturalCompare(a.name, b.name));
          sPdfs.sort((a, b) => naturalCompare(a.name, b.name));
        }
        for (final e in audio) {
          out.add(AlbumDraft(
            key: '${full.join('/')}/${e.name}',
            source: src,
            idPrefix: 'dav_${settings.id}_s_',
            single: true,
            folderArtist: names.length >= 2 ? names[names.length - 2] : null,
            fallbackArtist: names.length == 1 ? names.first : null,
            folderAlbum: names.isEmpty ? '' : names.last,
            trackFiles: [e.name],
            trackUrls: [_u(e.uri)],
            folderImageUrl: names.isEmpty || art0 == null ? null : _u(art0.uri),
            bookletImages: [for (final x in sImgs) _u(x.uri)],
            pdfs: [for (final x in sPdfs) _u(x.uri)],
            readMeta: e.name.toLowerCase().endsWith('.flac')
                ? () => readFlacMeta(_reader(e.uri))
                : null,
          ));
        }
      } else {
        final images = entries
            .where((e) => !e.isDir && !isAgentFileName(e.name) && _imageExt.any((x) => e.name.toLowerCase().endsWith(x)))
            .toList();
        final pref = RegExp(r'^(cover|folder|front|album|artwork|portada|car[aá]tula)(\s*(\d+|hd))?\.', caseSensitive: false);
        final art = images.where((e) => pref.hasMatch(e.name) && RegExp(r'\bhd\.', caseSensitive: false).hasMatch(e.name)).firstOrNull ?? images.where((e) => pref.hasMatch(e.name)).firstOrNull ?? images.firstOrNull;
        // Libreto: resto de imágenes y PDFs, más los de subcarpetas "Libreto", "Booklet"…
        final imgs = images.where((e) => e != art && !(pref.hasMatch(e.name) && art != null && pref.hasMatch(art.name))).toList()
          ..sort((a, b) => naturalCompare(a.name, b.name));
        final pdfs = entries.where((e) => !e.isDir && e.name.toLowerCase().endsWith('.pdf')).toList()
          ..sort((a, b) => naturalCompare(a.name, b.name));
        for (final d in entries.where((e) => e.isDir && isBookletDir(e.name))) {
          try {
            final sub = await _list(d.uri);
            imgs.addAll(sub
                .where((e) => !e.isDir && !isAgentFileName(e.name) && _imageExt.any((x) => e.name.toLowerCase().endsWith(x)))
                .toList()
              ..sort((a, b) => naturalCompare(a.name, b.name)));
            pdfs.addAll(sub
                .where((e) => !e.isDir && e.name.toLowerCase().endsWith('.pdf'))
                .toList()
              ..sort((a, b) => naturalCompare(a.name, b.name)));
          } catch (_) {}
        }
        final first = audio.first;
        out.add(AlbumDraft(
          key: full.join('/'),
          source: src,
          path: full,
          idPrefix: 'dav_${settings.id}_',
          folderArtist: names.length >= 2 ? names[names.length - 2] : null,
          folderAlbum: names.last,
          trackFiles: [for (final t in audio) t.name],
          trackUrls: [for (final t in audio) _u(t.uri)],
          folderImageUrl: art == null ? null : _u(art.uri),
          bookletImages: [for (final e in imgs) _u(e.uri)],
          pdfs: [for (final e in pdfs) _u(e.uri)],
          readMeta: first.name.toLowerCase().endsWith('.flac')
              ? () => readFlacMeta(_reader(first.uri))
              : null,
        ));
      }
    }

    if (names.length >= _maxDepth) return;
    for (final d in entries.where((e) => e.isDir)) {
      if (_dirs >= _maxDirs) return;
      // Carpeta de copias duplicadas apartadas: no es música de la biblioteca.
      if (names.isEmpty && group == null && d.name == '_duplicados') continue;
      if (d.name == '_3d') continue;
      onProgress?.call(d.name);
      final sub = await _list(d.uri);
      if (split && names.isEmpty && group == null) {
        // Cada subcarpeta de la raíz es una biblioteca; sus rutas cuentan desde ahí.
        await _walk(d.uri, sub, const <String>[], out, onProgress, group: d.name);
      } else {
        await _walk(d.uri, sub, [...names, d.name], out, onProgress, group: group);
      }
    }
  }
}
