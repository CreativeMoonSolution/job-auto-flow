import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:firebase_auth/firebase_auth.dart';

/// Backend (Render FastAPI) ilə danışan nazik REST müştəri.
/// Bütün `/api/v1/*` endpointləri Firebase ID token ilə qorunur.
class ApiClient {
  /// Production backend ünvanı. Lokal test üçün dəyişdirə bilərsiniz.
  static const String baseUrl = 'https://job-auto-flow.onrender.com';

  static Future<Map<String, String>> _headers() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = user == null ? '' : await user.getIdToken();
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  static Future<Map<String, dynamic>?> getProfile() async {
    final res = await http.get(
      Uri.parse('$baseUrl/api/v1/profile'),
      headers: await _headers(),
    );
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return data['profile'] as Map<String, dynamic>?;
  }

  static Future<void> saveProfile(Map<String, dynamic> profile) async {
    await http.put(
      Uri.parse('$baseUrl/api/v1/profile'),
      headers: await _headers(),
      body: jsonEncode(profile),
    );
  }

  static Future<List<dynamic>> getJobs() async {
    final res = await http.get(
      Uri.parse('$baseUrl/api/v1/jobs'),
      headers: await _headers(),
    );
    if (res.statusCode != 200) return [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['jobs'] as List<dynamic>?) ?? [];
  }

  static Future<void> startScan(List<String> sources) async {
    await http.post(
      Uri.parse('$baseUrl/api/v1/scan'),
      headers: await _headers(),
      body: jsonEncode({'sources': sources}),
    );
  }

  static Future<void> generateCv(List<String> jobIds) async {
    await http.post(
      Uri.parse('$baseUrl/api/v1/jobs/generate-cv'),
      headers: await _headers(),
      body: jsonEncode({'job_ids': jobIds}),
    );
  }

  static Future<void> registerDeviceToken(String token, {String platform = 'android'}) async {
    await http.post(
      Uri.parse('$baseUrl/api/v1/device-token'),
      headers: await _headers(),
      body: jsonEncode({'token': token, 'platform': platform}),
    );
  }
}