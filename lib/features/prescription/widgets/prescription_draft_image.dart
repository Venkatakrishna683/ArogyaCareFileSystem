import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../models/prescription_draft.dart';

class PrescriptionDraftImage extends StatefulWidget {
  const PrescriptionDraftImage({
    super.key,
    required this.draft,
    required this.width,
    required this.height,
    required this.fit,
    required this.placeholder,
    this.isWeb,
    this.loadWebBytes,
  });

  final PrescriptionDraft draft;
  final double width;
  final double height;
  final BoxFit fit;
  final Widget placeholder;
  final bool? isWeb;
  final Future<Uint8List?> Function(String requestId)? loadWebBytes;

  @override
  State<PrescriptionDraftImage> createState() => _PrescriptionDraftImageState();
}

class _PrescriptionDraftImageState extends State<PrescriptionDraftImage> {
  Future<Uint8List?>? _webBytesFuture;

  bool get _isWeb => widget.isWeb ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    _loadWebBytes();
  }

  @override
  void didUpdateWidget(PrescriptionDraftImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft.userId != widget.draft.userId ||
        oldWidget.draft.requestId != widget.draft.requestId ||
        (oldWidget.isWeb ?? kIsWeb) != _isWeb) {
      _loadWebBytes();
    }
  }

  void _loadWebBytes() {
    if (!_isWeb) {
      _webBytesFuture = null;
      return;
    }
    final Future<Uint8List?> Function(String requestId)? load =
        widget.loadWebBytes;
    _webBytesFuture = load?.call(widget.draft.requestId);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.draft.localPath.isEmpty) return widget.placeholder;
    if (!_isWeb) {
      return Image.file(
        File(widget.draft.localPath),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        errorBuilder: (context, error, stackTrace) => widget.placeholder,
      );
    }
    return FutureBuilder<Uint8List?>(
      future: _webBytesFuture,
      builder: (context, snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) return widget.placeholder;
        return Image.memory(
          bytes,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          errorBuilder: (context, error, stackTrace) => widget.placeholder,
        );
      },
    );
  }
}
