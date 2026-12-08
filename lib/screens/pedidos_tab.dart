import 'package:flutter/material.dart';

import '../data/agent_request.dart';

/// Cuadro para dejar pedidos en texto: no responde; los agentes o Claude los atienden.
class PedidosTab extends StatefulWidget {
  const PedidosTab({super.key});
  @override
  State<PedidosTab> createState() => _PedidosTabState();
}

class _PedidosTabState extends State<PedidosTab> {
  final _c = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final l = await AgentRequest.ordenesTexto();
    if (mounted) setState(() => _items = l.reversed.toList());
  }

  Future<void> _enviar() async {
    if (_c.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final ok = await AgentRequest.pedirTexto(_c.text);
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Pedido enviado' : 'No se pudo guardar el pedido')));
    if (ok) {
      _c.clear();
      _cargar();
    }
  }

  String _estado(String? e) => switch (e) {
        'en_cola' => 'En cola del agente',
        'claude' => 'Pendiente para Claude',
        'resuelto' => 'Resuelto',
        _ => 'Pendiente',
      };

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _c,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Ej.: ordena el disco Otra navidad en las trincheras'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _enviar,
          icon: const Icon(Icons.send),
          label: const Text('Enviar pedido'),
        ),
        const SizedBox(height: 16),
        for (final it in _items)
          Card(
            child: ListTile(
              title: Text('${it['texto'] ?? ''}'),
              subtitle: Text([_estado(it['estado'] as String?), if ((it['nota'] ?? '').toString().isNotEmpty) it['nota']].join(' · ')),
            ),
          ),
      ]),
    );
  }
}
