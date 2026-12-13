# Job Auto-Flow

Job Auto-Flow Azərbaycan vakansiya saytlarından elanları toplayır, onları profilinizdəki vəzifə və bacarıqlara görə sıralayır və seçdiyiniz elan üçün CV hazırlayır. Android və veb tətbiqləri eyni Firebase hesabından və API-dən istifadə edir.

## İstifadə

1. Google hesabınızla daxil olun və **Profil** bölməsində məlumatlarınızı saxlayın. Mətn seçilə bilən PDF-dən ilkin profil qaralaması da yarada bilərsiniz.
2. **Vakansiyalar** bölməsində **Yeni skan** düyməsinə basıb mənbələri seçin. Tətbiq skanın vəziyyətini və tamamlanan mənbələrin sayını göstərir.
3. Elanı açıb **CV hazırla** düyməsinə basın. Hazır sənədi **CV-lər** bölməsindən PDF kimi yükləyin.

Veb pilot işləyən SSH tuneli ilə `http://localhost:18080` ünvanında açılır. Tunelsiz buraxılış üçün domen və HTTPS sazlaması tələb olunur. [Android və veb tətbiqlərinin quraşdırılması](mobile/README.md)

## Arxitektura

| Komponent | Vəzifə |
| --- | --- |
| Caddy və Flutter | Veb tətbiqini təqdim edir və sorğuları FastAPI-yə yönləndirir. Android tətbiqi həmin API-yə birbaşa qoşulur. |
| FastAPI və Firebase Auth | Hesabı doğrulayır, profil və vakansiyaları təqdim edir, skan və CV işlərini növbəyə yazır. |
| PostgreSQL | Hesabları, profilləri, vakansiyaları, mənbə keşini və iş növbəsini saxlayır. |
| Worker və Playwright | Mənbələri skan edir və CV sənədlərini PDF kimi hazırlayır. |
| Daxili AI servisi | Gemini Free Tier ilə vakansiyadan çıxarılan bacarıq adlarını sıralayır. Profil, CV idxalı və PDF yaradılması Oracle-da emal olunur. |

Pilot Docker Compose ilə bir Oracle Cloud VM-də işləyir. PostgreSQL və PDF fayllarının gündəlik ehtiyat nüsxəsi şifrələnir. [Yerləşdirmə, ehtiyat nüsxə və yük sınaqları](docs/oci.md)

Oracle pilotunda admin panel servis, növbə, vakansiya mənbələri və backup vəziyyətini göstərir. [Admin panelinə uzaqdan giriş](docs/oci.md#admin-panelinə-uzaqdan-giriş)

Production üçün API, vakansiya toplayıcısı, skan worker-i və CV worker-i ayrıca proseslər kimi işləyir. Buraxılış qaydaları, staging sınağı və tələb olunan resurslar ayrıca sənədləşdirilib. [Staging və production təlimatı](docs/production.md)

Əvvəlki Render, Telegram və GitHub Actions quruluşu [Git tarixçəsində](https://github.com/CreativeMoonSolution/job-auto-flow/blob/81b7d0defd866d06e7794ee71c36ba5581e3a262/README.md) sənədləşdirilib.
