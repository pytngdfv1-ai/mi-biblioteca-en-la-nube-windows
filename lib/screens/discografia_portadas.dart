import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/agent_index.dart';
import '../models/vinyl.dart';
import '../widgets/cassette_3d.dart' show backCoverOf;
import '../widgets/cover_art.dart';

/// Portada de un disco de la discografía que no está como álbum en la biblioteca (temas sueltos):
/// se busca una vez en iTunes y se recuerda en el equipo.
class DiscoCover {
  static final Map<String, Future<String?>> _mem = {};

  static Future<String?> lookup(String artist, String title) =>
      _mem.putIfAbsent('${AgentIndex.fold(artist)}|${AgentIndex.fold(title)}', () => _buscar(artist, title));

  static Future<String?> _buscar(String artist, String title) async {
    final key = 'dcov_${AgentIndex.fold(artist)}_${AgentIndex.fold(title)}';
    SharedPreferences? p;
    try {
      p = await SharedPreferences.getInstance();
      final c = p.getString(key);
      if (c != null) return c.isEmpty ? null : c;
    } catch (_) {}
    try {
      final r = await http
          .get(Uri.https('itunes.apple.com', '/search', {'term': '$artist $title', 'entity': 'album', 'limit': '8'}))
          .timeout(const Duration(seconds: 12));
      if (r.statusCode != 200) return null; // no se guarda: se reintenta otro día
      final ft = AgentIndex.fold(title), fa = AgentIndex.fold(artist);
      String? hallado;
      for (final e in (jsonDecode(r.body)['results'] as List? ?? const []).whereType<Map>()) {
        final n = AgentIndex.fold('${e['collectionName'] ?? ''}');
        final a = AgentIndex.fold('${e['artistName'] ?? ''}');
        final okArt = a.isNotEmpty && fa.isNotEmpty && (a.contains(fa) || fa.contains(a));
        final okAlb = n.isNotEmpty && ft.isNotEmpty && (n == ft || n.startsWith(ft) || ft.startsWith(n));
        if (okArt && okAlb && e['artworkUrl100'] != null) {
          hallado = '${e['artworkUrl100']}'.replaceAll('100x100bb', '600x600bb');
          break;
        }
      }
      try {
        await p?.setString(key, hallado ?? '');
      } catch (_) {}
      return hallado;
    } catch (_) {
      return null;
    }
  }
}

/// Un disco de la discografía que tienes (completo = 2, parcial = 1).
class DiscoItem {
  DiscoItem({required this.artista, required this.titulo, required this.anio, required this.estado, required this.tienes, required this.total, this.vinyl});
  final String artista;
  final String titulo;
  final String anio;
  final int estado;
  final int tienes;
  final int total;
  final Vinyl? vinyl;

  String? get frontLocal => vinyl?.coverUrl;
  String? get back => (estado == 2 && vinyl != null) ? backCoverOf(vinyl!) : null;
}

/// Miniatura de portada: la de tu biblioteca si el álbum está; si no, la del disco (iTunes).
class DiscoThumb extends StatelessWidget {
  const DiscoThumb({super.key, required this.artista, required this.titulo, this.vinyl, this.cacheWidth = 200, this.fit = BoxFit.cover});
  final String artista;
  final String titulo;
  final Vinyl? vinyl;
  final int cacheWidth;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    const vacio = ColoredBox(color: Color(0xFF26262D), child: Center(child: Icon(Icons.album, color: Colors.white24)));
    final u = vinyl?.coverUrl;
    if (u != null && u.isNotEmpty) return buildCoverImage(u, cacheWidth: cacheWidth, fit: fit, fallback: vacio);
    return FutureBuilder<String?>(
      future: DiscoCover.lookup(artista, titulo),
      builder: (_, s) => s.data == null
          ? vacio
          : Image.network(s.data!, fit: fit, cacheWidth: cacheWidth, errorBuilder: (_, __, ___) => vacio),
    );
  }
}

/// Cuadrícula de portadas de los discos que tienes. Pellizca con dos dedos para cambiar el tamaño.
class DiscoPortadasScreen extends StatefulWidget {
  const DiscoPortadasScreen({super.key, required this.items});
  final List<DiscoItem> items;

  @override
  State<DiscoPortadasScreen> createState() => _DiscoPortadasState();
}

class _DiscoPortadasState extends State<DiscoPortadasScreen> {
  int _cols = 3;
  int _c0 = 3;
  double? _d0;
  final Map<int, Offset> _pts = {};

  double _dist() {
    final v = _pts.values.take(2).toList();
    return (v[0] - v[1]).distance;
  }

  void _quita(PointerEvent e) {
    _pts.remove(e.pointer);
    _d0 = null;
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.items;
    return Scaffold(
      appBar: AppBar(title: Text('Portadas · ${it.length} discos')),
      body: it.isEmpty
          ? const Center(child: Text('Todavía no tienes discos de estas discografías.'))
          : Listener(
              onPointerDown: (e) {
                _pts[e.pointer] = e.position;
                if (_pts.length == 2) {
                  _d0 = _dist();
                  _c0 = _cols;
                }
              },
              onPointerMove: (e) {
                if (!_pts.containsKey(e.pointer)) return;
                _pts[e.pointer] = e.position;
                final d0 = _d0;
                if (_pts.length >= 2 && d0 != null && d0 > 0) {
                  final c = (_c0 / (_dist() / d0)).round().clamp(1, 6);
                  if (c != _cols) setState(() => _cols = c);
                }
              },
              onPointerUp: _quita,
              onPointerCancel: _quita,
              child: GridView.builder(
                padding: const EdgeInsets.all(8),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: _cols,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: _cols >= 4 ? 1 : 0.82,
                ),
                itemCount: it.length,
                itemBuilder: (_, i) => _tile(it[i]),
              ),
            ),
    );
  }

  Widget _tile(DiscoItem d) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _Visor(d: d))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            ClipRRect(borderRadius: BorderRadius.circular(6), child: DiscoThumb(artista: d.artista, titulo: d.titulo, vinyl: d.vinyl, cacheWidth: 400)),
            if (d.estado == 1)
              Positioned(
                right: 4,
                top: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(10)),
                  child: Text('${d.tienes}/${d.total}', style: const TextStyle(fontSize: 10, color: Color(0xFFFFD54F))),
                ),
              ),
          ]),
        ),
        if (_cols <= 3)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${d.titulo}\n${d.artista}${d.anio.isEmpty ? '' : ' · ${d.anio}'}',
                maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
          ),
      ]),
    );
  }
}

/// Portada (y contraportada si el álbum está completo) en grande, con zoom por pellizco.
class _Visor extends StatelessWidget {
  const _Visor({required this.d});
  final DiscoItem d;

  Widget _img(String? local, {required bool front}) {
    Widget zoom(Widget child) => InteractiveViewer(minScale: 1, maxScale: 6, child: Center(child: child));
    if (local != null && local.isNotEmpty) {
      return zoom(buildCoverImage(local, cacheWidth: 1600, fit: BoxFit.contain, fallback: const Icon(Icons.broken_image, color: Colors.white24)));
    }
    return FutureBuilder<String?>(
      future: DiscoCover.lookup(d.artista, d.titulo),
      builder: (_, s) => s.data == null
          ? const Center(child: Icon(Icons.album, size: 64, color: Colors.white24))
          : zoom(Image.network(s.data!, fit: BoxFit.contain)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final back = d.back;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text('${d.titulo} · ${d.artista}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
      ),
      body: PageView(children: [
        _img(d.frontLocal, front: true),
        if (back != null) _img(back, front: false),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(back != null ? 'Portada · desliza para ver la contraportada · pellizca para ampliar' : 'Pellizca para ampliar',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Colors.white54)),
        ),
      ),
    );
  }
}
