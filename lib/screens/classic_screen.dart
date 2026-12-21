import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/player_service.dart';
import '../data/equalizer.dart';
import '../data/levels.dart';
import '../data/track_durations.dart';
import '../models/vinyl.dart';
import '../widgets/app_shell.dart';
import '../widgets/cover_art.dart';
import '../data/vinyl_store.dart';
import 'classic_viz.dart';
import 'info_screen.dart';
import 'play_error.dart';
import 'stage_screen.dart' show DetailSheet;

const _acc = Color(0xFF4DFFA0);
const _lcd = Color(0xFF02060A);
const _ink = Color(0xFF10151F);

String _fmt(Duration d) {
  final m = d.inMinutes, s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Reproductor «clásico»: tres ventanas apiladas (reproductor, ecualizador de 10 bandas y lista de temas)
/// con aspecto de metal biselado. Todo es funcional: botones, volumen, posición, shuffle, repetir y ecualizador.
class ClassicScreen extends StatefulWidget {
  const ClassicScreen({super.key, required this.vinyl, this.store});
  final Vinyl vinyl;
  final VinylStore? store;

  @override
  State<ClassicScreen> createState() => _ClassicScreenState();
}

class _ClassicScreenState extends State<ClassicScreen> {
  static const _freqs = <double>[60, 170, 310, 600, 1000, 3000, 6000, 12000, 14000, 16000];
  static const _labels = ['60', '170', '310', '600', '1K', '3K', '6K', '12K', '14K', '16K'];
  final _ps = PlayerService.instance;
  Timer? _timer;
  int _view = 0; // 0 lista · 1 portada · 2 ecualizador grande · 3 analizador · 4 visualizador sobre portada
  VizStyle _vs = VizStyle.reveal;
  int _vcolor = 0;
  bool _vghost = false;
  int _vn = 44;
  bool get _showCover => _view == 1;
  bool _shuffle = false;
  bool _repeat = false;
  double _volume = 1;
  double? _drag;
  int _presetI = 0;
  // Ecualizador: 10 deslizadores y preamp, de -1 a 1.
  List<double> _eq = List<double>.filled(10, 0);
  double _pre = 0;

  Vinyl get v => widget.vinyl;
  bool get _playing => _ps.player.playing && _ps.nowPlaying.value?.id == v.id;

  @override
  void initState() {
    super.initState();
    AppShell.hide();
    _volume = _ps.player.volume;
    _loadEq();
    _loadViz();
    _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (mounted) setState(() {});
    });
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    AppShell.show();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _ps.start(v);
    } catch (_) {
      if (mounted) showPlayError(context, v);
    }
  }

  Future<void> _loadViz() async {
    try {
      final p = await SharedPreferences.getInstance();
      final si = p.getInt('cviz_style') ?? 0;
      _vs = VizStyle.values[si.clamp(0, VizStyle.values.length - 1)];
      _vcolor = (p.getInt('cviz_color') ?? 0).clamp(0, vizColors.length - 1);
      _vghost = p.getBool('cviz_ghost') ?? false;
      _vn = p.getInt('cviz_n') ?? 44;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _saveViz() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt('cviz_style', _vs.index);
      await p.setInt('cviz_color', _vcolor);
      await p.setBool('cviz_ghost', _vghost);
      await p.setInt('cviz_n', _vn);
    } catch (_) {}
  }

  void _vizOptions() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF15171A),
      builder: (_) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('Visualizador sobre la portada', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (final st in VizStyle.values)
                RadioListTile<VizStyle>(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: st,
                  groupValue: _vs,
                  title: Text(vizNames[st]!, style: const TextStyle(fontSize: 13)),
                  onChanged: (x) {
                    set(() => _vs = x!);
                    setState(() => _view = 4);
                    _saveViz();
                  },
                ),
              if (_vs == VizStyle.glassColor) ...[
                const SizedBox(height: 4),
                Wrap(spacing: 8, children: [
                  for (var i = 0; i < vizColors.length; i++)
                    GestureDetector(
                      onTap: () {
                        set(() => _vcolor = i);
                        setState(() {});
                        _saveViz();
                      },
                      child: Container(width: 30, height: 30, decoration: BoxDecoration(color: vizColors[i], shape: BoxShape.circle, border: Border.all(color: i == _vcolor ? Colors.white : Colors.white24, width: i == _vcolor ? 3 : 1))),
                    ),
                ]),
              ],
              if (_vs == VizStyle.reveal)
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Fondo tenue de la portada', style: TextStyle(fontSize: 13)),
                  value: _vghost,
                  onChanged: (x) {
                    set(() => _vghost = x);
                    setState(() {});
                    _saveViz();
                  },
                ),
              if (_vs == VizStyle.ascii) ...[
                const SizedBox(height: 6),
                const Text('Tamaño del arte de texto (si se traba, baja la calidad)', style: TextStyle(color: Colors.white60, fontSize: 12)),
                Wrap(spacing: 8, children: [
                  for (final o in const [(32, 'Liviano'), (44, 'Normal'), (64, 'Detallado')])
                    ChoiceChip(
                      label: Text(o.$2),
                      selected: _vn == o.$1,
                      onSelected: (_) {
                        set(() => _vn = o.$1);
                        setState(() {});
                        _saveViz();
                      },
                    ),
                ]),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.fullscreen),
                  label: const Text('Pantalla completa'),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _vizFull();
                  },
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _vizFull() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ClassicVizFull(coverUrl: v.coverUrl, style: _vs, color: vizColors[_vcolor], ghost: _vghost, n: _vn, playing: _playing),
    ));
  }

  Future<void> _loadEq() async {
    try {
      final p = await SharedPreferences.getInstance();
      final l = (p.getString('eq10') ?? '').split(',').map(double.tryParse).whereType<double>().toList();
      if (l.length == 10) _eq = l;
      _pre = p.getDouble('eq10_pre') ?? 0;
    } catch (_) {}
    await Eq.apply();
    await _applyEq(save: false);
    if (mounted) setState(() {});
  }

  /// Reparte los 10 deslizadores entre las bandas reales del equipo (interpolando por frecuencia).
  Future<void> _applyEq({bool save = true}) async {
    final pr = Eq.params;
    if (pr == null) return;
    for (var i = 0; i < pr.bands.length; i++) {
      final f = pr.bands[i].centerFrequency;
      final x = math.log(f.clamp(_freqs.first, _freqs.last).toDouble());
      var val = _eq.last;
      for (var k = 0; k < _freqs.length - 1; k++) {
        final a = math.log(_freqs[k]), b = math.log(_freqs[k + 1]);
        if (x >= a && x <= b) {
          final t = (x - a) / (b - a);
          val = _eq[k] + (_eq[k + 1] - _eq[k]) * t;
          break;
        }
      }
      final sv = (val + _pre * .6).clamp(-1.0, 1.0).toDouble();
      final g = sv >= 0 ? sv * pr.maxDecibels : sv * -pr.minDecibels;
      await Eq.setGain(i, g.clamp(pr.minDecibels, pr.maxDecibels).toDouble());
    }
    if (save) {
      await Eq.commit();
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString('eq10', _eq.join(','));
        await p.setDouble('eq10_pre', _pre);
      } catch (_) {}
    }
  }

  Future<void> _preset() async {
    Haptic.selectionClick();
    final names = Eq.presets.keys.toList();
    _presetI = (_presetI + 1) % names.length;
    final f = Eq.presets[names[_presetI]]!;
    setState(() {
      _eq = [
        for (var i = 0; i < 10; i++) f[(i * (f.length - 1) / 9).round()].clamp(-1.0, 1.0).toDouble(),
      ];
      _pre = 0;
    });
    if (!Eq.enabled.value) await Eq.setEnabled(true);
    await _applyEq();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(duration: const Duration(milliseconds: 900), content: Text('Preset: ${names[_presetI]}')));
  }

  void _menuAction(String a) {
    final st = widget.store;
    switch (a) {
      case 'viz':
        setState(() => _view = _view == 4 ? 0 : 4);
      case 'vizopt':
        _vizOptions();
      case 'spec':
        setState(() => _view = _view == 3 ? 0 : 3);
      case 'eq':
        setState(() => _view = _view == 2 ? 0 : 2);
      case 'cover':
        setState(() => _view = _view == 1 ? 0 : 1);
      case 'info':
        if (st != null) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InfoScreen(vinyl: v, store: st)));
      case 'edit':
        if (st != null) {
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: const Color(0xFF15171A),
            builder: (_) => DetailSheet(store: st, vinyl: v),
          );
        }
    }
  }

  Future<void> _toggle() async {
    Haptic.selectionClick();
    if (_ps.player.playing) {
      await _ps.player.pause();
    } else {
      await _ps.player.play();
    }
  }

  Future<void> _stop() async {
    Haptic.selectionClick();
    await _ps.player.pause();
    await _ps.player.seek(Duration.zero);
  }

  /// Ecualizador grande (ocupa el lugar de la lista): curva de respuesta + 10 deslizadores + preamp.
  Widget _bigEq() {
    return Column(children: [
      Row(children: [
        ValueListenableBuilder<bool>(
          valueListenable: Eq.enabled,
          builder: (_, on, __) => _Btn(label: 'ON', hot: on, wide: true, onTap: () async {
            await Eq.setEnabled(!Eq.enabled.value);
            await _applyEq();
          }),
        ),
        const SizedBox(width: 6),
        _Btn(label: 'PRESETS', onTap: _preset, wide: true),
        const SizedBox(width: 6),
        _Btn(
          label: 'PLANO',
          wide: true,
          onTap: () async {
            setState(() {
              _eq = List<double>.filled(10, 0);
              _pre = 0;
            });
            await _applyEq();
          },
        ),
      ]),
      const SizedBox(height: 8),
      _Lcd(height: 54, child: CustomPaint(size: const Size(double.infinity, 54), painter: _Curve(_eq, _pre))),
      const SizedBox(height: 8),
      Expanded(
        child: Row(children: [
          SizedBox(width: 34, child: _Fader(label: 'PRE', value: _pre, onChanged: (x) => setState(() => _pre = x), onEnd: () => _applyEq())),
          const SizedBox(width: 6),
          for (var i = 0; i < 10; i++) Expanded(child: _Fader(label: _labels[i], value: _eq[i], onChanged: (x) => setState(() => _eq[i] = x), onEnd: () => _applyEq())),
        ]),
      ),
      const SizedBox(height: 4),
      const Text('+12 dB arriba · −12 dB abajo', style: TextStyle(color: Colors.white38, fontSize: 9)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final n = v.tracks.length;
    final idx = (_ps.player.currentIndex ?? 0).clamp(0, math.max(0, n - 1)).toInt();
    final title = n == 0 ? v.title : v.tracks[idx];
    final pos = _ps.player.position;
    final dur = _ps.player.duration ?? Duration.zero;
    final prog = dur.inMilliseconds > 0 ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    final ext = (idx < v.trackUrls.length ? v.trackUrls[idx] : '').split('?').first.split('.').last.toUpperCase();
    final fmt = ext.length <= 4 && ext.isNotEmpty ? ext : 'AUDIO';
    return Scaffold(
      backgroundColor: const Color(0xFF0B0D12),
      appBar: AppBar(backgroundColor: Colors.transparent, title: Text('${v.title} – ${v.artist}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Herramientas',
            icon: const Icon(Icons.menu),
            onSelected: _menuAction,
            itemBuilder: (_) => [
              PopupMenuItem(value: 'viz', child: Text(_view == 4 ? 'Ver la lista de temas' : 'Visualizador sobre la portada')),
              const PopupMenuItem(value: 'vizopt', child: Text('Opciones del visualizador…')),
              PopupMenuItem(value: 'spec', child: Text(_view == 3 ? 'Ver la lista de temas' : 'Analizador de espectro grande')),
              PopupMenuItem(value: 'eq', child: Text(_view == 2 ? 'Ver la lista de temas' : 'Ecualizador (perillas) grande')),
              PopupMenuItem(value: 'cover', child: Text(_view == 1 ? 'Ver la lista de temas' : 'Ver la portada')),
              if (widget.store != null) const PopupMenuItem(value: 'info', child: Text('Información completa y letras')),
              if (widget.store != null) const PopupMenuItem(value: 'edit', child: Text('Editar disco y herramientas')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: Column(children: [
            _Win(
              title: 'MI BIBLIOTECA',
              child: Column(children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Lcd(
                    width: 112,
                    height: 62,
                    child: Stack(children: [
                      Positioned(left: 6, top: 2, child: Text(_fmt(_drag != null ? Duration(milliseconds: (dur.inMilliseconds * _drag!).round()) : pos), style: const TextStyle(color: _acc, fontFamily: 'monospace', fontWeight: FontWeight.w800, fontSize: 24))),
                      Positioned(left: 6, right: 6, bottom: 4, height: 18, child: ValueListenableBuilder<List<double>>(valueListenable: Levels.bands, builder: (_, bd, __) => CustomPaint(painter: _Spectrum(_playing ? (Levels.live ? Levels.level.value : .55) : 0, DateTime.now().millisecondsSinceEpoch / 1000, (_playing && Levels.liveFft) ? bd : const []))))
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(children: [
                      _Lcd(height: 26, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Align(alignment: Alignment.centerLeft, child: Text('${idx + 1}. $title', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _acc, fontFamily: 'monospace', fontSize: 12))))),
                      const SizedBox(height: 4),
                      Row(children: [
                        _Lcd(width: 50, height: 22, child: Center(child: Text(fmt, style: const TextStyle(color: _acc, fontFamily: 'monospace', fontSize: 11)))),
                        const SizedBox(width: 4),
                        _Lcd(width: 50, height: 22, child: Center(child: Text('${idx + 1}/$n', style: const TextStyle(color: _acc, fontFamily: 'monospace', fontSize: 11)))),
                        const Spacer(),
                        Text(_ps.player.playing ? 'stereo' : 'stop', style: TextStyle(color: _ps.player.playing ? _acc : Colors.white38, fontSize: 10)),
                      ]),
                      const SizedBox(height: 4),
                      Row(children: [
                        const Icon(Icons.volume_up, size: 13, color: Colors.white54),
                        Expanded(
                          child: _Bar(
                            value: _volume,
                            onChanged: (x) {
                              setState(() => _volume = x);
                              _ps.player.setVolume(x);
                            },
                          ),
                        ),
                      ]),
                    ]),
                  ),
                ]),
                const SizedBox(height: 6),
                _Bar(
                  value: _drag ?? prog,
                  height: 14,
                  onChanged: (x) => setState(() => _drag = x),
                  onEnd: (x) {
                    final d = dur;
                    setState(() => _drag = null);
                    if (d > Duration.zero) _ps.player.seek(Duration(milliseconds: (d.inMilliseconds * x).round()));
                  },
                ),
                const SizedBox(height: 6),
                Row(children: [
                  _Btn(icon: Icons.skip_previous, onTap: () => _ps.goTrack(idx - 1)),
                  _Btn(icon: _playing ? Icons.pause : Icons.play_arrow, onTap: _toggle, hot: _playing),
                  _Btn(icon: Icons.stop, onTap: _stop),
                  _Btn(icon: Icons.skip_next, onTap: () => _ps.goTrack(idx + 1)),
                  _Btn(icon: Icons.eject, onTap: () => Navigator.of(context).maybePop()),
                  const SizedBox(width: 2),
                  _Btn(
                    icon: Icons.shuffle,
                    hot: _shuffle,
                    onTap: () async {
                      setState(() => _shuffle = !_shuffle);
                      await _ps.player.setShuffleModeEnabled(_shuffle);
                    },
                  ),
                  _Btn(
                    icon: Icons.repeat,
                    hot: _repeat,
                    onTap: () async {
                      setState(() => _repeat = !_repeat);
                      await _ps.player.setLoopMode(_repeat ? LoopMode.all : LoopMode.off);
                    },
                  ),
                  _Btn(icon: _showCover ? Icons.list : Icons.album, hot: _showCover, onTap: () => setState(() => _view = _view == 1 ? 0 : 1)),
                ]),
              ]),
            ),
            const SizedBox(height: 8),
            _Win(
              title: 'ECUALIZADOR',
              child: Column(children: [
                Row(children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: Eq.enabled,
                    builder: (_, on, __) => _Btn(label: 'ON', hot: on, onTap: () async {
                      await Eq.setEnabled(!Eq.enabled.value);
                      await _applyEq();
                    }, wide: true),
                  ),
                  const SizedBox(width: 6),
                  _Btn(label: 'PRESETS', onTap: _preset, wide: true),
                  const Spacer(),
                  const Text('+12 dB', style: TextStyle(color: Colors.white38, fontSize: 9)),
                ]),
                const SizedBox(height: 6),
                SizedBox(
                  height: 96,
                  child: Row(children: [
                    SizedBox(width: 30, child: _Fader(label: 'PRE', value: _pre, onChanged: (x) => setState(() => _pre = x), onEnd: () => _applyEq())),
                    const SizedBox(width: 6),
                    for (var i = 0; i < 10; i++)
                      Expanded(child: _Fader(label: _labels[i], value: _eq[i], onChanged: (x) => setState(() => _eq[i] = x), onEnd: () => _applyEq())),
                  ]),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _Win(
                title: _view == 1 ? 'PORTADA' : (_view == 2 ? 'ECUALIZADOR' : _view == 3 ? 'ANALIZADOR DE ESPECTRO' : _view == 4 ? 'VISUALIZADOR' : 'LISTA · ${v.title.toUpperCase()}'),
                expand: true,
                child: _view == 4
                    ? ClassicViz(coverUrl: v.coverUrl, style: _vs, color: vizColors[_vcolor], ghost: _vghost, n: _vn, playing: _playing)
                    : _view == 3
                    ? _BigSpectrum(playing: _playing)
                    : _view == 2
                    ? _bigEq()
                    : _showCover
                    ? Center(child: AspectRatio(aspectRatio: 1, child: DecoratedBox(decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Colors.black87, blurRadius: 14, offset: Offset(0, 6))]), child: CoverArt(vinyl: v, radius: 2))))
                    : _Lcd(
                        child: n == 0
                            ? const Center(child: Text('Sin temas', style: TextStyle(color: _acc)))
                            : ListView.builder(
                                itemCount: n,
                                itemExtent: 26,
                                itemBuilder: (_, i) {
                                  final ms = TrackDurations.ms(v.id, i, n);
                                  final cur = i == idx;
                                  return InkWell(
                                    onTap: () => _ps.goTrack(i),
                                    child: Container(
                                      color: cur ? const Color(0xFF1C46B8) : null,
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                      child: Row(children: [
                                        Expanded(child: Text('${i + 1}. ${v.tracks[i]}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cur ? Colors.white : _acc, fontFamily: 'monospace', fontSize: 12.5))),
                                        Text(ms == null ? '--:--' : _fmt(Duration(milliseconds: ms)), style: TextStyle(color: cur ? Colors.white : _acc, fontFamily: 'monospace', fontSize: 12.5)),
                                      ]),
                                    ),
                                  );
                                },
                              ),
                      ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Ventana biselada de metal con barra de título y franjas doradas.
class _Win extends StatelessWidget {
  const _Win({required this.title, required this.child, this.expand = false});
  final String title;
  final Widget child;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final body = Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF3D4658), Color(0xFF232A38)]),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(6)),
      ),
      child: child,
    );
    return Transform(
      alignment: Alignment.topCenter,
      transform: Matrix4.identity()
        ..setEntry(3, 2, .0007)
        ..rotateX(-.025),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: const Color(0xFF8B94A8), width: 1.6),
          boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 14, offset: Offset(0, 8))],
        ),
        child: Column(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, children: [
          Container(
            height: 20,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: const BoxDecoration(
              gradient: LinearGradient(colors: [Color(0xFF1D3A63), Color(0xFF2F5F9C), Color(0xFF1D3A63)]),
              borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
            ),
            child: Row(children: [
              const Expanded(child: _Stripes()),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(title, style: const TextStyle(color: Color(0xFFEAF1FF), fontWeight: FontWeight.w800, fontSize: 10.5, letterSpacing: 1.6))),
              const Expanded(child: _Stripes()),
            ]),
          ),
          if (expand) Expanded(child: body) else body,
        ]),
      ),
    );
  }
}

class _Stripes extends StatelessWidget {
  const _Stripes();
  @override
  Widget build(BuildContext context) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < 3; i++) Container(height: 1.6, margin: const EdgeInsets.symmetric(vertical: 1.3), color: const Color(0xFFD9A441)),
      ]);
}

class _Lcd extends StatelessWidget {
  const _Lcd({this.width, this.height, required this.child});
  final double? width;
  final double? height;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(color: _lcd, border: Border.all(color: const Color(0xFF6F7B92), width: 1.4), borderRadius: BorderRadius.circular(2)),
        child: child,
      );
}

/// Botón biselado (teclado metálico).
class _Btn extends StatelessWidget {
  const _Btn({this.icon, this.label, required this.onTap, this.hot = false, this.wide = false});
  final IconData? icon;
  final String? label;
  final VoidCallback onTap;
  final bool hot;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final c = Container(
      height: 32,
      width: wide ? null : 34,
      padding: wide ? const EdgeInsets.symmetric(horizontal: 8) : null,
      margin: const EdgeInsets.only(right: 2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: hot ? _acc : const Color(0xFF9AA3B8), width: 1),
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: hot ? const [Color(0xFF3B6B9A), Color(0xFF1D3A5C)] : const [Color(0xFF8B96AB), Color(0xFF454D60)]),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3, offset: Offset(0, 2))],
      ),
      child: icon != null && label == null
          ? Icon(icon, size: 19, color: hot ? _acc : _ink)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) Icon(icon, size: 15, color: hot ? _acc : _ink),
              if (icon != null && label != null) const SizedBox(width: 3),
              Text(label ?? '', style: TextStyle(color: hot ? _acc : _ink, fontWeight: FontWeight.w800, fontSize: 10.5)),
            ]),
    );
    final w = GestureDetector(onTap: onTap, child: c);
    return wide ? Flexible(child: w) : w;
  }
}

/// Barra horizontal (volumen y posición): ranura oscura con relleno verde y tapa cromada.
class _Bar extends StatelessWidget {
  const _Bar({required this.value, required this.onChanged, this.onEnd, this.height = 12});
  final double value;
  final double height;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        double at(double dx) => (dx / c.maxWidth).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onChanged(at(d.localPosition.dx)),
          onTapUp: (d) => onEnd?.call(at(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => onChanged(at(d.localPosition.dx)),
          onHorizontalDragEnd: (_) => onEnd?.call(value),
          child: SizedBox(
            height: height + 8,
            child: CustomPaint(painter: _BarPainter(value.clamp(0.0, 1.0), height), size: Size(c.maxWidth, height + 8)),
          ),
        );
      });
}

class _BarPainter extends CustomPainter {
  _BarPainter(this.v, this.h);
  final double v, h;
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTWH(0, (s.height - h) / 2, s.width, h);
    c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(2)), Paint()..color = _lcd);
    c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(2)), Paint()..style = PaintingStyle.stroke..color = const Color(0xFF6F7B92)..strokeWidth = 1.2);
    final fill = Rect.fromLTWH(r.left + 1.5, r.top + 1.5, (r.width - 3) * v, r.height - 3);
    c.drawRect(fill, Paint()..shader = const LinearGradient(colors: [Color(0xFF2DD36F), Color(0xFFD9E84D)]).createShader(Rect.fromLTWH(r.left, 0, r.width, 1)));
    final x = (r.left + 6 + (r.width - 12) * v);
    final cap = Rect.fromCenter(center: Offset(x, s.height / 2), width: 11, height: h + 5);
    c.drawRRect(RRect.fromRectAndRadius(cap, const Radius.circular(2)), Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF2F4F8), Color(0xFF7A8396)]).createShader(cap));
    c.drawRRect(RRect.fromRectAndRadius(cap, const Radius.circular(2)), Paint()..style = PaintingStyle.stroke..color = Colors.black45);
  }

  @override
  bool shouldRepaint(covariant _BarPainter o) => o.v != v;
}

/// Fader vertical del ecualizador (-1..1) con etiqueta de frecuencia.
class _Fader extends StatelessWidget {
  const _Fader({required this.label, required this.value, required this.onChanged, required this.onEnd});
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: LayoutBuilder(builder: (context, c) {
            double at(double dy) => ((1 - dy / c.maxHeight) * 2 - 1).clamp(-1.0, 1.0);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) => onChanged(at(d.localPosition.dy)),
              onVerticalDragEnd: (_) => onEnd(),
              onTapDown: (d) => onChanged(at(d.localPosition.dy)),
              onTapUp: (_) => onEnd(),
              child: SizedBox(width: double.infinity, child: CustomPaint(painter: _FaderPainter(value))),
            );
          }),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(color: Colors.white54, fontSize: 8.5)),
      ]);
}

class _FaderPainter extends CustomPainter {
  _FaderPainter(this.v);
  final double v;
  @override
  void paint(Canvas c, Size s) {
    final cx = s.width / 2;
    final groove = Rect.fromLTWH(cx - 4, 2, 8, s.height - 4);
    c.drawRRect(RRect.fromRectAndRadius(groove, const Radius.circular(2)), Paint()..color = _lcd);
    c.drawRRect(RRect.fromRectAndRadius(groove, const Radius.circular(2)), Paint()..style = PaintingStyle.stroke..color = const Color(0xFF6F7B92));
    final y = groove.top + (1 - (v + 1) / 2) * groove.height;
    final fill = Rect.fromLTRB(groove.left + 1.5, y, groove.right - 1.5, groove.bottom - 1.5);
    c.drawRect(fill, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFFFE14D), Color(0xFF2DD36F)]).createShader(groove));
    c.drawLine(Offset(cx - 9, groove.center.dy), Offset(cx + 9, groove.center.dy), Paint()..color = Colors.white24);
    final cap = Rect.fromCenter(center: Offset(cx, y), width: 20, height: 9);
    c.drawRRect(RRect.fromRectAndRadius(cap, const Radius.circular(2)), Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF2F4F8), Color(0xFF7A8396)]).createShader(cap));
    c.drawRRect(RRect.fromRectAndRadius(cap, const Radius.circular(2)), Paint()..style = PaintingStyle.stroke..color = Colors.black54);
  }

  @override
  bool shouldRepaint(covariant _FaderPainter o) => o.v != v;
}

class _Spectrum extends CustomPainter {
  _Spectrum(this.level, this.t, this.bands);
  final double level, t;
  final List<double> bands;
  @override
  void paint(Canvas c, Size s) {
    const n = 18;
    final w = s.width / n;
    for (var i = 0; i < n; i++) {
      final k = bands.isNotEmpty ? (bands[(i * bands.length ~/ n).clamp(0, bands.length - 1)] * 1.05).clamp(.04, 1.0) : level <= 0 ? .06 : (.18 + .82 * (math.sin(t * 5 + i * .9).abs() * .6 + math.sin(t * 3.1 + i * .37).abs() * .4)) * (.35 + .65 * level);
      final h = (s.height * k.clamp(0.05, 1.0));
      final steps = (h / 3).floor();
      for (var j = 0; j < steps; j++) {
        final f = j / (s.height / 3);
        c.drawRect(Rect.fromLTWH(i * w + 1, s.height - (j + 1) * 3, w - 2, 2), Paint()..color = f > .8 ? const Color(0xFFFF4D4D) : (f > .55 ? const Color(0xFFFFD24D) : _acc));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Spectrum o) => true;
}


class _Curve extends CustomPainter {
  _Curve(this.e, this.pre);
  final List<double> e;
  final double pre;
  @override
  void paint(Canvas c, Size s) {
    c.drawLine(Offset(0, s.height / 2), Offset(s.width, s.height / 2), Paint()..color = Colors.white12);
    final path = Path();
    for (var i = 0; i < e.length; i++) {
      final x = s.width * (i + .5) / e.length;
      final y = s.height / 2 - ((e[i] + pre * .6).clamp(-1.0, 1.0)) * (s.height / 2 - 4);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    c.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = _acc);
  }

  @override
  bool shouldRepaint(covariant _Curve o) => true;
}


/// Analizador de espectro grande: 32 barras reales (FFT del Visualizer) con picos que caen despacio.
class _BigSpectrum extends StatefulWidget {
  const _BigSpectrum({required this.playing});
  final bool playing;
  @override
  State<_BigSpectrum> createState() => _BigSpectrumState();
}

class _BigSpectrumState extends State<_BigSpectrum> {
  List<double> _peaks = List<double>.filled(32, 0);
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final real = widget.playing && Levels.liveFft;
    final t = DateTime.now().millisecondsSinceEpoch / 1000;
    final lv = widget.playing ? (Levels.live ? Levels.level.value : .55) : 0.0;
    final bd = real
        ? Levels.bands.value
        : [for (var i = 0; i < 32; i++) lv <= 0 ? 0.03 : (.15 + .85 * (math.sin(t * 5 + i * .9).abs() * .6 + math.sin(t * 3.1 + i * .37).abs() * .4)) * (.3 + .7 * lv)];
    if (_peaks.length != bd.length) _peaks = List<double>.filled(bd.length, 0);
    for (var i = 0; i < bd.length; i++) {
      _peaks[i] = bd[i] > _peaks[i] ? bd[i] : math.max(bd[i], _peaks[i] - .02);
    }
    return _Lcd(
      child: Stack(children: [
        Positioned.fill(child: CustomPaint(painter: _BigSpecPainter(List<double>.of(bd), List<double>.of(_peaks)))),
        if (!real) const Positioned(right: 8, top: 4, child: Text('animación', style: TextStyle(color: Colors.white24, fontSize: 9))),
      ]),
    );
  }
}

class _BigSpecPainter extends CustomPainter {
  _BigSpecPainter(this.v, this.p);
  final List<double> v, p;
  @override
  void paint(Canvas c, Size s) {
    final n = v.length;
    if (n == 0) return;
    final w = s.width / n;
    const seg = 7.0;
    final rows = (s.height / seg).floor();
    for (var i = 0; i < n; i++) {
      final lit = (v[i].clamp(0.0, 1.0) * rows).round();
      for (var j = 0; j < lit; j++) {
        final f = j / rows;
        c.drawRect(Rect.fromLTWH(i * w + 1.5, s.height - (j + 1) * seg, w - 3, seg - 2), Paint()..color = f > .82 ? const Color(0xFFFF4D4D) : (f > .55 ? const Color(0xFFFFD24D) : _acc));
      }
      final pj = (p[i].clamp(0.0, 1.0) * rows).round();
      if (pj > 0) c.drawRect(Rect.fromLTWH(i * w + 1.5, s.height - pj * seg, w - 3, 2.5), Paint()..color = Colors.white70);
    }
  }

  @override
  bool shouldRepaint(covariant _BigSpecPainter o) => true;
}
