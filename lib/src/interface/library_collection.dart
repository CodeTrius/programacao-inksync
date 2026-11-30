import 'package:flutter/material.dart';
import 'interface_settings.dart';

class LibraryCollection extends StatefulWidget {
  const LibraryCollection(
      {required this.itemCount,
      required this.itemBuilder,
      required this.gridDelegate,
      this.padding,
      this.physics,
      this.settings,
      super.key});
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final SliverGridDelegate gridDelegate;
  final EdgeInsetsGeometry? padding;
  final ScrollPhysics? physics;
  final InterfaceSettings? settings;
  @override
  State<LibraryCollection> createState() => _LibraryCollectionState();
}

class _LibraryCollectionState extends State<LibraryCollection> {
  InterfaceSettings get settings => widget.settings ?? InterfaceSettings.shared;
  @override
  void initState() {
    super.initState();
    settings.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final settings = this.settings;
        final delegate = widget.gridDelegate;
        final grid = delegate is SliverGridDelegateWithMaxCrossAxisExtent
            ? SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: settings.cardSize,
                mainAxisExtent: delegate.mainAxisExtent,
                childAspectRatio: delegate.childAspectRatio,
                mainAxisSpacing: 16,
                crossAxisSpacing: 16)
            : delegate;
        return LibraryLayout(
            list: settings.list,
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
                  child: Row(children: [
                    Expanded(
                        child: Text('${widget.itemCount} itens',
                            style: Theme.of(context).textTheme.labelLarge)),
                    if (!settings.list)
                      PopupMenuButton<double>(
                          tooltip: 'Tamanho das miniaturas',
                          icon: const Icon(Icons.photo_size_select_large),
                          initialValue: settings.cardSize,
                          onSelected: (v) => updateInterface(
                              context, settings.update(cardSize: v)),
                          itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 220, child: Text('Pequenas')),
                                PopupMenuItem(
                                    value: 280, child: Text('Médias')),
                                PopupMenuItem(
                                    value: 380, child: Text('Grandes'))
                              ]),
                    IconButton(
                        tooltip: 'Visualizar em grade',
                        isSelected: !settings.list,
                        icon: const Icon(Icons.grid_view_rounded),
                        onPressed: () => updateInterface(
                            context, settings.update(list: false))),
                    IconButton(
                        tooltip: 'Visualizar em lista',
                        isSelected: settings.list,
                        icon: const Icon(Icons.view_list_rounded),
                        onPressed: () => updateInterface(
                            context, settings.update(list: true))),
                    const InterfaceThemeButton(),
                  ])),
              Expanded(
                  child: settings.list
                      ? ListView.builder(
                          key: const ValueKey('library-list'),
                          padding: widget.padding,
                          physics: widget.physics,
                          itemCount: widget.itemCount,
                          itemBuilder: (context, i) => Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: SizedBox(
                                  height: 120,
                                  child: widget.itemBuilder(context, i))))
                      : GridView.builder(
                          key: const ValueKey('library-grid'),
                          padding: widget.padding,
                          physics: widget.physics,
                          gridDelegate: grid,
                          itemCount: widget.itemCount,
                          itemBuilder: widget.itemBuilder)),
            ]));
      });
}

class LibraryLayout extends InheritedWidget {
  const LibraryLayout({required this.list, required super.child, super.key});
  final bool list;
  static bool isList(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LibraryLayout>()?.list ??
      false;
  @override
  bool updateShouldNotify(LibraryLayout oldWidget) => list != oldWidget.list;
}

/// Card headers become thumbnails in list mode; existing action menus stay available.
class LibraryCardLayout extends StatelessWidget {
  const LibraryCardLayout(
      {required this.children,
      this.crossAxisAlignment = CrossAxisAlignment.stretch,
      super.key});
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;
  @override
  Widget build(BuildContext context) {
    if (!LibraryLayout.isList(context) ||
        children.length < 2 ||
        children.first is! Expanded) {
      return Column(crossAxisAlignment: crossAxisAlignment, children: children);
    }
    return Row(children: [
      SizedBox(
          width: 112,
          height: double.infinity,
          child: (children.first as Expanded).child),
      Expanded(
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: crossAxisAlignment,
              children: children.skip(1).toList()))
    ]);
  }
}
