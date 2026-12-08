import 'package:flutter/material.dart';

import '../audio/player_service.dart';
import '../data/cajon.dart';
import '../data/objects3d_queue.dart';
import '../data/library_sync.dart';
import '../data/tilt.dart';
import '../data/local_sync.dart';
import '../data/vinyl_store.dart';
import 'cover_studio_screen.dart';
import 'cover_suggest_screen.dart';
import 'discografias_screen.dart';
import 'equalizer_screen.dart';
import '../data/update_notice.dart';
import 'menu_ring_screen.dart';
import 'mode_screen.dart';
import '../data/play_mode.dart';
import '../widgets/menu_icons.dart';
import 'pending_screen.dart';
import 'new_folder_dialog.dart';
import '../data/ui_settings.dart';
import '../widgets/ring_360.dart';
import '../data/koofr_settings.dart';
import 'about_screen.dart';
import 'guide_screen.dart';
import 'browse_screen.dart';
import 'duplicates_screen.dart';
import 'playlist_screens.dart';
import 'search_screen.dart';
import '../models/vinyl.dart';
import '../theme.dart';
import '../widgets/cassette_card.dart';
import '../widgets/cover_art.dart';
import '../widgets/now_playing_chip.dart';
import 'backup_screen.dart';
import 'crate_screen.dart';
import 'covers_screen.dart';
import 'koofr_screen.dart';
import 'library_actions.dart';
import 'local_screen.dart';

/// Pantalla principal: un cajón de madera por biblioteca
/// (álbumes y, si hay, temas sueltos).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.store});

  final VinylStore store;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  VoidCallback? _releaseTilt;

  @override
  void initState() {
    super.initState();
    _releaseTilt = Tilt.instance.acquire();
    LibrarySync.newCount.addListener(_announceNew);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announceNew();
      GuideScreen.showFirstTime(context);
      UpdateNotice.check(context);
      LocalSync.auto(widget.store).then((msg) {
        if (msg != null && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      });
    });
  }

  void _announceNew() {
    final n = LibrarySync.newCount.value;
    if (n <= 0 || !mounted) return;
    LibrarySync.newCount.value = 0;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(n == 1 ? '1 disco nuevo en tu nube' : '$n discos nuevos en tu nube'),
      action: SnackBarAction(label: 'Ver portadas', onPressed: () => _push(CoverSuggestScreen(store: widget.store))),
    ));
  }

  @override
  void dispose() {
    LibrarySync.newCount.removeListener(_announceNew);
    _releaseTilt?.call();
    super.dispose();
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) setState(() {});
  }

  void _openCajon(Cajon c) {
    if (!UiSettings.libRing.value && (c.kind == CajonKind.covers || c.kind == CajonKind.singles)) {
      _push(CoversScreen(store: widget.store, cajon: c));
    } else {
      _push(CrateScreen(store: widget.store, cajon: c, title: c.name));
    }
  }

  /// Mantén pulsado un cajón para cambiarle el nombre (vacío = nombre de fábrica).
  Future<void> _rename(Cajon c) async {
    final ctrl = TextEditingController(text: c.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nombre del cajón'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: c.defaultName),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('Guardar')),
        ],
      ),
    );
    if (name == null) return;
    await ChestNames.set(c, name);
    if (mounted) setState(() {});
  }

  /// Menú principal en anillo 360°: solo iconos 3D.
  static const _menuItems = <(String, String, MenuIconKind)>[
    ('Reproductores', 'Tocadiscos, deck, DJ, cinta e iPod', MenuIconKind.turntable),
    ('Bibliotecas', 'En disco o en cassette', MenuIconKind.covers),
    ('Ajustes', 'Opciones de la app', MenuIconKind.gear),
    ('Buscador de portadas', 'Cover Studio', MenuIconKind.covers),
    ('Buscador de temas y álbumes', 'Busca en tu biblioteca', MenuIconKind.search),
    ('Discografías', 'Todo lo de cada artista', MenuIconKind.covers),
    ('Ecualizador', 'Graves, medios y agudos', MenuIconKind.equalizer),
  ];

  void _players() => _push(MenuRingScreen(title: 'Reproductores', items: [
        MenuRingItem('Tocadiscos', 'Álbumes y sueltos en disco', MenuIconKind.turntable, 'technics',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.disc))),
        MenuRingItem('Deck de cassettes', 'Álbumes y sueltos en cassette', MenuIconKind.deck, 'cassette_player',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.cassette))),
        MenuRingItem('Bandejas DJ', 'Mezcla tus playlists', MenuIconKind.dj, 'dj', () => _push(PlaylistsScreen(vinyls: widget.store))),
        MenuRingItem('Cinta abierta', 'Reproduce todo', MenuIconKind.reel, 'melodia',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.reel))),
        MenuRingItem('iPod', 'Rueda y pantalla', MenuIconKind.ipod, 'ipod',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.ipod))),
        MenuRingItem('Walkman', 'Cassette portátil con pilas', MenuIconKind.deck, 'walkman',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.walkman))),
        MenuRingItem('Reproductor CD', 'Disco con tu portada girando', MenuIconKind.cd, 'cd',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.cd))),
      ]));

  void _libraries() => _push(MenuRingScreen(title: 'Bibliotecas', items: [
        MenuRingItem('Discos', 'Álbumes, inglés, español y sueltos', MenuIconKind.turntable, 'vinilos',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.disc, titleOverride: 'Bibliotecas · discos'))),
        MenuRingItem('Cassettes', 'Álbumes, inglés, español y sueltos', MenuIconKind.deck, 'k7',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.cassette, titleOverride: 'Bibliotecas · cassettes'))),
        MenuRingItem('CDs', 'Galería de cajas por idioma', MenuIconKind.cd, 'cd',
            () => _push(ModeScreen(store: widget.store, mode: PlayMode.cd, titleOverride: 'Bibliotecas · CDs'))),
      ]));

  void _tool(int i) {
    switch (i) {
      case 0:
        _players();
      case 1:
        _libraries();
      case 2:
        showLibrarySettings(context, store: widget.store);
      case 3:
        _push(CoverStudioScreen(store: widget.store));
      case 4:
        _push(SearchScreen(store: widget.store));
      case 5:
        _push(DiscografiasScreen(store: widget.store));
      default:
        _push(const EqualizerScreen());
    }
  }

  static const _models3d = <String?>['players', 'elevator', 'gear', 'covers_search', 'lupa', 'crate'];

  Widget _ring(List<Cajon> cajones, List<Vinyl> all) {
    const items = _menuItems;
    final tool = _tool;
    const models3d = _models3d;
    // Paralaje: el fondo se desplaza un poco con la inclinación del equipo.
    return ValueListenableBuilder<Offset>(
      valueListenable: Tilt.instance.value,
      builder: (_, t, child) => Container(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(t.dx * -0.35, -0.1 + t.dy * 0.35),
            radius: 1.0,
            colors: const [Color(0xFF1B1B22), Color(0xFF050507)],
          ),
        ),
        child: child,
      ),
      child: Ring360(
        count: items.length,
        aspect: 0.9,
        gap: 2.3,
        scale: 2.2,
        itemBuilder: (_, i) => MenuIconCard(kind: items[i].$3, label: items[i].$1),
        frontAwareBuilder: (_, i, isFront) => MenuIconCard(
          kind: items[i].$3,
          label: items[i].$1,
          model: i < models3d.length ? models3d[i] : null,
          front: isFront,
        ),
        onFront: tool,
        caption: (i) => (items[i].$1, items[i].$2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.store,
      builder: (context, _) {
        final all = widget.store.items;
        final cajones = [
          for (final c in Cajon.all)
            if (all.any(c.matches)) c,
        ];
        return Scaffold(
          backgroundColor: AppColors.ink,
          appBar: AppBar(
            backgroundColor: AppColors.ink,
            title: const Text('Mi Biblioteca en la nube'),
            actions: [
              IconButton(
                tooltip: 'Hojear',
                icon: const Icon(Icons.grid_view, size: 20),
                onPressed: () => _push(BrowseScreen(store: widget.store)),
              ),
              IconButton(
                tooltip: 'Guía',
                icon: const Icon(Icons.help_outline, size: 20),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GuideScreen())),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: Objects3DQueue.busy,
                builder: (_, b, __) => !b
                    ? const SizedBox.shrink()
                    : Tooltip(
                        message: 'Generando objetos 3D',
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: Icon(Icons.view_in_ar, size: 18, color: Colors.white54),
                        ),
                      ),
              ),
              ValueListenableBuilder<String?>(
                valueListenable: LibrarySync.busy,
                builder: (_, m, __) => m == null
                    ? const SizedBox.shrink()
                    : Tooltip(
                        message: m,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: UiSettings.homeRing,
                builder: (_, ring, __) => IconButton(
                  tooltip: ring ? 'Menú clásico' : 'Menú 360°',
                  icon: Icon(ring ? Icons.grid_view : Icons.threed_rotation),
                  onPressed: () => UiSettings.setHome(!ring),
                ),
              ),
              IconButton(
                tooltip: 'Buscar',
                icon: const Icon(Icons.search),
                onPressed: () => _push(SearchScreen(store: widget.store)),
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.add_circle_outline),
                tooltip: 'Agregar',
                onSelected: (v) {
                  switch (v) {
                    case 'koofr':
                      _push(KoofrScreen(store: widget.store));
                    case 'local':
                      _push(LocalScreen(store: widget.store));
                    case 'disc':
                      addDisc(context, widget.store);
                    case 'about':
                      _push(const AboutScreen());
                    case 'playlists':
                      _push(PlaylistsScreen(vinyls: widget.store));
                    case 'dups':
                      _push(DuplicatesScreen(store: widget.store));
                    case 'newfolder':
                      if (KoofrAccounts.list.isEmpty) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text('Primero conecta la nube (Koofr)')));
                      } else {
                        showDialog<void>(context: context, builder: (_) => const NewCloudFolderDialog());
                      }
                    case 'pending':
                      _push(PendingScreen(store: widget.store));
                    case 'eq':
                      _push(const EqualizerScreen());
                    case 'studio':
                      _push(CoverStudioScreen(store: widget.store));
                    case 'backup':
                      _push(BackupScreen(store: widget.store));
                    case 'settings':
                      showLibrarySettings(context, store: widget.store);
                    case 'clear':
                      confirmClearLibrary(context, widget.store);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'koofr', child: Text('Conectar nube (Koofr)')),
                  PopupMenuItem(value: 'local', child: Text('Carpeta del equipo')),
                  PopupMenuItem(value: 'disc', child: Text('Agregar disco a mano')),
                  PopupMenuItem(value: 'playlists', child: Text('Playlists')),
                  PopupMenuItem(value: 'dups', child: Text('Duplicados')),
                  PopupMenuItem(value: 'newfolder', child: Text('Carpeta nueva en la nube')),
                  PopupMenuItem(value: 'pending', child: Text('Pendientes (sin portada o PDF)')),
                  PopupMenuItem(value: 'studio', child: Text('Cover Studio (portadas y PDF)')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'eq', child: Text('Ecualizador')),
                  PopupMenuItem(value: 'backup', child: Text('Copia de seguridad')),
                  PopupMenuItem(value: 'settings', child: Text('Ajustes de biblioteca')),
                  PopupMenuItem(value: 'about', child: Text('Acerca de')),
                  PopupMenuItem(value: 'clear', child: Text('Borrar todo')),
                ],
              ),
            ],
          ),
          body: ValueListenableBuilder<bool>(
            valueListenable: UiSettings.homeRing,
            builder: (context, ring, _) => ring
                ? _ring(cajones, all)
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 1,
                        crossAxisSpacing: 14,
                        mainAxisSpacing: 18,
                        childAspectRatio: 1.05,
                        children: [
                          for (var i = 0; i < _menuItems.length; i++)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _tool(i),
                              child: IgnorePointer(
                                child: MenuIconCard(
                                  kind: _menuItems[i].$3,
                                  label: _menuItems[i].$1,
                                  model: i < _models3d.length ? _models3d[i] : null,
                                  front: false,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
          bottomNavigationBar: ValueListenableBuilder<Vinyl?>(
            valueListenable: PlayerService.instance.nowPlaying,
            builder: (_, v, __) => v == null
                ? const SizedBox.shrink()
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      // Row (no Align): Align llenaría toda la pantalla en la barra inferior.
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: NowPlayingChip(
                              onOpen: (v) => openPlaying(
                                context,
                                widget.store,
                                widget.store.items.firstWhere((e) => e.id == v.id, orElse: () => v),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// Cajón de madera con discos asomando y el nombre en la tapa.
class _CrateTile extends StatelessWidget {
  const _CrateTile({
    required this.label,
    required this.count,
    required this.singles,
    required this.covers,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final int count;
  final bool singles;
  final List<Vinyl> covers;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final withArt = covers.where((v) => v.coverUrl != null).toList();
    final show = (withArt.isNotEmpty ? withArt : covers).take(4).toList();
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final boxH = w * 0.62;
          final s = w * 0.5;
          return Stack(
            children: [
              // Discos asomando por arriba del cajón.
              for (var i = 0; i < show.length; i++)
                Positioned(
                  left: w * (0.08 + 0.12 * i),
                  top: w * 0.03 + (i.isOdd ? w * 0.015 : 0),
                  width: s,
                  height: s,
                  child: Transform.rotate(
                    angle: (i - 1.5) * 0.035,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        boxShadow: [BoxShadow(color: Colors.black87, blurRadius: 4)],
                      ),
                      child: CoverArt(vinyl: show[i], radius: 2),
                    ),
                  ),
                ),
              if (show.isEmpty)
                Positioned(
                  left: w * 0.2,
                  top: w * 0.05,
                  width: s,
                  height: s,
                  child: const DecoratedBox(
                    decoration: BoxDecoration(color: Color(0xFF1A1A1A)),
                  ),
                ),
              // Frente del cajón.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: boxH,
                child: CustomPaint(
                  painter: _CratePainter(),
                  child: Center(
                    child: Container(
                      width: w * 0.62,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBF2),
                        borderRadius: BorderRadius.circular(4),
                        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            label,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: titleFont,
                              color: Color(0xFF2B2118),
                              fontSize: 13,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            singles ? '$count temas' : '$count discos',
                            style: const TextStyle(color: Color(0xFF6B5846), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Cajón pintado: frente claro con listones de madera a los lados.
class _CratePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final body = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(5));
    canvas.drawRRect(body.shift(const Offset(0, 3)), Paint()..color = Colors.black54);
    canvas.drawRRect(body, Paint()..color = const Color(0xFFE9E2D3));

    // Listones de madera a los lados y base.
    final wood = Paint()..color = const Color(0xFFB98558);
    final dark = Paint()
      ..color = const Color(0xFF8A5F3A)
      ..strokeWidth = 1;
    final slat = w * 0.1;
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(0, 0, slat, h),
        topLeft: const Radius.circular(5),
        bottomLeft: const Radius.circular(5),
      ),
      wood,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        Rect.fromLTWH(w - slat, 0, slat, h),
        topRight: const Radius.circular(5),
        bottomRight: const Radius.circular(5),
      ),
      wood,
    );
    canvas.drawRect(Rect.fromLTWH(0, h - h * 0.09, w, h * 0.09), wood);
    for (var y = h * 0.2; y < h; y += h * 0.2) {
      canvas.drawLine(Offset(0, y), Offset(slat, y), dark);
      canvas.drawLine(Offset(w - slat, y), Offset(w, y), dark);
    }
    // Borde superior del cajón.
    canvas.drawRect(Rect.fromLTWH(slat, 0, w - 2 * slat, h * 0.05), Paint()..color = const Color(0xFFCFC5B1));
  }

  @override
  bool shouldRepaint(covariant _CratePainter old) => false;
}


/// Mueble de madera para cassettes (ranuras horizontales, 3 columnas):
/// solo se ven los cassettes que hay; las demás ranuras quedan vacías.
class _CabinetTile extends StatelessWidget {
  const _CabinetTile({
    required this.label,
    required this.covers,
    required this.onTap,
    this.onLongPress,
  });

  final String label;
  final List<Vinyl> covers;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  static const _cols = 3;
  static const _rows = 8;

  static const _papers = <(Color, Color)>[
    (Color(0xFFEFE6D2), Color(0xFF1B1B1B)),
    (Color(0xFF16161A), Color(0xFFE8B84A)),
    (Color(0xFF7FA3BF), Color(0xFF10202E)),
    (Color(0xFFC4452F), Color(0xFFFFF2E0)),
    (Color(0xFF1C2B4A), Color(0xFFF2F2F2)),
    (Color(0xFFE8C14A), Color(0xFF1A1A1A)),
    (Color(0xFF3F6B4A), Color(0xFFF4EFE3)),
    (Color(0xFFD9D9D6), Color(0xFF2A2A2A)),
  ];

  Widget _slot(int i) {
    final has = i < covers.length;
    final v = has ? covers[i] : null;
    final pair = has ? _papers[(v!.hue ~/ 45) % _papers.length] : null;
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 1.2, horizontal: 1.5),
        decoration: BoxDecoration(
          color: has ? const Color(0xFF111112) : const Color(0xFF2A1C12),
          borderRadius: BorderRadius.circular(1.5),
          border: Border(
            bottom: BorderSide(color: has ? Colors.black : const Color(0xFFC79A66), width: 1.2),
          ),
        ),
        child: has
            ? Row(
                children: [
                  Container(width: 4, color: pair!.$1.withOpacity(0.9)),
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 1.2, horizontal: 1.5),
                      color: pair.$1,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(left: 3),
                      child: Text(
                        v!.artist.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: TextStyle(
                          color: pair.$2,
                          fontSize: 6.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  Container(width: 4, color: const Color(0xFF2A2A2C)),
                ],
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        children: [
          Positioned.fill(
            bottom: 26,
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF9C6B3F), Color(0xFF6B4527)],
                ),
                boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 5, offset: Offset(0, 3))],
              ),
              child: Container(
                padding: const EdgeInsets.all(2),
                color: const Color(0xFF1A110B),
                child: Row(
                  children: [
                    for (var c = 0; c < _cols; c++) ...[
                      if (c > 0) Container(width: 3, color: const Color(0xFF8A5B33)),
                      Expanded(
                        child: Column(
                          children: [for (var r = 0; r < _rows; r++) _slot(c * _rows + r)],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 0,
            height: 36,
            child: Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBF2),
                borderRadius: BorderRadius.circular(4),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: titleFont, color: Color(0xFF2B2118), fontSize: 13)),
                  Text('${covers.length} cassettes',
                      style: const TextStyle(color: Color(0xFF6B5846), fontSize: 10)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}


/// Tarjeta de una biblioteca en el anillo: cuatro portadas y el nombre.
class HomeCard extends StatelessWidget {
  const HomeCard({required this.label, required this.covers});

  final String label;
  final List<Vinyl> covers;

  @override
  Widget build(BuildContext context) {
    final withArt = covers.where((v) => v.coverUrl != null).toList();
    final show = (withArt.length >= 4 ? withArt : covers).take(4).toList();
    Widget cell(int i) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: i < show.length
                ? (show[i].isTape
                    ? CassetteCard(vinyl: show[i])
                    : ClipRRect(borderRadius: BorderRadius.circular(4), child: CoverArt(vinyl: show[i], radius: 0)))
                : const SizedBox.shrink(),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF17171C),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        children: [
          Expanded(
            child: Column(
              children: [
                Expanded(child: Row(children: [cell(0), cell(1)])),
                Expanded(child: Row(children: [cell(2), cell(3)])),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
        ],
      ),
    );
  }
}
