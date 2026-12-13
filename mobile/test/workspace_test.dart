import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:job_auto_flow/main.dart';
import 'package:job_auto_flow/platform_api.dart';
import 'package:job_auto_flow/workspace.dart';

void main() {
  setUp(() {
    WidgetController.hitTestWarningShouldBeFatal = true;
  });

  void phoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(450, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('sample mode opens, searches, and shows a job detail', (
    tester,
  ) async {
    phoneViewport(tester);
    await tester.pumpWidget(const JobAutoFlowApp());
    await tester.tap(find.text('Nümunəyə bax'));
    await tester.pumpAndSettle();

    expect(find.text('Nümunə rejimi'), findsOneWidget);
    expect(find.text('Senior Product Designer'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'respublika');
    await tester.pumpAndSettle();
    expect(find.text('Senior Product Designer'), findsNothing);
    expect(find.text('UX/UI Designer'), findsOneWidget);

    await tester.tap(find.text('UX/UI Designer'));
    await tester.pumpAndSettle();
    expect(find.text('CV hazırla'), findsOneWidget);
    await tester.tap(find.text('CV hazırla'));
    await tester.pumpAndSettle();
    expect(
      find.text('PDF hazırlamaq üçün hesabınıza daxil olun.'),
      findsOneWidget,
    );
  });

  testWidgets('ready CVs can be reached from the CV destination', (
    tester,
  ) async {
    phoneViewport(tester);
    await tester.pumpWidget(const JobAutoFlowApp());
    await tester.tap(find.text('Nümunəyə bax'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CV-lər'));
    await tester.pumpAndSettle();
    expect(find.text('Product Design Lead'), findsOneWidget);
    expect(find.text('Senior Product Designer'), findsNothing);
  });

  testWidgets('job load errors can be retried', (tester) async {
    phoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(
          createApi: _RetryApi.new,
          email: '',
          signOut: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Şəbəkə əlçatan deyil'), findsOneWidget);
    await tester.tap(find.text('Yenidən cəhd et'));
    await tester.pumpAndSettle();
    expect(find.text('Senior Product Designer'), findsOneWidget);
  });

  testWidgets('scan sends the selected source and follows server progress', (
    tester,
  ) async {
    phoneViewport(tester);
    final api = _ScanApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(createApi: () => api, email: '', signOut: () async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yeni skan'));
    // The busy indicator behind the picker keeps scheduling frames.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'busy.az'));
    await tester.pump();
    await tester.tap(find.text('Skanı başlat (1)'));
    await tester.pumpAndSettle();

    expect(api.submitted, ['https://busy.az/vacancies']);
    expect(find.text('Skan növbədədir'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(
              of: find.text('Yeni skan'),
              matching: find.bySubtype<FilledButton>(),
            ),
          )
          .onPressed,
      isNull,
    );

    api.operation = const ScanOperation(
      id: 'scan',
      status: ScanStatus.running,
      total: 1,
      currentSource: 'https://busy.az/vacancies',
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Skan icra olunur'), findsOneWidget);
    expect(find.text('Hazırda yoxlanır · busy.az'), findsOneWidget);

    api.operation = const ScanOperation(
      id: 'scan',
      status: ScanStatus.completed,
      total: 1,
      processed: 1,
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Skan tamamlandı'), findsOneWidget);
    expect(find.text('1/1 mənbə yoxlanıb'), findsOneWidget);
    expect(api.jobsRequests, 2);
  });

  testWidgets('profile saves preserve structured CV data', (tester) async {
    final api = _ProfileApi();
    phoneViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Workspace(createApi: () => api, email: '', signOut: () async {}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Profil'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ad və soyad'),
      'Aylin',
    );
    final save = find.text('Profili yadda saxla');
    await tester.scrollUntilVisible(
      save.hitTestable(),
      350,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(api.saved?['full_name'], 'Aylin');
    expect(api.saved?['experience'], [
      {'company': 'Test'},
    ]);
    expect(find.text('Profil yadda saxlanıldı.'), findsOneWidget);
  });

  testWidgets(
    'PDF import fills a draft without saving and preserves missing fields',
    (tester) async {
      phoneViewport(tester);
      final api = _ProfileApi();
      const channel = MethodChannel('job_auto_flow/documents');
      final messenger = tester.binding.defaultBinaryMessenger;
      final bytes = Uint8List.fromList('%PDF-test'.codeUnits);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickPdf');
        return bytes;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        MaterialApp(
          home: Workspace(
            createApi: () => api,
            email: '',
            signOut: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Profil'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'E-poçt'),
        'user@example.com',
      );
      await tester.tap(find.text('PDF-dən CV idxal et'));
      await tester.pumpAndSettle();

      expect(api.imported, bytes);
      expect(api.saved, isNull);
      expect(find.text('Leyla Əliyeva'), findsOneWidget);
      expect(find.text('user@example.com'), findsOneWidget);
      expect(
        find.text(
          'CV məlumatları əlavə edildi. Yoxlayın və profili yadda saxlayın.',
        ),
        findsOneWidget,
      );

      final save = find.text('Profili yadda saxla');
      await tester.scrollUntilVisible(
        save.hitTestable(),
        350,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(api.saved?['full_name'], 'Leyla Əliyeva');
      expect(api.saved?['email'], 'user@example.com');
      expect(api.saved?['experience'], [
        {'company': 'Yeni şirkət'},
      ]);
      expect(api.saved?['education'], ['Bakı Dövlət Universiteti']);
    },
  );
}

class _RetryApi extends DemoApi {
  bool _failed = false;

  @override
  Future<List<Job>> jobs() async {
    if (!_failed) {
      _failed = true;
      throw const ApiFailure('Şəbəkə əlçatan deyil');
    }
    return super.jobs();
  }
}

class _ScanApi extends DemoApi {
  ScanOperation? operation;
  List<String>? submitted;
  int jobsRequests = 0;

  @override
  Future<List<Job>> jobs() {
    jobsRequests++;
    return super.jobs();
  }

  @override
  Future<ScanState?> scanState() async => (
    sources: ['https://busy.az/vacancies', 'https://jobsearch.az/vacancies'],
    operation: operation,
  );

  @override
  Future<ScanSubmission> scan({List<String> sources = const []}) async {
    submitted = sources;
    operation = ScanOperation(
      id: 'scan',
      status: ScanStatus.queued,
      total: sources.length,
    );
    return (message: 'Skan növbədədir.', operation: operation);
  }

  @override
  Future<ScanOperation> scanOperation(String id) async => operation!;
}

class _ProfileApi extends DemoApi {
  Map<String, dynamic>? saved;
  Uint8List? imported;

  @override
  Future<Map<String, dynamic>> importCv(Uint8List bytes) async {
    imported = bytes;
    return {
      'full_name': 'Leyla Əliyeva',
      'experience': [
        {'company': 'Yeni şirkət'},
      ],
      'education': ['Bakı Dövlət Universiteti'],
    };
  }

  @override
  Future<Map<String, dynamic>?> profile() async => {
    'full_name': 'Nigar',
    'experience': [
      {'company': 'Test'},
    ],
  };

  @override
  Future<Map<String, dynamic>> saveProfile(Map<String, dynamic> profile) async {
    saved = profile;
    return profile;
  }
}
