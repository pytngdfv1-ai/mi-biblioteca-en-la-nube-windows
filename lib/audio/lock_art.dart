import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'dart:ui';
import 'package:path_provider/path_provider.dart';

import '../data/fetch_bytes.dart';
import '../data/play_mode.dart';
import '../data/thumb_cache.dart';
import '../models/vinyl.dart';

/// Carátula de la pantalla de bloqueo: dibuja el medio en el que suena el álbum
/// (disco, CD o casete) con la portada puesta en su etiqueta.
class LockArt {
  static final Map<String, Uri> _cache = {};
  static const _s = 640.0;

  /// style: 'disc' | 'cd' | 'tape' | null (portada sin adornos).
  static String? styleFor(Vinyl v) {
    final m = ViewMode.playingId == v.id ? ViewMode.playingMode : null;
    return switch (m) {
      PlayMode.cassette || PlayMode.walkman => 'tape',
      PlayMode.cd => 'cd',
      PlayMode.disc => 'disc',
      PlayMode.ipod || PlayMode.reel || PlayMode.classic => null,
      null => v.isTape ? 'tape' : 'disc',
    };
  }

  static Future<Uri?> render(Vinyl v) async {
    final style = styleFor(v);
    if (style == null) return null;
    final key = '${v.id}|$style';
    final hit = _cache[key];
    if (hit != null) return hit;
    try {
      final cover = await _cover(v.coverUrl);
      if (cover == null) return null;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec, const Rect.fromLTWH(0, 0, _s, _s));
      c.drawRect(
        const Rect.fromLTWH(0, 0, _s, _s),
        Paint()..shader = ui.Gradient.radial(const Offset(_s / 2, _s / 2), _s * .75, const [Color(0xFF26231F), Color(0xFF0B0B0C)]),
      );
      switch (style) {
        case 'tape':
          _tape(c, cover);
        case 'cd':
          _cd(c, cover);
        default:
          _disc(c, cover);
      }
      final img = await rec.endRecording().toImage(_s.toInt(), _s.toInt());
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) return null;
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/lock_${key.hashCode.toRadixString(16)}.png');
      await f.writeAsBytes(bd.buffer.asUint8List());
      return _cache[key] = Uri.file(f.path);
    } catch (_) {
      return null;
    }
  }

  static Future<ui.Image?> _cover(String? url) async {
    if (url == null || url.isEmpty) return null;
    final Uint8List bytes;
    if (url.startsWith('file:')) {
      bytes = await File(Uri.parse(url).toFilePath()).readAsBytes();
    } else {
      final f = await ThumbCache.get(url);
      bytes = f != null ? await f.readAsBytes() : await fetchBytes(url);
    }
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 400);
    return (await codec.getNextFrame()).image;
  }

  /// Dibuja la portada recortada en círculo.
  static void _circle(Canvas c, ui.Image im, Offset o, double r) {
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: o, radius: r)));
    final side = math.min(im.width, im.height).toDouble();
    c.drawImageRect(
      im,
      Rect.fromLTWH((im.width - side) / 2, (im.height - side) / 2, side, side),
      Rect.fromCircle(center: o, radius: r),
      Paint()..filterQuality = FilterQuality.medium,
    );
    c.restore();
  }

  static void _disc(Canvas c, ui.Image im) {
    const o = Offset(_s / 2, _s / 2);
    c.drawCircle(o, 292, Paint()..color = const Color(0x66000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
    c.drawCircle(o, 288, Paint()..color = const Color(0xFF0A0A0B));
    final g = Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = const Color(0x22FFFFFF);
    for (var r = 130.0; r < 282; r += 6) {
      c.drawCircle(o, r, g);
    }
    // Brillo del vinilo.
    c.drawCircle(
      o,
      288,
      Paint()..shader = ui.Gradient.sweep(o, const [Color(0x00FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF), Color(0x33FFFFFF), Color(0x00FFFFFF)], const [0, .25, .5, .75, 1]),
    );
    _circle(c, im, o, 118);
    c.drawCircle(o, 118, Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = const Color(0x55000000));
    c.drawCircle(o, 9, Paint()..color = const Color(0xFF0E0E0F));
  }

  static void _cd(Canvas c, ui.Image im) {
    const o = Offset(_s / 2, _s / 2);
    c.drawCircle(o, 292, Paint()..color = const Color(0x66000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14));
    c.drawCircle(
      o,
      288,
      Paint()..shader = ui.Gradient.sweep(o, const [Color(0xFFDDE2E8), Color(0xFFB9C2CC), Color(0xFFF4F6F8), Color(0xFFA9B3BE), Color(0xFFDDE2E8)], const [0, .3, .55, .8, 1]),
    );
    _circle(c, im, o, 250);
    c.drawCircle(o, 250, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = const Color(0x33000000));
    c.drawCircle(o, 62, Paint()..color = const Color(0xFFD9DEE3));
    c.drawCircle(o, 24, Paint()..color = const Color(0xFF0B0B0C));
  }

  static void _tape(Canvas c, ui.Image im) {
    const w = 560.0, h = 356.0;
    final r = RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(_s / 2, _s / 2), width: w, height: h), const Radius.circular(22));
    c.drawRRect(r.shift(const Offset(0, 14)), Paint()..color = const Color(0x77000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16));
    c.drawRRect(r, Paint()..color = const Color(0xFF2C2D30));
    // Etiqueta con la portada.
    final lab = RRect.fromRectAndRadius(Rect.fromLTWH(r.left + 28, r.top + 22, w - 56, 150), const Radius.circular(10));
    c.save();
    c.clipRRect(lab);
    final side = math.min(im.width, im.height).toDouble();
    c.drawImageRect(im, Rect.fromLTWH((im.width - side) / 2, (im.height - side) / 2, side, side), lab.outerRect, Paint()..filterQuality = FilterQuality.medium);
    c.restore();
    // Ventana con los carretes.
    final win = RRect.fromRectAndRadius(Rect.fromLTWH(r.left + 110, r.top + 190, w - 220, 100), const Radius.circular(50));
    c.drawRRect(win, Paint()..color = const Color(0xFF0C0C0D));
    for (final x in [win.left + 52, win.right - 52]) {
      final o = Offset(x, win.top + 50);
      c.drawCircle(o, 40, Paint()..color = const Color(0xFF4A3426));
      c.drawCircle(o, 24, Paint()..color = const Color(0xFFE9E9E6));
      c.drawCircle(o, 9, Paint()..color = const Color(0xFF111112));
    }
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(r.left + 150, r.bottom - 46, w - 300, 28), const Radius.circular(8)), Paint()..color = const Color(0xFF1B1C1E));
  }
}
