import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/prescription_draft.dart';
import '../providers/prescription_provider.dart';

class DraftStatusCard extends StatefulWidget {
  final PrescriptionDraft draft;
  final VoidCallback? onRetry;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  const DraftStatusCard({
    super.key,
    required this.draft,
    this.onRetry,
    this.onTap,
    this.onDelete,
  });

  @override
  State<DraftStatusCard> createState() => _DraftStatusCardState();
}

class _DraftStatusCardState extends State<DraftStatusCard> {
  Future<Uint8List?>? _webBytesFuture;

  PrescriptionDraft get draft => widget.draft;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _webBytesFuture = context
          .read<PrescriptionProvider>()
          .loadWebImageBytes(draft.requestId);
    }
  }

  @override
  void didUpdateWidget(DraftStatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (kIsWeb && oldWidget.draft.requestId != draft.requestId) {
      _webBytesFuture = context
          .read<PrescriptionProvider>()
          .loadWebImageBytes(draft.requestId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final AuthProvider p = context.watch<AuthProvider>();
    return Card(
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _buildImage(scheme),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _statusText(p, draft.status),
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _statusColor(context),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            draft.status.name.toUpperCase(),
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _dateText(draft.updatedAt),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (draft.errorKey != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        _errorText(p, draft.errorKey!),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: scheme.error),
                      ),
                    ],
                    if (draft.status == DraftStatus.queued ||
                        draft.status == DraftStatus.uploading ||
                        draft.status == DraftStatus.failed) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          FilledButton.tonal(
                            onPressed: context
                                    .read<PrescriptionProvider>()
                                    .isOperationInFlight(
                                      draft.userId,
                                      draft.requestId,
                                    )
                                ? null
                                : widget.onRetry,
                            child: Text(p.t('retry')),
                          ),
                          if (draft.status == DraftStatus.failed) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: widget.onDelete,
                              child: Text(p.t('delete')),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _placeholder(ColorScheme scheme) {
    return Container(
      width: 64,
      height: 64,
      color: scheme.surfaceContainerHighest,
      child: const Icon(Icons.receipt_long_outlined),
    );
  }

  Widget _buildImage(ColorScheme scheme) {
    if (draft.localPath.isEmpty) {
      return _placeholder(scheme);
    }
    if (kIsWeb) {
      return FutureBuilder<Uint8List?>(
        future: _webBytesFuture,
        builder: (context, snapshot) {
          final Uint8List? bytes = snapshot.data;
          if (bytes == null || bytes.isEmpty) {
            return _placeholder(scheme);
          }
          return Image.memory(
            bytes,
            width: 64,
            height: 64,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stack) => _placeholder(scheme),
          );
        },
      );
    }
    return Image.file(
      File(draft.localPath),
      width: 64,
      height: 64,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => _placeholder(scheme),
    );
  }

  Color _statusColor(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    switch (draft.status) {
      case DraftStatus.queued:
      case DraftStatus.uploading:
        return scheme.primaryContainer;
      case DraftStatus.scanning:
      case DraftStatus.reviewRequired:
        return scheme.tertiaryContainer;
      case DraftStatus.saved:
        return scheme.secondaryContainer;
      case DraftStatus.failed:
        return scheme.errorContainer;
    }
  }

  String _statusText(AuthProvider p, DraftStatus status) {
    switch (status) {
      case DraftStatus.queued:
        return p.t('queued_for_upload');
      case DraftStatus.uploading:
        return p.t('uploading');
      case DraftStatus.scanning:
        return p.t('scanning_prescription');
      case DraftStatus.reviewRequired:
        return p.t('review_required');
      case DraftStatus.saved:
        return p.t('saved_status');
      case DraftStatus.failed:
        return p.t('upload_failed');
    }
  }

  String _dateText(DateTime dt) {
    final String d = dt.day.toString().padLeft(2, '0');
    final String m = dt.month.toString().padLeft(2, '0');
    final String h = dt.hour.toString().padLeft(2, '0');
    final String min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/${dt.year} $h:$min';
  }

  String _errorText(AuthProvider p, String key) {
    switch (key) {
      case 'imageAlreadyUploaded':
        return p.t('image_already_uploaded');
      case 'reviewRequiredFirst':
        return p.t('review_required_first');
      case 'imageRequired':
        return p.t('image_required');
      case 'idempotencyConflict':
        return p.t('idempotency_conflict');
      case 'fileTooLarge':
        return p.t('file_too_large');
      case 'invalidFile':
        return p.t('invalid_file');
      case 'notAuthorized':
        return p.t('not_authorized');
      case 'draftNotFound':
        return p.t('draft_not_found');
      case 'notSignedIn':
        return p.t('not_signed_in');
      case 'draftCreateFailed':
        return p.t('draft_create_failed');
      case 'uploadFailed':
        return p.t('upload_failed');
      case 'reviewFailed':
        return p.t('review_failed');
      case 'confirmFailed':
        return p.t('confirm_failed');
      case 'storageFull':
        return p.t('storage_full');
      case 'imageNotFound':
        return p.t('image_required');
      case 'profileNotLoaded':
        return p.t('not_signed_in');
      case 'draftConflict':
        return p.t('something_went_wrong');
      default:
        return p.t('something_went_wrong');
    }
  }
}