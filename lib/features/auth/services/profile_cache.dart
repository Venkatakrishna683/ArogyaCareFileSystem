import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/profile_model.dart';

abstract interface class ProfileCache {
  Future<ProfileModel?> read();
  Future<void> write(ProfileModel profile);
  Future<void> clear();
}

class SecureProfileCache implements ProfileCache {
  static const _cacheKey = 'cached_auth_profile';
  final FlutterSecureStorage _storage;

  SecureProfileCache({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  @override
  Future<ProfileModel?> read() async {
    final encoded = await _storage.read(key: _cacheKey);
    if (encoded == null) return null;

    Object? decoded;
    try {
      decoded = jsonDecode(encoded);
    } on FormatException {
      await clear();
      return null;
    }
    if (decoded is! Map) {
      await clear();
      return null;
    }

    final profile =
        ProfileModel.fromCacheJson(Map<String, dynamic>.from(decoded));
    if (profile == null) await clear();
    return profile;
  }

  @override
  Future<void> write(ProfileModel profile) =>
      _storage.write(key: _cacheKey, value: jsonEncode(profile.toCacheJson()));

  @override
  Future<void> clear() => _storage.delete(key: _cacheKey);
}
