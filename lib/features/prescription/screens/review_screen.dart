import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/providers/auth_provider.dart';
import '../models/prescription_draft.dart';
import '../providers/prescription_provider.dart';
import '../services/prescription_localization.dart';
import '../widgets/prescription_draft_image.dart';

class ReviewScreen extends StatefulWidget {
  final PrescriptionDraft draft;

  const ReviewScreen({super.key, required this.draft});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _isBusy = false;
  bool _reviewed = false;
  String? _errorKey;

  PrescriptionDraft get _draft => widget.draft;

  Widget _placeholder(BuildContext context) {
    return Container(
      height: 320,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Icon(
        Icons.receipt_long_outlined,
        size: 64,
      ),
    );
  }

  Widget _buildImage(
    BuildContext context,
    PrescriptionProvider provider,
    PrescriptionDraft current,
  ) {
    return PrescriptionDraftImage(
      draft: current,
      width: double.infinity,
      height: 320,
      fit: BoxFit.contain,
      placeholder: _placeholder(context),
      loadWebBytes: provider.loadWebImageBytes,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AuthProvider p = context.watch<AuthProvider>();
    final PrescriptionProvider provider = context.watch<PrescriptionProvider>();
    final int draftIndex = provider.drafts.indexWhere(
      (draft) =>
          draft.userId == _draft.userId && draft.requestId == _draft.requestId,
    );
    if (p.profile?.userId != _draft.userId || draftIndex < 0) {
      return Scaffold(
        appBar: AppBar(
          title: Text(p.t('review_prescription')),
        ),
        body: Center(
          child: Text(p.t('not_signed_in')),
        ),
      );
    }
    final PrescriptionDraft current = provider.drafts[draftIndex];
    final bool canReview =
        current.status == DraftStatus.reviewRequired && !_reviewed;
    final bool canConfirm =
        current.status == DraftStatus.reviewRequired && _reviewed;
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
              child: _buildImage(context, provider, current),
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
                '${p.t('status_label')}: ${p.t(current.status.localizationKey)}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            if (current.status == DraftStatus.saved) ...[
              const SizedBox(height: 12),
              Text(
                p.t('prescription_confirmed'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
            if (_errorKey != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  p.t(PrescriptionLocalization.errorKey(_errorKey!)),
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
            if (current.status == DraftStatus.scanning)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  p.t('waiting_for_scan'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              )
            else if (!canConfirm &&
                current.status == DraftStatus.reviewRequired)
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
    if (draft.status == DraftStatus.saved) return;
    setState(() {
      _isBusy = true;
      _errorKey = null;
    });
    final bool ok = await provider.reviewDraft(draft);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      if (ok) _reviewed = true;
    });
    if (!ok) {
      setState(
          () => _errorKey = provider.lastErrorKey ?? 'something_went_wrong');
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
      setState(
          () => _errorKey = provider.lastErrorKey ?? 'something_went_wrong');
    }
  }
}
