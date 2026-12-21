import 'package:flutter/material.dart';

import '../data/cajon.dart';
import '../data/play_mode.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../theme.dart';
import '../widgets/ring_360.dart';
import 'cd_gallery_screen.dart';
import 'home_screen.dart';

/// Un reproductor (tocadiscos, deck o cinta abierta): todas las bibliotecas, vistas y
/// reproducidas en la versión de ese reproductor.
class ModeScreen extends StatefulWidget {
  const ModeScreen({super.key, required this.store, required this.mode, this.titleOverride});
  final String? titleOverride;
  final VinylStore store;
  final PlayMode mode;

  @override
  State<ModeScreen> createState() => _ModeScreenState();
}

class _ModeScreenState extends State<ModeScreen> {
  @override
  void initState() {
    super.initState();
    ViewMode.current = widget.mode;
  }

  @override
  void dispose() {
    ViewMode.current = null;
    super.dispose();
  }

  String get _title => widget.titleOverride ?? switch (widget.mode) {
        PlayMode.disc => 'Tocadiscos',
        PlayMode.cassette => 'Deck de cassettes',
        PlayMode.reel => 'Cinta abierta',
        PlayMode.ipod => 'iPod',
        PlayMode.walkman => 'Walkman',
        PlayMode.cd => 'Reproductor CD',
        PlayMode.classic => 'Reproductor clásico',
      };

  @override
  Widget build(BuildContext context) {
    final kind = switch (widget.mode) {
      PlayMode.cd => GalleryKind.cd,
      PlayMode.cassette || PlayMode.walkman => GalleryKind.cassette,
      _ => GalleryKind.vinyl,
    };
    // Entra directo a la galería; los cajones se cambian con las fichas de arriba.
    return CdGalleryScreen(store: widget.store, cajon: Cajon.all.first, title: _title, kind: kind, mode: widget.mode);
  }
}
