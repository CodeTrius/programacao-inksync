import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/library/notebook_library_screen.dart';
import 'package:inksync/src/model/notebook_library.dart';
import 'package:inksync/src/storage/notebook_storage.dart';

void main() {
  late Directory temporaryDirectory;
  late NotebookStorage storage;
  late InkNotebook notebook;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('inksync-library-screen-test-');
    storage = NotebookStorage(
      documentsDirectoryProvider: () async => temporaryDirectory,
    );
    notebook = (await storage.loadLibrary()).notebooks.single;
  });

  tearDown(() async {
    for (int attempt = 0; attempt < 10; attempt++) {
      try {
        if (await temporaryDirectory.exists()) {
          await temporaryDirectory.delete(recursive: true);
        }
        break;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }
  });

  testWidgets('exclui pasta pelo menu e mantém páginas após confirmar', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final folder = (await tester.runAsync(() => storage.createFolder(notebook.id, 'Pasta teste')))!;
    final page = (await tester.runAsync(() => storage.createPage(notebook.id, folderId: folder.id)))!;
    await tester.pumpWidget(MaterialApp(home: NotebookScreen(
      storage: storage, notebookId: notebook.id, onLocalChanged: () {},
      onAutoSync: () async => null,
    )));
    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 20));
      }
    }
    await settle();
    await tester.tap(find.byTooltip('Opções da pasta Pasta teste'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir pasta'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Somente a pasta será excluída.'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await tester.runAsync(storage.loadLibrary))!.notebooks.single.folders, hasLength(1));
    await tester.tap(find.byTooltip('Opções da pasta Pasta teste'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir pasta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir'));
    await settle();
    final current = (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    expect(current.folders, isEmpty);
    expect(current.pages.firstWhere((p) => p.id == page.id).folderId, isNull);
    // The disk commit precedes the async regrouping of the notebook grid.
    for (var i = 0; i < 200 && find.text('Pasta teste').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('Pasta teste'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cria pasta e fecha o diálogo sem erro de ciclo de vida',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));

    await tester.pumpWidget(
      MaterialApp(
        home: NotebookScreen(
          storage: storage,
          notebookId: notebook.id,
          onLocalChanged: () {},
          onAutoSync: () async => null,
        ),
      ),
    );

    final Finder folderButton =
        find.widgetWithIcon(IconButton, Icons.create_new_folder_outlined);
    for (int attempt = 0; attempt < 30; attempt++) {
      final bool ready = folderButton.evaluate().isNotEmpty &&
          tester.widget<IconButton>(folderButton).onPressed != null;
      if (ready) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(folderButton, findsOneWidget);
    expect(tester.widget<IconButton>(folderButton).onPressed, isNotNull);
    await tester.tap(folderButton);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(TextField), 'Minhas matérias');
    await tester.tap(find.text('Salvar'));

    final Finder folderTitle = find.descendant(
      of: find.byType(GridView),
      matching: find.text('Minhas matérias'),
    );
    for (int attempt = 0;
        attempt < 200 && folderTitle.evaluate().isEmpty;
        attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(tester.takeException(), isNull);
    expect(folderTitle, findsOneWidget);
    final InkLibrary library = (await tester.runAsync(storage.loadLibrary))!;
    expect(library.notebooks.single.folders, hasLength(1));
    expect(library.notebooks.single.folders.single.title, 'Minhas matérias');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('organizador altera a ordem das páginas pelas miniaturas',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
    final InkPageSummary first = notebook.pages.single;
    final InkPageSummary second =
        (await tester.runAsync(() => storage.createPage(notebook.id)))!;
    final InkPageSummary third =
        (await tester.runAsync(() => storage.createPage(notebook.id)))!;

    await tester.pumpWidget(
      MaterialApp(
        home: NotebookScreen(
          storage: storage,
          notebookId: notebook.id,
          onLocalChanged: () {},
          onAutoSync: () async => null,
        ),
      ),
    );

    final Finder organizerButton =
        find.widgetWithIcon(IconButton, Icons.reorder);
    for (int attempt = 0; attempt < 30; attempt++) {
      final bool ready = organizerButton.evaluate().isNotEmpty &&
          tester.widget<IconButton>(organizerButton).onPressed != null;
      if (ready) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.tap(organizerButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Arraste pelo ícone para mudar a ordem'), findsOneWidget);
    expect(
        find.byKey(ValueKey<String>('organizer-${first.id}')), findsOneWidget);
    expect(
        find.byKey(ValueKey<String>('organizer-${second.id}')), findsOneWidget);
    expect(
        find.byKey(ValueKey<String>('organizer-${third.id}')), findsOneWidget);

    final Finder handle = find.descendant(
      of: find.byKey(ValueKey<String>('organizer-${third.id}')),
      matching: find.byType(ReorderableDragStartListener),
    );
    final Offset destination = tester.getCenter(find.byKey(
      ValueKey<String>('organizer-${first.id}'),
    ));
    final Offset start = tester.getCenter(handle);
    final TestGesture drag = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 100));
    for (int step = 1; step <= 12; step++) {
      await drag.moveTo(
          Offset.lerp(start, Offset(start.dx, destination.dy), step / 12)!);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 400));
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    for (int attempt = 0; attempt < 30; attempt++) {
      final InkNotebook current =
          (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
      if (current.pages.first.id == third.id) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    final InkNotebook reordered =
        (await tester.runAsync(storage.loadLibrary))!.notebooks.single;
    expect(
      reordered.pages.map((InkPageSummary page) => page.id),
      <String>[third.id, first.id, second.id],
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
