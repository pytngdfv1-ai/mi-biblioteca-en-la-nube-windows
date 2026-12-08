import 'dart:async';

import 'package:flutter/material.dart';

import '../audio/player_service.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';
import '../screens/library_actions.dart';
import '../screens/home_screen.dart';
import '../screens/search_screen.dart';
import '../theme.dart';
import 'now_playing_chip.dart';

/// Marco global: mini reproductor siempre visible y barra inferior
/// (Inicio, Bibliotecas, Buscar, Ajustes). Se oculta dentro de los reproductores a pantalla completa.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.child});
  final Widget child;

  static final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();
  static VinylStore? store;
  static VoidCallback? onLibraries;

  /// Se activa cuando entra la pantalla de inicio (no durante la carga).
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  static final ValueNotifier<int> _hidden = ValueNotifier<int>(0);
  static final ValueNotifier<bool> atRoot = ValueNotifier<bool>(true);

  static void hide() => scheduleMicrotask(() => _hidden.value++);
  static void show() => scheduleMicrotask(() => _hidden.value = _hidden.value > 0 ? _hidden.value - 1 : 0);

  static final NavigatorObserver observer = _Obs();

  static void _sync() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = navKey.currentState;
      if (s != null) atRoot.value = !s.canPop();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: enabled,
      builder: (_, on, __) => ValueListenableBuilder<int>(
        valueListenable: _hidden,
        builder: (_, h, __) {
          if (!on || h > 0 || MediaQuery.viewInsetsOf(context).bottom > 0) return child;
          return Column(children: [
            Expanded(child: MediaQuery.removePadding(context: context, removeBottom: true, child: child)),
            const _Bars(),
          ]);
        },
      ),
    );
  }
}

class _Obs extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => AppShell._sync();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => AppShell._sync();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => AppShell._sync();
}

class _Bars extends StatelessWidget {
  const _Bars();

  NavigatorState? get _nav => AppShell.navKey.currentState;

  void _home() => _nav?.popUntil((r) => r.isFirst);

  void _libs() {
    _home();
    AppShell.onLibraries?.call();
  }

  void _search() {
    final s = AppShell.store;
    if (s == null) return;
    _home();
    _nav?.push(MaterialPageRoute<void>(builder: (_) => SearchScreen(store: s)));
  }

  void _settings() {
    final ctx = AppShell.navKey.currentContext;
    final s = AppShell.store;
    if (ctx == null || s == null) return;
    showModalBottomSheet<void>(
      context: ctx,
      backgroundColor: const Color(0xFF15171A),
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final e in homeMenuEntries)
            e.key == '-'
                ? const Divider(height: 1)
                : ListTile(
                    dense: true,
                    title: Text(e.label),
                    onTap: () {
                      Navigator.of(c).pop();
                      final cx = AppShell.navKey.currentContext;
                      if (cx != null) runHomeAction(cx, s, e.key);
                    },
                  ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppShell.store;
    return Material(
      color: const Color(0xFF101113),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (s != null)
            ValueListenableBuilder<Vinyl?>(
              valueListenable: PlayerService.instance.nowPlaying,
              builder: (_, v, __) => Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Flexible(
                    child: NowPlayingChip(
                      onOpen: (v) {
                        final ctx = AppShell.navKey.currentContext;
                        if (ctx != null) openPlaying(ctx, s, s.items.firstWhere((e) => e.id == v.id, orElse: () => v));
                      },
                    ),
                  ),
                ]),
              ),
            ),
          ValueListenableBuilder<bool>(
            valueListenable: AppShell.atRoot,
            builder: (_, root, __) => Row(children: [
              _Item(icon: Icons.home_outlined, label: 'Inicio', on: root, onTap: _home),
              _Item(icon: Icons.library_music_outlined, label: 'Bibliotecas', onTap: _libs),
              _Item(icon: Icons.search, label: 'Buscar', onTap: _search),
              _Item(icon: Icons.settings_outlined, label: 'Ajustes', onTap: _settings),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({required this.icon, required this.label, required this.onTap, this.on = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = on ? AppColors.gold : Colors.white60;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 22, color: c),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: c)),
          ]),
        ),
      ),
    );
  }
}
