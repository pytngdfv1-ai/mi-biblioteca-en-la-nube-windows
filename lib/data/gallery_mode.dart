import 'package:shared_preferences/shared_preferences.dart';

/// Galería normal (plana) o 3D, guardada por medio ('cd', 'cass', 'vinyl').
class GalleryMode {
  static Future<bool> is3d(String kind) async {
    try {
      return (await SharedPreferences.getInstance()).getBool('gallery3d_$kind') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> set3d(String kind, bool on) async {
    try {
      await (await SharedPreferences.getInstance()).setBool('gallery3d_$kind', on);
    } catch (_) {}
  }
}
