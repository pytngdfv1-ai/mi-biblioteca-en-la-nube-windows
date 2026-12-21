import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/album_json.dart';
import '../data/agent_request.dart';
import '../data/completados.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'pegar_datos_dialog.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/disc_lookup.dart';
import '../data/fetch_bytes.dart';
import 'package:http/http.dart' as http;
import '../data/lyrics.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../widgets/cover_art.dart';
import '../data/koofr_settings.dart';
import 'dudas_screen.dart';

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

class _InfoScreenState extends State<InfoScreen> with WidgetsBindingObserver {
  String? _espera; // 'datos' o 'letra:<i>' mientras se espera la respuesta de Gemini
  String _portaAntes = '';
  static const _fields = <(String, String)>[
    ('titulo', 'Título'),
    ('album', 'Álbum al que pertenece'),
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
  Timer? _auto;
  bool _saving = false;

  Vinyl get v => widget.vinyl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final f in _fields) {
      _ctl[f.$1] = TextEditingController()
        ..addListener(() {
          _dirty = true;
          _auto?.cancel();
          // Autoguardado: 2 s después del último cambio se sube a la nube (sin tocar «Guardar»).
          _auto = Timer(const Duration(seconds: 2), () {
            if (mounted && _dirty && !_saving && _aj != null) _save(silent: true);
          });
        });
      _nodes[f.$1] = FocusNode();
      _keys[f.$1] = GlobalKey();
    }
    _keys['letras'] = GlobalKey();
    _keys['portada'] = GlobalKey();
    _load();
  }

  @override
  void dispose() {
    _auto?.cancel();
    if (_dirty && _aj != null) unawaited(_save(silent: true)); // al salir no se pierde nada
    WidgetsBinding.instance.removeObserver(this);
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
    unawaited(_cargarCasete());
    _ctl['titulo']!.text = _asText(j['titulo']).isEmpty ? v.title : _asText(j['titulo']);
    _ctl['artista']!.text = _asText(j['artista']).isEmpty ? v.artist : _asText(j['artista']);
    _ctl['año']!.text = _asText(j['año']).isEmpty ? (v.year > 0 ? '${v.year}' : '') : _asText(j['año']);
    for (final k in ['album', 'sello', 'generos', 'pais']) {
      _ctl[k]!.text = _asText(j[k]);
    }
    if (k0(j['generos']).isEmpty && (v.genre ?? '').isNotEmpty) _ctl['generos']!.text = v.genre!;
    _dirty = false;
    // Si el año ya está corregido en album.json pero la app aún muestra otro, se actualiza.
    final jy = (j['año'] as num?)?.toInt() ?? 0;
    if (jy > 0 && jy != v.year) await widget.store?.setMeta(v.id, year: jy);
    if (mounted) setState(() => _loading = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => _goFocus());
    unawaited(_sincronizarLetras());
  }

  static final Set<String> _letrasIntentadas = {};

  /// «Falta: letras» salía aunque la letra se viera (se lee en línea pero no estaba guardada en la nube).
  /// Si el disco figura sin letras, se buscan y se guardan en la nube una vez por sesión; el aviso se corrige solo.
  Future<void> _sincronizarLetras() async {
    final l = (_j['archivos'] as Map?)?['letras'] as Map?;
    final sin = l != null && ((l['sincronizadas'] ?? 0) as num) + ((l['texto'] ?? 0) as num) == 0;
    if (_aj == null || !sin || _todoInstr || !_letrasIntentadas.add(v.id)) return;
    final n = await _guardarLetras();
    if (mounted && n > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Letras sincronizadas: $n')));
    }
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
    var albumReal = album;
    final lleno = <String, dynamic>{};
    if (v.single) {
      // Tema suelto: primero se averigua a qué álbum pertenece y con ese se buscan los datos.
      if (_ctl['album']!.text.trim().isEmpty) {
        final a = await DiscLookup.albumOfTrack(artist, album);
        if (a != null) {
          _ctl['album']!.text = a;
          lleno['album'] = a;
        }
      }
      if (_ctl['album']!.text.trim().isNotEmpty) albumReal = _ctl['album']!.text.trim();
    }
    final d = await DiscLookup.find(artist, albumReal, onStep: (s) {
      if (mounted) setState(() => _step = s);
    });
    var n = lleno.length;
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
  Future<void> _pegar({String inicial = ''}) async {
    final r = await pegarDatosDialog(context, {for (final k in _ctl.keys) k: _ctl[k]!.text.trim()}, inicial: inicial);
    if (r == null || r.isEmpty) return;
    final lleno = <String, dynamic>{};
    if (r.containsKey('album') && !v.single) r['titulo'] = r.remove('album')!;
    for (final e in r.entries) {
      _ctl[e.key]?.text = e.value;
      lleno[e.key] = e.key == 'generos' ? e.value.split(',').map((x) => x.trim()).where((x) => x.isNotEmpty).toList() : e.value;
    }
    await _save();
    await Completados.add(_ctl['artista']!.text.trim(), _ctl['titulo']!.text.trim(), lleno, const ['Datos pegados'], true);
  }

  Future<void> _save({bool silent = false}) async {
    if (_aj == null) return;
    if (!silent) setState(() => _saving = true);
    final ch = <String, dynamic>{
      'titulo': _ctl['titulo']!.text.trim(),
      'album': _ctl['album']!.text.trim(),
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
      if (!silent || !msg.startsWith('Guardado')) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  /// Botón «commit»: guarda ya en la nube y le pide al agente que atienda este disco primero.
  Future<void> _guardarYPedir() async {
    if (_dirty) await _save(silent: true);
    final m = await AgentRequest.pedirDisco(v);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  List<String> get _falta {
    final out = <String>[];
    for (final k in ['año', 'sello', 'generos']) {
      if (_ctl[k]!.text.trim().isEmpty) out.add(k);
    }
    if (v.coverUrl == null && !_portadaNueva) out.add('portada');
    final l = (_j['archivos'] as Map?)?['letras'] as Map?;
    if (!_todoInstr && (_sinLetra.isNotEmpty || (l != null && ((l['sincronizadas'] ?? 0) as num) + ((l['texto'] ?? 0) as num) == 0))) out.add('letras');
    return out;
  }

  static const _gemini = 'https://share.gemini.google/E3nsv8rdzhnU';

  @override
  void didChangeAppLifecycleState(AppLifecycleState st) {
    if (st != AppLifecycleState.resumed || _espera == null) return;
    final e = _espera!;
    _espera = null;
    Future<void>(() async {
      final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
      if (!mounted || clip.trim().length < 5 || clip == _portaAntes) return;
      if (e == 'datos') {
        if (parseResumen(clip).isEmpty) return;
        await _pegar(inicial: clip);
      } else if (e.startsWith('letra:')) {
        await _pegarLetra(int.parse(e.substring(6)), inicial: clip);
      }
    });
  }

  Future<void> _preguntarGemini(String pregunta, String espera) async {
    _portaAntes = pregunta;
    _espera = espera;
    await Clipboard.setData(ClipboardData(text: pregunta));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pregunta copiada: pégala en Gemini, copia su respuesta y vuelve aquí')));
    }
    await launchUrl(Uri.parse(_gemini), mode: LaunchMode.externalApplication);
  }

  void _preguntarDatos() {
    final art = _ctl['artista']!.text.trim();
    final alb = _ctl['titulo']!.text.trim();
    final f = _falta.where((x) => ['año', 'sello', 'generos'].contains(x)).toList();
    final que = f.isEmpty ? 'año, sello, géneros y país' : f.map((x) => x == 'generos' ? 'géneros' : x).join(', ');
    _preguntarGemini(
        'Datos de ${v.single ? 'el tema' : 'el disco'} «$alb» de $art. Necesito: $que. '
        'Responde con un bloque «Resumen listo para copiar» con líneas «Campo: valor» (Artista, ${v.single ? 'Tema, Álbum' : 'Álbum'}, Año, Sello, Géneros, País).',
        'datos');
  }

  void _preguntarLetra(int i) => _preguntarGemini(
      'Letra completa del tema «${v.tracks[i]}» de ${v.artist}${v.single ? '' : ' (álbum ${v.title})'}. Responde solo con la letra, sin comentarios.', 'letra:$i');

  bool _portadaNueva = false;
  Uint8List? _portadaBytes;
  // Imágenes de Discogs por edición: carpeta (Casete / Vinilo / CD) -> [(archivo, bytes)] y su clasificación (roles.json).
  final Map<String, List<(String, Uint8List)>> _discogs = {};
  final Map<String, Map<String, String>> _roles = {};
  static const _rolesOpc = ['Frente', 'Contraportada', 'Interior', 'Etiqueta', 'Otro'];

  Future<void> _cargarCasete() async {
    final aj = _aj;
    if (aj == null) return;
    for (final c in ['Casete', 'Vinilo', 'CD']) {
      try {
        final l = await aj.client.browse([...aj.dir, c]);
        final nombres = l.where((e) => !e.isDir && e.name.toLowerCase().endsWith('.jpg')).map((e) => e.name).toList()..sort();
        if (nombres.isEmpty) continue;
        final imgs = <(String, Uint8List)>[];
        for (final n in nombres) {
          imgs.add((n, await fetchBytes(KoofrSettings.tag(aj.client.urlOf([...aj.dir, c, n]), aj.account.id))));
        }
        var roles = <String, String>{};
        try {
          final raw = utf8.decode(await fetchBytes(KoofrSettings.tag(aj.client.urlOf([...aj.dir, c, 'roles.json']), aj.account.id)));
          roles = {for (final e in (jsonDecode(raw) as Map).entries) '${e.key}': '${e.value}'};
        } catch (_) {}
        _discogs[c] = imgs;
        _roles[c] = roles;
        if (mounted) setState(() {});
      } catch (_) {}
    }
  }

  Future<void> _clasificar(String carpeta, String archivo, Uint8List bytes) async {
    final aj = _aj;
    if (aj == null) return;
    final r = await showDialog<String>(
      context: context,
      builder: (dc) => AlertDialog(
        title: Text('$carpeta · ¿qué imagen es?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.memory(bytes, height: 260),
            const SizedBox(height: 10),
            Wrap(spacing: 6, children: [
              for (final o in _rolesOpc) ActionChip(label: Text(o), onPressed: () => Navigator.pop(dc, o)),
            ]),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Cancelar'))],
      ),
    );
    if (r == null) return;
    final roles = {...?_roles[carpeta], archivo: r};
    _roles[carpeta] = roles;
    var msg = 'Marcada como $r';
    try {
      await aj.client.putBytes([...aj.dir, carpeta], 'roles.json', Uint8List.fromList(utf8.encode(jsonEncode(roles))), type: 'application/json');
      if (r == 'Frente' || r == 'Contraportada') {
        final usar = mounted
            ? await showDialog<bool>(
                context: context,
                builder: (dc) => AlertDialog(
                  title: Text(r == 'Frente' ? '¿Usar como portada del disco?' : '¿Usar como contraportada del disco?'),
                  content: const Text('Se guarda en la carpeta del álbum con ese nombre (si ya hay una, se reemplaza).'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('No')),
                    FilledButton(onPressed: () => Navigator.pop(dc, true), child: const Text('Sí')),
                  ],
                ),
              )
            : false;
        if (usar == true) {
          final ok = await aj.client.putBytes(aj.dir, r == 'Frente' ? 'Portada.jpg' : 'Contraportada.jpg', bytes, type: 'image/jpeg');
          msg = ok ? 'Guardada como ${r == 'Frente' ? 'portada' : 'contraportada'}. Sincroniza para verla.' : 'No se pudo guardar';
        }
      }
    } catch (_) {
      msg = 'No se pudo guardar la clasificación';
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _buscarPortada() async {
    final aj = _aj;
    if (aj == null) return;
    final cands = await showDialog<List<Map<String, String>>>(
      context: context,
      builder: (dc) => FutureBuilder<List<Map<String, String>>>(
        future: DiscLookup.coverCandidates(_ctl['artista']!.text.trim(), _ctl['titulo']!.text.trim()),
        builder: (dc, snap) => AlertDialog(
          title: const Text('Elige la portada'),
          content: SizedBox(
            width: double.maxFinite,
            child: !snap.hasData
                ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()))
                : snap.data!.isEmpty
                    ? const Text('No encontré portadas en línea.')
                    : GridView.count(
                        shrinkWrap: true,
                        crossAxisCount: 2,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        children: [
                          for (final c in snap.data!)
                            InkWell(
                              onTap: () => Navigator.pop(dc, [c]),
                              child: Column(children: [
                                Expanded(child: Image.network(c['url']!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image))),
                                Text(c['fuente']!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                              ]),
                            ),
                        ],
                      ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(dc), child: const Text('Cancelar'))],
        ),
      ),
    );
    if (cands == null || cands.isEmpty) return;
    String msg;
    try {
      final r = await http.get(Uri.parse(cands.first['url']!), headers: {'User-Agent': 'MiBiblioteca/2 (app)'});
      if (r.statusCode != 200 || r.bodyBytes.length < 2000) throw Exception('descarga');
      final ok = await aj.client.putBytes(aj.dir, 'Portada.jpg', r.bodyBytes, type: 'image/jpeg');
      if (ok) {
        _portadaBytes = r.bodyBytes;
        _portadaNueva = true;
      }
      msg = ok ? 'Portada guardada en la nube' : 'No se pudo guardar la portada';
    } catch (_) {
      msg = 'No se pudo descargar la portada';
    }
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  static final _instrRe = RegExp(r'instrumental|karaoke', caseSensitive: false);
  Set<String> get _instr => {for (final x in ((_j['instrumentales'] as List?) ?? const [])) '$x'.toLowerCase()};
  bool _esInstr(int i) => i < v.tracks.length && (_instrRe.hasMatch(v.tracks[i]) || _instr.contains(v.tracks[i].toLowerCase()));
  bool get _todoInstr => v.tracks.isNotEmpty && List.generate(v.tracks.length, _esInstr).every((x) => x);

  Future<void> _marcarInstr(int i) async {
    final set = _instr;
    final t = v.tracks[i].toLowerCase();
    set.contains(t) ? set.remove(t) : set.add(t);
    final l = set.toList();
    _j['instrumentales'] = l;
    try {
      await _aj?.save({'instrumentales': l});
    } catch (_) {}
    if (mounted) setState(() => _sinLetra.remove(v.tracks[i]));
  }

  Future<bool> _subirLetra(int i, String texto, bool esLrc) async {
    if (_aj == null || i >= v.trackUrls.length) return false;
    try {
      final file = _aj!.client.relSegments(v.trackUrls[i]).last;
      return await _aj!.client.putBytes([..._aj!.dir, 'Letras'], '${_stemOf(file)}.${esLrc ? 'lrc' : 'txt'}',
          Uint8List.fromList(utf8.encode(texto)), type: 'text/plain');
    } catch (_) {
      return false;
    }
  }

  static String _nk(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9áéíóúñü]'), '');

  /// Pegar o subir un solo archivo con las letras de varios temas: cada tema empieza con un título (# Tema, ## 3. Tema, «Tema:»…).
  Future<void> _pegarVarias() async {
    final ctl = TextEditingController();
    Map<int, String> trocear() {
      final out = <int, String>{};
      int? cur;
      final buf = StringBuffer();
      void cerrar() {
        if (cur != null && buf.toString().trim().isNotEmpty) out[cur!] = buf.toString();
        buf.clear();
      }
      for (final ln in ctl.text.replaceAll('\r', '').split('\n')) {
        final h = ln.replaceFirst(RegExp(r'^\s*(#{1,6}|\*\*|={2,}|-{3,})?\s*(\d{1,3}\s*[-.)]\s*)?'), '').replaceAll(RegExp(r'[*#=:]+\s*$'), '').trim();
        var hit = -1;
        if (h.isNotEmpty && h.length < 90 && !RegExp(r'^letra$', caseSensitive: false).hasMatch(h)) {
          for (var i = 0; i < v.tracks.length; i++) {
            if (_nk(h) == _nk(v.tracks[i]) || _nk(h.replaceFirst(RegExp(r'^letra\s*:?\s*', caseSensitive: false), '')) == _nk(v.tracks[i])) hit = i;
          }
        }
        if (hit >= 0) {
          cerrar();
          cur = hit;
        } else if (cur != null) {
          buf.writeln(ln);
        }
      }
      cerrar();
      return out;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(builder: (dc, set) {
        final m = ctl.text.trim().isEmpty ? <int, String>{} : trocear();
        return AlertDialog(
          title: const Text('Letras de varios temas'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: ctl,
                minLines: 6,
                maxLines: 12,
                onChanged: (_) => set(() {}),
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Pega el .md: cada tema con su título como encabezado'),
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
              if (ctl.text.trim().isNotEmpty)
                Text(m.isEmpty ? 'No reconozco títulos de temas' : 'Reconozco ${m.length} de ${v.tracks.length}: ${m.keys.map((i) => v.tracks[i]).take(6).join(', ')}',
                    style: const TextStyle(color: Colors.white60)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: const Text('Cancelar')),
            FilledButton(onPressed: m.isEmpty ? null : () => Navigator.pop(dc, true), child: const Text('Guardar')),
          ],
        );
      }),
    );
    if (ok != true) return;
    var n = 0, nube = 0;
    for (final e in trocear().entries) {
      final (l, texto, esLrc) = LyricsService.parseText(e.value);
      if (texto.trim().isEmpty) continue;
      await LyricsService.save(v.artist, v.tracks[e.key], l);
      n++;
      if (await _subirLetra(e.key, texto, esLrc)) nube++;
      _sinLetra.remove(v.tracks[e.key]);
    }
    final arch = Map<String, dynamic>.from((_j['archivos'] as Map?) ?? const {});
    final le = Map<String, dynamic>.from((arch['letras'] as Map?) ?? const {});
    le['texto'] = ((le['texto'] ?? 0) as num).toInt() + nube;
    arch['letras'] = le;
    _j['archivos'] = arch;
    try {
      await _aj?.save({'archivos': arch});
    } catch (_) {}
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$n letra(s) guardada(s) en la app, $nube en la nube')));
    }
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
      if (_esInstr(i)) continue;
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
  Future<void> _pegarLetra(int i, {String inicial = ''}) async {
    final ctl = TextEditingController(text: inicial);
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
    // La letra ya existe: se quita de «faltan» y se actualiza el recuento en album.json.
    final arch = Map<String, dynamic>.from((_j['archivos'] as Map?) ?? const {});
    final lt = Map<String, dynamic>.from((arch['letras'] as Map?) ?? const {});
    final k = esLrc ? 'sincronizadas' : 'texto';
    lt[k] = ((lt[k] ?? 0) as num).toInt() + 1;
    final fl = List<String>.from(((lt['faltan'] as List?) ?? const []).map((e) => '$e'))..remove(title);
    lt['faltan'] = fl;
    arch['letras'] = lt;
    _j['archivos'] = arch;
    if (_aj != null) {
      try {
        await _aj!.save({'archivos': arch});
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _sinLetra = _sinLetra.where((x) => x != title).toList());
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
              Row(children: [
                Expanded(child: SelectableText(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                if (l != null && !l.isEmpty)
                  IconButton(
                    tooltip: 'Copiar letra',
                    icon: const Icon(Icons.copy),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: l.plain.isNotEmpty ? l.plain : l.synced.map((e) => e.text).join('\n')));
                      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Letra copiada')));
                    },
                  ),
              ]),
              const SizedBox(height: 12),
              if (s.connectionState != ConnectionState.done)
                const Center(child: CircularProgressIndicator())
              else if (l == null || l.isEmpty)
                const Text('Sin letra disponible para este tema.')
              else
                SelectableText(l.plain.isNotEmpty ? l.plain : l.synced.map((e) => e.text).join('\n'), style: const TextStyle(height: 1.5, fontSize: 15)),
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
            IconButton(tooltip: 'Guardar y pedir al agente ya', icon: const Icon(Icons.cloud_upload_outlined), onPressed: _saving ? null : _guardarYPedir),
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
              Center(key: _keys['portada'], child: SizedBox(width: 180, height: 180, child: _portadaBytes != null ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_portadaBytes!, fit: BoxFit.cover)) : CoverArt(vinyl: v, radius: 8))),
              if (_aj != null && v.coverUrl == null && !_portadaNueva)
                Center(child: TextButton.icon(onPressed: _buscarPortada, icon: const Icon(Icons.image_search), label: const Text('Buscar portada en línea'))),
              for (final e in _discogs.entries) ...[
                const SizedBox(height: 10),
                Text('${e.key.toUpperCase()} (Discogs) · toca una imagen para decir cuál es', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                const SizedBox(height: 6),
                SizedBox(
                  height: 170,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final (n, b) in e.value)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          onTap: () => _clasificar(e.key, n, b),
                          child: Column(children: [
                            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(b, fit: BoxFit.cover))),
                            Text(_roles[e.key]?[n] ?? 'Sin clasificar', style: const TextStyle(fontSize: 11, color: Colors.white70)),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ],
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
                  onPressed: _preguntarDatos,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Preguntar a Gemini (datos)'),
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
              if (!v.single && KoofrAccounts.list.isNotEmpty && v.tracks.any((t) => _nk(t).startsWith(_nk(v.artist)) && _nk(v.artist).length > 1 && t.contains(' - ')))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ActionChip(
                    avatar: const Icon(Icons.edit_note, size: 18),
                    label: const Text('Los nombres de los temas llevan el artista: revisar en Dudas de los agentes'),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DudasScreen(acc: KoofrAccounts.list.first))),
                  ),
                ),
              for (final f in _fields)
                if (f.$1 != 'album' || v.single) _field(f.$1, f.$1 == 'titulo' ? (v.single ? 'Tema' : 'Título del álbum') : f.$2),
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
              if (_aj != null && v.tracks.length > 1)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(onPressed: _pegarVarias, icon: const Icon(Icons.library_books_outlined), label: const Text('Pegar letras de varios temas')),
                ),
              const SizedBox(height: 6),
              for (var i = 0; i < v.tracks.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text('${i + 1}'),
                  title: Text(v.tracks[i]),
                  subtitle: Text([
                    if (i < temas.length && temas[i]['duracion_ms'] != null) _dur((temas[i]['duracion_ms'] as num).toInt()),
                    if (_esInstr(i)) 'Instrumental (sin letra)',
                  ].join(' · ')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: _esInstr(i) ? 'Quitar marca instrumental' : 'Marcar como instrumental',
                      icon: Icon(Icons.piano, color: _esInstr(i) ? Colors.greenAccent : null),
                      onPressed: _instrRe.hasMatch(v.tracks[i]) ? null : () => _marcarInstr(i),
                    ),
                    IconButton(
                      tooltip: 'Preguntar la letra a Gemini',
                      icon: const Icon(Icons.auto_awesome),
                      onPressed: () => _preguntarLetra(i),
                    ),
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
