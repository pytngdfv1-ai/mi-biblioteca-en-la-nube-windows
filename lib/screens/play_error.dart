import 'package:flutter/material.dart';

import '../data/album_json.dart';
import '../models/vinyl.dart';
import 'cloud_explorer_screen.dart';

/// Aviso de «No se pudo reproducir» con el botón «Ver carpeta»: abre el explorador de la nube
/// directamente en la carpeta del disco para ver su contenido (archivos, nombres, formatos).
void showPlayError(BuildContext context, Vinyl v, [String? detalle]) {
  final aj = AlbumJson.of(v);
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(detalle == null ? 'No se pudo reproducir' : 'No se pudo reproducir: $detalle'),
    duration: const Duration(seconds: 10),
    action: aj == null
        ? null
        : SnackBarAction(
            label: 'Ver carpeta',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => CloudExplorerScreen(account: aj.account, initialPath: aj.dir),
            )),
          ),
  ));
}
