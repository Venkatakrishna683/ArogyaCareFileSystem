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
  Future<Uint8List?>? _webBytesFuture;

  PrescriptionDraft get _draft => widget.draft;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _webBytesFuture = context
          .read<PrescriptionProvider>()
          .loadWebImageBytes(_draft.requestId);
    }
  }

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

  Widget _buildImage(BuildContext context, PrescriptionDraft current) {
    if (kIsWeb) {
      return FutureBuilder<Uint8List?>(
        future: _webBytesFuture,
        builder: (context, snapshot) {
          final Uint8List? bytes = snapshot.data;
          if (bytes == null || bytes.isEmpty) {
            return _placeholder(context);
          }
          return Image.memory(
            bytes,
            height: 320,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => _placeholder(context),
          );
        },
      );
    }
    return Image.file(
      File(current.localPath),
      height: 320,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stack) => _placeholder(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AuthProvider p = context.watch<AuthProvider>();
    final PrescriptionProvider provider =
        context.watch<PrescriptionProvider>();
    final PrescriptionDraft current = provider.drafts.firstWhere(
      (d) => d.requestId == _draft.requestId,
      orElse: () => _draft,
    );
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
              child: _buildImage(context, current),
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
    if (draft.status == DraftStatus.saved) return;
    setState(() {
      _isBusy = true;
      _errorKey = null;
    });
    final bool ok = await provider.reviewDraft(draft);
    if (!mounted) return;
    setState(() => _isBusy = false);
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