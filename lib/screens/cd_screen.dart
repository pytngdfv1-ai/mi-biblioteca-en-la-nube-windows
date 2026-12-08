import '../widgets/app_shell.dart';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../audio/player_service.dart';
import '../models/vinyl.dart';
import '../models/vinyl_extras.dart';
import '../widgets/cover_art.dart';
import 'play_error.dart';

String _fmt(Duration d) {
  final m = d.inMinutes, s = d.inSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Reproductor de CD: el disco lleva la portada a toda su superficie y gira (con inercia al pausar), con rayas
/// radiales estroboscópicas sutiles y reflejos fijos de arcoíris. Pantalla LCD con número de tema y tiempos.
class CdScreen extends StatefulWidget {
  const CdScreen({super.key, required this.vinyl});
  final Vinyl vinyl;

  @override
  State<CdScreen> createState() => _CdScreenState();
}

class _CdScreenState extends State<CdScreen> with SingleTickerProviderStateMixin {
  final _ps = PlayerService.instance;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _angle = 0;
  double _vel = 0; // rad/s
  static const _maxVel = 2 * math.pi * 2.2; // ≈ 2,2 vueltas por segundo
  bool _shuffle = false;
  bool _repeat = false;
  bool _loaded = false;
  bool _gone = false;

  void _load() {
    if (_loaded) return;
    setState(() => _gone = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _loaded = true);
    });
  }

  void _eject() {
    if (!mounted) return;
    setState(() => _loaded = false);
    Future.delayed(const Duration(milliseconds: 850), () {
      if (mounted && !_loaded) setState(() => _gone = true);
    });
  }

  Vinyl get v => widget.vinyl;
  bool get _playing => _ps.player.playing && _ps.nowPlaying.value?.id == v.id;

  @override
  void initState() {
    super.initState();
    AppShell.hide();
    _ticker = createTicker((t) {
      final dt = (t - _last).inMicroseconds / 1e6;
      _last = t;
      final target = _playing ? _maxVel : 0.0;
      // Acelera en ~0,8 s y frena con inercia en ~1,6 s.
      _vel += (target - _vel) * (1 - math.exp(-dt * (target > _vel ? 3.5 : 1.8)));
      if (_vel < .02 && target == 0) _vel = 0;
      _angle = (_angle + _vel * dt) % (2 * math.pi);
      setState(() {});
    })..start();
    _start();
    // Al abrir, el disco se coloca con zoom (de grande a su lugar).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _start() async {
    try {
      await _ps.start(v);
    } catch (_) {
      if (mounted) showPlayError(context, v);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    AppShell.show();
    super.dispose();
  }

  Future<void> _toggle() async {
    Haptic.selectionClick();
    if (_ps.player.playing) {
      await _ps.player.pause();
    } else {
      await _ps.player.play();
    }
  }

  void _go(int d) {
    Haptic.selectionClick();
    final n = v.tracks.length;
    if (n == 0) return;
    var i = (_ps.player.currentIndex ?? 0) + d;
    if (_shuffle && d > 0) i = math.Random().nextInt(n);
    if (_repeat) i = (i + n) % n;
    _ps.goTrack(i.clamp(0, n - 1));
  }

  Widget _panel(double pw, double ph, String lcd, String tm, double prog) {
    final d = pw * .60;
    final cy = ph * .505;
    return Container(
      width: pw,
      height: ph,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x40FFFFFF), Color(0x0FFFFFFF), Color(0x26FFFFFF)]),
        border: Border.all(color: const Color(0x99FFFFFF), width: 1.2),
        boxShadow: const [BoxShadow(color: Color(0xCC000000), blurRadius: 26, offset: Offset(0, 14))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(children: [
          // Placa negra en L.
          Positioned.fill(child: CustomPaint(painter: _PcbPainter())),
          // Barra de LEDs verdes.
          Positioned(left: pw * .12, top: ph * .185, width: pw * .30, height: 6, child: CustomPaint(painter: _LedBar(_playing ? math.max(.08, prog) : 0))),
          // Pantalla.
          Positioned(left: pw * .24, top: ph * .215, width: pw * .50, height: ph * .062, child: CustomPaint(painter: _Lcd(lcd, tm, _loaded))),
          // Pulsadores POWER / PAIR.
          for (final e in const [['POWER', .205], ['PAIR', .31]])
            Positioned(
              right: pw * .075,
              top: ph * (e[1] as double),
              child: Row(children: [
                RotatedBox(quarterTurns: 3, child: Text(e[0] as String, style: const TextStyle(fontSize: 7, letterSpacing: .8, color: Color(0xFFB9C0C6), fontWeight: FontWeight.w700))),
                const SizedBox(width: 3),
                Container(width: 9, height: 11, decoration: BoxDecoration(color: const Color(0xFF1B1D1F), borderRadius: BorderRadius.circular(2), border: Border.all(color: const Color(0xFF55595D)))),
              ]),
            ),
          // Mecanismo transparente, motor, cables.
          Positioned.fill(child: CustomPaint(painter: _Mech2(cy))),
          Positioned(left: pw * .24, top: ph * .835, width: pw * .52, height: ph * .075, child: CustomPaint(painter: _Battery())),
          // Mecanismo y disco.
          Positioned(
            left: (pw - d) / 2,
            top: cy - d / 2,
            width: d,
            height: d,
            child: GestureDetector(
              onTap: () {
                if (!_loaded) {
                  _load();
                  _ps.player.play();
                }
              },
              child: Stack(alignment: Alignment.center, children: [
                CustomPaint(size: Size.infinite, painter: _Mechanism()),
                IgnorePointer(
                  child: Visibility(
                    visible: !_gone,
                    child: AnimatedScale(
                      scale: _loaded ? 1 : 18,
                      duration: const Duration(milliseconds: 800),
                      curve: _loaded ? Curves.easeOutCubic : Curves.easeInCubic,
                      child: _Disc(vinyl: v, size: d, angle: _angle),
                    ),
                  ),
                ),
              ]),
            ),
          ),
          // Tornillos plateados en las esquinas.
          for (final o in const [[.1, .07], [.9, .07], [.1, .93], [.9, .93]])
            Positioned(
              left: pw * (o[0]) - 7,
              top: ph * (o[1]) - 7,
              child: Container(
                width: 14,
                height: 14,
                decoration: const BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [Color(0xFFF2F4F5), Color(0xFF8E979D)]), boxShadow: [BoxShadow(color: Color(0x88000000), blurRadius: 3, offset: Offset(1, 2))]),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = v.tracks.length;
    final idx = (_ps.player.currentIndex ?? 0).clamp(0, math.max(0, n - 1)).toInt();
    final title = n == 0 ? v.title : v.tracks[idx];
    final pos = _ps.player.position;
    final dur = _ps.player.duration ?? Duration.zero;
    final prog = dur.inMilliseconds > 0 ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    const gold = Color(0xFFE0B94A), cream = Color(0xFFEFE6D0), mute = Color(0xFFBDB39A);
    final secs = pos.inSeconds;
    final lcd = '${idx + 1}'.padLeft(2, '0');
    final tm = '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Reproductor CD', style: TextStyle(fontSize: 15, letterSpacing: 2.5, color: mute)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final ph = math.min((c.maxWidth - 32) * 1.38, c.maxHeight * .66);
          final pw = ph / 1.38;
          return SingleChildScrollView(
            child: Column(children: [
              const SizedBox(height: 6),
              _panel(pw, ph, lcd, tm, prog.toDouble()),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 10, 24, 0),
                child: Text('$title · ${v.artist}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Color(0xFFD9DEE2), fontWeight: FontWeight.w600)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Column(children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(trackHeight: 4, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7), activeTrackColor: gold, inactiveTrackColor: const Color(0xFF2A2D30), thumbColor: cream),
                    child: Slider(
                      value: prog.toDouble(),
                      onChanged: dur.inMilliseconds > 0 ? (x) => _ps.player.seek(Duration(milliseconds: (x * dur.inMilliseconds).round())) : null,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      Text(_fmt(pos), style: const TextStyle(fontSize: 12, color: mute)),
                      Text('-${_fmt(dur - pos < Duration.zero ? Duration.zero : dur - pos)}', style: const TextStyle(fontSize: 12, color: mute)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _RoundBtn(icon: Icons.skip_previous_rounded, label: 'Tema anterior', size: 56, onTap: () => _go(-1)),
                const SizedBox(width: 26),
                Semantics(
                  button: true,
                  label: _playing ? 'Pausa' : 'Reproducir',
                  child: GestureDetector(
                    onTap: () {
                      if (!_loaded) _load();
                      _toggle();
                    },
                    child: Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: gold, boxShadow: [BoxShadow(color: gold.withOpacity(.28), blurRadius: 22, offset: const Offset(0, 8))]),
                      child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 42, color: const Color(0xFF1A1608)),
                    ),
                  ),
                ),
                const SizedBox(width: 26),
                _RoundBtn(icon: Icons.skip_next_rounded, label: 'Tema siguiente', size: 56, onTap: () => _go(1)),
              ]),
              const SizedBox(height: 14),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _Pill(label: 'Aleatorio', on: _shuffle, onTap: () => setState(() => _shuffle = !_shuffle)),
                const SizedBox(width: 12),
                _Pill(label: 'Repetir', on: _repeat, onTap: () => setState(() => _repeat = !_repeat)),
                const SizedBox(width: 12),
                _Pill(
                    label: _loaded ? 'Expulsar' : 'Cargar',
                    on: false,
                    onTap: () async {
                      if (_loaded) {
                        await _ps.player.pause();
                        _eject();
                      } else {
                        _load();
                      }
                    }),
              ]),
              const SizedBox(height: 16),
            ]),
          );
        }),
      ),
    );
  }
}

class _Silk extends StatelessWidget {
  const _Silk(this.t);
  final String t;
  @override
  Widget build(BuildContext context) => Text(t, style: const TextStyle(fontSize: 9, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: Color(0xFFE9ECEE)));
}

/// Placa negra en L: antena, chip grande, condensadores, SMD y conector plano.
class _PcbPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    final top = Rect.fromLTRB(w * .07, h * .17, w * .93, h * .48);
    final right = Rect.fromLTRB(w * .60, h * .47, w * .93, h * .80);
    final path = Path()..addRRect(RRect.fromRectAndRadius(top, const Radius.circular(3)))..addRRect(RRect.fromRectAndRadius(right, const Radius.circular(3)));
    c.save();
    c.clipPath(path);
    c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF0A0B0C));
    final tr = Paint()..style = PaintingStyle.stroke..strokeWidth = .8..color = const Color(0xFF22272A);
    final rnd = math.Random(11);
    for (var i = 0; i < 70; i++) {
      final x = w * (.07 + .86 * rnd.nextDouble()), y = h * (.17 + .63 * rnd.nextDouble());
      c.drawPath(Path()..moveTo(x, y)..lineTo(x + 18 + rnd.nextDouble() * 40, y)..lineTo(x + 30 + rnd.nextDouble() * 40, y + 10), tr);
    }
    final gold = Paint()..color = const Color(0xFF8E7B3C), gray = Paint()..color = const Color(0xFF3B4146);
    for (var i = 0; i < 160; i++) {
      c.drawRect(Rect.fromLTWH(w * (.07 + .86 * rnd.nextDouble()), h * (.17 + .63 * rnd.nextDouble()), 3 + rnd.nextInt(3).toDouble(), 2), rnd.nextBool() ? gold : gray);
    }
    // Antena en zigzag.
    final ant = Path()..moveTo(w * .09, h * .30);
    for (var k = 0; k < 8; k++) {
      ant.lineTo(w * .09 + k * 5.0, h * (k.isEven ? .245 : .30));
    }
    c.drawPath(ant, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = const Color(0xFF4A5156));
    // Chip grande (cuadrado con patas).
    final cx = w * .30, cy = h * .40, cs = h * .085;
    c.drawRect(Rect.fromCenter(center: Offset(cx, cy), width: cs, height: cs), Paint()..color = const Color(0xFF141618));
    final pin = Paint()..color = const Color(0xFF666E75);
    for (var i = 0; i < 12; i++) {
      final t = -cs / 2 + 3 + i * (cs - 6) / 11;
      c.drawRect(Rect.fromLTWH(cx + t, cy - cs / 2 - 2, 1.5, 2), pin);
      c.drawRect(Rect.fromLTWH(cx + t, cy + cs / 2, 1.5, 2), pin);
      c.drawRect(Rect.fromLTWH(cx - cs / 2 - 2, cy + t, 2, 1.5), pin);
      c.drawRect(Rect.fromLTWH(cx + cs / 2, cy + t, 2, 1.5), pin);
    }
    // Circuitos integrados pequeños.
    void ic(double fx, double fy, double iw, double ih) {
      final r = Rect.fromLTWH(w * fx, h * fy, iw, ih);
      c.drawRect(r, Paint()..color = const Color(0xFF16191B));
      for (var i = 0; i < 5; i++) {
        c.drawRect(Rect.fromLTWH(r.left + 2 + i * (iw - 4) / 5, r.top - 2, 1.5, 2), pin);
        c.drawRect(Rect.fromLTWH(r.left + 2 + i * (iw - 4) / 5, r.bottom, 1.5, 2), pin);
      }
    }
    ic(.70, .35, 30, 11);
    ic(.62, .40, 22, 9);
    ic(.74, .53, 28, 10);
    ic(.82, .66, 24, 9);
    ic(.66, .74, 26, 9);
    // Condensadores electrolíticos (vistos desde arriba).
    for (final o in const [[.11, .36], [.11, .44], [.18, .45], [.55, .22], [.86, .39], [.70, .62], [.80, .60], [.87, .73], [.66, .67]]) {
      final q = Offset(w * o[0], h * o[1]);
      c.drawCircle(q, 6.5, Paint()..color = const Color(0xFF2A2F33));
      c.drawCircle(q, 6.5, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xFF59616A));
      c.drawCircle(q, 2.4, Paint()..color = const Color(0xFF14171A));
    }
    // Bobina / inductor.
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * .46, h * .43, 14, 10), const Radius.circular(2)), Paint()..color = const Color(0xFF30363A));
    // Zócalo dorado y conector plano (FFC).
    c.drawRect(Rect.fromLTWH(w * .80, h * .18, 9, h * .10), Paint()..color = const Color(0xFFB9A24A));
    c.drawRect(Rect.fromLTWH(w * .615, h * .55, w * .075, 6), Paint()..color = const Color(0xFFB9A24A));
    c.drawRect(Rect.fromLTWH(w * .615, h * .55 + 6, w * .075, h * .06), Paint()..color = const Color(0xFF2A2D30));
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Mecanismo de acrílico: motor del eje, motor del carro, riel, láser con aviso, cables y tornillos con separador.
class _Mech2 extends CustomPainter {
  _Mech2(this.cy);
  final double cy;
  void _standoff(Canvas c, Offset o) {
    c.drawCircle(o, 8, Paint()..color = const Color(0x33FFFFFF));
    c.drawCircle(o, 8, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x99FFFFFF));
    c.drawCircle(o, 3.8, Paint()..color = const Color(0xFF0A0A0A));
    c.drawCircle(o.translate(-1, -1), 1.2, Paint()..color = const Color(0x88FFFFFF));
  }

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height, cx = w / 2;
    final body = RRect.fromRectAndRadius(Rect.fromLTRB(w * .22, cy - w * .21, w * .70, cy + w * .42), Radius.circular(w * .07));
    c.drawRRect(body, Paint()..color = const Color(0x22FFFFFF));
    c.drawRRect(body, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.3..color = const Color(0x88FFFFFF));
    c.drawRRect(body.deflate(5), Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x33FFFFFF));
    // Motor del eje (arriba).
    final mc = Offset(cx, cy);
    c.drawCircle(mc, w * .20, Paint()..color = const Color(0x33FFFFFF));
    c.drawCircle(mc, w * .20, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = const Color(0xAAFFFFFF));
    c.drawCircle(mc, w * .16, Paint()..shader = const RadialGradient(colors: [Color(0xFF8A9298), Color(0xFF3A3F43)]).createShader(Rect.fromCircle(center: mc, radius: w * .16)));
    c.drawCircle(mc, w * .16, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xFFB9C2CA));
    // Motor del carro (izquierda).
    final mm = Rect.fromLTWH(w * .245, cy + w * .13, w * .085, w * .12);
    c.drawRRect(RRect.fromRectAndRadius(mm, const Radius.circular(2)), Paint()..color = const Color(0xFF5A6066));
    c.drawRRect(RRect.fromRectAndRadius(mm, const Radius.circular(2)), Paint()..style = PaintingStyle.stroke..color = const Color(0xFF9AA3AA));
    c.drawRect(Rect.fromLTWH(mm.left + 3, mm.top + 4, mm.width - 6, 3), Paint()..color = const Color(0xFFB9A24A));
    // Riel.
    c.drawLine(Offset(w * .38, cy + w * .06), Offset(w * .38, cy + w * .40), Paint()..color = const Color(0xCCFFFFFF)..strokeWidth = 2.4);
    // Carro con el láser y la lente.
    final cr = Rect.fromLTWH(w * .41, cy + w * .20, w * .21, w * .15);
    c.drawRRect(RRect.fromRectAndRadius(cr, const Radius.circular(3)), Paint()..color = const Color(0xE61C1F21));
    c.drawCircle(cr.center.translate(w * .04, 0), w * .035, Paint()..color = const Color(0xFF050606));
    c.drawCircle(cr.center.translate(w * .04, 0), w * .035, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.4..color = const Color(0xFF8A9299));
    // Triángulo de aviso láser.
    final tc = Offset(w * .31, cy + w * .30);
    c.drawPath(Path()..moveTo(tc.dx, tc.dy - 9)..lineTo(tc.dx + 9, tc.dy + 7)..lineTo(tc.dx - 9, tc.dy + 7)..close(), Paint()..color = const Color(0x99000000));
    c.drawPath(Path()..moveTo(tc.dx, tc.dy - 9)..lineTo(tc.dx + 9, tc.dy + 7)..lineTo(tc.dx - 9, tc.dy + 7)..close(), Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xFFE9E9E9));
    // Cable plano del carro a la placa.
    c.drawPath(Path()..moveTo(cr.right, cr.center.dy)..cubicTo(w * .70, cy + w * .22, w * .64, h * .66, w * .65, h * .60), Paint()..style = PaintingStyle.stroke..strokeWidth = 5..color = const Color(0xCCC9A24A));
    // Cables trenzados (negro y blanco) de la placa al motor.
    final a = Offset(cx + w * .02, h * .47), b = Offset(cx, cy - w * .20);
    for (var k = 0; k < 2; k++) {
      final p = Path();
      for (var i = 0; i <= 24; i++) {
        final t = i / 24;
        final x = a.dx + (b.dx - a.dx) * t + math.sin(t * math.pi * 6 + k * math.pi) * 3.2;
        final y = a.dy + (b.dy - a.dy) * t;
        i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
      }
      c.drawPath(p, Paint()..style = PaintingStyle.stroke..strokeWidth = 2.2..color = k == 0 ? const Color(0xFF050505) : const Color(0xFFE8E8E8));
    }
    // Cables finos hacia la pila.
    final thin = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0xBBFFFFFF);
    c.drawPath(Path()..moveTo(w * .83, h * .78)..cubicTo(w * .88, h * .84, w * .75, h * .80, w * .70, h * .84), thin);
    c.drawPath(Path()..moveTo(w * .33, cy + w * .38)..cubicTo(w * .30, h * .80, w * .28, h * .82, w * .30, h * .845), thin);
    // Tornillos con separador transparente alrededor del mecanismo.
    _standoff(c, Offset(w * .20, cy - w * .20));
    _standoff(c, Offset(w * .72, cy + w * .26));
    _standoff(c, Offset(w * .22, cy + w * .36));
  }

  @override
  bool shouldRepaint(covariant _Mech2 old) => old.cy != cy;
}

class _LedBar extends CustomPainter {
  _LedBar(this.f);
  final double f;
  @override
  void paint(Canvas c, Size s) {
    const n = 14;
    final w = (s.width - (n - 1) * 3) / n;
    for (var i = 0; i < n; i++) {
      final on = i < (f * n).ceil();
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(i * (w + 3), 0, w, s.height), const Radius.circular(2));
      if (on) c.drawRRect(r.inflate(2), Paint()..color = const Color(0x5539E36B)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      c.drawRRect(r, Paint()..color = on ? const Color(0xFF39E36B) : const Color(0xFF123A1E));
    }
  }

  @override
  bool shouldRepaint(covariant _LedBar old) => old.f != f;
}

/// Pantalla azul con dígitos de 7 segmentos: número de tema, tiempo y batería.
class _Lcd extends CustomPainter {
  _Lcd(this.track, this.time, this.on);
  final String track, time;
  final bool on;
  static const _seg = {
    '0': 'abcdef', '1': 'bc', '2': 'abdeg', '3': 'abcdg', '4': 'bcfg', '5': 'acdfg', '6': 'acdefg', '7': 'abc', '8': 'abcdefg', '9': 'abcdfg',
  };

  void _digit(Canvas c, String ch, Rect r, Paint p) {
    final on = _seg[ch] ?? '';
    final t = r.width * .17, w = r.width, h = r.height;
    final hz = [Rect.fromLTWH(r.left + t * .6, r.top, w - t * 1.2, t), Rect.fromLTWH(r.left + t * .6, r.top + h / 2 - t / 2, w - t * 1.2, t), Rect.fromLTWH(r.left + t * .6, r.bottom - t, w - t * 1.2, t)];
    final vt = (double x, double y) => Rect.fromLTWH(x, y, t, h / 2 - t * 1.1);
    final segs = {
      'a': hz[0], 'g': hz[1], 'd': hz[2],
      'f': vt(r.left, r.top + t * .6), 'b': vt(r.right - t, r.top + t * .6),
      'e': vt(r.left, r.top + h / 2 + t * .5), 'c': vt(r.right - t, r.top + h / 2 + t * .5),
    };
    final dim = Paint()..color = const Color(0x22FFFFFF);
    segs.forEach((k, rect) => c.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(t / 2)), on.contains(k) ? p : dim));
  }

  @override
  void paint(Canvas c, Size s) {
    final bg = RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(6));
    c.drawRRect(bg, Paint()..color = const Color(0xFF040506));
    c.drawRRect(bg, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0xFFE4E8EB));
    c.drawRect(Rect.fromLTWH(6, 3, s.width * .55, 2.5), Paint()..color = const Color(0xFF2D8CFF));
    final ink = Paint()..color = const Color(0xFFE9F6FF);
    final dh = s.height * .52, dw = dh * .52, top = s.height * .36;
    var x = s.width * .30;
    for (final ch in track.split('')) {
      _digit(c, ch, Rect.fromLTWH(x, top, dw, dh), ink);
      x += dw + 5;
    }
    x += dw * .5;
    for (final ch in time.split('')) {
      if (ch == ':') {
        c.drawCircle(Offset(x + 2, top + dh * .32), 1.8, ink);
        c.drawCircle(Offset(x + 2, top + dh * .70), 1.8, ink);
        x += 8;
      } else {
        _digit(c, ch, Rect.fromLTWH(x, top, dw, dh), ink);
        x += dw + 5;
      }
    }
    // Batería.
    final bx = 8.0, by = s.height - 12;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(bx, by, 16, 8), const Radius.circular(1.5)), Paint()..style = PaintingStyle.stroke..color = const Color(0xFFF2F8FF));
    c.drawRect(Rect.fromLTWH(bx + 16, by + 2.5, 2, 3), ink);
    c.drawRect(Rect.fromLTWH(bx + 2, by + 2, 9, 4), ink);
  }

  @override
  bool shouldRepaint(covariant _Lcd old) => old.track != track || old.time != time;
}

/// Mecanismo transparente: motor con eje central visible cuando no hay disco.
class _Mechanism extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final ctr = s.center(Offset.zero);
    final r = s.width / 2;
    c.drawCircle(ctr, r * .30, Paint()..color = const Color(0xAA050506));
    c.drawCircle(ctr, r * .20, Paint()..color = const Color(0x55E6EEF2));
    c.drawCircle(ctr, r * .20, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0xAAFFFFFF));
    c.drawCircle(ctr, r * .09, Paint()..shader = const RadialGradient(colors: [Color(0xFFF4F6F7), Color(0xFF8E979D)]).createShader(Rect.fromCircle(center: ctr, radius: r * .09)));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Portapilas de acrílico con la pila 18650.
class _Battery extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final box = RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(4));
    c.drawRRect(box, Paint()..color = const Color(0x26FFFFFF));
    c.drawRRect(box, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = const Color(0x99FFFFFF));
    final cell = RRect.fromRectAndRadius(Rect.fromLTWH(s.width * .08, s.height * .22, s.width * .84, s.height * .56), const Radius.circular(5));
    c.drawRRect(cell, Paint()..color = const Color(0xFF0C0D0E));
    final sep = Paint()..color = const Color(0xFF3A3F43)..strokeWidth = 1;
    for (final f in const [.36, .64]) {
      c.drawLine(Offset(s.width * f, s.height * .22), Offset(s.width * f, s.height * .78), sep);
    }
    c.drawLine(Offset(s.width * .1, s.height * .32), Offset(s.width * .9, s.height * .32), Paint()..color = const Color(0x33FFFFFF)..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Disco: portada recortada en círculo que gira; reflejos y agujero fijos encima.
class _Disc extends StatelessWidget {
  const _Disc({required this.vinyl, required this.size, required this.angle});
  final Vinyl vinyl;
  final double size;
  final double angle;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0xA6000000), blurRadius: 30, offset: Offset(0, 16))]),
      child: Stack(alignment: Alignment.center, children: [
        Transform.rotate(
          angle: angle,
          child: ClipOval(
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(fit: StackFit.expand, children: [
                vinyl.labelUrl != null
                    ? buildCoverImage(vinyl.labelUrl!, cacheWidth: 800, fallback: CoverArt(vinyl: vinyl, radius: 0))
                    : CoverArt(vinyl: vinyl, radius: 0),
                CustomPaint(painter: _StrobePainter()),
              ]),
            ),
          ),
        ),
        IgnorePointer(child: CustomPaint(size: Size(size, size), painter: _SheenPainter())),
      ]),
    );
  }
}

class _StrobePainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final ctr = s.center(Offset.zero);
    final r = s.width / 2;
    // Rayas radiales finas: hacen visible el giro (efecto estroboscópico).
    final p = Paint()..color = const Color(0x1AFFFFFF);
    const n = 30;
    for (var i = 0; i < n; i++) {
      final a0 = i * 2 * math.pi / n;
      final path = Path()
        ..moveTo(ctr.dx, ctr.dy)
        ..arcTo(Rect.fromCircle(center: ctr, radius: r), a0, math.pi / n * .8, false)
        ..close();
      c.drawPath(path, p);
    }
    final ring = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x2EFFFFFF);
    c.drawCircle(ctr, r * .8, ring);
    c.drawCircle(ctr, r * .45, ring);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

class _SheenPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final ctr = s.center(Offset.zero);
    final r = s.width / 2;
    final rect = Rect.fromCircle(center: ctr, radius: r);
    c.drawCircle(
      ctr,
      r,
      Paint()
        ..shader = SweepGradient(startAngle: 3.5, endAngle: 3.5 + 2 * math.pi, colors: const [
          Color(0x00FFFFFF), Color(0x47FFFFFF), Color(0x00FFFFFF), Color(0x2E78C8FF), Color(0x29FF78C8), Color(0x00FFFFFF), Color(0x38FFFFFF), Color(0x00FFFFFF),
        ], stops: const [0, .06, .15, .33, .42, .53, .7, .8]).createShader(rect),
    );
    // Aro transparente del centro y agujero.
    c.drawCircle(ctr, r * .30, Paint()..color = const Color(0xDD050506));
    c.drawCircle(ctr, r * .20, Paint()..color = const Color(0x66E6EEF2));
    c.drawCircle(ctr, r * .20, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0xAAFFFFFF));
    c.drawCircle(ctr, r * .09, Paint()..shader = const RadialGradient(colors: [Color(0xFFF4F6F7), Color(0xFF8E979D)]).createShader(Rect.fromCircle(center: ctr, radius: r * .09)));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
class _RoundBtn extends StatelessWidget {
  const _RoundBtn({required this.icon, required this.label, required this.size, required this.onTap});
  final IconData icon;
  final String label;
  final double size;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF17191B), border: Border.all(color: const Color(0xFF3A3D40))),
            child: Icon(icon, size: 28, color: const Color(0xFFEFE6D0)),
          ),
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: on ? const Color(0xFFE0B94A) : const Color(0xFF3A3D40)),
          ),
          child: Text(label, style: TextStyle(fontSize: 13, color: on ? const Color(0xFFE0B94A) : const Color(0xFFBDB39A))),
        ),
      );
}


