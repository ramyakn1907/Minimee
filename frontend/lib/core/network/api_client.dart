import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../security/secure_storage_service.dart';

class ApiClient {
  static void Function()? onSessionInvalidated;
  static final ValueNotifier<bool> isWakingServer = ValueNotifier<bool>(false);
  static const Duration _coldStartTimeout = Duration(seconds: 65);
  final SecureStorageService _storage = SecureStorageService();

  bool _isTransientWakeStatus(int statusCode) =>
      statusCode == 502 || statusCode == 503 || statusCode == 504;

  Future<void> _pingHealthBestEffort() async {
    try {
      await http.get(_buildUri('/health')).timeout(_coldStartTimeout);
    } catch (_) {}
  }

  Future<http.Response> _sendWithWakeRetry(
    Future<http.Response> Function() sendFn, {
    Duration timeout = _coldStartTimeout,
    int maxRetries = 2,
  }) async {
    int attempt = 0;
    while (true) {
      try {
        final response = await sendFn().timeout(timeout);
        if (_isTransientWakeStatus(response.statusCode) && attempt < maxRetries) {
          attempt++;
          isWakingServer.value = true;
          await _pingHealthBestEffort();
          await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        if (isWakingServer.value) isWakingServer.value = false;
        return response;
      } on TimeoutException {
        if (attempt >= maxRetries) {
          if (isWakingServer.value) isWakingServer.value = false;
          rethrow;
        }
        attempt++;
        isWakingServer.value = true;
        await _pingHealthBestEffort();
        await Future.delayed(const Duration(seconds: 2));
      } on SocketException {
        if (attempt >= maxRetries) {
          if (isWakingServer.value) isWakingServer.value = false;
          rethrow;
        }
        attempt++;
        isWakingServer.value = true;
        await Future.delayed(const Duration(seconds: 2));
      } on http.ClientException {
        if (attempt >= maxRetries) {
          if (isWakingServer.value) isWakingServer.value = false;
          rethrow;
        }
        attempt++;
        isWakingServer.value = true;
        await _pingHealthBestEffort();
        await Future.delayed(const Duration(seconds: 2));
      }
    }
  }

  bool _isSessionInvalidatedResponse(http.Response response) {
    if (response.statusCode != 401) return false;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['detail'] != null) {
        final detail = decoded['detail'].toString().toLowerCase();
        return detail.contains('another device') || detail.contains('session expired');
      }
    } catch (_) {}
    return false;
  }

  Future<void> _handleUnauthorizedResponse(http.Response response) async {
    if (_isSessionInvalidatedResponse(response)) {
      await _storage.clearAccountSession();
      onSessionInvalidated?.call();
    }
  }

  Future<String?> ensureBackendSessionToken({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final existing = await _storage.getAuthToken();
      if (existing != null && existing.isNotEmpty) {
        return existing;
      }
    }

    try {
      final storedEmail = await _storage.getUserEmail();
      final email = (storedEmail != null && storedEmail.contains('@'))
          ? storedEmail
          : 'minimee_local@example.com';

      final uri = _buildUri(ApiConfig.authDevLogin);
      final resp = await http.post(
        uri,
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'email': email,
          'name': 'Minimee User',
        }),
      );
      if (resp.statusCode >= 200 && resp.statusCode < 300 && resp.body.isNotEmpty) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final token = data['access_token']?.toString();
        if (token != null && token.isNotEmpty) {
          await _storage.saveAuthSession(
            token: token,
            email: email,
            name: (data['user']?['name'] ?? 'Minimee User').toString(),
            driveFolderId: data['drive_folder_id']?.toString(),
          );
          return token;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, String>> _getHeaders({
    bool isJson = true,
    String? overrideToken,
    bool forceRefresh = false,
  }) async {
    final token = overrideToken ?? await ensureBackendSessionToken(forceRefresh: forceRefresh);
    final headers = <String, String>{};
    if (isJson) {
      headers['Content-Type'] = 'application/json';
      headers['Accept'] = 'application/json';
    }
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  Uri _buildUri(String path, [Map<String, dynamic>? queryParams]) {
    final base = ApiConfig.baseUrl.endsWith('/')
        ? ApiConfig.baseUrl.substring(0, ApiConfig.baseUrl.length - 1)
        : ApiConfig.baseUrl;
    final fullUrl = '$base$path';

    if (queryParams != null && queryParams.isNotEmpty) {
      final strParams = queryParams.map((k, v) => MapEntry(k, v.toString()));
      return Uri.parse(fullUrl).replace(queryParameters: strParams);
    }
    return Uri.parse(fullUrl);
  }

  Future<dynamic> get(String path, [Map<String, dynamic>? queryParams, String? overrideToken]) async {
    final uri = _buildUri(path, queryParams);
    var headers = await _getHeaders(overrideToken: overrideToken);
    var response = await _sendWithWakeRetry(() => http.get(uri, headers: headers));
    if (response.statusCode == 401 && overrideToken == null) {
      if (_isSessionInvalidatedResponse(response)) {
        await _handleUnauthorizedResponse(response);
      } else {
        headers = await _getHeaders(forceRefresh: true);
        response = await _sendWithWakeRetry(() => http.get(uri, headers: headers));
      }
    }
    return _handleResponse(response);
  }

  Future<dynamic> post(String path, dynamic body, {String? overrideToken}) async {
    final uri = _buildUri(path);
    final encodedBody = body is String ? body : jsonEncode(body);
    var headers = await _getHeaders(overrideToken: overrideToken);
    var response = await _sendWithWakeRetry(() => http.post(uri, headers: headers, body: encodedBody));
    if (response.statusCode == 401 && overrideToken == null) {
      if (_isSessionInvalidatedResponse(response)) {
        await _handleUnauthorizedResponse(response);
      } else {
        headers = await _getHeaders(forceRefresh: true);
        response = await _sendWithWakeRetry(() => http.post(uri, headers: headers, body: encodedBody));
      }
    }
    return _handleResponse(response);
  }

  Future<dynamic> postPublic(
    String path,
    dynamic body, {
    Duration timeout = _coldStartTimeout,
  }) async {
    final uri = _buildUri(path);
    final encodedBody = body is String ? body : jsonEncode(body);
    final response = await _sendWithWakeRetry(
      () => http.post(
        uri,
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: encodedBody,
      ),
      timeout: timeout,
    );
    return _handleResponse(response);
  }

  Future<dynamic> put(String path, dynamic body, {String? overrideToken}) async {
    final uri = _buildUri(path);
    final encodedBody = body is String ? body : jsonEncode(body);
    var headers = await _getHeaders(overrideToken: overrideToken);
    var response = await _sendWithWakeRetry(() => http.put(uri, headers: headers, body: encodedBody));
    if (response.statusCode == 401 && overrideToken == null) {
      if (_isSessionInvalidatedResponse(response)) {
        await _handleUnauthorizedResponse(response);
      } else {
        headers = await _getHeaders(forceRefresh: true);
        response = await _sendWithWakeRetry(() => http.put(uri, headers: headers, body: encodedBody));
      }
    }
    return _handleResponse(response);
  }

  Future<dynamic> patch(String path, dynamic body) async {
    final uri = _buildUri(path);
    final encodedBody = body is String ? body : jsonEncode(body);
    var headers = await _getHeaders();
    var response = await _sendWithWakeRetry(() => http.patch(uri, headers: headers, body: encodedBody));
    if (response.statusCode == 401) {
      if (_isSessionInvalidatedResponse(response)) {
        await _handleUnauthorizedResponse(response);
      } else {
        headers = await _getHeaders(forceRefresh: true);
        response = await _sendWithWakeRetry(() => http.patch(uri, headers: headers, body: encodedBody));
      }
    }
    return _handleResponse(response);
  }

  Future<dynamic> delete(String path, {String? overrideToken}) async {
    final uri = _buildUri(path);
    var headers = await _getHeaders(overrideToken: overrideToken);
    var response = await _sendWithWakeRetry(() => http.delete(uri, headers: headers));
    if (response.statusCode == 401 && overrideToken == null) {
      if (_isSessionInvalidatedResponse(response)) {
        await _handleUnauthorizedResponse(response);
      } else {
        headers = await _getHeaders(forceRefresh: true);
        response = await _sendWithWakeRetry(() => http.delete(uri, headers: headers));
      }
    }
    return _handleResponse(response);
  }

  dynamic _handleResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return {};
      return jsonDecode(utf8.decode(response.bodyBytes));
    } else {
      String errorMessage = 'Request failed (${response.statusCode})';
      try {
        final errorJson = jsonDecode(utf8.decode(response.bodyBytes));
        if (errorJson is Map && errorJson.containsKey('detail')) {
          errorMessage = errorJson['detail'];
        }
      } catch (_) {}
      throw Exception(errorMessage);
    }
  }
}
