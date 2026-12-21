import 'package:flutter/material.dart';

import '../data/agent_index.dart';
import '../data/koofr_client.dart';
import '../data/koofr_settings.dart';

/// Originales mal ubicados que el agente ya copió (y verificó) a su lugar correcto.
/// Aquí se eligen y se BORRAN de la nube. Antes de cada borrado se vuelve a comprobar
/// que la copia bien colocada exista con el mismo tamaño.
class MalUbicadosScreen extends StatefulWidget {
  const MalUbicadosScreen({super.key, required this.acc});
  final KoofrSettings acc;

  @override
  State<MalUbicadosScreen> createState() => _MalUbicadosScreenState();
}

class _MalUbicadosScreenState extends State<MalUbicadosScreen> {
  static const _audio = ['.flac', '.mp3', '.m4a', '.mp4', '.ogg', '.opus', '.wav', '.aac'];
  late final KoofrClient _c = KoofrClient(widget.acc);
  List<Map<String, dynamic>> _items = [];
  final Set<String> _sel = {};
  bool _loading = true;
  bool _busy = false;
  String _fecha = '';
  String _prog = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final j = await AgentFiles.readJson('mal_ubicados.json');
    if (!mounted) return;
    setState(() {
      _items = ((j?['items'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      _fecha = (j?['fecha'] as String?) ?? '';
      _sel.clear();
      _loading = false;
    });
  }

  List<String> _segs(String p) => p.split('/').where((s) => s.isNotEmpty).toList();
  bool _isAudio(String n) => _audio.any(n.toLowerCase().endsWith);

  Future<Map<String, int>> _files(List<String> segs) async {
    final l = await _c.browse(segs);
    return {for (final e in l) if (!e.isDir) e.name: e.size};
  }

  /// Vuelve a comprobar en la nube que la copia bien colocada existe con el mismo tamaño.
  Future<bool> _verificar(Map<String, dynamic> it) async {
    final o = _segs(it['origen'] as String);
    final d = _segs(it['destino'] as String);
    if (it['tipo'] == 'tema') {
      final fo = await _files(o.sublist(0, o.length - 1));
      final fd = await _files(d.sublist(0, d.length - 1));
      final so = fo[o.last];
      return so != null && so > 0 && fd[d.last] == so;
    }
    final fo = await _files(o);
    final fd = await _files(d);
    final audios = fo.entries.where((e) => _isAudio(e.key)).toList();
    return audios.isNotEmpty && audios.every((e) => e.value > 0 && fd[e.key] == e.value);
  }

  Future<void> _borrar() async {
    final sel = _items.where((i) => _sel.contains(i['origen'])).toList();
    if (sel.isEmpty) return;
    final carpetas = sel.where((i) => i['tipo'] == 'carpeta').length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Borrar de la nube (${sel.length})'),
        content: Text('Se borran los originales mal colocados; la copia bien colocada queda. '
            'Antes de cada uno se comprueba que la copia exista con el mismo tamaño.'
            '${carpetas > 0 ? '\n\nEn $carpetas carpeta(s) se borra TODO su contenido (también portadas, libreto y otros archivos que no sean música).' : ''}'
            '\n\nNo se puede deshacer.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Borrar')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    var hechos = 0, omitidos = 0;
    for (final (i, it) in sel.indexed) {
      if (mounted) setState(() => _prog = '${i + 1}/${sel.length}');
      try {
        if (!await _verificar(it)) {
          omitidos++;
          continue;
        }
        await _c.remove(_segs(it['origen'] as String), isDir: it['tipo'] == 'carpeta');
        hechos++;
        _items.removeWhere((x) => x['origen'] == it['origen']);
        _sel.remove(it['origen']);
      } catch (_) {
        omitidos++;
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _prog = '';
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Borrados $hechos' + (omitidos > 0 ? ' · omitidos $omitidos (la copia no se pudo verificar)' : ''))));
  }

  @override
  Widget build(BuildContext context) {
    final todos = _items.isNotEmpty && _sel.length == _items.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mal ubicados'),
        actions: [
          if (_items.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        if (todos) {
                          _sel.clear();
                        } else {
                          _sel.addAll(_items.map((i) => i['origen'] as String));
                        }
                      }),
              child: Text(todos ? 'Quitar todos' : 'Seleccionar todos'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(child: Text('Nada por borrar.'))
              : Column(children: [
                  if (_fecha.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text('Lista del agente: $_fecha. Solo salen los que ya están copiados en su lugar.',
                          style: const TextStyle(fontSize: 12, color: Colors.white60)),
                    ),
                  Expanded(
                    child: ListView(children: [
                      for (final it in _items)
                        CheckboxListTile(
                          dense: true,
                          value: _sel.contains(it['origen']),
                          onChanged: _busy
                              ? null
                              : (v) => setState(() => v == true ? _sel.add(it['origen'] as String) : _sel.remove(it['origen'])),
                          title: Text('${it['tipo'] == 'carpeta' ? '📁' : '🎵'} ${it['origen']}',
                              style: const TextStyle(fontSize: 13, color: Color(0xFFFF8A80))),
                          subtitle: Text('✅ ${it['destino']}', style: const TextStyle(fontSize: 12, color: Color(0xFF9CCC65))),
                        ),
                    ]),
                  ),
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          icon: const Icon(Icons.delete_outline),
                          label: Text(_busy ? 'Borrando $_prog…' : 'Borrar de la nube (${_sel.length})'),
                          onPressed: _busy || _sel.isEmpty ? null : _borrar,
                        ),
                      ),
                    ),
                  ),
                ]),
    );
  }
}
