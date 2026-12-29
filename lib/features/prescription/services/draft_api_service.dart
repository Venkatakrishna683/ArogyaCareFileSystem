// M1-04 - M1-03 / KAN-7 Backend Client - Frontend only
// Real Contract - supabase/functions/v1/handler.ts nunchi
// Base: {SUPABASE_URL}/functions/v1/v1/...
// Auth: Bearer Supabase JWT from the persisted Supabase session.

import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../core/config/supabase_config.dart';
import '../../auth/services/auth_service.dart';

class DraftApiException implements Exception {
  final String errorKey;
  final int? statusCode;
  const DraftApiException(this.errorKey, [this.statusCode]);
}

class DraftApiService {
  static const Duration _requestTimeout = Duration(seconds: 30);

  Future<http.Response> _request(
    Future<http.Response> Function() send,
  ) async {
    try {
      return await send().timeout(_requestTimeout);
    } on SocketException {
      throw const DraftApiException('networkError');
    } on TimeoutException {
      throw const DraftApiException('networkError');
    } on http.ClientException {
      throw const DraftApiException('networkError');
    }
  }

  String get _base {
    const String url = SupabaseConfig.url;
    return url.replaceAll(RegExp(r'/$'), '');
  }

  // Uses the current Supabase session or refreshes it; it does not create a session.
  // The backend authorizes draft operations against the authenticated session.
  Future<String> _token() async {
    final String? token = await AuthService.ensureToken();
    if (token != null && token.isNotEmpty) return token;
    throw const DraftApiException('notSignedIn', 401);
  }

  Future<Map<String, String>> _headers({
    String? idempotencyKey,
    String? contentType,
  }) async {
    final String token = await _token();
    return {
      'Authorization': 'Bearer $token',
      'apikey': SupabaseConfig.anonKey,
      if (contentType != null) 'Content-Type': contentType,
      if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
    };
  }

  DraftApiException _mapError(http.Response res, String fallback) {
    String msg = fallback;
    try {
      final Map<String, dynamic> body =
          jsonDecode(res.body) as Map<String, dynamic>;
      if (body['error'] is String) msg = body['error'] as String;
    } catch (_) {}
    if (res.statusCode == 401) {
      return const DraftApiException('notSignedIn', 401);
    }
    if (res.statusCode == 403) {
      return const DraftApiException('notAuthorized', 403);
    }
    if (res.statusCode == 404) {
      return const DraftApiException('draftNotFound', 404);
    }
    if (res.statusCode == 409) {
      if (msg.contains('already has an uploaded image')) {
        return const DraftApiException('imageAlreadyUploaded', 409);
      }
      if (msg.contains('Review the current draft')) {
        return const DraftApiException('reviewRequiredFirst', 409);
      }
      if (msg.contains('Upload a valid image')) {
        return const DraftApiException('imageRequired', 409);
      }
      if (msg.contains('Idempotency key')) {
        return const DraftApiException('idempotencyConflict', 409);
      }
      return const DraftApiException('draftConflict', 409);
    }
    if (res.statusCode == 413) {
      return const DraftApiException('fileTooLarge', 413);
    }
    if (res.statusCode == 422) {
      return const DraftApiException('invalidFile', 422);
    }
    return DraftApiException(fallback, res.statusCode);
  }

  // 1. Create - POST /v1/patients/{patientId}/drafts - Body empty
  // Idempotency-Key = requestId - AC7 - Retry ayina kottha record vaddu
  Future<Map<String, dynamic>> createDraft({
    required String patientId,
    required String requestId,
  }) async {
    final Uri uri = Uri.parse(
      '$_base/functions/v1/v1/patients/$patientId/drafts',
    );
    final http.Response res = await _request(() async => http.post(
          uri,
          headers: await _headers(
            idempotencyKey: requestId,
            contentType: 'application/json',
          ),
          body: jsonEncode({}),
        ));
    if (res.statusCode == 201 || res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'draftCreateFailed');
  }

  // 2. Upload Image - PUT /v1/drafts/{draftId}/image - Raw bytes - Mobile
  Future<Map<String, dynamic>> uploadImage({
    required String draftId,
    required File file,
    required String mimeType,
  }) async {
    final List<int> bytes = await file.readAsBytes();
    return uploadImageBytes(
      draftId: draftId,
      bytes: bytes,
      mimeType: mimeType,
    );
  }

  // 2b. Upload Image - PUT /v1/drafts/{draftId}/image - Raw bytes - Web
  // Web lo File() work avvadu - XFile.readAsBytes() nunchi vachina bytes vadali
  Future<Map<String, dynamic>> uploadImageBytes({
    required String draftId,
    required List<int> bytes,
    required String mimeType,
  }) async {
    final Uri uri = Uri.parse('$_base/functions/v1/v1/drafts/$draftId/image');
    final http.Response res = await _request(() async => http.put(
          uri,
          headers: await _headers(contentType: mimeType),
          body: bytes,
        ));
    if (res.statusCode == 201 || res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'uploadFailed');
  }

  // 3. Get Draft - GET /v1/drafts/{draftId} - version kosam
  Future<Map<String, dynamic>> getDraft({
    required String draftId,
    bool includeOcr = false,
  }) async {
    final Uri uri = Uri.parse(
      '$_base/functions/v1/v1/drafts/$draftId'
      '${includeOcr ? '?include=ocr' : ''}',
    );
    final http.Response res = await _request(() async => http.get(
          uri,
          headers: await _headers(),
        ));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'draftFetchFailed');
  }

  // 3b. Start OCR - POST /v1/drafts/{draftId}/ocr
  // TODO(M1-03): Confirm whether Idempotency-Key must be unique per operation.
  // Keep requestId stable as the draft primary key and preserve retry behavior.
  Future<Map<String, dynamic>> startOcr({
    required String draftId,
    required int version,
    required String requestId,
  }) async {
    final Uri uri = Uri.parse('$_base/functions/v1/v1/drafts/$draftId/ocr');
    final http.Response res = await _request(() async => http.post(
          uri,
          headers: await _headers(
            idempotencyKey: requestId,
            contentType: 'application/json',
          ),
          body: jsonEncode({'version': version, 'action': 'start'}),
        ));
    if (res.statusCode == 202 || res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'uploadFailed');
  }

  // 4. Edit - PATCH /v1/drafts/{draftId}
  Future<Map<String, dynamic>> updateDraft({
    required String draftId,
    required int version,
    String? doctorName,
    String? hospitalName,
    String? issueDate,
    List<Map<String, dynamic>> medicines = const [],
  }) async {
    final Uri uri = Uri.parse('$_base/functions/v1/v1/drafts/$draftId');
    final http.Response res = await _request(() async => http.patch(
          uri,
          headers: await _headers(contentType: 'application/json'),
          body: jsonEncode({
            'version': version,
            'doctor_name': doctorName,
            'hospital_name': hospitalName,
            'issue_date': issueDate,
            'medicines': medicines,
          }),
        ));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'draftUpdateFailed');
  }

  // 5. Review - POST /v1/drafts/{draftId}/review - Body: version matrame
  Future<Map<String, dynamic>> reviewDraft({
    required String draftId,
    required int version,
  }) async {
    final Uri uri = Uri.parse(
      '$_base/functions/v1/v1/drafts/$draftId/review',
    );
    final http.Response res = await _request(() async => http.post(
          uri,
          headers: await _headers(contentType: 'application/json'),
          body: jsonEncode({'version': version}),
        ));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'reviewFailed');
  }

  // 6. Confirm - POST /v1/drafts/{draftId}/confirm
  // Idempotency-Key REQUIRED - M1-03 spec: Idempotency-Key = requestId
  Future<Map<String, dynamic>> confirmDraft({
    required String draftId,
    required int version,
    required String requestId,
  }) async {
    final Uri uri = Uri.parse(
      '$_base/functions/v1/v1/drafts/$draftId/confirm',
    );
    final http.Response res = await _request(() async => http.post(
          uri,
          headers: await _headers(
            idempotencyKey: requestId,
            contentType: 'application/json',
          ),
          body: jsonEncode({'version': version}),
        ));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    throw _mapError(res, 'confirmFailed');
  }
}
