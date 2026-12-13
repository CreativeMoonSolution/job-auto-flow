# Job Auto Flow · Oracle Cloud pilotu

```mermaid
flowchart LR
    Android["Android · Firebase Auth"] -->|USB və SSH tuneli| API["FastAPI"]
    Browser["Veb · Firebase Auth"] -->|SSH tuneli| Caddy
    Caddy --> API
    API --> PG["PostgreSQL · profillər, vakansiyalar, növbə"]
    Worker["Worker · Playwright və PDF"] --> PG
    Worker --> PDF["PDF diski"]
    API --> PDF
    API --> AI["Daxili AI servisi"]
    Worker --> AI
    AI --> Model["Gemini · vakansiya bacarıqlarının sırası"]
    PG --> Backup["Şifrəli ehtiyat nüsxə"]
    PDF --> Backup
```

API və worker eyni PostgreSQL bazasından istifadə edir. Worker skan və CV işlərini növbədən götürür. Skan nəticələri mənbə üzrə keşlənir və istifadəçinin peşə başlığı, əvvəlki vəzifələri və bacarıqları əsasında qiymətləndirilir. PDF yükləmə, profil və əməliyyat statusu hesab sahibliyi ilə qorunur. OCI rejimində tətbiq Firebase tokenlərini yoxlayır.

Cari Oracle pilotu Ubuntu və E2.1.Micro VM-də işləyir. API VM-də `127.0.0.1:8000`, Caddy isə `127.0.0.1:8080` ünvanında dinləyir. PostgreSQL və AI servisi Docker şəbəkəsindədir. Android mövcud USB və SSH tunelindən istifadə edir. Veb üçün yerli tunel adresi `http://localhost:18080`-dir.

## Yerləşdirmə və yoxlama

SSH hədəfini `~/.config/job-auto-flow/oracle.env` faylında `JOBFLOW_SSH_TARGET=ubuntu@oracle-host.example` formatında qeyd edin. Skriptlər bu faylı avtomatik oxuyur. Açar üçün standart yol `~/.ssh/job-auto-flow-oci`-dir. Fərqli açar yolunu deploy skriptlərinə `JOBFLOW_SSH_KEY` ilə verə bilərsiniz.

```bash
bash ops/deploy-pilot.sh --with-worker
bash ops/deploy-web.sh ~/.config/job-auto-flow/firebase-web-config.json
```

`deploy-web.sh` parametrsiz demo rejimini buraxır. Firebase Console-da eyni layihədə Web tətbiqini qeydiyyata aldıqdan sonra `firebaseConfig` JSON faylını skriptə arqument kimi verin. Tunel üçün istifadə olunan hostu Firebase Authentication bölməsində icazəli domenlərə əlavə edin. Web OAuth tətbiqin açıldığı hostdan istifadə edir. [Flutter üçün Firebase quraşdırması](https://firebase.google.com/docs/flutter/setup), [Google giriş axını](https://firebase.google.com/docs/auth/flutter/federated-auth)

Oracle-da `~/job-auto-flow-pilot` qovluğunda `bash ops/verify-pilot.sh` ayrıca PostgreSQL bazasında 10 min sınaq hesabı ilə mülkiyyəti, seçilmiş mənbəni, dublikat növbə sorğusunu, PDF yaratmağı və paralel API sorğularını yoxlayır. Firebase token mənbəyi bu sınaqda əvəz olunur və real Google girişinin sınağı telefondan ayrıca aparılır.

İlk yük sınağı 20 paralel icraçı ilə 200 profil və vakansiya sorğusunu tamamladı. Bu ölçü üzrə p95 cavab müddəti 1,89 saniyə, ötürmə sürəti 22,5 sorğu/saniyə oldu.

`bash ops/verify-pilot.sh --queue` ayrıca bazada keşlənmiş mənbədən altı skanı və üç CV işini paralel növbəyə verir. Bu sınaq worker-in işi tamamladığını və PDF-lərin açıldığını yoxlayır.

Qarışıq yük sınağında bütün doqquz sorğu 3,9 saniyəyə qəbul edildi. Tək worker bütün işləri 181,3 saniyəyə tamamladı. Eyni sınaqda 20 paralel icraçı ilə 200 profil və vakansiya sorğusunun p95 cavab müddəti 2,39 saniyə oldu.

`.env.oci` faylında `POSTGRES_PASSWORD`, `AI_SERVICE_TOKEN` və `FIREBASE_PROJECT_ID` saxlanılır. PostgreSQL şifrəsi mövcud disk üzrə sabit qalmalıdır. `bash ops/configure-gemini.sh` Free Tier üçün yerli `.env` faylındakı modeli və açarı Oracle-a `public_vacancies` rejimində köçürür. Növbəti deploy AI servisini yeni sazlama ilə başladır.

Gemini vakansiyadan çıxarılan əvvəlcədən müəyyən edilmiş bacarıq adlarını və onların mətndə görünmə sayını sıralayır. Worker həmin sıralamanı namizədin öz bacarıqlarına tətbiq edir, CV-ni və motivasiya məktubunu Oracle-da hazırlayır. Profil məlumatları və PDF-dən profil idxalı Oracle-da emal olunur. Gemini cavab verməsə, worker yerli sıralamadan istifadə edir. [Gemini xidmət şərtləri](https://aistudio.google.com/docs/terms)

## Ehtiyat nüsxə və köçürmə

Oracle-da `job-auto-flow-backup.timer` hər gün 02:00 UTC-də PostgreSQL və PDF fayllarından şifrəli arxiv yaradır. Bu kompüterdə istifadəçi sessiyasının `job-auto-flow-backup-pull.timer` taymeri saat 03:00 UTC-də nüsxəni `~/.local/share/job-auto-flow/backup/archives/` qovluğuna çəkir. Oracle-da şifrələmə sertifikatı, bu kompüterdə isə deşifrə açarı saxlanılır. PostgreSQL arxivinin bərpası üçün `pg_restore` istifadə edilir. [PostgreSQL bərpa təlimatı](https://www.postgresql.org/docs/17/app-pgrestore.html)

`ops/migrate_legacy.py` yerli profil arxivini və GitHub-dakı şifrəli vəziyyəti birləşdirir. Köçürmə e-poçt üzrə təsdiqlənmiş mövcud Oracle hesabını seçir, boş profil sahələrini doldurur və elanları URL üzrə təkrarsız əlavə edir. `import` ilkin yoxlama aparır. Yazmaq üçün `import --apply` istifadə edilir.

## Admin panelinə uzaqdan giriş

Panel ayrıca konteynerdə Oracle VM-də `127.0.0.1:8088` üzərindən işləyir. SSH konfiqurasiyası olan kompüterdə `bash ops/admin-tunnel.sh` işlədin, sonra brauzerdə `http://localhost:18088/admin` ünvanını açın. Bu ünvan SSH tuneli ilə Oracle-dakı panelə ötürülür. Admin səlahiyyətli Google hesabı ilə daxil olun.

Repo `~/job-auto-flow` qovluğundadırsa, tuneli istifadəçi sessiyası ilə birlikdə avtomatik açmaq üçün `ops/systemd/job-auto-flow-admin-tunnel.service` faylını `~/.config/systemd/user/` qovluğuna köçürün. `systemctl --user daemon-reload` və `systemctl --user enable --now job-auto-flow-admin-tunnel.service` əmrlərini işlədin. Servis bağlantı kəsildikdə yenidən qoşulur. `localhost` ünvanını tunel işləyən kompüterin brauzerində açın.

Panel servis vəziyyətini, növbənin saylarını, mənbələrin son yenilənməsini və VM-dəki son şifrəli nüsxəni göstərir. VM-də yoxlama prosesi dəqiqədə bir ümumiləşdirilmiş hesabat yazır. Panel yalnız həmin hesabatı oxuyur. Uğursuz işlər paneldən avtomatik təkrarlanmır.

`bash ops/deploy-admin.sh` admin servisini pilot servislərdən ayrı yerləşdirir. İlk quraşdırmada mövcud Firebase hesabı ilə bağlı yalnız bir profil varsa, həmin hesabın UID-si admin siyahısına əlavə edilir. Daha çox hesab olduqda konkret UID-ni `JOBFLOW_ADMIN_UID` ilə göstərin. Panel üçün mövcud Firebase Web tətbiqinin konfiqurasiyası istifadə olunur.

## İctimai açılış

Staging sınaqları, imzalı AAB, HTTPS, ayrı worker-lər və production ehtiyat nüsxələri üçün [production təlimatına](production.md) baxın.

Domen ayrıldıqda Caddy üçün `JOBFLOW_WEB_SITE`, `JOBFLOW_WEB_BIND`, `JOBFLOW_WEB_HTTP_PORT` və `JOBFLOW_WEB_HTTPS_PORT` dəyərləri sazlanır. DNS Oracle IP-sinə yönəldilir və HTTPS üçün tələb olunan giriş portları açılır. Android buraxılışı eyni HTTPS ünvanı ilə yığılır. [Caddy HTTPS tələbləri](https://caddyserver.com/docs/automatic-https)
