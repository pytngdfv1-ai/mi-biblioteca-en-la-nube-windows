import '../data/agent_index.dart';
import '../data/library_sync.dart';
import '../data/vinyl_store.dart';
import '../models/vinyl.dart';

/// Cuando Koofr responde 404 el archivo se movió (por ejemplo el agente lo pasó a su disco).
/// Sincroniza la biblioteca al instante y busca el tema por nombre en los discos del mismo artista.
/// Devuelve (disco, índice del tema) si lo encontró en otra parte.
Future<(Vinyl, int)?> relocateTrack(VinylStore store, Vinyl v, int index) async {
  final nombre = index >= 0 && index < v.tracks.length ? v.tracks[index] : (v.tracks.isNotEmpty ? v.tracks.first : v.title);
  String clave(String s) {
    var t = s.replaceAll(RegExp(r'\.(mp3|flac|m4a|wav|ogg|opus|aac|wma)$', caseSensitive: false), '');
    t = t.replaceFirst(RegExp(r'^\s*\d{1,3}\s*[-._)]*\s*'), '');
    return AgentIndex.fold(t);
  }

  try {
    await LibrarySync.syncAll(store);
  } catch (_) {}
  final k = clave(nombre);
  final art = AgentIndex.fold(v.artist);
  if (k.isEmpty) return null;
  for (final c in store.items) {
    if (c.isDivider || !c.hasAudio) continue;
    final a = AgentIndex.fold(c.artist);
    if (a != art && !(a.length >= 4 && art.length >= 4 && (a.contains(art) || art.contains(a)))) continue;
    for (var i = 0; i < c.tracks.length; i++) {
      if (clave(c.tracks[i]) == k && c.trackUrls.length > i && !(c.id == v.id && i == index)) return (c, i);
    }
  }
  return null;
}
