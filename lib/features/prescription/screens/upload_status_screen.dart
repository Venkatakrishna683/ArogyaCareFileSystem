import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'review_screen.dart';
import '../../auth/providers/auth_provider.dart';
import '../models/prescription_draft.dart';
import '../providers/prescription_provider.dart';
import 'capture_screen.dart';
import 'draft_status_card.dart';

class UploadStatusScreen extends StatefulWidget {
  final String userId;
  final String patientId;

  const UploadStatusScreen({
    super.key,
    required this.userId,
    required this.patientId,
  });

  @override
  State<UploadStatusScreen> createState() => _UploadStatusScreenState();
}

class _UploadStatusScreenState extends State<UploadStatusScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<PrescriptionProvider>().loadDrafts(widget.userId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final PrescriptionProvider provider = context.watch<PrescriptionProvider>();
    final AuthProvider p = context.watch<AuthProvider>();
    final drafts = provider.drafts;

    return Scaffold(
      appBar: AppBar(
        title: Text(p.t('my_prescriptions')),
      ),
      body: RefreshIndicator(
        onRefresh: () => provider.loadDrafts(widget.userId),
        child: drafts.isEmpty
            ? ListView(
                children: [
                  const SizedBox(height: 120),
                  const Icon(
                    Icons.receipt_long_outlined,
                    size: 64,
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      p.t('no_prescriptions'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      p.t('no_prescriptions_hint'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: drafts.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final PrescriptionDraft draft = drafts[index];
                  return DraftStatusCard(
                    draft: draft,
                    onRetry: () => provider.retryDraft(draft),
                    onDelete: () => _confirmDelete(context, provider, p, draft),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ReviewScreen(draft: draft),
                        ),
                      );
                    },
                  );
                },
              ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CaptureScreen(
                userId: widget.userId,
                patientId: widget.patientId,
              ),
            ),
          );
        },
        icon: const Icon(Icons.add_a_photo_outlined),
        label: Text(p.t('add_prescription')),
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PrescriptionProvider provider,
    AuthProvider p,
    PrescriptionDraft draft,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(p.t('delete_draft')),
        content: Text(p.t('delete_draft_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(p.t('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(p.t('delete')),
          ),
        ],
      ),
    );
    if (ok == true) {
      await provider.deleteDraft(draft);
    }
  }
}
