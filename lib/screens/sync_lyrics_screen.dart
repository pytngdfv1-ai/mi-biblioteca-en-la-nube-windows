import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../audio/player_service.dart';
import '../data/album_json.dart';
import '../data/lyrics.dart';
import '../models/vinyl.dart';

/// Sincroniza a mano la letra de un tema: suena la canción y se toca al empezar cada línea.
/// Guarda Letras/<tema>.lrc en la nube y en el móvil.
class SyncLyricsScreen extends StatefulWidget {
  const SyncLyricsScreen({super.key, required this.vinyl, required this.track, required this.lines});

  final Vinyl vinyl;
  final int track;
  final List<String> lines;

  @override
  State<SyncLyricsScreen> createState() => _SyncLyricsScreenState();
}

class _SyncLyricsScreenState extends State<SyncLyricsScreen> {
  final _audio = PlayerService.instance;
  late final List<String> _lines = widget.lines.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  final List<Duration> _marks = [];
  double _react = 0.25; // segundos de reacción que se restan a cada toque
  bool _saving = false;
  bool _started = false;

  Vinyl get v => widget.vinyl;
  bool get _done => _marks.length >= _lines.length;
  bool get _sonando => _audio.nowPlaying.value?.id == v.id && (_audio.player.currentIndex ?? 0) == widget.track;

  Future<void> _empezar() async {
    if (!_sonando) {
      _msg('Primero reproduce este tema en el reproductor');
      return;
    }
    await _audio.player.seek(Duration.zero);
    await _audio.player.play();
    setState(() {
      _started = true;
      _marks.clear();
    });
  }

  void _marcar() {
    if (!_started || _done) return;
    final ms = (_audio.player.position.inMilliseconds - (_react * 1000).round()).clamp(0, 1 << 30);
    final prev = _marks.isEmpty ? Duration.zero : _marks.last;
    final t = Duration(milliseconds: ms);
    setState(() => _marks.add(t < prev ? prev : t));
    if (_done) _audio.player.pause();
  }

  void _deshacer() {
    if (_marks.isEmpty) return;
    setState(() => _marks.removeLast());
    final t = _marks.isEmpty ? Duration.zero : _marks.last;
    _audio.player.seek(t - const Duration(seconds: 2) < Duration.zero ? Duration.zero : t - const Duration(seconds: 2));
  }

  String _lrc() {
    final b = StringBuffer();
    for (var i = 0; i < _marks.length && i < _lines.length; i++) {
      final m = _marks[i].inMilliseconds;
      final mm = (m ~/ 60000).toString().padLeft(2, '0');
      final ss = ((m % 60000) / 1000).toStringAsFixed(2).padLeft(5, '0');
      b.writeln('[$mm:$ss]${_lines[i]}');
    }
    return b.toString();
  }

  Future<void> _guardar() async {
    setState(() => _saving = true);
    final texto = _lrc();
    final (l, _, _) = LyricsService.parseText(texto);
    await LyricsService.save(v.artist, v.tracks[widget.track], l);
    var nube = false;
    try {
      final aj = AlbumJson.of(v);
      if (aj != null && widget.track < v.trackUrls.length) {
        final file = aj.client.relSegments(v.trackUrls[widget.track]).last;
        final stem = file.contains('.') ? file.substring(0, file.lastIndexOf('.')) : file;
        nube = await aj.client.putBytes([...aj.dir, 'Letras'], '$stem.lrc', Uint8List.fromList(utf8.encode(texto)), type: 'text/plain');
      }
    } catch (_) {}
    if (!mounted) return;
    _msg(nube ? 'Letra sincronizada guardada en la app y en la nube' : 'Guardada en la app (no se pudo subir a la nube)');
    Navigator.of(context).pop(true);
  }

  void _msg(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  @override
  Widget build(BuildContext context) {
    final i = _marks.length;
    String linea(int k) => k >= 0 && k < _lines.length ? _lines[k] : '';
    return Scaffold(
      appBar: AppBar(title: const Text('Sincronizar letra')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            Text(v.tracks[widget.track], style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 4),
            Text(
              !_started
                  ? 'Reproduce el tema y toca «Empezar». Después toca el botón grande justo cuando empiece cada línea.'
                  : _done
                      ? 'Listo: ${_marks.length} líneas marcadas'
                      : 'Línea ${i + 1} de ${_lines.length}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(linea(i - 1), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38, fontSize: 14)),
                const SizedBox(height: 18),
                Text(_done ? '✔' : linea(i), textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 18),
                Text(linea(i + 1), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white54, fontSize: 15)),
              ]),
            ),
            Row(children: [
              const Text('Reacción', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Expanded(
                child: Slider(
                  value: _react,
                  min: 0,
                  max: 0.8,
                  divisions: 16,
                  label: '${_react.toStringAsFixed(2)} s',
                  onChanged: (x) => setState(() => _react = x),
                ),
              ),
              Text('${_react.toStringAsFixed(2)} s', style: const TextStyle(fontSize: 12)),
            ]),
            Row(children: [
              IconButton(
                tooltip: 'Atrás 5 s',
                icon: const Icon(Icons.replay_5),
                onPressed: () => _audio.player.seek(_audio.player.position - const Duration(seconds: 5) < Duration.zero ? Duration.zero : _audio.player.position - const Duration(seconds: 5)),
              ),
              StreamBuilder<bool>(
                stream: _audio.player.playingStream,
                builder: (_, s) => IconButton(
                  icon: Icon((s.data ?? false) ? Icons.pause : Icons.play_arrow),
                  onPressed: () => (s.data ?? false) ? _audio.player.pause() : _audio.player.play(),
                ),
              ),
              TextButton.icon(onPressed: _marks.isEmpty ? null : _deshacer, icon: const Icon(Icons.undo), label: const Text('Deshacer')),
              const Spacer(),
              if (_started)
                TextButton(onPressed: _empezar, child: const Text('Reiniciar')),
            ]),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 84,
              child: _done
                  ? FilledButton.icon(
                      onPressed: _saving ? null : _guardar,
                      icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save),
                      label: const Text('Guardar letra sincronizada', style: TextStyle(fontSize: 18)),
                    )
                  : FilledButton(
                      onPressed: _started ? _marcar : _empezar,
                      child: Text(_started ? 'AHORA' : 'Empezar', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}
