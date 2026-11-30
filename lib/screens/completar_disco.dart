import 'package:flutter/material.dart';

import '../data/album_json.dart';
import '../data/completados.dart';
import '../data/disc_lookup.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';

/// Agente local: busca año, sello y géneros de un disco y completa solo lo que falta.
/// Si el disco está en la nube lo guarda en su album.json; si no, guarda el año en la app.
Future<void> completarDisco(BuildContext context, VinylStore store, Vinyl v) async {
  final msg = ScaffoldMessenger.of(context);
  msg.showSnackBar(const SnackBar(content: Text('Buscando datos del disco…'), duration: Duration(seconds: 20)));
  final aj = AlbumJson.of(v);
  final cur = aj == null ? <String, dynamic>{} : await aj.read();
  final d = await DiscLookup.find((cur['artista'] as String?) ?? v.artist, (cur['titulo'] as String?) ?? v.title);
  msg.hideCurrentSnackBar();
  bool vacio(dynamic x) => x == null || x == '' || x == 0 || (x is List && x.isEmpty);
  final ch = <String, dynamic>{};
  if (vacio(cur['año']) && d.year != null && (aj != null || v.year <= 0)) ch['año'] = d.year;
  if (vacio(cur['sello']) && (d.label ?? '').isNotEmpty) ch['sello'] = d.label;
  if (vacio(cur['generos']) && d.genres.isNotEmpty) ch['generos'] = d.genres;
  if (ch.isEmpty) {
    msg.showSnackBar(SnackBar(content: Text(d.isEmpty ? 'No encontré datos de este disco' : 'Ya tiene todo lo que encontré')));
    return;
  }
  var ok = true;
  if (aj != null) {
    try {
      ok = await aj.save(ch);
    } catch (_) {
      ok = false;
    }
  }
  if (ok) await Completados.add(v.artist, v.title, ch, d.sources, aj != null);
  if (ok && ch['año'] != null) await store.setMeta(v.id, year: ch['año'] as int);
  final txt = ch.entries.map((e) => '${e.key}: ${e.value is List ? (e.value as List).join(", ") : e.value}').join(' · ');
  msg.showSnackBar(SnackBar(
      content: Text(ok ? 'Completado (${d.sources.join(', ')}) — $txt${aj == null ? ' · el disco no está en la nube: solo se guardó el año' : ''}' : 'No se pudo guardar'),
      duration: const Duration(seconds: 8)));
}
