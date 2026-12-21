import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// En Windows no hay nivel real del audio: [real] queda en false y las pantallas
/// usan su animación simulada. Misma interfaz que en Android.
class Levels {
  static final ValueNotifier<double> level = ValueNotifier<double>(0);
  static double peak = 0;
  static bool real = false;
  static bool get live => false;

  /// Espectro real: en Windows no hay; queda vacío y liveFft en false (las pantallas simulan).
  static final ValueNotifier<List<double>> bands = ValueNotifier<List<double>>(const []);
  static bool get liveFft => false;

  static Future<void> init(AudioPlayer p) async {}
}
