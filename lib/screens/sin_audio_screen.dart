import 'package:flutter/material.dart';

import '../data/agent_index.dart';
import '../data/koofr_client.dart';
import '../data/koofr_settings.dart';
import 'cloud_explorer_screen.dart';

/// Carpetas de artista o disco que tienen archivos (portadas, fichas…) pero ninguna música.
/// La lista la arma el agente; cada vez que se abre esta pantalla se vuelve a comprobar en la nube
/// y las carpetas que ya tienen audio (o ya no existen) desaparecen de la lista.
class SinAudioScreen extends StatefulWidget {
  const SinAudioScreen({super.key, required this.acc});
  final KoofrSettings acc;

  @override
  State<SinAudioScreen> createState() => _SinAudioScreenState();
}

class _SinAudioScreenState extends State<SinAudioScreen> {
  static const _audio = ['.flac', '.mp3', '.m4a', '.mp4', '.ogg', '.opus', '.wav', '.aac'];
  late final KoofrClient _c = KoofrClient(widget.acc);
  List<String> _items = [];
  bool _loading = true;
  String _fecha = '';
  int _corregidas = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<String> _segs(String p) => p.split('/').where((s) => s.isNotEmpty).toList();

  /// ¿Hay algún audio dentro de la carpeta (hasta 3 niveles)? null si la carpeta ya no existe.
  Future<bool?> _tieneAudio(List<String> segs, [int depth = 0]) async {
    List<CloudEntry> l;
    try {
      l = await _c.browse(segs);
    } catch (_) {
      return null;
    }
    if (l.any((e) => !e.isDir && _audio.any(e.name.toLowerCase().endsWith))) return true;
    if (depth >= 3) return false;
    for (final d in l.where((e) => e.isDir && !e.name.startsWith(RegExp('[_.]')))) {
      if (await _tieneAudio([...segs, d.name], depth + 1) == true) return true;
    }
    return false;
  }

  Future<void> _load() async {
    final j = await AgentFiles.readJson('sin_audio.json');
    final todas = ((j?['items'] as List?) ?? const []).map((e) => (e as Map)['ruta'] as String).toList();
    final quedan = <String>[];
    var fix = 0;
    for (final r in todas.take(80)) {
      final t = await _tieneAudio(_segs(r));
      if (t == false) {
        quedan.add(r);
      } else {
        fix++;
      }
    }
    if (!mounted) return;
    setState(() {
      _items = quedan;
      _fecha = (j?['fecha'] as String?) ?? '';
      _corregidas = fix;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Carpetas sin audio'), actions: [
        IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() => _loading = true);
              _load();
            }),
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    _items.isEmpty
                        ? 'No hay carpetas sin audio.'
                        : '${_items.length} carpetas con portadas o fichas pero sin música. Tócalas para ver su contenido. '
                            'Se comprueban de nuevo cada vez que abres esta pantalla.'
                            '${_corregidas > 0 ? '\n$_corregidas ya se corrigieron y salieron de la lista.' : ''}'
                            '${_fecha.isEmpty ? '' : '\nLista del agente: $_fecha'}'),
              ),
              for (final r in _items)
                ListTile(
                  leading: const Icon(Icons.folder_off_outlined),
                  title: Text(_segs(r).last),
                  subtitle: Text(_segs(r).sublist(0, _segs(r).length - 1).join(' / ')),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => CloudExplorerScreen(account: widget.acc, initialPath: _segs(r)))),
                ),
            ]),
    );
  }
}
