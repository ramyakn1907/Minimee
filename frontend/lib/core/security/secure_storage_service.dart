import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureStorageService {
  static const _jwtKey = 'user_jwt_access_token';
  static const _userEmailKey = 'user_email';
  static const _userNameKey = 'user_name';
  static const _driveFolderIdKey = 'drive_folder_id';
  static const _accountUserIdKey = 'account_user_id';
  static const _accountPasswordKey = 'account_password';
  static const _deviceIdKey = 'account_device_id';
  static const _isLoggedInKey = 'account_is_logged_in';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<void> saveAuthSession({
    required String token,
    required String email,
    required String name,
    String? driveFolderId,
  }) async {
    try {
      await _secureStorage.write(key: _jwtKey, value: token);
      await _secureStorage.write(key: _userEmailKey, value: email);
      await _secureStorage.write(key: _userNameKey, value: name);
      if (driveFolderId != null) {
        await _secureStorage.write(key: _driveFolderIdKey, value: driveFolderId);
      }
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_jwtKey, token);
    await prefs.setString(_userEmailKey, email);
    await prefs.setString(_userNameKey, name);
    if (driveFolderId != null) {
      await prefs.setString(_driveFolderIdKey, driveFolderId);
    }
  }

  Future<String?> getAuthToken() async {
    try {
      final val = await _secureStorage.read(key: _jwtKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_jwtKey);
  }

  Future<String?> getUserEmail() async {
    try {
      final val = await _secureStorage.read(key: _userEmailKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_userEmailKey);
  }

  Future<String?> getDriveFolderId() async {
    try {
      final val = await _secureStorage.read(key: _driveFolderIdKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_driveFolderIdKey);
  }

  Future<void> clearSession() async {
    await _secureStorage.deleteAll();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_jwtKey);
    await prefs.remove(_accountUserIdKey);
    await prefs.remove(_accountPasswordKey);
    await prefs.setBool(_isLoggedInKey, false);
  }

  Future<String> getOrCreateDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;

    final rand = Random.secure();
    final suffix = List.generate(12, (_) => rand.nextInt(16).toRadixString(16)).join();
    final deviceId = 'dev_${DateTime.now().millisecondsSinceEpoch}_$suffix';
    await prefs.setString(_deviceIdKey, deviceId);
    return deviceId;
  }

  Future<void> saveAccountSession({
    required String token,
    required String userId,
    required String password,
    required String name,
  }) async {
    try {
      await _secureStorage.write(key: _jwtKey, value: token);
      await _secureStorage.write(key: _accountUserIdKey, value: userId);
      await _secureStorage.write(key: _accountPasswordKey, value: password);
      await _secureStorage.write(key: _userNameKey, value: name);
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_jwtKey, token);
    await prefs.setString(_accountUserIdKey, userId);
    await prefs.setString(_accountPasswordKey, password);
    await prefs.setString(_userNameKey, name);
    await prefs.setBool(_isLoggedInKey, true);
  }

  Future<void> saveAccountBackupCredentials({
    required String userId,
    required String password,
  }) async {
    try {
      await _secureStorage.write(key: _accountUserIdKey, value: userId);
      await _secureStorage.write(key: _accountPasswordKey, value: password);
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_accountUserIdKey, userId);
    await prefs.setString(_accountPasswordKey, password);
  }

  Future<String?> getUserId() async {
    try {
      final val = await _secureStorage.read(key: _accountUserIdKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_accountUserIdKey);
  }

  Future<String?> getAccountPassword() async {
    try {
      final val = await _secureStorage.read(key: _accountPasswordKey);
      if (val != null && val.isNotEmpty) return val;
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_accountPasswordKey);
  }

  Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_isLoggedInKey) ?? false;
  }

  Future<void> clearAccountSession() async {
    try {
      await _secureStorage.delete(key: _jwtKey);
      await _secureStorage.delete(key: _accountUserIdKey);
      await _secureStorage.delete(key: _accountPasswordKey);
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_jwtKey);
    await prefs.remove(_accountUserIdKey);
    await prefs.remove(_accountPasswordKey);
    await prefs.setBool(_isLoggedInKey, false);
  }
}
