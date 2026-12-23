import 'dart:convert';
import 'dart:typed_data';

import 'package:arogya_care_file_system/features/auth/providers/auth_provider.dart';
import 'package:arogya_care_file_system/features/prescription/models/prescription_draft.dart';
import 'package:arogya_care_file_system/features/prescription/providers/prescription_provider.dart';
import 'package:arogya_care_file_system/features/prescription/screens/review_screen.dart';
import 'package:arogya_care_file_system/features/prescription/widgets/prescription_draft_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('web preview renders the persisted bytes with Image.memory',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      _imageWidget(
        loadBytes: (_) async => Uint8List.fromList(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGD4DwABBAEAX+XDSwAAAABJRU5ErkJggg==',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );
    expect(find.text('missing image'), findsNothing);
  });

  testWidgets('missing web image bytes show a placeholder',
      (WidgetTester tester) async {
    await tester.pumpWidget(_imageWidget(loadBytes: (_) async => null));
    await tester.pumpAndSettle();

    expect(find.text('missing image'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsNothing,
    );
  });

  testWidgets('corrupt image bytes show a placeholder',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      _imageWidget(
        loadBytes: (_) async => Uint8List.fromList([1, 2, 3]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('missing image'), findsOneWidget);
  });

  testWidgets('review screen hides a draft after its account signs out',
      (WidgetTester tester) async {
    final AuthProvider auth = AuthProvider();
    final PrescriptionProvider prescriptions = PrescriptionProvider();
    addTearDown(auth.dispose);
    addTearDown(prescriptions.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<PrescriptionProvider>.value(
            value: prescriptions,
          ),
        ],
        child: MaterialApp(
          home: ReviewScreen(draft: _draft()),
        ),
      ),
    );

    expect(find.byType(PrescriptionDraftImage), findsNothing);
    expect(find.text(auth.t('not_signed_in')), findsOneWidget);
  });
}

PrescriptionDraft _draft() {
  final DateTime now = DateTime.now();
  return PrescriptionDraft(
    requestId: 'request-1',
    userId: 'user-1',
    patientId: 'patient-1',
    localPath: 'web-private://request-1',
    mimeType: 'image/jpeg',
    fileSize: 3,
    createdAt: now,
    updatedAt: now,
  );
}

Widget _imageWidget({
  required Future<Uint8List?> Function(String requestId) loadBytes,
}) {
  final DateTime now = DateTime.now();
  final PrescriptionDraft draft = PrescriptionDraft(
    requestId: 'request-1',
    userId: 'user-1',
    patientId: 'patient-1',
    localPath: 'web-private://request-1',
    mimeType: 'image/jpeg',
    fileSize: 3,
    createdAt: now,
    updatedAt: now,
  );
  return MaterialApp(
    home: Scaffold(
      body: PrescriptionDraftImage(
        draft: draft,
        width: 64,
        height: 64,
        fit: BoxFit.cover,
        isWeb: true,
        loadWebBytes: loadBytes,
        placeholder: const Text('missing image'),
      ),
    ),
  );
}
