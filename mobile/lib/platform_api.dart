import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class Job {
  const Job(
    this.id,
    this.title,
    this.company,
    this.source,
    this.score, {
    this.url = '',
    this.salary = '',
    this.postedAt = '',
    this.contact = '',
    this.coverLetter = '',
    this.subject = '',
    this.cvReady = false,
  });

  factory Job.fromJson(Map<String, dynamic> json) {
    String field(String key) => (json[key] as String? ?? '').trim();
    return Job(
      field('id'),
      field('title'),
      field('company'),
      field('source'),
      (json['match_score'] as num? ?? 0).toInt().clamp(0, 100),
      url: field('job_url'),
      salary: field('salary'),
      postedAt: field('posted_at'),
      contact: field('hr_email'),
      coverLetter: field('cover_letter'),
      subject: field('email_subject'),
      cvReady: json['cv_ready'] == true,
    );
  }

  final String id, title, company, source, url, salary, postedAt;
  final String contact, coverLetter, subject;
  final int score;
  final bool cvReady;

  String get label => title.isEmpty ? 'Vakansiya' : title;
  String get employer => company.isEmpty ? 'Şirkət göstərilməyib' : company;
  String get sourceName {
    final uri = Uri.tryParse(source);
    return uri != null && uri.host.isNotEmpty
        ? uri.host.replaceFirst('www.', '')
        : source;
  }

  Uri? get listing {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    return uri;
  }
}

class ApiFailure implements Exception {
  const ApiFailure(this.message);
  final String message;
}

String friendlyError(Object error) {
  if (error is ApiFailure) return error.message;
  if (error is TimeoutException) return 'Bağlantı gecikir. Yenidən cəhd edin.';
  if (error is http.ClientException) {
    return 'Bağlantını yoxlayıb yenidən cəhd edin.';
  }
  if (error is FirebaseAuthException) {
    return switch (error.code) {
      'network-request-failed' => 'İnternet bağlantısını yoxlayın.',
      'too-many-requests' =>
        'Çox sayda cəhd edildi. Bir az sonra yenidən yoxlayın.',
      'email-already-in-use' => 'Bu e-poçtla artıq hesab var.',
      'weak-password' => 'Ən azı 6 simvoldan ibarət şifrə seçin.',
      'invalid-email' => 'Düzgün e-poçt ünvanı daxil edin.',
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' => 'E-poçt və ya şifrə yanlışdır.',
      _ => 'Hesab əməliyyatı baş tutmadı. Yenidən cəhd edin.',
    };
  }
  return 'Əməliyyat baş tutmadı. Yenidən cəhd edin.';
}

abstract interface class PlatformApi {
  Future<List<Job>> jobs();
  Future<Map<String, dynamic>?> profile();
  Future<Map<String, dynamic>> importCv(Uint8List bytes);
  Future<Map<String, dynamic>> saveProfile(Map<String, dynamic> profile);
  Future<String> scan();
  Future<String> generateCv(String id);
  Future<Uint8List> pdf(String id);
  void close();
}

class LiveApi implements PlatformApi {
  LiveApi(this.user, {http.Client? client, Uri? origin})
    : _client = client ?? http.Client(),
      _origin =
          origin ??
          Uri.parse(
            const String.fromEnvironment(
              'API_BASE_URL',
              defaultValue: 'https://job-auto-flow.onrender.com',
            ),
          );

  final User user;
  final http.Client _client;
  final Uri _origin;
  static const _timeout = Duration(seconds: 30);

  Future<http.Response> _request(
    String method,
    List<String> path, {
    Map<String, dynamic>? body,
    bool pdf = false,
    Uint8List? upload,
  }) async {
    if (_origin.scheme != 'https' ||
        _origin.host.isEmpty ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment) {
      throw const ApiFailure('API ünvanı etibarlı HTTPS ünvanı olmalıdır.');
    }
    final uri = _origin.replace(
      pathSegments: [
        ..._origin.pathSegments.where((part) => part.isNotEmpty),
        'api',
        'v1',
        ...path,
      ],
    );
    Future<http.Response> send(bool refresh) async {
      final token = await user.getIdToken(refresh).timeout(_timeout);
      if (token == null || token.isEmpty) {
        throw const ApiFailure('Sessiyanı yeniləmək üçün yenidən daxil olun.');
      }
      final request = http.Request(method, uri)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer $token',
          'Accept': pdf ? 'application/pdf' : 'application/json',
          if (body != null) 'Content-Type': 'application/json',
          if (upload != null) 'Content-Type': 'application/pdf',
        });
      if (body != null) request.body = jsonEncode(body);
      if (upload != null) request.bodyBytes = upload;
      return _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(upload == null ? _timeout : const Duration(seconds: 90));
    }

    var response = await send(false);
    if (response.statusCode == 401) response = await send(true);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response;
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const ApiFailure(
        'Giriş təsdiqlənmədi. Hesabınıza yenidən daxil olun.',
      );
    }
    if (response.statusCode == 404 && pdf) {
      throw const ApiFailure('PDF hazırda əlçatan deyil. Siyahını yeniləyin.');
    }
    if (response.statusCode == 404 && upload != null) {
      throw const ApiFailure('CV idxalı serverdə hazırda əlçatan deyil.');
    }
    if (response.statusCode == 502 && upload != null) {
      throw const ApiFailure(
        'CV analizi hazırda əlçatan deyil. Yenidən cəhd edin.',
      );
    }
    if (response.statusCode >= 500) {
      throw const ApiFailure(
        'Server hazırda əlçatan deyil. Bir az sonra yenidən yoxlayın.',
      );
    }
    final detail = _readJson(response)['detail'];
    if (detail is String && detail.isNotEmpty) throw ApiFailure(detail);
    throw const ApiFailure('Server sorğunu qəbul etmədi.');
  }

  Map<String, dynamic> _readJson(http.Response response) {
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is Map<String, dynamic>) return data;
    } on FormatException {
      throw const ApiFailure('Serverdən gözlənilməyən cavab alındı.');
    }
    throw const ApiFailure('Serverdən gözlənilməyən cavab alındı.');
  }

  @override
  Future<List<Job>> jobs() async {
    final data = _readJson(await _request('GET', ['jobs']));
    return (data['jobs'] as List)
        .cast<Map<String, dynamic>>()
        .map(Job.fromJson)
        .toList();
  }

  @override
  Future<Map<String, dynamic>?> profile() async =>
      _readJson(await _request('GET', ['profile']))['profile']
          as Map<String, dynamic>?;

  @override
  Future<Map<String, dynamic>> importCv(Uint8List bytes) async =>
      _readJson(
            await _request('POST', ['profile', 'import-cv'], upload: bytes),
          )['profile']
          as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>> saveProfile(
    Map<String, dynamic> profile,
  ) async =>
      _readJson(await _request('PUT', ['profile'], body: profile))['profile']
          as Map<String, dynamic>;

  @override
  Future<String> scan() async =>
      _readJson(
            await _request('POST', ['scan'], body: {'sources': []}),
          )['detail']
          as String? ??
      'Skan sorğusu göndərildi.';

  @override
  Future<String> generateCv(String id) async =>
      _readJson(
            await _request(
              'POST',
              ['jobs', 'generate-cv'],
              body: {
                'job_ids': [id],
              },
            ),
          )['detail']
          as String? ??
      'CV sorğusu göndərildi.';

  @override
  Future<Uint8List> pdf(String id) async {
    final response = await _request('GET', ['jobs', id, 'pdf'], pdf: true);
    final bytes = response.bodyBytes;
    if (bytes.length < 5 ||
        ascii.decode(bytes.take(5).toList(), allowInvalid: true) != '%PDF-') {
      throw const ApiFailure('Server etibarlı PDF qaytarmadı.');
    }
    return bytes;
  }

  @override
  void close() => _client.close();
}

class DemoApi implements PlatformApi {
  Map<String, dynamic>? _profile = {
    'full_name': 'Aylin Məmmədova',
    'headline': 'Məhsul dizayneri',
    'location': 'Bakı',
    'years_experience': 4,
    'core_skills': ['Figma', 'UX'],
  };
  static const _jobs = [
    Job(
      '1',
      'Senior Product Designer',
      'PASHA Holding',
      'jobsearch.az',
      96,
      salary: '2 500 – 3 500 ₼',
      postedAt: 'Bu gün',
    ),
    Job(
      '2',
      'UX/UI Designer',
      'Bank Respublika',
      'hellojob.az',
      89,
      salary: '1 800 – 2 500 ₼',
      postedAt: 'Dünən',
    ),
    Job(
      '3',
      'Product Design Lead',
      'Kapital Bank',
      'smartjob.az',
      84,
      postedAt: '2 gün əvvəl',
      cvReady: true,
    ),
    Job(
      '4',
      'UX Researcher',
      'Azercell',
      'busy.az',
      78,
      postedAt: '3 gün əvvəl',
    ),
  ];

  @override
  Future<List<Job>> jobs() async => _jobs;
  @override
  Future<Map<String, dynamic>?> profile() async => _profile;
  @override
  Future<Map<String, dynamic>> importCv(Uint8List bytes) async =>
      throw const ApiFailure('CV idxalı üçün hesabınıza daxil olun.');
  @override
  Future<Map<String, dynamic>> saveProfile(
    Map<String, dynamic> profile,
  ) async => _profile = Map.of(profile);
  @override
  Future<String> scan() async =>
      'Nümunə rejimində hazır vakansiyalar göstərilir.';
  @override
  Future<String> generateCv(String id) async =>
      'PDF hazırlamaq üçün hesabınıza daxil olun.';
  @override
  Future<Uint8List> pdf(String id) async =>
      throw const ApiFailure('PDF yükləmək üçün hesabınıza daxil olun.');
  @override
  void close() {}
}
