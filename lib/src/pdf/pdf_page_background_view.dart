import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../model/ink_document.dart';
import '../storage/notebook_storage.dart';
import '../model/workspace_record.dart';
import 'pdf_annotations.dart';

class PdfPageBackgroundView extends StatefulWidget {
  const PdfPageBackgroundView({
    required this.storage,
    required this.background,
    this.maximumDpi = 240,
    super.key,
  });

  final NotebookStorage storage;
  final PdfPageBackground background;
  final double maximumDpi;

  @override
  State<PdfPageBackgroundView> createState() => _PdfPageBackgroundViewState();
}

class _PdfPageBackgroundViewState extends State<PdfPageBackgroundView> {
  late Future<File?> _file;
  late Future<List<WorkspaceRecord>> _marks;

  @override
  void initState() {
    super.initState();
    widget.storage.assetChanges.addListener(_handleAssetChanged);
    widget.storage.resourceChanges.addListener(_handleResourcesChanged);
    _marks = widget.storage.loadResources();
    _file = widget.storage.findPdfAsset(widget.background.assetId);
  }

  @override
  void didUpdateWidget(covariant PdfPageBackgroundView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.storage, widget.storage)) {
      oldWidget.storage.assetChanges.removeListener(_handleAssetChanged);
      oldWidget.storage.resourceChanges.removeListener(_handleResourcesChanged);
      widget.storage.assetChanges.addListener(_handleAssetChanged);
      widget.storage.resourceChanges.addListener(_handleResourcesChanged);
      _marks = widget.storage.loadResources();
    }
    if (oldWidget.background.assetId != widget.background.assetId) {
      _file = widget.storage.findPdfAsset(widget.background.assetId);
    }
  }

  @override
  void dispose() {
    widget.storage.assetChanges.removeListener(_handleAssetChanged);
    widget.storage.resourceChanges.removeListener(_handleResourcesChanged);
    super.dispose();
  }

  void _handleAssetChanged() {
    if (!mounted) return;
    setState(() {
      _file = widget.storage.findPdfAsset(widget.background.assetId);
    });
  }

  void _handleResourcesChanged() {
    if (mounted) setState(() => _marks = widget.storage.loadResources());
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.white,
      child: FutureBuilder<File?>(
        future: _file,
        builder: (BuildContext context, AsyncSnapshot<File?> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final File? file = snapshot.data;
          if (file == null) {
            return const _PdfBackgroundMessage(
              icon: Icons.cloud_download_outlined,
              message: 'Aguardando o download deste PDF.',
            );
          }
          return Stack(fit: StackFit.expand, children: [
            PdfDocumentViewBuilder.file(
              file.path,
              loadingBuilder: (BuildContext context) =>
                  const Center(child: CircularProgressIndicator()),
              errorBuilder: (
                BuildContext context,
                Object error,
                StackTrace? stackTrace,
              ) =>
                  const _PdfBackgroundMessage(
                icon: Icons.picture_as_pdf_outlined,
                message: 'Não foi possível mostrar esta folha do PDF.',
              ),
              builder: (BuildContext context, PdfDocument? document) =>
                  PdfPageView(
                document: document,
                pageNumber: widget.background.pageNumber,
                maximumDpi: widget.maximumDpi,
                backgroundColor: Colors.white,
                decoration: const BoxDecoration(color: Colors.white),
              ),
            ),
            IgnorePointer(
                child: FutureBuilder<List<WorkspaceRecord>>(
              future: _marks,
              builder: (_, data) => LayoutBuilder(
                  builder: (_, box) => Stack(children: [
                        for (final mark in pdfHighlights(
                            data.data ?? [],
                            widget.background.assetId,
                            widget.background.pageNumber))
                          for (final rect in highlightRects(mark, box.biggest))
                            Positioned.fromRect(
                                rect: rect,
                                child:
                                    const ColoredBox(color: Color(0x65FFCC00))),
                      ])),
            ))
          ]);
        },
      ),
    );
  }
}

class _PdfBackgroundMessage extends StatelessWidget {
  const _PdfBackgroundMessage({
    required this.icon,
    required this.message,
  });

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
        ],
      ),
    );
  }
}
