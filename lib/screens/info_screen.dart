import 'package:flutter/material.dart';

import '../data/album_json.dart';
import '../data/completados.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'pegar_datos_dialog.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/disc_lookup.dart';
import '../data/lyrics.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../widgets/cover_art.dart';

/// Ficha completa del álbum o tema: metadatos editables (se guardan en album.json de la carpeta),
/// lo que falta, la lista de temas y sus letras. [focus] lleva directo al campo que falta.
class InfoScreen extends StatefulWidget {
  const InfoScreen({super.key, required this.vinyl, this.focus, this.store});
  final VinylStore? store;
  final Vinyl vinyl;
  final String? focus;

  @override
  State<InfoScreen> createState() => _InfoScreenState();
}

class _InfoScreenState extends State<InfoScreen> {
  static const _fields = <(String, String)>[
    ('titulo', 'Título'),
    ('artista', 'Artista'),
    ('año', 'Año'),
    ('sello', 'Sello'),
    ('generos', 'Géneros (separados por coma)'),
    ('pais', 'País'),
  ];

  final _ctl = <String, TextEditingController>{};
  final _nodes = <String, FocusNode>{};
  final _keys = <String, GlobalKey>{};
  late final AlbumJson? _aj = AlbumJson.of(widget.vinyl);
  Map<String, dynamic> _j = {};
  List<String> _sinLetra = []; // temas que aún no tienen letra en la nube (tras «Completar»)
  bool _loading = true;
  bool _dirty = false;
  bool _saving = false;

  Vinyl get v => widget.vinyl;

  @override
  void initState() {
    super.initState();
    for (final f in _fields) {
      _ctl[f.$1] = TextEditingController()..addListener(() => _dirty = true);
      _nodes[f.$1] = FocusNode();
      _keys[f.$1] = GlobalKey();
    }
    _keys['letras'] = GlobalKey();
    _keys['portada'] = GlobalKey();
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  String _asText(dynamic x) => x is List ? x.join(', ') : (x == null || x == 0 ? '' : '$x');

  Future<void> _load() async {
    final j = await _aj?.read() ?? <String, dynamic>{};
    _j = j;
    _ctl['titulo']!.text = _asText(j['titulo']).isEmpty ? v.title : _asText(j['titulo']);
    _ctl['artista']!.text = _asText(j['artista']).isEmpty ? v.artist : _asText(j['artista']);
    _ctl['año']!.text = _asText(j['año']).isEmpty ? (v.year > 0 ? '${v.year}' : '') : _asText(j['año']);
    for (final k in ['sello', 'generos', 'pais']) {
      _ctl[k]!.text = _asText(j[k]);
    }
    if (k0(j['generos']).isEmpty && (v.genre ?? '').isNotEmpty) _ctl['generos']!.text = v.genre!;
    _dirty = false;
    // Si el año ya está corregido en album.json pero la app aún muestra otro, se actualiza.
    final jy = (j['año'] as num?)?.toInt() ?? 0;
    if (jy > 0 && jy != v.year) await widget.store?.setMeta(v.id, year: jy);
    if (mounted) setState(() => _loading = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _goFocus());
  }

  String k0(dynamic x) => _asText(x);

  void _goFocus() {
    final f = widget.focus;
    if (f == null || !mounted) return;
    final key = _keys[f];
    final ctx = key?.currentContext;
    if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: .1);
    _nodes[f]?.requestFocus();
  }

  bool _completing = false;
  String _step = '';

  /// Agente local: completa año, sello y géneros vacíos con iTunes, Deezer y MusicBrainz y los guarda.
  Future<void> _complete() async {
    final artist = _ctl['artista']!.text.trim(), album = _ctl['titulo']!.text.trim();
    if (artist.isEmpty || album.isEmpty) return;
    setState(() {
      _completing = true;
      _step = 'Buscando…';
    });
    final d = await DiscLookup.find(artist, album, onStep: (s) {
      if (mounted) setState(() => _step = s);
    });
    var n = 0;
    final lleno = <String, dynamic>{};
    if (_ctl['año']!.text.trim().isEmpty && d.year != null) {
      _ctl['año']!.text = '${d.year}';
      lleno['año'] = d.year;
      n++;
    }
    if (_ctl['sello']!.text.trim().isEmpty && (d.label ?? '').isNotEmpty) {
      _ctl['sello']!.text = d.label!;
      lleno['sello'] = d.label;
      n++;
    }
    if (_ctl['generos']!.text.trim().isEmpty && d.genres.isNotEmpty) {
      _ctl['generos']!.text = d.genres.join(', ');
      lleno['generos'] = d.genres;
      n++;
    }
    if (!mounted) return;
    setState(() => _step = 'Letras…');
    final nl = await _guardarLetras();
    if (!mounted) return;
    setState(() => _completing = false);
    if (nl > 0) n += nl;
    if (n > 0) {
      await _save();
      if (nl > 0) lleno['letras'] = '$nl guardadas';
      await Completados.add(artist, album, lleno, d.sources, true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Completado ($n): ${d.sources.join(', ')}')));
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(d.isEmpty ? 'No encontré datos de este disco' : 'Ya tiene todo lo que encontré')));
    }
  }

  /// Pegar o subir un resumen de datos (de cualquier IA): vista previa y se aplica al instante.
  Future<void> _pegar() async {
    final r = await pegarDatosDialog(context, {for (final k in _ctl.keys) k: _ctl[k]!.text.trim()});
    if (r == null || r.isEmpty) return;
    final lleno = <String, dynamic>{};
    for (final e in r.entries) {
      _ctl[e.key]?.text = e.value;
      lleno[e.key] = e.key == 'generos' ? e.value.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList() : e.value;
    }
    await _save();
    await Completados.add(_ctl['artista']!.text.trim(), _ctl['titulo']!.text.trim(), lleno, const ['Datos pegados'], true);
  }

  Future<void> _save() async {
    if (_aj == null) return;
    setState(() => _saving = true);
    final ch = <String, dynamic>{
      'titulo': _ctl['titulo']!.text.trim(),
      'artista': _ctl['artista']!.text.trim(),
      'sello': _ctl['sello']!.text.trim(),
      'pais': _ctl['pais']!.text.trim(),
      'generos': [
        for (final g in _ctl['generos']!.text.split(',')) if (g.trim().isNotEmpty) g.trim()
      ],
    };
    final y = int.tryParse(_ctl['año']!.text.trim());
    if (y != null) ch['año'] = y;
    ch.removeWhere((k, val) => val == '' || (val is List && val.isEmpty));
    String msg;
    try {
      final ok = await _aj!.save(ch);
      msg = ok ? 'Guardado en la nube' : 'No se pudo guardar';
      if (ok) {
        _dirty = false;
        await widget.store?.setMeta(v.id,
            year: int.tryParse(_ctl['año']!.text.trim()), title: _ctl['titulo']!.text, artist: _ctl['artista']!.text);
      }
    } catch (_) {
      msg = 'No se pudo guardar (¿sin conexión?)';
    }
    if (mounted) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  List<String> get _falta {
    final out = <String>[];
    for (final k in ['año', 'sello', 'generos']) {
      if (_ctl[k]!.text.trim().isEmpty) out.add(k);
    }
    if (v.coverUrl == null) out.add('portada');
    final l = (_j['archivos'] as Map?)?['letras'] as Map?;
    if (_sinLetra.isNotEmpty || (l != null && ((l['sincronizadas'] ?? 0) as num) + ((l['texto'] ?? 0) as num) == 0)) out.add('letras');
    return out;
  }

  static String _stemOf(String file) => file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file;

  /// Guarda en la nube (Letras/<tema>.lrc|.txt) la letra de cada tema que aún no la tiene
  /// (la de LRCLIB o la pegada a mano) y actualiza el conteo de la ficha. Devuelve cuántas guardó.
  Future<int> _guardarLetras() async {
    final aj = _aj;
    if (aj == null || v.trackUrls.isEmpty) return 0;
    var have = <String>{};
    try {
      have = (await aj.client.browse([...aj.dir, 'Letras'])).where((e) => !e.isDir).map((e) => e.name.toLowerCase()).toSet();
    } catch (_) {}
    var guardadas = 0;
    final faltan = <String>[];
    var sync = 0, txt = 0;
    for (var i = 0; i < v.trackUrls.length && i < v.tracks.length; i++) {
      final stem = _stemOf(aj.client.relSegments(v.trackUrls[i]).last);
      if (have.contains('${stem.toLowerCase()}.lrc')) {
        sync++;
        continue;
      }
      if (have.contains('${stem.toLowerCase()}.txt')) {
        txt++;
        continue;
      }
      final l = await LyricsService.get(v.artist, v.tracks[i], album: v.single ? null : v.title);
      if (l == null || l.isEmpty) {
        faltan.add(v.tracks[i]);
        continue;
      }
      final esLrc = l.hasSynced;
      final texto = esLrc
          ? l.synced.map((e) {
              final m = e.at.inMilliseconds;
              final mm = (m ~/ 60000).toString().padLeft(2, '0');
              final ss = ((m % 60000) / 1000).toStringAsFixed(2).padLeft(5, '0');
              return '[$mm:$ss] ${e.text}';
            }).join('\n')
          : l.plain;
      try {
        final ok = await aj.client.putBytes([...aj.dir, 'Letras'], '$stem.${esLrc ? 'lrc' : 'txt'}',
            Uint8List.fromList(utf8.encode(texto)), type: 'text/plain');
        if (ok) {
          guardadas++;
          esLrc ? sync++ : txt++;
        } else {
          faltan.add(v.tracks[i]);
        }
      } catch (_) {
        faltan.add(v.tracks[i]);
      }
    }
    final arch = Map<String, dynamic>.from((_j['archivos'] as Map?) ?? const {});
    arch['letras'] = {'sincronizadas': sync, 'texto': txt};
    _j['archivos'] = arch;
    try {
      await aj.save({'archivos': arch});
    } catch (_) {}
    if (mounted) setState(() => _sinLetra = faltan);
    return guardadas;
  }

  /// Pegar o subir la letra de un tema (formato .md de una IA, .lrc o texto) y guardarla al instante.
  Future<void> _pegarLetra(int i) async {
    final ctl = TextEditingController();
    final title = v.tracks[i];
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(builder: (dc, set) {
        final r = ctl.text.trim().isEmpty ? null : LyricsService.parseText(ctl.text);
        return AlertDialog(
          title: Text('Letra: $title'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: ctl,
                minLines: 5,
                maxLines: 10,
                onChanged: (_) => set(() {}),
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Pega la letra o el archivo .md / .lrc'),
              ),
              TextButton.icon(
                icon: const Icon(Icons.upload_file),
                label: const Text('Elegir archivo'),
                onPressed: () async {
                  final f = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
                  final b = f?.files.single.bytes;
                  if (b != null) {
                    ctl.text = utf8.decode(b, allowMalformed: true);
                    set(() {});
                  }
                },
              ),
              if (r != null)
                Text('${r.$1.plain.split('\n').where((x) => x.trim().isNotEmpty).length} líneas${r.$3 ? ' · sincronizada (.lrc)' : ''}',
                    style: const TextStyle(color: Colors.white60)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('Cancelar')),
            FilledButton(onPressed: r == null ? null : () => Navigator.pop(dc, true), child: const Text('Guardar')),
          ],
        );
      }),
    );
    if (ok != true) return;
    final (l, texto, esLrc) = LyricsService.parseText(ctl.text);
    await LyricsService.save(v.artist, title, l);
    var nube = false;
    if (_aj != null && i < v.trackUrls.length) {
      try {
        final file = _aj!.client.relSegments(v.trackUrls[i]).last;
        final stem = file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file;
        nube = await _aj!.client.putBytes([..._aj!.dir, 'Letras'], '$stem.${esLrc ? 'lrc' : 'txt'}',
            Uint8List.fromList(utf8.encode(texto)), type: 'text/plain');
      } catch (_) {}
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(nube ? 'Letra guardada en la app y en la nube' : 'Letra guardada en la app')));
    }
  }

  void _lyric(String title) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161816),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        maxChildSize: .95,
        builder: (_, sc) => FutureBuilder<Lyrics?>(
          future: LyricsService.get(v.artist, title, album: v.single ? null : v.title),
          builder: (_, s) {
            final l = s.data;
            return ListView(controller: sc, padding: const EdgeInsets.all(20), children: [
              Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (s.connectionState != ConnectionState.done)
                const Center(child: CircularProgressIndicator())
              else if (l == null || l.isEmpty)
                const Text('Sin letra disponible para este tema.')
              else
                Text(l.plain.isNotEmpty ? l.plain : l.synced.map((e) => e.text).join('\n'), style: const TextStyle(height: 1.5, fontSize: 15)),
            ]);
          },
        ),
      ),
    );
  }

  Widget _field(String k, String label) => Padding(
        key: _keys[k],
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _ctl[k],
          focusNode: _nodes[k],
          enabled: _aj != null,
          keyboardType: k == 'año' ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: _ctl[k]!.text.trim().isEmpty ? const Icon(Icons.error_outline, color: Colors.redAccent, size: 18) : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final temas = (_j['temas'] as List?)?.cast<Map>() ?? const <Map>[];
    final falta = _falta;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Información'),
        actions: [
          if (_aj != null)
            TextButton.icon(
              onPressed: (_dirty && !_saving) ? _save : null,
              icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
              label: const Text('Guardar'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Center(key: _keys['portada'], child: SizedBox(width: 180, height: 180, child: CoverArt(vinyl: v, radius: 8))),
              const SizedBox(height: 14),
              if (_aj == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text('Este disco no está en una nube: solo se puede ver. Súbelo a la nube para editar su ficha.',
                      style: TextStyle(color: Colors.white60, fontSize: 12)),
                ),
              if (_aj != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _completing ? null : _complete,
                    icon: _completing
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_fix_high),
                    label: Text(_completing ? _step : 'Completar este disco'),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri.parse('https://share.gemini.google/iSkcx8BWJlJG'), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Herramienta Gemini (datos y letras)'),
                ),
              ),
              if (_aj != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(onPressed: _pegar, icon: const Icon(Icons.content_paste), label: const Text('Pegar o subir datos')),
                ),
              if (falta.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final f in falta)
                      ActionChip(
                        avatar: const Icon(Icons.close, color: Colors.redAccent, size: 16),
                        label: Text(f == 'letras' && _sinLetra.isNotEmpty ? 'Faltan letras: ${_sinLetra.take(4).join(', ')}${_sinLetra.length > 4 ? ' y ${_sinLetra.length - 4} más' : ''}' : 'Falta: $f'),
                        onPressed: () {
                          final ctx = _keys[f]?.currentContext;
                          if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 300), alignment: .1);
                          _nodes[f]?.requestFocus();
                        },
                      ),
                  ]),
                ),
              for (final f in _fields) _field(f.$1, f.$2),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(spacing: 8, children: [
                  Chip(label: Text(v.single ? 'Tema suelto' : '${v.tracks.length} temas')),
                  if (v.lang != null) Chip(label: Text(v.lang == 'en' ? 'Inglés' : 'Español')),
                  for (final f in ((_j['formatos_audio'] as List?) ?? const [])) Chip(label: Text('$f'.toUpperCase())),
                ]),
              ),
              const Divider(height: 28),
              Text('TEMAS Y LETRAS', key: _keys['letras'], style: const TextStyle(color: Colors.white60, fontSize: 12)),
              const SizedBox(height: 6),
              for (var i = 0; i < v.tracks.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text('${i + 1}'),
                  title: Text(v.tracks[i]),
                  subtitle: i < temas.length && temas[i]['duracion_ms'] != null
                      ? Text(_dur((temas[i]['duracion_ms'] as num).toInt()))
                      : null,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: 'Pegar o subir letra',
                      icon: const Icon(Icons.content_paste),
                      onPressed: () => _pegarLetra(i),
                    ),
                    IconButton(
                      tooltip: 'Ver letra',
                      icon: const Icon(Icons.lyrics_outlined),
                      onPressed: () => _lyric(v.tracks[i]),
                    ),
                  ]),
                ),
            ]),
    );
  }

  String _dur(int ms) {
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}
