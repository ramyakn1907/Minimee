import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../security/secure_storage_service.dart';

class ApiClient {
  final SecureStorageService _storage = SecureStorageService();

  Future<Map<String, String>> _getHeaders({bool isJson = true}) async {
    final token = await _storage.getAuthToken();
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

  Future<dynamic> get(String path, [Map<String, dynamic>? queryParams]) async {
    final uri = _buildUri(path, queryParams);
    final headers = await _getHeaders();
    final response = await http.get(uri, headers: headers);
    return _handleResponse(response);
  }

  Future<dynamic> post(String path, dynamic body) async {
    final uri = _buildUri(path);
    final headers = await _getHeaders();
    final response = await http.post(
      uri,
      headers: headers,
      body: body is String ? body : jsonEncode(body),
    );
    return _handleResponse(response);
  }

  Future<dynamic> put(String path, dynamic body) async {
    final uri = _buildUri(path);
    final headers = await _getHeaders();
    final response = await http.put(
      uri,
      headers: headers,
      body: body is String ? body : jsonEncode(body),
    );
    return _handleResponse(response);
  }

  Future<dynamic> patch(String path, dynamic body) async {
    final uri = _buildUri(path);
    final headers = await _getHeaders();
    final response = await http.patch(
      uri,
      headers: headers,
      body: body is String ? body : jsonEncode(body),
    );
    return _handleResponse(response);
  }

  Future<dynamic> delete(String path) async {
    final uri = _buildUri(path);
    final headers = await _getHeaders();
    final response = await http.delete(uri, headers: headers);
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
