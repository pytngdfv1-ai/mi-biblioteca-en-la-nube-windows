import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../data/cajon.dart';
import '../data/fetch_bytes.dart';
import '../data/gallery_mode.dart';
import '../data/thumb_cache.dart';
import 'dart:io';
import '../data/play_mode.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../models/vinyl_extras.dart';
import '../widgets/cassette_3d.dart' show backCoverOf;
import 'cd_gallery_screen.dart';
import 'library_actions.dart';

/// Galería 3D real: estuches de CD, cassettes y fundas de disco con su portada, en una pila que se hojea con el dedo.
/// La escena se dibuja con three.js dentro de un WebView (assets/viewer); Flutter solo envía las imágenes de cada álbum.
class Gallery3DScreen extends StatefulWidget {
  const Gallery3DScreen({super.key, required this.store, required this.cajon, required this.title, required this.kind, this.mode, this.only});
  final Vinyl? only;
  final VinylStore store;
  final Cajon cajon;
  final String title;
  final GalleryKind kind;
  final PlayMode? mode;

  @override
  State<Gallery3DScreen> createState() => _Gallery3DScreenState();
}

class _Gallery3DScreenState extends State<Gallery3DScreen> {
  late Cajon _cajon = widget.cajon;
  late final WebViewController _wc;
  bool _failed = false, _pageReady = false, _opened = false;
  int _front = 0;
  final Set<int> _sent = {};
  bool _loading = false;
  bool _alive = false;
  Timer? _wd;
  int _gen = 0; // cambia al reiniciar la lista para descartar cargas viejas
  List<Vinyl> _list = const [];

  String get _k => switch (widget.kind) { GalleryKind.cd => 'cd', GalleryKind.cassette => 'cass', GalleryKind.vinyl => 'vinyl' };

  List<Vinyl> _items() => widget.only != null ? [widget.only!] : widget.store.items.where(_cajon.matches).where((v) => !v.isDivider).toList()
    ..sort((a, b) {
      final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

  @override
  void initState() {
    super.initState();
    _list = _items();
    _wc = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('Flutter', onMessageReceived: (m) => _onMsg(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          _pageReady = true;
          _init();
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) setState(() => _failed = true);
        },
      ))
      ..loadFlutterAsset('assets/viewer/gallery.html');
  }

  void _init() {
    if (!_pageReady) return;
    _gen++;
    _sent.clear();
    _front = 0;
    _opened = false;
    _wc.runJavaScript("G.init('$_k', ${_list.length})");
    _wd?.cancel();
    // Si el visor no responde (WebGL no disponible), se vuelve a la galería normal.
    _wd = Timer(const Duration(seconds: 10), () {
      if (mounted && !_alive) setState(() => _failed = true);
    });
  }

  @override
  void dispose() {
    _wd?.cancel();
    super.dispose();
  }

  void _onMsg(String raw) {
    _alive = true;
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'ready':
        _pump();
      case 'idx':
        final i = (m['i'] as num).toInt();
        if (i != _front) {
          Haptic.selectionClick();
          setState(() {
            _front = i;
            _opened = false;
          });
        }
        _pump();
      case 'evict':
        _sent.remove((m['i'] as num).toInt());
      case 'tap':
        final i = (m['i'] as num).toInt();
        if (i >= 0 && i < _list.length) _open(_list[i]);
    }
  }

  /// Envía, en orden de cercanía, las imágenes de las cajas visibles que aún no están en la escena.
  Future<void> _pump() async {
    if (_loading) return;
    _loading = true;
    final gen = _gen;
    try {
      while (mounted && gen == _gen) {
        int? next;
        for (var d = 0; d <= 5; d++) {
          for (final i in d == 0 ? [_front] : [_front + d, _front - d]) {
            if (i >= 0 && i < _list.length && !_sent.contains(i)) {
              next = i;
              break;
            }
          }
          if (next != null) break;
        }
        if (next == null) break;
        _sent.add(next);
        final v = _list[next];
        final lp = widget.kind == GalleryKind.vinyl;
        final r = await Future.wait<String?>([
          _dataUrl(v.coverUrl, max: 360),
          Future.value(null),
          lp ? _dataUrl(backCoverOf(v), max: 256) : Future.value(null),
        ]);
        final cover = r[0], label = r[1], back = r[2];
        if (!mounted || gen != _gen) return;
        final small = widget.kind == GalleryKind.vinyl && v.single;
        await _wc.runJavaScript('G.setTex($next, ${jsonEncode(cover)}, ${jsonEncode(label)}, ${jsonEncode(back)}, $small)');
      }
    } finally {
      _loading = false;
    }
  }

  /// Portada lista para el visor: se lee la miniatura JPEG ya guardada en disco (sin red ni recodificar).
  Future<String?> _dataUrl(String? url, {int max = 512}) async {
    if (url == null || url.isEmpty) return null;
    try {
      File? f;
      if (url.startsWith('file:')) {
        f = File(Uri.parse(url).toFilePath());
      } else {
        f = await ThumbCache.get(url);
      }
      if (f != null && await f.exists()) {
        final b = await f.readAsBytes();
        final head = b.length > 4 ? b[0] : 0;
        final mime = head == 0x89 ? 'png' : 'jpeg';
        return 'data:image/$mime;base64,${base64Encode(b)}';
      }
      final bytes = await fetchBytes(url);
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: max);
      final img = (await codec.getNextFrame()).image;
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (bd == null) return null;
      return 'data:image/png;base64,${base64Encode(bd.buffer.asUint8List())}';
    } catch (_) {
      return null;
    }
  }

  void _open(Vinyl v) {
    final m = widget.mode ?? switch (widget.kind) { GalleryKind.cd => PlayMode.cd, GalleryKind.cassette => PlayMode.cassette, GalleryKind.vinyl => PlayMode.disc };
    ViewMode.current = m;
    openStage(context, widget.store, v).then((_) => ViewMode.current = m);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      GalleryMode.set3d(_k, false);
      return CdGalleryScreen(store: widget.store, cajon: widget.cajon, title: widget.title, kind: widget.kind, mode: widget.mode);
    }
    final cajones = [
      for (final c in Cajon.all)
        if (widget.store.items.any(c.matches)) c,
    ];
    final cur = (_front >= 0 && _front < _list.length) ? _list[_front] : null;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C0D),
      appBar: AppBar(
        title: Text(switch (widget.kind) { GalleryKind.cd => 'Bibliotecas · CDs', GalleryKind.cassette => 'Bibliotecas · cassettes', GalleryKind.vinyl => 'Bibliotecas · discos' }),
        actions: [
          if (widget.only == null)
            PopupMenuButton<bool>(
              icon: const Icon(Icons.menu),
              onSelected: (to3d) async {
                if (to3d) return;
                await GalleryMode.set3d(_k, false);
                if (!context.mounted) return;
                Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => CdGalleryScreen(store: widget.store, cajon: _cajon, title: widget.title, kind: widget.kind, mode: widget.mode)));
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: false, child: Text('Galería normal')),
                PopupMenuItem(value: true, child: Text('✓ Galería 3D')),
              ],
            ),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.store,
        builder: (context, _) {
          final fresh = _items();
          if (fresh.length != _list.length) {
            _list = fresh;
            WidgetsBinding.instance.addPostFrameCallback((_) => _init());
          }
          return Container(
            decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF15171A), Color(0xFF0B0C0D)])),
            child: Column(children: [
              if (widget.only == null) SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    for (final c in cajones)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(c.name),
                          selected: c.key == _cajon.key,
                          onSelected: (_) {
                            setState(() {
                              _cajon = c;
                              _list = _items();
                            });
                            _init();
                          },
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _list.isEmpty
                    ? const Center(child: Text('Sin discos aquí', style: TextStyle(color: Colors.white70)))
                    : WebViewWidget(controller: _wc),
              ),
              if (cur != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Color(0xFFEFE6D0))),
                    Text('${cur.artist}${cur.yearLabel.isNotEmpty ? ' · ${cur.yearLabel}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: Color(0xFFBDB39A))),
                    const SizedBox(height: 6),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text('${_front + 1} / ${_list.length}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                      const SizedBox(width: 16),
                      FilledButton.icon(onPressed: () => _open(cur), icon: const Icon(Icons.play_arrow_rounded), label: const Text('Reproducir')),
                    ]),
                  ]),
                ),
            ]),
          );
        },
      ),
    );
  }
}
