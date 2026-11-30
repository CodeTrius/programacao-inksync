import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../storage/notebook_storage.dart';

const toolbarGroupLabels = <String, String>{
  'draw': 'Menu de desenho',
  'pen': 'Caneta',
  'highlighter': 'Marca-texto',
  'eraser': 'Borracha',
  'select': 'Seleção com laço',
  'favorites': 'Canetas favoritas',
  'ink': 'Cor e espessura',
  'text': 'Ações de texto',
  'images': 'Imagens',
  'image-select': 'Selecionar e mover imagens',
  'image-insert': 'Inserir imagem',
  'image-paste': 'Colar imagem',
};

class ToolbarArrangement {
  ToolbarArrangement(
      {required this.order, this.hidden = const {}, this.compact = false});
  final List<String> order;
  final Set<String> hidden;
  final bool compact;
  factory ToolbarArrangement.parse(Map<String, Object?> value, bool desktop) {
    final defaults = desktop
        ? [
            'text',
            'image-select',
            'image-insert',
            'image-paste',
            'select',
            'draw'
          ]
        : [
            'pen',
            'highlighter',
            'eraser',
            'select',
            'favorites',
            'ink',
            'text',
            'images'
          ];
    final order = <String>[];
    for (final key in [...(value['order'] as List? ?? []), ...defaults]) {
      if (key is String && defaults.contains(key) && !order.contains(key)) {
        order.add(key);
      }
    }
    return ToolbarArrangement(
        order: order,
        compact: !desktop && value['compact'] == true,
        hidden: (value['hidden'] as List? ?? [])
            .whereType<String>()
            .where(toolbarGroupLabels.containsKey)
            .toSet());
  }
  Map<String, Object?> toJson() =>
      {'order': order, 'hidden': hidden.toList(), 'compact': compact};
  List<Widget> arrange(Map<String, List<Widget>> groups) => [
        for (final key in order)
          if (!hidden.contains(key) && (groups[key]?.isNotEmpty ?? false)) ...[
            ...groups[key]!,
            if (key == 'select' || key == 'favorites' || key == 'ink')
              const SizedBox(width: 8, height: 8),
          ],
      ];
}

class ToolbarCustomization extends StatefulWidget {
  const ToolbarCustomization(
      {required this.storage, required this.builder, super.key});
  final NotebookStorage? storage;
  final Widget Function(BuildContext, ToolbarArrangement, VoidCallback) builder;
  @override
  State<ToolbarCustomization> createState() => _ToolbarCustomizationState();
}

class _ToolbarCustomizationState extends State<ToolbarCustomization> {
  late final bool desktop = defaultTargetPlatform != TargetPlatform.android;
  late final String keyName = 'toolbar:${defaultTargetPlatform.name}';
  late ToolbarArrangement settings = ToolbarArrangement.parse({}, desktop);
  int _loadGeneration = 0;
  @override
  void initState() {
    super.initState();
    widget.storage?.toolbarChanges.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.storage?.toolbarChanges.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final data = await widget.storage?.loadDeviceState(keyName) ?? {};
      if (mounted && generation == _loadGeneration) {
        setState(() => settings = ToolbarArrangement.parse(data, desktop));
      }
    } catch (_) {/* Defaults remain available. */}
  }

  Future<void> _configure() async {
    var draft = ToolbarArrangement(
        order: List.of(settings.order),
        hidden: Set.of(settings.hidden),
        compact: settings.compact);
    var saving = false;
    String? error;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => PopScope(
                canPop: !saving,
                child: AlertDialog(
                  title: Text('Barra do ${desktop ? "computador" : "Android"}'),
                  content: SizedBox(
                      width: 500,
                      height: 420,
                      child: Column(children: [
                        const Text(
                            'Desfazer, refazer e Mais ferramentas continuam sempre acessíveis.'),
                        if (!desktop)
                          TextButton.icon(
                            icon: const Icon(Icons.space_dashboard_outlined),
                            label: const Text('Usar barra compacta'),
                            onPressed: saving
                                ? null
                                : () => update(() {
                                      draft = ToolbarArrangement(
                                          order: List.of(draft.order),
                                          compact: true,
                                          hidden: {
                                            'highlighter',
                                            'favorites',
                                            'text',
                                            'images'
                                          });
                                    }),
                          ),
                        if (!desktop)
                          const Text(
                              'Marque as ferramentas que deseja manter na barra. '
                              'As demais ficam em Mais ferramentas.'),
                        if (error != null)
                          Text(error!,
                              style: const TextStyle(color: Colors.red)),
                        Expanded(
                            child: ListView(children: [
                          for (var i = 0; i < draft.order.length; i++)
                            ListTile(
                                title:
                                    Text(toolbarGroupLabels[draft.order[i]]!),
                                leading: Checkbox(
                                    value:
                                        !draft.hidden.contains(draft.order[i]),
                                    onChanged: saving
                                        ? null
                                        : (show) => update(() {
                                              if (show == true) {
                                                draft.hidden
                                                    .remove(draft.order[i]);
                                              } else {
                                                draft.hidden
                                                    .add(draft.order[i]);
                                              }
                                            })),
                                trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                          tooltip: 'Mover para antes',
                                          icon: const Icon(Icons.arrow_upward),
                                          onPressed: saving || i == 0
                                              ? null
                                              : () => update(() {
                                                    final item =
                                                        draft.order.removeAt(i);
                                                    draft.order
                                                        .insert(i - 1, item);
                                                  })),
                                      IconButton(
                                          tooltip: 'Mover para depois',
                                          icon:
                                              const Icon(Icons.arrow_downward),
                                          onPressed: saving ||
                                                  i == draft.order.length - 1
                                              ? null
                                              : () => update(() {
                                                    final item =
                                                        draft.order.removeAt(i);
                                                    draft.order
                                                        .insert(i + 1, item);
                                                  })),
                                    ])),
                        ])),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: saving
                            ? null
                            : () => update(() =>
                                draft = ToolbarArrangement.parse({}, desktop)),
                        child: const Text('Restaurar padrão')),
                    TextButton(
                        onPressed: saving ? null : () => Navigator.pop(context),
                        child: const Text('Cancelar')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                update(() => saving = true);
                                try {
                                  await widget.storage?.saveDeviceState(
                                      keyName, draft.toJson());
                                  if (mounted) setState(() => settings = draft);
                                  if (context.mounted) Navigator.pop(context);
                                } catch (_) {
                                  update(() {
                                    saving = false;
                                    error =
                                        'Não foi possível salvar. Tente novamente.';
                                  });
                                }
                              },
                        child: const Text('Salvar')),
                  ],
                ))));
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, settings, _configure);
}
