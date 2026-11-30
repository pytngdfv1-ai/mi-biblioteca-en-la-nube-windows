import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Historial local de lo que el botón «Completar datos» ha rellenado (los últimos 100).
class Completados {
  static const _k = 'completados_v1';

  static Future<List<Map<String, dynamic>>> list() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_k);
      if (raw == null) return [];
      return (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> add(String artista, String titulo, Map<String, dynamic> campos, List<String> fuentes, bool enNube) async {
    try {
      final l = await list();
      l.insert(0, {
        'f': DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' '),
        'artista': artista,
        'titulo': titulo,
        'campos': campos,
        'fuentes': fuentes,
        'nube': enNube,
      });
      final p = await SharedPreferences.getInstance();
      await p.setString(_k, jsonEncode(l.take(100).toList()));
    } catch (_) {}
  }
}
