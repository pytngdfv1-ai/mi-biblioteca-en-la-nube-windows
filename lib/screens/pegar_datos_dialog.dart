import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

/// Lee un resumen «Campo: valor» (de Gemini, ChatGPT, Claude…) y devuelve los campos reconocidos.
/// Usa el bloque «Resumen listo para copiar» si existe; ignora los valores vacíos o con «?».
Map<String, String> parseResumen(String texto) {
  var t = texto;
  final i = RegExp(r'resumen\s+listo\s+para\s+copiar', caseSensitive: false).firstMatch(t);
  if (i != null) {
    t = t.substring(i.end);
    final fin = RegExp(r'^\s*#{1,6}\s', multiLine: true).firstMatch(t);
    if (fin != null) t = t.substring(0, fin.start);
  }
  const claves = {
    'titulo': 'titulo', 'título': 'titulo', 'tema': 'titulo', 'album': 'album', 'álbum': 'album', 'disco': 'album',
    'artista': 'artista',
    'año': 'año', 'ano': 'año',
    'sello': 'sello', 'sello discográfico': 'sello',
    'generos': 'generos', 'géneros': 'generos', 'genero': 'generos', 'género': 'generos',
    'pais': 'pais', 'país': 'pais',
  };
  final out = <String, String>{};
  final re = RegExp(r'^[\s\-\*•>]*\**\s*([A-Za-zÁÉÍÓÚáéíóúñÑ ]+?)\s*\**\s*:\s*\**\s*(.+?)\s*\**\s*$', multiLine: true);
  for (final m in re.allMatches(t)) {
    final k = claves[m.group(1)!.trim().toLowerCase()];
    var v = m.group(2)!.replaceAll(RegExp(r'[`*_]'), '').trim();
    if (k == null || v.isEmpty || v == '?' || v.toLowerCase() == 'n/a') continue;
    if (k == 'año') {
      final y = RegExp(r'(19|20)\d{2}').firstMatch(v);
      if (y == null) continue;
      v = y.group(0)!;
    }
    if (k == 'pais') v = v.toUpperCase().length == 2 ? v.toUpperCase() : v;
    out[k] = v;
  }
  return out;
}

const _nombres = {'album': 'Álbum', 'titulo': 'Título', 'artista': 'Artista', 'año': 'Año', 'sello': 'Sello', 'generos': 'Géneros', 'pais': 'País'};

/// Cuadro para pegar o subir los datos de un disco. Devuelve los campos a aplicar (sobrescriben).
Future<Map<String, String>?> pegarDatosDialog(BuildContext context, Map<String, String> actual, {String inicial = ''}) {
  return showDialog<Map<String, String>>(
    context: context,
    builder: (_) => _PegarDatos(actual: actual, inicial: inicial),
  );
}

class _PegarDatos extends StatefulWidget {
  const _PegarDatos({required this.actual, this.inicial = ''});
  final Map<String, String> actual;
  final String inicial;

  @override
  State<_PegarDatos> createState() => _PegarDatosState();
}

class _PegarDatosState extends State<_PegarDatos> {
  final _ctl = TextEditingController();
  Map<String, String> _p = {};

  @override
  void initState() {
    super.initState();
    _ctl.text = widget.inicial;
    _p = parseResumen(widget.inicial);
    _ctl.addListener(() => setState(() => _p = parseResumen(_ctl.text)));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _file() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final b = r?.files.single.bytes;
    if (b != null) _ctl.text = utf8.decode(b, allowMalformed: true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pegar o subir datos'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Pega el resumen (Título, Artista, Año, Sello, Géneros, País) o sube el archivo .md.',
                style: TextStyle(fontSize: 12, color: Colors.white60)),
            const SizedBox(height: 8),
            TextField(controller: _ctl, minLines: 4, maxLines: 8, decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '- Año: 2015\n- Sello: …')),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _file, icon: const Icon(Icons.upload_file), label: const Text('Elegir archivo'))),
            if (_ctl.text.isNotEmpty && _p.isEmpty) const Text('No reconocí ningún campo.', style: TextStyle(color: Colors.redAccent)),
            for (final e in _p.entries)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${_nombres[e.key]}: ${(widget.actual[e.key] ?? '').isEmpty ? '(vacío)' : widget.actual[e.key]}  →  ${e.value}'),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _p.isEmpty ? null : () => Navigator.pop(context, _p), child: const Text('Aplicar')),
      ],
    );
  }
}
