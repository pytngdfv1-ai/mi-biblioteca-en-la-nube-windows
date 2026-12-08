import 'package:flutter/material.dart';

/// Zoom de entrada/salida: la pantalla anterior se agranda hacia el punto tocado (el icono) y la nueva se revela
/// desde ahí; al volver, el movimiento inverso. Las rutas con nombre 'sin-zoom' usan la transición normal.
class ZoomNav {
  static Offset? origin;

  static Widget root(Widget child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) => origin = e.position,
        child: child,
      );
}

class ZoomTransitions extends PageTransitionsBuilder {
  const ZoomTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (route.settings.name == 'sin-zoom' || route.fullscreenDialog) {
      return const FadeUpwardsPageTransitionsBuilder().buildTransitions(route, context, animation, secondaryAnimation, child);
    }
    final size = MediaQuery.sizeOf(context);
    final o = ZoomNav.origin ?? Offset(size.width / 2, size.height / 2);
    final align = Alignment(
      (o.dx / size.width * 2 - 1).clamp(-1.0, 1.0),
      (o.dy / size.height * 2 - 1).clamp(-1.0, 1.0),
    );
    final entra = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final sale = CurvedAnimation(parent: secondaryAnimation, curve: Curves.easeInCubic, reverseCurve: Curves.easeOutCubic);
    return ScaleTransition(
      scale: Tween<double>(begin: 1, end: 2.2).animate(sale),
      alignment: align,
      child: FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0).animate(CurvedAnimation(parent: secondaryAnimation, curve: const Interval(0, .8))),
        child: ScaleTransition(
          scale: Tween<double>(begin: .15, end: 1).animate(entra),
          alignment: align,
          child: FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: const Interval(0, .7, curve: Curves.easeOut)),
            child: child,
          ),
        ),
      ),
    );
  }
}
