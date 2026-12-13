# Job Auto-Flow staging və production

## Staging

`bash ops/stage-check.sh` Oracle hostunda ayrıca PostgreSQL bazası və giriş rolu yaradır. Sınaq sintetik istifadəçilərlə miqrasiyanı, vakansiya skanını, CV-ni, hesablar üzrə məlumat izolyasiyasını, silinmə növbəsini və paralel sorğuları yoxlayır. Sonda müvəqqəti baza və rol silinir. Firebase ID tokeninin yoxlanması və Firebase hesabının silinməsi sınaqda imitasiya olunur.

`bash ops/check-release.sh` yerli olaraq Python və shell sintaksisini, Flutter analizini və testlərini yoxlayır. Flutter PATH-də deyilsə, `FLUTTER_BIN` ilə binar faylın yolunu verin.

Staging sınağı pilotla eyni VM-də işlədiyi üçün gecikmə ölçüləri həmin maşının yükündən asılıdır. İctimai buraxılışdan əvvəl ayrıca mühitdə real trafiki təmsil edən yüklə gecikməni, növbənin boşalma vaxtını və bərpa müddətini ölçün.

## Servislər

| Komponent | Vəzifə |
| --- | --- |
| Caddy və Flutter | Veb tətbiqini HTTPS ilə təqdim edir və API sorğularını FastAPI-yə ötürür. Android eyni HTTPS API-yə qoşulur. |
| FastAPI və Firebase Auth | ID tokenini doğrulayır, hesab məlumatlarını və səhifələnmiş vakansiyaları qaytarır, sorğu limitlərini tətbiq edir və uzun işləri növbəyə alır. |
| Collector | İcazəli mənbələrdən ictimai elanları toplayır və ümumi kataloqu yeniləyir. Ayrıca PostgreSQL rolu istifadə olunur. |
| Skan worker-i | Ümumi kataloqdakı elanları profilə uyğun sıralayır və istifadəçinin nəticələrini yazır. |
| CV və hesab worker-i | PDF hazırlayır və hesab silinməsi müraciətlərini icra edir. PDF-lər özəl object storage bucket-də saxlanır. |
| PostgreSQL | Alembic sxem versiyasını, profil məlumatlarını, kataloqu və iş növbəsini saxlayır. Worker işi müddətli lease ilə götürür və xəta zamanı məhdud sayda təkrarlayır. |
| Daxili AI servisi | `public_vacancies` rejimində vakansiyadan çıxarılan bacarıq adlarını Gemini-yə göndərir. Profil məlumatları və CV yaradılması serverdə emal olunur. |

## Production konfiqurasiyası

1. `.env.production.example` əsasında serverdə `.env.production` yaradın və fayla yalnız xidmət istifadəçisinin girişini verin. Domeni production hostuna yönləndirin və 80/443 portlarını Caddy üçün açın. PostgreSQL və AI xidmətini daxili şəbəkədə saxlayın.
2. Ayrı Firebase layihəsində Google girişini açın, veb domenini təsdiqləyin və Android tətbiqini son paket identifikatoru və imzalama sertifikatı ilə qeydiyyatdan keçirin. Firebase servis hesabına istifadəçi silmək üçün tələb olunan icazəni verin. Serverdə həmin faylın yolunu `JOBFLOW_FIREBASE_ADMIN_FILE` ilə göstərin.
3. PostgreSQL-də `jobflow_collector` adlı ayrıca `LOGIN` rolu yaradın və əlaqə sətrini `JOBFLOW_COLLECTOR_DATABASE_URL` sahəsinə yazın. Deploy miqrasiyadan sonra rola kataloqun iki cədvəlində oxuma və yazma icazəsi verir.
4. Ayrı özəl bucket-lər yaradın. Sənəd xidməti PDF bucket-də oxuma, yazma və silmə icazəsi, ehtiyat nüsxə xidməti isə backup bucket-də yazma və yükləməni təsdiqləmə icazəsi ilə işləyir. Bucket-lərin açarlarını ayrı saxlayın. Backup bucket-də təsdiqlənmiş saxlanma müddətinə uyğun müddəti bitmiş nüsxələrin silinməsi qaydasını qurun. Şifrəli nüsxənin açılması üçün tələb olunan sertifikatın şəxsi açarını backup serverindən ayrı saxlayın.
5. `bash ops/web-release.sh <firebase-web-config.json>` ilə cari commit üçün veb artefaktını `web/releases/<commit>/` qovluğuna yığın. `bash ops/release-production.sh deploy` əvvəlcə commit etiketi ilə image-ləri qurur, miqrasiyanı tətbiq edir və servislərin sağlamlığını yoxlayır. Sonra `web/current` həmin commit-ə keçirilir.
6. Android üçün `JOBFLOW_ANDROID_APPLICATION_ID`, `JOBFLOW_API_ORIGIN` və `JOBFLOW_ANDROID_*` imzalama dəyişənlərini təyin edin. `bash ops/android-release.sh` veblə eyni HTTPS API-yə qoşulan imzalı AAB qurur. Google Play üçün veb buraxılışındakı `/account-deletion.html` səhifəsinin ünvanını göstərin. Buraxılışdan əvvəl Google girişi, PDF yükləmə və hesab silinməsini test hesabı ilə cihazda yoxlayın.

## Ehtiyat nüsxə, monitorinq və geri dönüş

`ops/systemd/` daxilindəki production backup və health timer-lərini `/srv/job-auto-flow` quraşdırmasına uyğun aktiv edin. Backup xidməti PostgreSQL dump və PDF siyahısını eyni baza snapshot-ından götürür, arxivi CMS ilə şifrələyir və ayrıca bucket-ə yükləyir. Yüklənməsi təsdiqlənmiş yerli nüsxələr standart olaraq 14 gündən sonra silinir. Health xidməti API və worker-ləri, növbə gecikməsini, kataloqun yenilənməsini və son təsdiqlənmiş backup-ı yoxlayır. Timer xətalarını əməliyyat xəbərdarlıq kanalına qoşun. `bash ops/restore-check.sh <archive> <certificate> <private-key>` arxivi təcrid edilmiş bazaya bərpa edir və tələb olunan PDF-lərin arxivdə olduğunu yoxlayır.

`bash ops/release-production.sh rollback <commit>` saxlanılmış image və veb artefaktını istifadə edir. Skript köhnə tətbiqin cari sxemi qəbul etdiyini yoxlayır. Uyğunsuz sxemdə düzəliş buraxılışı hazırlayın və ya təsdiqlənmiş ehtiyat nüsxəni ayrıca bazada bərpa edin.

Staging sınağı pilotun VM-ində təcrid edilmiş baza ilə işləyir. İctimai HTTPS, production Firebase girişi və hesab silinməsi, real bucket-lərlə sınaq və son Android imzası production resursları ayrıldıqdan sonra yoxlanılır.
