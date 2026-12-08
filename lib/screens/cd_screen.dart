import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../audio/player_service.dart';
import '../models/vinyl.dart';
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

  Vinyl get v => widget.vinyl;
  bool get _playing => _ps.player.playing && _ps.nowPlaying.value?.id == v.id;

  @override
  void initState() {
    super.initState();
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

  @override
  Widget build(BuildContext context) {
    final n = v.tracks.length;
    final idx = (_ps.player.currentIndex ?? 0).clamp(0, math.max(0, n - 1)).toInt();
    final title = n == 0 ? v.title : v.tracks[idx];
    final pos = _ps.player.position;
    final dur = _ps.player.duration ?? Duration.zero;
    final prog = dur.inMilliseconds > 0 ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    const gold = Color(0xFFE0B94A), cream = Color(0xFFEFE6D0), mute = Color(0xFFBDB39A);
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C0D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('Reproductor CD', style: TextStyle(fontSize: 15, letterSpacing: 2.5, color: mute)),
        centerTitle: true,
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final disc = math.min(c.maxWidth - 60, c.maxHeight * .44).clamp(180.0, 340.0);
          return Column(children: [
            const SizedBox(height: 8),
            SizedBox(
              height: disc + 30,
              child: Center(
                child: Stack(alignment: Alignment.center, children: [
                  Positioned(
                    bottom: 0,
                    child: Container(
                      width: disc * 1.02,
                      height: 26,
                      decoration: const BoxDecoration(
                        shape: BoxShape.rectangle,
                        borderRadius: BorderRadius.all(Radius.elliptical(200, 20)),
                        gradient: RadialGradient(colors: [Color(0xCC000000), Color(0x00000000)]),
                      ),
                    ),
                  ),
                  _Disc(vinyl: v, size: disc, angle: _angle),
                ]),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 24),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1D15),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF1F3A2B)),
              ),
              child: Row(children: [
                Text((idx + 1).toString().padLeft(2, '0'),
                    style: const TextStyle(fontSize: 40, fontWeight: FontWeight.w300, color: Color(0xFF9FE3B0), fontFeatures: [FontFeature.tabularFigures()])),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFFC9F5D4))),
                    const SizedBox(height: 3),
                    Text('${v.artist}${v.year > 0 ? ' · ${v.year}' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF7FBF92))),
                  ]),
                ),
                Text('TRACK\n${idx + 1} / $n', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: Color(0xFF7FBF92), height: 1.4)),
              ]),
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
                  onTap: _toggle,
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
              _Pill(label: 'Expulsar', on: false, onTap: () => Navigator.of(context).maybePop()),
            ]),
          ]);
        }),
      ),
    );
  }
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
                CoverArt(vinyl: vinyl, radius: 0),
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
    c.drawCircle(ctr, r * .32, Paint()..color = const Color(0x38D2D7DC));
    c.drawCircle(ctr, r * .32, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x59FFFFFF));
    c.drawCircle(ctr, r * .147, Paint()..color = const Color(0xFF0B0C0D));
    c.drawCircle(ctr, r * .147, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = const Color(0x40FFFFFF));
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
