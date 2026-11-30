import 'package:flutter/material.dart';

import '../data/completados.dart';

/// Lo que el botón «Completar datos» rellenó en cada disco (más recientes primero).
class CompletadosScreen extends StatelessWidget {
  const CompletadosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Completados desde la app')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: Completados.list(),
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final l = s.data!;
          if (l.isEmpty) return const Center(child: Text('Todavía no completaste ningún disco con el botón.'));
          return ListView.separated(
            itemCount: l.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final e = l[i];
              final campos = (e['campos'] as Map).entries.map((x) => '${x.key}: ${x.value is List ? (x.value as List).join(", ") : x.value}').join(' · ');
              return ListTile(
                title: Text('${e['artista']} – ${e['titulo']}'),
                subtitle: Text('$campos\n${e['f']} · ${(e['fuentes'] as List).join(", ")}${e['nube'] == true ? '' : ' · fuera de la nube'}'),
                isThreeLine: true,
              );
            },
          );
        },
      ),
    );
  }
}
