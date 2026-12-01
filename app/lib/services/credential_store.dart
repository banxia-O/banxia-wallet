import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/ledger_models.dart';

abstract class CredentialStore {
  Future<SyncConfig> load();
  Future<void> save(SyncConfig config);
  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  static const _keyServerUrl = 'banxia_server_url';
  static const _keyAppToken = 'banxia_app_token';

  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  @override
  Future<SyncConfig> load() async {
    final url = await _storage.read(key: _keyServerUrl) ?? '';
    final token = await _storage.read(key: _keyAppToken) ?? '';
    return SyncConfig(serverUrl: url, appToken: token);
  }

  @override
  Future<void> save(SyncConfig config) async {
    await _storage.write(
      key: _keyServerUrl,
      value: config.normalizedBaseUrl,
    );
    await _storage.write(key: _keyAppToken, value: config.appToken.trim());
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _keyServerUrl);
    await _storage.delete(key: _keyAppToken);
  }
}

class MemoryCredentialStore implements CredentialStore {
  SyncConfig _cfg;

  MemoryCredentialStore([
    this._cfg = const SyncConfig(serverUrl: '', appToken: ''),
  ]);

  @override
  Future<SyncConfig> load() async => _cfg;

  @override
  Future<void> save(SyncConfig config) async {
    _cfg = SyncConfig(
      serverUrl: config.normalizedBaseUrl,
      appToken: config.appToken.trim(),
    );
  }

  @override
  Future<void> clear() async {
    _cfg = const SyncConfig(serverUrl: '', appToken: '');
  }
}
