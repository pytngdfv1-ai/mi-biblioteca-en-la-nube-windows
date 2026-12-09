import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/services.dart';

import '../data/cajon.dart';
import '../data/cover_color.dart';
import '../data/play_mode.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../data/thumb_cache.dart';
import '../widgets/cover_art.dart';
import 'library_actions.dart';
import 'stage_screen.dart' show DetailSheet;

/// Galería de cajas de CD como en una bandeja de tienda: las cajas están paradas en fila hacia el fondo, vistas desde
/// arriba. La del frente muestra su portada; detrás solo asoma el borde superior de las siguientes, cada vez más
/// pequeño y lejano. Al deslizar el dedo, la caja del frente se vuelca hacia ti y deja ver la siguiente.
/// Medio de la galería: cada uno con su propia forma de caja.
enum GalleryKind { cd, cassette, vinyl }

class CdGalleryScreen extends StatefulWidget {
  const CdGalleryScreen({super.key, required this.store, required this.cajon, required this.title, this.kind = GalleryKind.cd, this.mode});
  final GalleryKind kind;
  final PlayMode? mode;
  final VinylStore store;
  final Cajon cajon;
  final String title;

  @override
  State<CdGalleryScreen> createState() => _CdGalleryScreenState();
}

class _CdGalleryScreenState extends State<CdGalleryScreen> with SingleTickerProviderStateMixin {
  late Cajon _cajon = widget.cajon;
  late final AnimationController _ac = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  double _pos = 0; // índice (fraccionario) de la caja del frente
  double _from = 0, _to = 0;
  int _lastTick = 0;
  double _zoom = 1, _zoom0 = 1; // pellizco: pocas cajas grandes <-> muchas pequeñas

  @override
  void initState() {
    super.initState();
    _ac.addListener(() {
      final t = Curves.easeOutCubic.transform(_ac.value);
      setState(() => _pos = _from + (_to - _from) * t);
    });
  }

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  List<Vinyl> _items() => widget.store.items.where(_cajon.matches).where((v) => !v.isDivider).toList()
    ..sort((a, b) {
      final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

  void _goTo(double target, int n) {
    _from = _pos;
    _to = target.clamp(0, math.max(0, n - 1)).toDouble();
    _ac
      ..stop()
      ..value = 0
      ..forward();
  }

  void _drag(double dy, int n) {
    _ac.stop();
    setState(() => _pos = (_pos + dy / (170 * _zoom)).clamp(0, math.max(0, n - 1)).toDouble());
    final t = _pos.floor();
    if (t != _lastTick) {
      _lastTick = t;
      Haptic.selectionClick();
    }
  }

  void _end(double vy, int n) {
    final v = vy / 1100; // cajas extra por la velocidad del gesto
    _goTo((_pos + v).roundToDouble(), n);
  }

  final Set<String> _warmed = {};
  void _warm(List<Vinyl> list) {
    final c = _pos.round();
    for (var i = math.max(0, c - 2); i < math.min(list.length, c + 14); i++) {
      final u = list[i].coverUrl ?? '';
      if (u.isNotEmpty && !u.startsWith('file:') && _warmed.add(u)) ThumbCache.get(u);
    }
  }

  void _details(Vinyl v) {
    Haptic.mediumImpact();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15171A),
      builder: (_) => DetailSheet(store: widget.store, vinyl: v),
    );
  }

  void _bigCover(Vinyl v) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (c) => GestureDetector(
        onTap: () => Navigator.of(c).pop(),
        child: Center(
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: AspectRatio(aspectRatio: 1, child: CoverArt(vinyl: v, radius: 0)),
          ),
        ),
      ),
    );
  }

  void _open(Vinyl v) {
    final m = widget.mode ?? switch (widget.kind) { GalleryKind.cd => PlayMode.cd, GalleryKind.cassette => PlayMode.cassette, GalleryKind.vinyl => PlayMode.disc };
    ViewMode.current = m;
    openStage(context, widget.store, v).then((_) => ViewMode.current = m);
  }

  @override
  Widget build(BuildContext context) {
    final cajones = [
      for (final c in Cajon.all)
        if (widget.store.items.any(c.matches)) c,
    ];
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C0D),
      appBar: AppBar(
        title: Text(switch (widget.kind) { GalleryKind.cd => 'Bibliotecas · CDs', GalleryKind.cassette => 'Bibliotecas · cassettes', GalleryKind.vinyl => 'Bibliotecas · discos' }),
      ),
      body: AnimatedBuilder(
        animation: widget.store,
        builder: (context, _) {
          final list = _items();
          _warm(list);
          return Container(
            decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF15171A), Color(0xFF0B0C0D)])),
            child: Column(children: [
              SizedBox(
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
                          onSelected: (_) => setState(() {
                            _cajon = c;
                            _pos = 0;
                            _to = 0;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? const Center(child: Text('Sin discos aquí', style: TextStyle(color: Colors.white70)))
                    : _Crate(
                        kind: widget.kind,
                        list: list,
                        pos: _pos.clamp(0, list.length - 1).toDouble(),
                        zoom: _zoom,
                        onZoomStart: () => _zoom0 = _zoom,
                        onZoom: (sc) => setState(() => _zoom = (_zoom0 * sc).clamp(.55, 1.15)),
                        onDrag: (dy) => _drag(dy, list.length),
                        onEnd: (vy) => _end(vy, list.length),
                        onOpen: _open,
                        onLong: _details,
                        onDouble: _bigCover,
                      ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// alto / ancho de cada medio: caja de CD, cassette de frente y funda de vinilo (cuadrada).
double galleryRatio(GalleryKind k) => _ratioOf(k);
Widget galleryCase(GalleryKind k, Vinyl v, double w) => _Case(kind: k, v: v, w: w);

double _ratioOf(GalleryKind k) => switch (k) { GalleryKind.cd => .855, GalleryKind.cassette => 1.54, GalleryKind.vinyl => 1.0 };

/// Los vinilos pequeños (7 pulgadas) y los sueltos salen más angostos que los LP.
double _widthF(GalleryKind k, Vinyl v) => k == GalleryKind.vinyl && v.single ? .62 : 1.0;

class _Crate extends StatelessWidget {
  const _Crate({
    required this.kind,
    required this.list,
    required this.pos,
    required this.zoom,
    required this.onZoomStart,
    required this.onZoom,
    required this.onDrag,
    required this.onEnd,
    required this.onOpen,
    required this.onLong,
    required this.onDouble,
  });
  final GalleryKind kind;
  final List<Vinyl> list;
  final double pos;
  final double zoom;
  final VoidCallback onZoomStart;
  final void Function(double) onZoom;
  final void Function(double) onDrag;
  final void Function(double) onEnd;
  final void Function(Vinyl) onOpen;
  final void Function(Vinyl) onLong;
  final void Function(Vinyl) onDouble;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final ah = c.maxHeight - 62; // zona de cajas; debajo va una línea de texto
      final w = math.min(c.maxWidth - 112, (ah - 60) / _ratioOf(kind) * .86).clamp(160.0, 380.0) * zoom;
      final visibles = (8 / zoom).clamp(6, 15).round();
      final frontTop = ah - w * _ratioOf(kind) - 12;
      final cx = c.maxWidth / 2;
      final f = pos.floor();
      final frac = pos - f;
      final cards = <Widget>[];
      // De atrás hacia adelante: así las cercanas tapan a las lejanas.
      for (var i = math.min(list.length - 1, f + visibles); i >= math.max(0, f - 1); i--) {
        final d = i - pos; // >0 detrás, <0 ya volcada
        cards.add(_caso(list[i], d, w * _widthF(kind, list[i]), frontTop, cx, zoom));
      }
      final cur = list[(pos.round()).clamp(0, list.length - 1)];
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onScaleStart: (_) => onZoomStart(),
        onScaleUpdate: (d) {
          if (d.pointerCount >= 2) {
            onZoom(d.scale);
          } else {
            onDrag(d.focalPointDelta.dy);
          }
        },
        onScaleEnd: (d) => onEnd(d.pointerCount == 0 ? d.velocity.pixelsPerSecond.dy : 0),
        onTap: () => onOpen(cur),
        onDoubleTap: () => onDouble(cur),
        onLongPress: () => onLong(cur),
        child: Stack(clipBehavior: Clip.hardEdge, children: [
          Positioned(left: 0, right: 0, top: 0, height: ah, child: ClipRect(child: Stack(clipBehavior: Clip.none, children: cards))),
          // Carteles verticales a los lados: grupo a la izquierda, disco a la derecha. No tapan ninguna caja.
          Positioned(left: 8, top: ah * .06, width: 34, height: ah * .88, child: _Plaque(text: cur.artist, turns: 3)),
          Positioned(right: 8, top: ah * .06, width: 34, height: ah * .88, child: _Plaque(text: cur.title, turns: 1)),
          Positioned(
            left: 16,
            right: 16,
            bottom: 8,
            child: Text(
              '${pos.round() + 1} / ${list.length}${cur.yearLabel.isEmpty ? '' : ' · ${cur.yearLabel}'}  ·  toca: reproducir  ·  mantén: detalles',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Color(0xFF8E8672)),
            ),
          ),
          if (frac < 0) const SizedBox.shrink(),
        ]),
      );
    });
  }

  Widget _caso(Vinyl v, double d, double w, double frontTop0, double cx, double zoom) {
    // Las piezas más bajas (7 pulgadas o cassette) se apoyan en la misma base que las grandes.
    final frontTop = frontTop0 + _ratioOf(kind) * (w / _widthF(kind, v) - w);
    if (d < 0) {
      // Caja volcada hacia el espectador: se inclina sobre su base, baja, crece y se desvanece.
      final t = (-d).clamp(0.0, 1.0);
      return Positioned(
        left: cx - w / 2,
        top: frontTop + t * w * _ratioOf(kind) * .5,
        width: w,
        height: w * _ratioOf(kind),
        child: Transform(
          alignment: Alignment.bottomCenter,
          transform: Matrix4.identity()..setEntry(3, 2, .0007)..rotateX(t * 1.15)..scale(1 + t * .03),
          child: _Case(kind: kind, v: v, w: w),
        ),
      );
    }
    // Detrás: más lejos = más arriba y más pequeña; de las lejanas solo asoma el borde superior.
    final s = math.pow(.935, d).toDouble();
    final step = switch (kind) { GalleryKind.vinyl => 18.0, GalleryKind.cd => 30.0, GalleryKind.cassette => 40.0 }; // espesor: LP < CD < cassette
    final top = frontTop - step * zoom * d * (1 - .045 * d);
    final cw = w * s;
    return Positioned(
      left: cx - cw / 2,
      top: top,
      width: cw,
      height: cw * _ratioOf(kind),
      child: Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.identity()..setEntry(3, 2, .0010)..rotateX(-.18),
        child: d < .02 ? _Case(kind: kind, v: v, w: cw) : _Case(kind: kind, v: v, w: cw, dim: (d / 9).clamp(0.0, .75)),
      ),
    );
  }
}

/// Caja de CD de frente, como en la foto: lomo negro estriado a la izquierda, tapa de plástico transparente con
/// borde claro y la portada a la derecha.
class _Case extends StatelessWidget {
  const _Case({required this.kind, required this.v, required this.w, this.dim = 0});
  final GalleryKind kind;
  final Vinyl v;
  final double w;
  final double dim;

  @override
  Widget build(BuildContext context) {
    final th = w * switch (kind) { GalleryKind.vinyl => 0.0, GalleryKind.cd => .05, GalleryKind.cassette => .10 };
    if (th == 0) return _face();
    final plastic = kind == GalleryKind.cassette
        ? const [Color(0xFF7A7D80), Color(0xFF33353A)]
        : const [Color(0xFF3A3D40), Color(0xFF0E0F10)];
    return Stack(clipBehavior: Clip.none, children: [
      // Cara superior del estuche: trapecio pegado al borde de la portada (perspectiva), sin separación.
      Positioned(
        left: 0,
        right: 0,
        top: -th,
        height: th + 1,
        child: CustomPaint(painter: _TopFace(plastic, w * .03)),
      ),
      _face(),
    ]);
  }

  Widget _face() {
    final h = w * _ratioOf(kind);
    if (kind == GalleryKind.cassette) {
      // Caja de cassette: plástico claro, bandas superior e inferior iguales y la portada cuadrada centrada.
      final edge = w * .028;
      final inner = w - edge * 2;
      return RepaintBoundary(
        child: Container(
          width: w,
          height: h,
          padding: EdgeInsets.all(edge),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(w * .012),
            gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x66EDEEEF), Color(0x33B9BCBF), Color(0x55E2E4E5)]),
            boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 10, offset: Offset(0, 4))],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(w * .006),
            child: Stack(fit: StackFit.expand, children: [
              FutureBuilder<List<Color>?>(
                future: CoverColor.edges(v.coverUrl),
                initialData: CoverColor.peekEdges(v.coverUrl),
                builder: (context, snap) {
                  const base = Color(0xFF242527);
                  final top = snap.data?[0] ?? base, bot = snap.data?[1] ?? base;
                  return Column(children: [
                    Expanded(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(top, Colors.black, .12)!, top])), child: const SizedBox.expand())),
                    SizedBox(width: inner, height: inner, child: CoverArt(vinyl: v, radius: 0)),
                    Expanded(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color.lerp(bot, Colors.black, .12)!, bot])), child: const SizedBox.expand())),
                  ]);
                },
              ),
              IgnorePointer(
                child: DecoratedBox(
                  decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x14FFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF)], stops: [0, .5, 1])),
                ),
              ),
              if (dim > 0) ColoredBox(color: Colors.black.withOpacity(dim)),
            ]),
          ),
        ),
      );
    }
    final spine = kind == GalleryKind.cd ? w * .085 : 0.0;
    final lp = kind == GalleryKind.vinyl;
    final pad = lp ? 0.0 : h * .0175;
    return RepaintBoundary(
      child: Container(
        width: w,
        height: h,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(1.5),
          color: lp ? null : const Color(0xFF101112),
          border: lp ? null : Border.all(color: const Color(0xFF3A3C3E)),
          boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 10, offset: Offset(0, 4))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(1),
          child: Stack(fit: StackFit.expand, children: [
            // Lomo negro con estrías.
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: spine,
              child: Column(children: [
                for (var i = 0; i < 16; i++) Expanded(child: ColoredBox(color: i.isEven ? const Color(0xFF0B0C0C) : const Color(0xFF262A2A), child: const SizedBox.expand())),
              ]),
            ),
            // Portada sobre la bandeja oscura.
            Positioned(
              left: spine + pad * .3,
              top: pad,
              bottom: pad,
              right: pad,
              child: ColoredBox(color: const Color(0xFF111214), child: CoverArt(vinyl: v, radius: 0)),
            ),
            // Brillo de la tapa transparente.
            IgnorePointer(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x38FFFFFF), Color(0x00FFFFFF), Color(0x12FFFFFF)], stops: [0, .5, 1]),
                ),
              ),
            ),
            if (dim > 0) ColoredBox(color: Colors.black.withOpacity(dim)),
          ]),
        ),
      ),
    );
  }
}


/// Cara superior de la caja: ancho completo abajo (junto a la portada) y un poco más angosta arriba.
class _TopFace extends CustomPainter {
  _TopFace(this.colors, this.inset);
  final List<Color> colors;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(inset, 0)
      ..lineTo(size.width - inset, 0)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors).createShader(Offset.zero & size),
    );
    canvas.drawLine(Offset(inset, 0.5), Offset(size.width - inset, 0.5), Paint()..color = const Color(0x55FFFFFF)..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_TopFace old) => old.colors != colors || old.inset != inset;
}


/// Cartel vertical con el texto girado (turns 3: se lee de abajo hacia arriba; 1: de arriba hacia abajo).
class _Plaque extends StatelessWidget {
  const _Plaque({required this.text, required this.turns});
  final String text;
  final int turns;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xCC15171A),
          border: Border.all(color: const Color(0x55E8C14A)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: RotatedBox(
          quarterTurns: turns,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFFEFE6D0))),
            ),
          ),
        ),
      ),
    );
  }
}
