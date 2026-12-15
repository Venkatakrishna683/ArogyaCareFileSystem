import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import '../../../core/widgets/primary_button.dart';
import '../providers/upload_provider.dart';
import '../../auth/providers/auth_provider.dart';

class UploadScreen extends StatelessWidget {
  const UploadScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => UploadProvider(),
      child: const _UploadView(),
    );
  }
}

class _UploadView extends StatelessWidget {
  const _UploadView();
  @override
  Widget build(BuildContext context) {
    final p = context.watch<UploadProvider>();
    final auth = context.watch<AuthProvider>();
    return Scaffold(
      appBar: AppBar(title: Text(auth.t('upload_prescription_title'))),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            GestureDetector(
              onTap: () => p.pickImage(ImageSource.camera),
              child: Container(
                height: 220,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: p.imageBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.memory(p.imageBytes!, fit: BoxFit.cover),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.camera_alt, size: 60, color: Colors.teal),
                          const SizedBox(height: 12),
                          Text(auth.t('photo_upload'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                          Text(auth.t('photo_upload_desc')),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: () => p.pickImage(ImageSource.camera), icon: const Icon(Icons.camera), label: Text(auth.t('camera')))),
              const SizedBox(width: 12),
              Expanded(child: OutlinedButton.icon(onPressed: () => p.pickImage(ImageSource.gallery), icon: const Icon(Icons.photo), label: Text(auth.t('gallery')))),
            ]),
            const SizedBox(height: 16),
            if (p.isLoading) const CircularProgressIndicator(),
            if (p.ocrText.isNotEmpty)
              Expanded(child: SingleChildScrollView(child: Text(p.ocrText))),
            const SizedBox(height: 12),
            PrimaryButton(
              text: auth.t('save_prescription'),
              isLoading: p.isLoading,
              onPressed: () async {
                if (p.imageBytes == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(auth.t('select_photo_first'))),
                  );
                  return;
                }
                // Frontend-only - Supabase Backend M1-01 - UploadProvider.saveToSupabase() must use Supabase JWT session - No synthetic IDs - Backend verifies JWT.
                final error = await p.saveToSupabase();
                if (error == null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(auth.t('saved_wallet'))),
                  );
                  context.pop();
                } else if (context.mounted) {
                  // FIXED: Raw backend error user ki vaddu - Log lo matrame, user ki localized message
                  debugPrint('Upload error: $error');
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(auth.t('retry')),
                      duration: const Duration(seconds: 4),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}