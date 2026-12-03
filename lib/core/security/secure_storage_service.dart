import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SecureStorageService {
  static const _jwtKey = 'user_jwt_access_token';
  static const _userEmailKey = 'user_email';
  static const _userNameKey = 'user_name';
  static const _driveFolderIdKey = 'drive_folder_id';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<void> saveAuthSession({
    required String token,
    required String email,
    required String name,
    String? driveFolderId,
  }) async {
    await _secureStorage.write(key: _jwtKey, value: token);
    await _secureStorage.write(key: _userEmailKey, value: email);
    await _secureStorage.write(key: _userNameKey, value: name);
    if (driveFolderId != null) {
      await _secureStorage.write(key: _driveFolderIdKey, value: driveFolderId);
    }
  }

  Future<String?> getAuthToken() async {
    try {
      return await _secureStorage.read(key: _jwtKey);
    } catch (_) {
      // Fallback to shared preferences in web/desktop simulations
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_jwtKey);
    }
  }

  Future<String?> getUserEmail() async {
    return await _secureStorage.read(key: _userEmailKey);
  }

  Future<String?> getDriveFolderId() async {
    return await _secureStorage.read(key: _driveFolderIdKey);
  }

  Future<void> clearSession() async {
    await _secureStorage.deleteAll();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_jwtKey);
  }
}
