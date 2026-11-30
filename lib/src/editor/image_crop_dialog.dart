import 'dart:typed_data';

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/material.dart';

class ImageCropDialog extends StatefulWidget {
  const ImageCropDialog({required this.imageData, super.key});

  final Uint8List imageData;

  @override
  State<ImageCropDialog> createState() => _ImageCropDialogState();
}

class _ImageCropDialogState extends State<ImageCropDialog> {
  final CropController _controller = CropController();
  bool _cropping = false;
  double? _aspectRatio;

  void _setAspectRatio(double? value) {
    setState(() => _aspectRatio = value);
    _controller.aspectRatio = value;
  }

  void _onCropped(CropResult result) {
    if (!mounted) return;
    switch (result) {
      case CropSuccess(:final croppedImage):
        Navigator.of(context).pop(croppedImage);
      case CropFailure():
        setState(() => _cropping = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível recortar a imagem.')),
        );
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      'Recortar imagem',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Fechar',
                      onPressed:
                          _cropping ? null : () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Crop(
                      image: widget.imageData,
                      controller: _controller,
                      onCropped: _onCropped,
                      interactive: true,
                      baseColor: Colors.black,
                      maskColor: Colors.black.withValues(alpha: 0.62),
                      progressIndicator: const Center(
                        child: CircularProgressIndicator(),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    const Text('Proporção:'),
                    ChoiceChip(
                      label: const Text('Livre'),
                      selected: _aspectRatio == null,
                      onSelected:
                          _cropping ? null : (_) => _setAspectRatio(null),
                    ),
                    ChoiceChip(
                      label: const Text('1:1'),
                      selected: _aspectRatio == 1,
                      onSelected: _cropping ? null : (_) => _setAspectRatio(1),
                    ),
                    ChoiceChip(
                      label: const Text('4:3'),
                      selected: _aspectRatio == 4 / 3,
                      onSelected:
                          _cropping ? null : (_) => _setAspectRatio(4 / 3),
                    ),
                    ChoiceChip(
                      label: const Text('16:9'),
                      selected: _aspectRatio == 16 / 9,
                      onSelected:
                          _cropping ? null : (_) => _setAspectRatio(16 / 9),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _cropping
                          ? null
                          : () {
                              setState(() => _cropping = true);
                              _controller.crop();
                            },
                      icon: _cropping
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.crop),
                      label: Text(_cropping ? 'Recortando...' : 'Recortar'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
}
