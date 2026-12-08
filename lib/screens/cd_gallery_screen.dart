import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../platform/haptic.dart';
import 'package:flutter/services.dart';

import '../data/cajon.dart';
import '../data/play_mode.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../widgets/cover_art.dart';
import 'library_actions.dart';

/// Galería de cajas de CD en fila, con efecto acordeón: la caja elegida se abre mostrando su portada y las demás
/// quedan como lomos inclinados en perspectiva. Tocar la caja abierta la abre en el reproductor de CD.
class CdGalleryScreen extends StatefulWidget {
  const CdGalleryScreen({super.key, required this.store, required this.cajon, required this.title});
  final VinylStore store;
  final Cajon cajon;
  final String title;

  @override
  State<CdGalleryScreen> createState() => _CdGalleryScreenState();
}

class _CdGalleryScreenState extends State<CdGalleryScreen> {
  final _keys = <int, GlobalKey>{};
  int _sel = 0;

  List<Vinyl> _items() => widget.store.items.where(widget.cajon.matches).where((v) => !v.isDivider).toList()
    ..sort((a, b) {
      final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

  void _tap(int i, List<Vinyl> list) {
    Haptic.selectionClick();
    if (i == _sel) {
      ViewMode.current = PlayMode.cd;
      openStage(context, widget.store, list[i]).then((_) => ViewMode.current = PlayMode.cd);
      return;
    }
    setState(() => _sel = i);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[i]?.currentContext;
      if (ctx != null) Scrollable.ensureVisible(ctx, alignment: .08, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0C0D),
      appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: AnimatedBuilder(
        animation: widget.store,
        builder: (context, _) {
          final list = _items();
          if (list.isEmpty) return const Center(child: Text('Sin discos aquí', style: TextStyle(color: Colors.white70)));
          _sel = _sel.clamp(0, list.length - 1);
          final w = MediaQuery.sizeOf(context).width;
          final big = math.min(w - 56, 340.0);
          return Container(
            decoration: const BoxDecoration(gradient: RadialGradient(center: Alignment(0, -.2), radius: 1.1, colors: [Color(0xFF1C1F22), Color(0xFF0B0C0D)])),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final v = list[i];
                final open = i == _sel;
                final dist = (i - _sel).abs();
                return AnimatedContainer(
                  key: _keys.putIfAbsent(i, GlobalKey.new),
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  height: open ? big + 58 : 62,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: open ? 0 : math.min(.5, .18 + dist * .03)),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    builder: (_, t, child) => Transform(
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.identity()..setEntry(3, 2, .0012)..rotateX(-t),
                      child: child,
                    ),
                    child: GestureDetector(
                      onTap: () => _tap(i, list),
                      child: open ? _CaseOpen(v: v, side: big) : _Spine(v: v),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _Spine extends StatelessWidget {
  const _Spine({required this.v});
  final Vinyl v;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: const Color(0xFF1A1C1E),
          border: Border.all(color: const Color(0x33FFFFFF)),
          gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x22FFFFFF), Color(0x00FFFFFF)]),
        ),
        padding: const EdgeInsets.all(7),
        child: Row(children: [
          SizedBox(width: 48, height: 48, child: CoverArt(vinyl: v, radius: 3)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFFEFE6D0))),
              Text(v.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFBDB39A))),
            ]),
          ),
          if (v.yearLabel.isNotEmpty) Text(v.yearLabel, style: const TextStyle(fontSize: 12, color: Color(0xFFBDB39A))),
        ]),
      );
}

class _CaseOpen extends StatelessWidget {
  const _CaseOpen({required this.v, required this.side});
  final Vinyl v;
  final double side;
  @override
  Widget build(BuildContext context) => Column(children: [
        Container(
          width: side,
          height: side,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [BoxShadow(color: Color(0xA6000000), blurRadius: 26, offset: Offset(0, 14))],
            border: Border.all(color: const Color(0x55FFFFFF)),
          ),
          child: Stack(fit: StackFit.expand, children: [
            CoverArt(vinyl: v, radius: 5),
            // Brillo de la tapa transparente de la caja.
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0x40FFFFFF), Color(0x00FFFFFF), Color(0x14FFFFFF)], stops: [0, .45, 1]),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 8),
        Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFFEFE6D0))),
        Text('${v.artist}${v.yearLabel.isEmpty ? '' : ' · ${v.yearLabel}'} · toca para reproducir', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFBDB39A))),
      ]);
}
