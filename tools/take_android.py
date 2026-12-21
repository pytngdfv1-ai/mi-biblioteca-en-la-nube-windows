#!/usr/bin/env python3
"""Toma un archivo de Android en un commit y le aplica las adaptaciones de escritorio.
Uso: python3 tools/take_android.py ANDROID_DIR COMMIT ruta [ruta...]"""
import subprocess, sys, os
a, c, *paths = sys.argv[1:]
W = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for p in paths:
    s = subprocess.check_output(['git', '-C', a, 'show', f'{c}:{p}']).decode('utf-8')
    s = s.replace('HapticFeedback.', 'Haptic.').replace('Teléfono', 'Este equipo').replace('teléfono', 'equipo')
    if 'Haptic.' in s and 'platform/haptic.dart' not in s:
        rel = os.path.relpath(os.path.join(W, 'lib/platform/haptic.dart'), os.path.dirname(os.path.join(W, p))).replace(os.sep, '/')
        s = s.replace("import 'package:flutter/material.dart';\n", "import 'package:flutter/material.dart';\nimport '%s';\n" % rel, 1)
    open(os.path.join(W, p), 'w', encoding='utf-8').write(s)
