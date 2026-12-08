import 'dart:convert';

import 'package:http/http.dart' as http;

import 'dart:typed_data';

import '../models/vinyl.dart';
import 'agent_index.dart';
import 'album_json.dart';
import 'fetch_bytes.dart';
import 'koofr_settings.dart';

/// Pide a los agentes una corrida de revisión (deja _agente/orden.json; el agente lo toma en su próxima pasada).
class AgentRequest {
  static Future<String> pedir(KoofrSettings a) async {
    final f = a.folder.trim();
    final folders = {f, f.replaceAll('ú', 'u').replaceAll('Ú', 'U'), f.replaceAll('u', 'ú'), 'Musica', 'Música'}.toList();
    final base = Uri.parse(a.baseUrl);
    final body = utf8.encode(jsonEncode({'pendiente': true, 'dry': false, 'pedido': DateTime.now().toUtc().toIso8601String()}));
    try {
      for (final folder in folders) {
        final u = base.replace(pathSegments: [
          ...base.pathSegments.where((s) => s.isNotEmpty),
          ...folder.split('/').where((s) => s.isNotEmpty),
          '_agente',
          'orden.json',
        ]);
        final r = await http.put(u, headers: {...a.headers, 'Content-Type': 'application/json'}, body: body);
        if (r.statusCode >= 200 && r.statusCode < 300) {
          return 'Revisión pedida. Los agentes la toman en su próxima pasada (cada 3 horas) y revisan los discos; luego sincroniza.';
        }
      }
      return 'No se pudo guardar el pedido.';
    } catch (_) {
      return 'Sin conexión.';
    }
  }

  /// Pedido de un disco o tema suelto: lo agrega a _agente/prioridad.json (sin pisar los anteriores).
  static Future<String> pedirDisco(Vinyl v) async {
    final aj = AlbumJson.of(v);
    if (aj == null) return 'Este disco no está en la nube.';
    final ruta = aj.dir.join('/');
    var items = <dynamic>[];
    final prev = await AgentFiles.readJson('prioridad.json');
    items = (prev?['items'] as List?)?.toList() ?? <dynamic>[];
    if (items.any((e) => (e as Map)['ruta'] == ruta)) return 'Ya estaba pedido: el agente lo atiende primero en su próxima corrida.';
    items.add({'ruta': ruta, 'pedido': DateTime.now().toUtc().toIso8601String()});
    final ok = await AgentFiles.writeBytes('prioridad.json', Uint8List.fromList(utf8.encode(jsonEncode({'items': items}))));
    return ok
        ? 'Pedido enviado (${items.length} en cola). El agente lo atiende primero en su próxima corrida; luego sincroniza.'
        : 'No se pudo guardar el pedido en la nube. Revisa que la nube esté conectada y vuelve a intentar.';
  }

  /// Pedido en texto libre: se agrega a _agente/ordenes_texto.json (sin pisar los anteriores).
  static Future<List<Map<String, dynamic>>> ordenesTexto() async {
    final prev = await AgentFiles.readJson('ordenes_texto.json');
    return ((prev?['items'] as List?) ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Future<bool> pedirTexto(String texto) async {
    final items = await ordenesTexto();
    items.add({
      'id': DateTime.now().millisecondsSinceEpoch.toString(),
      'texto': texto.trim(),
      'fecha': DateTime.now().toUtc().toIso8601String(),
      'estado': 'pendiente',
    });
    return AgentFiles.writeBytes('ordenes_texto.json', Uint8List.fromList(utf8.encode(jsonEncode({'items': items}))));
  }
}
