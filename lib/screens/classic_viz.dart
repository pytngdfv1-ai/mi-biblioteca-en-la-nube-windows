import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../data/fetch_bytes.dart';
import '../data/levels.dart';

/// Estilos del visualizador sobre la portada.
enum VizStyle { reveal, glass, glassColor, glassCover, negative, ascii }

const vizNames = <VizStyle, String>{
  VizStyle.reveal: 'Portada descubierta (el espectro abre la portada)',
  VizStyle.glass: 'Barras transparentes (colores clásicos)',
  VizStyle.glassColor: 'Barras transparentes (un color a elección)',
  VizStyle.glassCover: 'Barras transparentes (colores de la portada)',
  VizStyle.negative: 'Portada de fondo y barras en negativo',
  VizStyle.ascii: 'Arte de texto con ondas al tocar',
};

const vizColors = <Color>[Color(0xFF4DD6FF), Color(0xFF4DFFA0), Color(0xFFFF4DA6), Color(0xFFFFD24D), Color(0xFFB388FF), Color(0xFFFFFFFF)];

/// Portada ya decodificada: imagen para dibujar, cuadrícula de píxeles (para el arte de texto) y paleta.
class CoverData {
  CoverData(this.image, this.grid, this.gw, this.palette);
  final ui.Image image;
  final Uint8List grid;
  final int gw;
  final List<Color> palette;
}

class CoverLoader {
  static final Map<String, CoverData> _cache = {};

  static Future<CoverData> load(String? url) async {
    final key = url ?? '_';
    final hit = _cache[key];
    if (hit != null) return hit;
    ui.Image? img;
    Uint8List? grid;
    var gw = 64;
    try {
      if (url != null) {
        final bytes = await fetchBytes(url);
        final c1 = await ui.instantiateImageCodec(bytes, targetWidth: 512);
        img = (await c1.getNextFrame()).image;
        final c2 = await ui.instantiateImageCodec(bytes, targetWidth: gw, targetHeight: gw);
        final small = (await c2.getNextFrame()).image;
        final d = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
        small.dispose();
        grid = d?.buffer.asUint8List();
      }
    } catch (_) {}
    if (img == null || grid == null || grid.length < gw * gw * 4) {
      // Portada sintética cuando el disco no tiene portada.
      final rec = ui.PictureRecorder();
      final cv = Canvas(rec);
      const sz = 256.0;
      cv.drawRect(
        const Rect.fromLTWH(0, 0, sz, sz),
        Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(sz, sz), const [Color(0xFF1B2A5A), Color(0xFF6A2D6E), Color(0xFFF2863A)], const [0, .5, 1]),
      );
      cv.drawCircle(const Offset(170, 80), 44, Paint()..color = const Color(0xFFFFD27A));
      img = await rec.endRecording().toImage(256, 256);
      final d = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      grid = d!.buffer.asUint8List();
      gw = 256;
    }
    final out = CoverData(img, grid, gw, _palette(grid, gw));
    _cache[key] = out;
    return out;
  }

  /// Hasta 5 colores vivos y distintos de la portada (por sectores de tono).
  static List<Color> _palette(Uint8List g, int gw) {
    final sum = List<List<double>>.generate(12, (_) => [0, 0, 0, 0]);
    for (var i = 0; i + 3 < gw * gw * 4; i += 68) {
      if (i + 3 >= g.length) break;
      final c = HSVColor.fromColor(Color.fromARGB(255, g[i], g[i + 1], g[i + 2]));
      if (c.saturation < .22 || c.value < .2) continue;
      final b = (c.hue / 30).floor().clamp(0, 11);
      final w = c.saturation * c.value;
      sum[b][0] += g[i] * w;
      sum[b][1] += g[i + 1] * w;
      sum[b][2] += g[i + 2] * w;
      sum[b][3] += w;
    }
    final idx = List<int>.generate(12, (i) => i)..sort((a, b) => sum[b][3].compareTo(sum[a][3]));
    final out = <Color>[];
    for (final i in idx.take(5)) {
      if (sum[i][3] <= 0) continue;
      final c = Color.fromARGB(255, (sum[i][0] / sum[i][3]).round(), (sum[i][1] / sum[i][3]).round(), (sum[i][2] / sum[i][3]).round());
      final h = HSVColor.fromColor(c);
      out.add(h.withSaturation(math.max(h.saturation, .55)).withValue(math.max(h.value, .85)).toColor());
    }
    return out.isEmpty ? vizColors.take(4).toList() : out;
  }
}

class _Ripple {
  _Ripple(this.x, this.y, this.t0, this.amp);
  final double x, y, t0, amp;
}

/// Visualizador: dibuja el espectro real sobre la portada con distintos estilos.
/// En «arte de texto» reacciona al dedo con ondas, como una gota en el agua.
class ClassicViz extends StatefulWidget {
  const ClassicViz({super.key, required this.coverUrl, required this.style, required this.color, required this.ghost, required this.n, required this.playing});
  final String? coverUrl;
  final VizStyle style;
  final Color color;
  final bool ghost;
  final int n; // columnas del arte de texto (32 / 44 / 64)
  final bool playing;

  @override
  State<ClassicViz> createState() => _ClassicVizState();
}

class _ClassicVizState extends State<ClassicViz> with SingleTickerProviderStateMixin {
  late final Ticker _tk;
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);
  final List<_Ripple> _rp = [];
  CoverData? _cover;
  double _t = 0;
  double _lastDrag = 0;
  double _lastAuto = 0;
  Size _size = Size.zero;
  final _rnd = math.Random();

  @override
  void initState() {
    super.initState();
    _load();
    _tk = createTicker((d) {
      _t = d.inMicroseconds / 1e6;
      _rp.removeWhere((r) => _t - r.t0 > 2.8);
      if (widget.style == VizStyle.ascii && widget.playing && Levels.liveFft && _t - _lastAuto > .45) {
        final b = Levels.bands.value;
        if (b.length >= 6) {
          final bass = (b[0] + b[1] + b[2] + b[3]) / 4;
          if (bass > .62) {
            _lastAuto = _t;
            _rp.add(_Ripple(.1 + .8 * _rnd.nextDouble(), .1 + .8 * _rnd.nextDouble(), _t, .55));
          }
        }
      }
      _tick.value++;
    })..start();
  }

  @override
  void didUpdateWidget(covariant ClassicViz old) {
    super.didUpdateWidget(old);
    if (old.coverUrl != widget.coverUrl) _load();
  }

  Future<void> _load() async {
    final c = await CoverLoader.load(widget.coverUrl);
    if (mounted) setState(() => _cover = c);
  }

  @override
  void dispose() {
    _tk.dispose();
    _tick.dispose();
    super.dispose();
  }

  void _touch(Offset p, double amp) {
    if (_size.width <= 0 || _size.height <= 0) return;
    _rp.add(_Ripple((p.dx / _size.width).clamp(0.0, 1.0), (p.dy / _size.height).clamp(0.0, 1.0), _t, amp));
    if (_rp.length > 14) _rp.removeAt(0);
  }

  @override
  Widget build(BuildContext context) {
    final cover = _cover;
    if (cover == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    return LayoutBuilder(builder: (context, c) {
      _size = Size(c.maxWidth, c.maxHeight);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _touch(d.localPosition, 1),
        onPanDown: (d) => _touch(d.localPosition, 1),
        onPanUpdate: (d) {
          if (_t - _lastDrag > .06) {
            _lastDrag = _t;
            _touch(d.localPosition, .5);
          }
        },
        child: CustomPaint(
          size: Size.infinite,
          painter: _VizPainter(
            repaint: _tick,
            cover: cover,
            style: widget.style,
            color: widget.color,
            ghost: widget.ghost,
            n: widget.n,
            playing: widget.playing,
            ripples: _rp,
            now: () => _t,
          ),
        ),
      );
    });
  }
}

const _ramp = ' .:-=+*#%@';
const _invert = ColorFilter.matrix(<double>[-1, 0, 0, 0, 255, 0, -1, 0, 0, 255, 0, 0, -1, 0, 255, 0, 0, 0, 1, 0]);

class _VizPainter extends CustomPainter {
  _VizPainter({required Listenable repaint, required this.cover, required this.style, required this.color, required this.ghost, required this.n, required this.playing, required this.ripples, required this.now})
      : super(repaint: repaint);
  final CoverData cover;
  final VizStyle style;
  final Color color;
  final bool ghost;
  final int n;
  final bool playing;
  final List<_Ripple> ripples;
  final double Function() now;

  static final Map<int, ui.Paragraph> _glyphs = {};
  static double _glyphFs = 0;

  List<double> _bands(double t) {
    if (playing && Levels.liveFft && Levels.bands.value.isNotEmpty) return Levels.bands.value;
    final lv = playing ? (Levels.live ? Levels.level.value : .55) : 0.0;
    return [for (var i = 0; i < 32; i++) lv <= 0 ? .03 : (.15 + .85 * (math.sin(t * 5 + i * .9).abs() * .6 + math.sin(t * 3.1 + i * .37).abs() * .4)) * (.3 + .7 * lv)];
  }

  void _img(Canvas c, Rect dst, double a, {ColorFilter? filter}) {
    final im = cover.image;
    final iw = im.width.toDouble(), ih = im.height.toDouble();
    final da = dst.width / dst.height, ia = iw / ih;
    final Rect src;
    if (ia > da) {
      final w = ih * da;
      src = Rect.fromLTWH((iw - w) / 2, 0, w, ih);
    } else {
      final h = iw / da;
      src = Rect.fromLTWH(0, (ih - h) / 2, iw, h);
    }
    final p = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(255, 255, 255, a);
    if (filter != null) p.colorFilter = filter;
    c.drawImageRect(im, src, dst, p);
  }

  Rect _bar(Size s, List<double> bd, int i) {
    final w = s.width / bd.length;
    final h = (bd[i].clamp(0.02, 1.0)) * s.height;
    return Rect.fromLTWH(i * w + 1, s.height - h, w - 2, h);
  }

  @override
  void paint(Canvas c, Size s) {
    final t = now();
    final bd = _bands(t);
    final full = Offset.zero & s;
    c.save();
    c.clipRect(full);
    switch (style) {
      case VizStyle.reveal:
        c.drawRect(full, Paint()..color = const Color(0xFF04060A));
        if (ghost) _img(c, full, .10);
        for (var i = 0; i < bd.length; i++) {
          final r = _bar(s, bd, i);
          c.save();
          c.clipRect(r);
          _img(c, full, 1);
          c.restore();
          c.drawRect(Rect.fromLTWH(r.left, r.top - 4, r.width, 2.5), Paint()..color = Colors.white70);
        }
      case VizStyle.negative:
        _img(c, full, 1);
        for (var i = 0; i < bd.length; i++) {
          final r = _bar(s, bd, i);
          c.save();
          c.clipRect(r);
          _img(c, full, 1, filter: _invert);
          c.restore();
          c.drawRect(r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white54);
        }
      case VizStyle.glass || VizStyle.glassColor || VizStyle.glassCover:
        _img(c, full, 1);
        c.drawRect(full, Paint()..color = const Color(0x66000000));
        for (var i = 0; i < bd.length; i++) {
          final r = _bar(s, bd, i);
          final v = bd[i];
          final Color base = switch (style) {
            VizStyle.glassColor => color,
            VizStyle.glassCover => cover.palette[(i * cover.palette.length ~/ bd.length).clamp(0, cover.palette.length - 1)],
            _ => v > .78 ? const Color(0xFFFF4D4D) : (v > .55 ? const Color(0xFFFFD24D) : const Color(0xFF4DFFA0)),
          };
          c.drawRRect(
            RRect.fromRectAndRadius(r, const Radius.circular(2)),
            Paint()..shader = ui.Gradient.linear(r.bottomCenter, r.topCenter, [base.withOpacity(.18), base.withOpacity(.6)]),
          );
          c.drawRect(Rect.fromLTWH(r.left, r.top, r.width, 2), Paint()..color = base.withOpacity(.95));
        }
      case VizStyle.ascii:
        c.drawRect(full, Paint()..color = const Color(0xFF02040A));
        _ascii(c, s, bd, t);
    }
    c.restore();
  }

  ui.Paragraph _glyph(int ch, int col, int lvl, double fs) {
    if (_glyphFs != fs) {
      _glyphs.clear();
      _glyphFs = fs;
    }
    final key = ch | (lvl << 4) | (col << 8);
    final hit = _glyphs[key];
    if (hit != null) return hit;
    const mult = [0.0, .26, .62, 1.0, 1.35];
    final m = mult[lvl];
    final r = (((col >> 8) & 15) * 17 * m).clamp(0, 255).round();
    final g = (((col >> 4) & 15) * 17 * m).clamp(0, 255).round();
    final b = ((col & 15) * 17 * m).clamp(0, 255).round();
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'monospace', fontSize: fs, height: 1.0, maxLines: 1))
      ..pushStyle(ui.TextStyle(color: Color.fromARGB(255, r, g, b), fontFamily: 'monospace', fontSize: fs, height: 1.0))
      ..addText(_ramp[ch]);
    final p = pb.build()..layout(ui.ParagraphConstraints(width: fs * 2));
    _glyphs[key] = p;
    return p;
  }

  void _ascii(Canvas c, Size s, List<double> bd, double t) {
    final cw = s.width / n, chh = s.height / n;
    final fs = chh * 1.05;
    final gw = cover.gw;
    final g = cover.grid;
    final live = ripples.where((r) => t - r.t0 < 2.8).toList();
    for (var j = 0; j < n; j++) {
      final gy = (j * gw / n).floor();
      for (var i = 0; i < n; i++) {
        final gx = (i * gw / n).floor();
        final k = (gy * gw + gx) * 4;
        final r = g[k], gg = g[k + 1], b = g[k + 2];
        final lum = (.3 * r + .59 * gg + .11 * b) / 255;
        final ci = (lum * 9.99).floor().clamp(0, 9);
        var lvl = ((1 - (j + .5) / n) <= bd[(i * bd.length ~/ n).clamp(0, bd.length - 1)]) ? 3 : 1;
        var dx = 0.0, dy = 0.0;
        if (live.isNotEmpty) {
          final cx = (i + .5) * cw, cy = (j + .5) * chh;
          for (final rp in live) {
            final age = t - rp.t0;
            final ox = cx - rp.x * s.width, oy = cy - rp.y * s.height;
            final d = math.sqrt(ox * ox + oy * oy) + .001;
            final w = d - age * s.width * .55;
            if (w.abs() < 46) {
              final amp = rp.amp * math.exp(-age * 1.3) * (1 - w.abs() / 46);
              final ph = math.sin(w * .22) * amp;
              dx += ox / d * ph * cw * 1.4;
              dy += oy / d * ph * chh * 1.4;
              if (amp > .22) lvl = 4;
            }
          }
        }
        if (ci == 0) continue;
        final col = ((r >> 4) << 8) | ((gg >> 4) << 4) | (b >> 4);
        c.drawParagraph(_glyph(ci, col, lvl, fs), Offset(i * cw + (cw - fs * .6) / 2 + dx, j * chh + dy));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _VizPainter o) => true;
}

/// Visualizador a pantalla completa (toca para dejar caer gotas; botón para volver).
class ClassicVizFull extends StatelessWidget {
  const ClassicVizFull({super.key, required this.coverUrl, required this.style, required this.color, required this.ghost, required this.n, required this.playing});
  final String? coverUrl;
  final VizStyle style;
  final Color color;
  final bool ghost;
  final int n;
  final bool playing;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          Positioned.fill(child: ClassicViz(coverUrl: coverUrl, style: style, color: color, ghost: ghost, n: n, playing: playing)),
          SafeArea(child: Padding(padding: const EdgeInsets.all(8), child: IconButton(style: IconButton.styleFrom(backgroundColor: Colors.black45), icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()))),
        ]),
      );
}
