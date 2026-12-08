import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/agent_index.dart';
import '../data/koofr_client.dart';
import '../data/koofr_settings.dart';

/// Dudas y avisos de los agentes: se pueden elegir una o varias y resolver (aceptar una opción,
/// escribir el valor a mano o descartar). Las respuestas quedan en _agente/respuestas.json y el agente las aplica.
class DudasScreen extends StatefulWidget {
  const DudasScreen({super.key, required this.acc});
  final KoofrSettings acc;

  @override
  State<DudasScreen> createState() => _DudasScreenState();
}

class _DudasScreenState extends State<DudasScreen> {
  List<Map<String, dynamic>> _items = [];
  final Set<String> _sel = {};
  final Map<String, Map<String, dynamic>> _resp = {};
  bool _loading = true, _saving = false;
  String _fecha = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final j = await AgentFiles.readJson('dudas.json');
    final r = await AgentFiles.readJson('respuestas.json');
    final pend = <String>{
      for (final e in ((r?['respuestas'] as List?) ?? const [])) (e as Map)['id'] as String
    };
    if (!mounted) return;
    setState(() {
      _fecha = (j?['fecha'] as String?) ?? '';
      _items = ((j?['items'] as List?) ?? const [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .where((e) => !pend.contains(e['id']))
          .toList();
      _loading = false;
    });
  }

  List<Map<String, dynamic>> get _elegidas => _items.where((e) => _sel.contains(e['id'])).toList();

  Future<String?> _pedirValor(String campo, [String ini = '']) {
    final c = TextEditingController(text: ini);
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Valor de $campo'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('Aceptar')),
        ],
      ),
    );
  }

  Future<void> _guardar(List<Map<String, dynamic>> rs) async {
    if (rs.isEmpty) return;
    setState(() => _saving = true);
    var previas = <dynamic>[];
    final r = await AgentFiles.readJson('respuestas.json');
    previas = ((r?['respuestas'] as List?) ?? const []).toList();
    final ids = rs.map((e) => e['id']).toSet();
    previas.removeWhere((e) => ids.contains((e as Map)['id']));
    final out = jsonEncode({'respuestas': [...previas, ...rs]});
    final ok = await AgentFiles.writeBytes('respuestas.json', Uint8List.fromList(utf8.encode(out)));
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _items.removeWhere((e) => ids.contains(e['id']));
        _sel.removeAll(ids.cast<String>());
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? '${rs.length} respuesta(s) guardada(s). El agente las aplica en su próxima pasada.' : 'No se pudo guardar')));
  }

  Future<void> _uno(Map<String, dynamic> it, String accion, [dynamic valor]) =>
      _guardar([{'id': it['id'], 'accion': accion, if (valor != null) 'valor': valor}]);

  Future<void> _manual(Map<String, dynamic> it) async {
    final v = await _pedirValor('${it['campo']}');
    if (v != null && v.isNotEmpty) await _uno(it, 'manual', v);
  }

  Future<void> _aceptarPrimera() => _guardar([
        for (final it in _elegidas)
          if ((it['opciones'] as List?)?.isNotEmpty ?? false)
            {'id': it['id'], 'accion': 'aceptar', 'valor': ((it['opciones'] as List).first as Map)['valor']}
      ]);

  Future<void> _descartarElegidas() => _guardar([
        for (final it in _elegidas) {'id': it['id'], 'accion': 'descartar'}
      ]);

  void _copiar() {
    final l = (_sel.isEmpty ? _items : _elegidas);
    final b = StringBuffer('Ayúdame a resolver estas dudas de los agentes de Mi Biblioteca. Decide el valor correcto de cada una y déjalo cargado en el repo de los agentes (agent/respuestas_claude.json, con el id y la acción aceptar/manual/descartar):\n\n');
    for (final it in l) {
      b.writeln('• [id: ${it['id']}] ${it['artista']} – ${it['album']} (${it['campo']}): ' +
          ((it['opciones'] as List?) ?? const []).map((o) => '${(o as Map)['fuente']}: ${o['valor']}').join(' | '));
    }
    Clipboard.setData(ClipboardData(text: b.toString()));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copiado: pégalo en el chat con Claude')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_sel.isEmpty ? 'Dudas de los agentes' : '${_sel.length} elegida(s)'),
        actions: [
          IconButton(
            tooltip: 'Elegir todas',
            icon: const Icon(Icons.select_all),
            onPressed: () => setState(() => _sel.length == _items.length ? _sel.clear() : _sel.addAll(_items.map((e) => e['id'] as String))),
          ),
          IconButton(tooltip: 'Actualizar', icon: const Icon(Icons.refresh), onPressed: () { setState(() => _loading = true); _load(); }),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(child: Text('Sin dudas pendientes.'))
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(spacing: 8, children: [
                        Text('Del $_fecha · ${_items.length} duda(s)'),
                      ]),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Wrap(spacing: 8, children: [
                      FilledButton.tonalIcon(
                          icon: const Icon(Icons.smart_toy_outlined), label: const Text('Consultar a Claude'), onPressed: _copiar),
                      if (_sel.isNotEmpty) ...[
                        FilledButton.tonal(onPressed: _saving ? null : _aceptarPrimera, child: const Text('Aceptar 1.ª opción')),
                        OutlinedButton(onPressed: _saving ? null : _descartarElegidas, child: const Text('Descartar')),
                      ],
                    ]),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _items.length,
                      itemBuilder: (_, i) {
                        final it = _items[i];
                        final id = it['id'] as String;
                        final ops = ((it['opciones'] as List?) ?? const []).cast<Map>();
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: _sel.contains(id),
                                onChanged: (v) => setState(() => v == true ? _sel.add(id) : _sel.remove(id)),
                                title: Text('${it['artista']} – ${it['album']}'),
                                subtitle: Text('${it['pregunta'] ?? it['campo']}'),
                              ),
                              Wrap(spacing: 6, children: [
                                for (final o in ops)
                                  ActionChip(
                                    label: Text('${o['fuente']}: ${o['valor']}'),
                                    onPressed: _saving ? null : () => _uno(it, 'aceptar', o['valor']),
                                  ),
                                ActionChip(avatar: const Icon(Icons.edit, size: 16), label: const Text('Otro valor'), onPressed: _saving ? null : () => _manual(it)),
                                ActionChip(avatar: const Icon(Icons.close, size: 16), label: const Text('Descartar'), onPressed: _saving ? null : () => _uno(it, 'descartar')),
                              ]),
                            ]),
                          ),
                        );
                      },
                    ),
                  ),
                ]),
    );
  }
}
