# Job Auto-Flow — Mobil Tətbiq (Flutter)

Android + iOS üçün Flutter mobil tətbiqi. Render-dəki FastAPI backend-ə bağlanır.

## Tələblər

- Flutter SDK (3.x)
- Firebase layihəsi (Authentication: Email/Password + Google aktiv)

## 1. Platform qovluqlarını yarat

Bu kataloqda yalnız source (`lib/`, `pubspec.yaml`) var. Platform qovluqlarını (`android/`, `ios/`) yaratmaq üçün:

```bash
cd mobile
flutter create --platforms=android,ios .
flutter pub get
```

> `flutter create .` mövcud `lib/` və `pubspec.yaml` fayllarını saxlayır, yalnız çatışmayan platform fayllarını əlavə edir.

## 2. Firebase konfiqurasiyası

1. `console.firebase.google.com` → layihəniz → **Project settings**
2. **Android app** əlavə edin (package: `com.example.job_auto_flow`), `google-services.json` endirib `android/app/` qovluğuna qoyun.
3. **iOS app** əlavə edin (bundle id: `com.example.jobAutoFlow`), `GoogleService-Info.plist` endirib `ios/Runner/` qovluğuna qoyun.

### Google Sign-In üçün (yalnız Android)

Android-də Google Sign-In işləməsi üçün Firebase-ə **SHA-1 barmaq izi** əlavə edilməlidir:

```bash
cd android
./gradlew signingReport
```

`SHA1` dəyərini Firebase → Project settings → Android app → **Add fingerprint**-ə yapışdırın.

## 3. Backend ünvanı

`lib/api.dart` faylındakı `baseUrl` ilkin olaraq:

```dart
static const String baseUrl = 'https://job-auto-flow.onrender.com';
```

Lokal test üçün öz backend URL-inizlə əvəz edin.

## 4. İşə sal

```bash
flutter run
```

## Ekranlar

| Tab | Funksiya |
|---|---|
| Proqram işə salınanda | Giriş (Email/Google) |
| Profil | CV məlumatları + bacarıqlar (PUT /api/v1/profile) |
| Vakansiyalar | Elanlar + skan başlat (GET /api/v1/jobs, POST /api/v1/scan) |
| CV | Seçilmiş elanlara CV yarat (POST /api/v1/jobs/generate-cv) |

## Backend endpoint-ləri (Render)

- `GET /api/auth/me` — Firebase token → istifadəçi
- `GET/PUT /api/v1/profile`
- `GET /api/v1/jobs`
- `POST /api/v1/scan`
- `POST /api/v1/jobs/generate-cv`
- `GET /api/v1/jobs/{id}/pdf`
- `POST /api/v1/device-token` (FCM push üçün, növbəti addım)

## Hazırda olmayanlar (növbəti addımlar)

- FCM push bildiriş
- PDF-in yüklənməsi/görüntüsü app daxilində
- CV üçün mənbə seçimi (hazırda boş siyahı = bütün 12 mənbə)