import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/providers/auth_provider.dart';
import '../providers/prescription_provider.dart';

class CaptureScreen extends StatefulWidget {
  final String userId;
  final String patientId;

  const CaptureScreen({
    super.key,
    required this.userId,
    required this.patientId,
  });

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<PrescriptionProvider>().loadDrafts(widget.userId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final PrescriptionProvider provider = context.watch<PrescriptionProvider>();
    final AuthProvider p = context.watch<AuthProvider>();
    final String? pendingPath = provider.pendingImagePath;
    final Uint8List? pendingBytes = provider.pendingBytes;
    final bool hasPending = kIsWeb
        ? pendingBytes != null && pendingBytes.isNotEmpty
        : pendingPath != null && pendingPath.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('capture_prescription')),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: !hasPending
                    ? Center(
                        child: Text(
                          p.t('capture_hint'),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : kIsWeb
                        ? Image.memory(
                            pendingBytes!,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) {
                              return Center(
                                child: Text(p.t('something_went_wrong')),
                              );
                            },
                          )
                        : Image.file(
                            File(pendingPath!),
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) {
                              return Center(
                                child: Text(p.t('something_went_wrong')),
                              );
                            },
                          ),
              ),
            ),
            const SizedBox(height: 12),
            if (provider.lastErrorKey != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _errorText(p, provider.lastErrorKey!),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: provider.isLoading
                        ? null
                        : () => provider.pickAndCrop(
                              fromCamera: true,
                              context: context,
                              cropTitle: p.t('crop_prescription'),
                            ),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: Text(p.t('camera')),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: provider.isLoading
                        ? null
                        : () => provider.pickAndCrop(
                              fromCamera: false,
                              context: context,
                              cropTitle: p.t('crop_prescription'),
                            ),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(p.t('gallery')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: provider.isLoading || !hasPending
                  ? null
                  : () => _onConfirm(context, provider, p),
              child: provider.isLoading
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(p.t('save_upload')),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: provider.isLoading
                  ? null
                  : () {
                      provider.discardPending();
                      Navigator.of(context).pop();
                    },
              child: Text(p.t('cancel')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _onConfirm(
    BuildContext context,
    PrescriptionProvider provider,
    AuthProvider p,
  ) async {
    final draft = await provider.confirmPending(
      userId: widget.userId,
      patientId: widget.patientId,
    );
    if (!context.mounted || draft == null) return;
    final bool ok = await provider.syncDraft(draft);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? p.t('draft_queued') : p.t('draft_queued_retry'),
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  String _errorText(AuthProvider p, String key) {
    switch (key) {
      case 'cameraDenied':
        return p.t('camera_permission_denied');
      case 'galleryDenied':
        return p.t('gallery_permission_denied');
      case 'galleryCancelled':
        return p.t('gallery_cancelled');
      case 'cameraUnavailable':
        return p.t('camera_unavailable');
      case 'cropFailed':
        return p.t('crop_failed');
      case 'pickerFailed':
        return p.t('picker_failed');
      case 'invalidFile':
        return p.t('invalid_file');
      case 'fileTooLarge':
        return p.t('file_too_large');
      case 'storageFull':
        return p.t('storage_full');
      case 'storageFailed':
      case 'fileUnreadable':
        return p.t('storage_failed');
      case 'notSignedIn':
        return p.t('not_signed_in');
      case 'notAuthorized':
        return p.t('not_authorized');
      case 'draftNotFound':
        return p.t('draft_not_found');
      case 'draftCreateFailed':
        return p.t('draft_create_failed');
      case 'uploadFailed':
        return p.t('upload_failed');
      case 'reviewFailed':
        return p.t('review_failed');
      case 'confirmFailed':
        return p.t('confirm_failed');
      case 'reviewRequiredFirst':
        return p.t('review_required_first');
      case 'imageAlreadyUploaded':
        return p.t('image_already_uploaded');
      case 'imageRequired':
        return p.t('image_required');
      case 'idempotencyConflict':
        return p.t('idempotency_conflict');
      default:
        return p.t('something_went_wrong');
    }
  }
}
