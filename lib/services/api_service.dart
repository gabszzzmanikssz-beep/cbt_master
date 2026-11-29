import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'byethost_helper.dart';

typedef JsonMap = Map<String, dynamic>;
typedef StringMap = Map<String, String>;

class ApiService {
  static Future<StringMap> getDeviceIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    String? savedId = prefs.getString('cbt_device_id');
    String model = 'Android Device';

    try {
      final deviceInfo = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final android = await deviceInfo.androidInfo;
        final manuf = android.manufacturer.trim();
        final mod = android.model.trim();
        final combined = '$manuf $mod'.trim();
        if (combined.isNotEmpty) {
          model = combined;
        }
        if (savedId == null || savedId.trim().isEmpty) {
          savedId = android.id;
        }
      }
    } catch (_) {}

    if (savedId == null || savedId.trim().isEmpty) {
      savedId = 'DEV-${DateTime.now().millisecondsSinceEpoch}';
    }
    await prefs.setString('cbt_device_id', savedId);

    return {
      'device_id': savedId,
      'device_model': model,
    };
  }

  static Future<StringMap> _buildHeaders({bool withAuth = true}) async {
    final dev = await getDeviceIdentity();
    StringMap bypassHeaders = {};
    try {
      bypassHeaders = await ByethostHelper.getHeaders(AppConfig.apiBaseUrl);
    } catch (_) {}

    final deviceId = dev['device_id'] ?? '';
    final deviceModel = dev['device_model'] ?? 'Android Device';

    final StringMap headers = {
      ...bypassHeaders,
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-Device-Id': deviceId,
      'X-Device-Model': deviceModel,
    };

    if (withAuth) {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('cbt_access_token') ?? '';
      if (token.isNotEmpty) {
        headers['X-Api-Token'] = token;
        headers['Authorization'] = 'Bearer $token';
      }
    }
    return headers;
  }

  static JsonMap _parseJson(http.Response res) {
    try {
      String rawBody = utf8.decode(res.bodyBytes, allowMalformed: true).trim();
      if (rawBody.startsWith('\uFEFF')) {
        rawBody = rawBody.substring(1).trim();
      }
      if (rawBody.isNotEmpty) {
        final decoded = jsonDecode(rawBody);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}

    return {
      'status': false,
      'code': res.statusCode,
      'message': 'Respons server tidak valid (HTTP ${res.statusCode}).',
    };
  }

  static JsonMap _networkError(Object error) {
    if (error is TimeoutException) {
      return {
        'status': false,
        'message':
            'Koneksi ke server habis waktu (Timeout). Periksa jaringan Anda.',
      };
    }
    if (error is SocketException) {
      return {
        'status': false,
        'message':
            'Tidak dapat terhubung ke server. Periksa koneksi Wi-Fi / data.',
      };
    }
    return {
      'status': false,
      'message': 'Gangguan jaringan: $error',
    };
  }

  static Future<JsonMap> checkServerStatus() async {
    try {
      final headers = await _buildHeaders(withAuth: false);
      final res = await http
          .get(Uri.parse('${AppConfig.apiBaseUrl}/status'), headers: headers)
          .timeout(const Duration(seconds: 15));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> login(String username, String password) async {
    try {
      final headers = await _buildHeaders(withAuth: false);
      final dev = await getDeviceIdentity();
      final res = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/login'),
            headers: headers,
            body: jsonEncode({
              'username': username,
              'password': password,
              'device_id': dev['device_id'] ?? '',
              'device_model': dev['device_model'] ?? 'Android Device',
            }),
          )
          .timeout(const Duration(seconds: 20));

      final data = _parseJson(res);
      if (data['status'] == true && data['data'] is Map) {
        final prefs = await SharedPreferences.getInstance();
        final payload = Map<String, dynamic>.from(data['data'] as Map);
        final token =
            (payload['token'] ?? payload['access_token'] ?? '').toString();
        if (token.isNotEmpty) {
          await prefs.setString('cbt_access_token', token);
        }
        if (payload['profile'] != null) {
          await prefs.setString(
              'cbt_profile_json', jsonEncode(payload['profile']));
        }
      }
      return data;
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<void> logoutLocal() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cbt_access_token');
    await prefs.remove('cbt_profile_json');
  }

  static Future<JsonMap> getDashboard() async {
    try {
      final headers = await _buildHeaders();
      final res = await http
          .get(Uri.parse('${AppConfig.apiBaseUrl}/dashboard'), headers: headers)
          .timeout(const Duration(seconds: 20));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> getDetailUjian(int idJadwal) async {
    try {
      final headers = await _buildHeaders();
      final res = await http
          .get(
            Uri.parse(
                '${AppConfig.apiBaseUrl}/detail_ujian?id_jadwal=$idJadwal'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 20));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> mulaiUjian(int idJadwal, {String token = ''}) async {
    try {
      final headers = await _buildHeaders();
      final res = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/mulai_ujian'),
            headers: headers,
            body: jsonEncode({
              'id_jadwal': idJadwal,
              'token': token,
            }),
          )
          .timeout(const Duration(seconds: 25));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> kirimBatchJawaban({
    required int idJadwal,
    required List<dynamic> daftarJawaban,
  }) async {
    try {
      final headers = await _buildHeaders();
      final res = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/simpan_jawaban'),
            headers: headers,
            body: jsonEncode({
              'id_jadwal': idJadwal,
              'jawaban': daftarJawaban,
            }),
          )
          .timeout(const Duration(seconds: 20));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> laporPelanggaran({
    required int idJadwal,
    required String jenisPelanggaran,
  }) async {
    try {
      final headers = await _buildHeaders();
      final res = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/lapor_pelanggaran'),
            headers: headers,
            body: jsonEncode({
              'id_jadwal': idJadwal,
              'jenis_pelanggaran': jenisPelanggaran,
            }),
          )
          .timeout(const Duration(seconds: 15));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }

  static Future<JsonMap> submitUjian({
    required int idJadwal,
    List<dynamic>? daftarJawaban,
  }) async {
    try {
      final headers = await _buildHeaders();
      final Map<String, dynamic> bodyMap = {
        'id_jadwal': idJadwal,
      };
      if (daftarJawaban != null) {
        bodyMap['jawaban'] = daftarJawaban;
      }
      final res = await http
          .post(
            Uri.parse('${AppConfig.apiBaseUrl}/submit_ujian'),
            headers: headers,
            body: jsonEncode(bodyMap),
          )
          .timeout(const Duration(seconds: 25));
      return _parseJson(res);
    } catch (e) {
      return _networkError(e);
    }
  }
}
