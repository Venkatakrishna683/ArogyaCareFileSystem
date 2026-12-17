// M1-04 - F06 Review / Confirm Screen
// Backend M1-03 Rule: Confirm ki mundhu Review compulsory - lekapothe 409
// Flow: POST /v1/drafts/{id}/review {version} -> POST /v1/drafts/{id}/confirm {version + Idempotency-Key}
// ✅ Hardcode ledu - Anni strings AppStrings nunchi - p.t(key)
// Synthetic data only - real personal documents tho test cheyyakudadhu

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/prescription_draft.dart';
import '../providers/prescription_provider.dart';

class ReviewScreen extends StatefulWidget {
  final PrescriptionDraft draft;

  const ReviewScreen({super.key, required this.draft});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _isBusy = false;
  String? _errorKey;

  PrescriptionDraft get _draft => widget.draft;

  @override
  Widget build(BuildContext context) {
    final AuthProvider p = context.watch<AuthProvider>();
    final PrescriptionProvider provider =
        context.watch<PrescriptionProvider>();

    // ✅ FIX - id kadu - requestId - Model lo ade undhi
    final PrescriptionDraft current = provider.drafts.firstWhere(
      (d) => d.requestId == _draft.requestId,
      orElse: () => _draft,
    );

    // ✅ FIX - Review comment: saved (confirmed) draft ni malli review cheyyakudadhu
    // Backend 409 isthundhi, provider failed ga marchi terminal state corrupt chesthundhi
    final bool canReview =
        current.status == DraftStatus.reviewRequired ||
        current.status == DraftStatus.scanning;
    final bool canConfirm = current.status == DraftStatus.reviewRequired;

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('review_prescription')),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              // ✅ FIX - Web lo Image.file() work avvadu - Red Screen vasthundhi
              // Web lo blob URL ni Image.network() tho ne chupinchali
              // Mobile lo matrame Image.file()
              child: kIsWeb
                  ? Image.network(
                      current.localPath,
                      height: 320,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stack) => Container(
                        height: 320,
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        child: const Icon(
                          Icons.receipt_long_outlined,
                          size: 64,
                        ),
                      ),
                    )
                  : Image.file(
                      File(current.localPath),
                      height: 320,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stack) => Container(
                        height: 320,
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        child: const Icon(
                          Icons.receipt_long_outlined,
                          size: 64,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            Text(
              p.t('review_hint'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '${p.t('status_label')}: ${current.status.name}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (_errorKey != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  p.t(_errorKey!),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _isBusy || !canReview
                  ? null
                  : () => _onReview(context, provider, current),
              child: _isBusy
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(p.t('mark_as_reviewed')),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _isBusy || !canConfirm
                  ? null
                  : () => _onConfirm(context, provider, current),
              child: Text(p.t('confirm_prescription')),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
              child: Text(p.t('cancel')),
            ),
            if (!canConfirm)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  p.t('review_required_first'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _onReview(
    BuildContext context,
    PrescriptionProvider provider,
    PrescriptionDraft draft,
  ) async {
    // ✅ FIX - Safety guard: saved draft ni review cheyyakudadhu
    if (draft.status == DraftStatus.saved) return;
    setState(() {
      _isBusy = true;
      _errorKey = null;
    });
    final bool ok = await provider.reviewDraft(draft);
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (!ok) {
      setState(() => _errorKey = provider.lastErrorKey ?? 'something_went_wrong');
    }
  }

  Future<void> _onConfirm(
    BuildContext context,
    PrescriptionProvider provider,
    PrescriptionDraft draft,
  ) async {
    if (draft.status == DraftStatus.saved) return;
    setState(() {
      _isBusy = true;
      _errorKey = null;
    });
    final bool ok = await provider.confirmDraft(draft);
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (ok) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<AuthProvider>().t('prescription_confirmed'),
          ),
        ),
      );
      Navigator.of(context).pop();
    } else {
      setState(() => _errorKey = provider.lastErrorKey ?? 'something_went_wrong');
    }
  }
}