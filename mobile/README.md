# Job Auto-Flow for Android and web

The Azerbaijani Android app uses the platform's authenticated API for ranked vacancies, vacancy scans, profile management, tailored CV requests, and PDF downloads. It also supports system light and dark themes. **Nümunəyə bax** opens sample data without a Firebase project or network access.

## Build and run

Use Flutter 3.50 or newer, Java 17, and the Android SDK. Set up an emulator or connect an Android device, then run from this directory.

```sh
flutter pub get
flutter run
```

To build an installable APK for testing, run `flutter build apk --debug`. To distribute a release, configure your Android signing key in `android/app/build.gradle.kts` and build with `flutter build appbundle`.

## Connect Firebase and the platform

1. In the Firebase project used by the API, register the Android application ID `com.example.job_auto_flow` and place its `google-services.json` in `android/app/`. The Gradle plugin reads the file when present.
2. Enable Email/Password authentication. To use Google sign-in, also enable the Google provider, add your signing certificate fingerprints for the relevant build, and download the updated configuration.
3. Set the FastAPI deployment's `FIREBASE_PROJECT_ID` to the same project ID. Pass `--dart-define=API_BASE_URL=https://your-api.example.com` to Flutter when building Android for HTTPS. A debug build can connect to the pilot via a loopback address forwarded with `adb reverse`.
4. For web, register a Web app in the same Firebase project and add the pilot hostname to Firebase Authentication's authorized domains. The web app connects to the API on the same origin. [Oracle pilot instructions](../docs/oci.md)

[Firebase setup documentation](https://firebase.google.com/docs/flutter/setup)

## Scans and CVs

In **Profil**, tap **PDF-dən CV idxal et** to choose an existing CV and prefill your profile. Review the extracted information and tap **Profili yadda saxla** to save it. The Oracle pilot processes uploaded PDFs in memory. Import supports PDFs with selectable text up to 8 MB and 20 pages.

Save your profile before starting a scan or requesting a CV. The server runs these tasks in the background. The app shows scan progress and periodically checks for completed CVs. When a PDF is ready, open its vacancy from **CV-lər** and tap **PDF-i yadda saxla** to download it on web or choose a destination on Android.

Run `flutter analyze` and `flutter test` to check the application.
