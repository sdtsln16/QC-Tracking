# QC-Tracking · Kaynaklı İmalat İzlenebilirlik Sistemi

Boru ve kaynaklı imalat projeleri için (ISO 3834, ASME B31.3 / IX, EN ISO 9606 / 15614 / 10204) izlenebilirlik takibi ve yöneticiler için canlı ilerleme panosu.

## İçerik

| Yol | Açıklama |
|---|---|
| `app/qc-tracking.html` | **Ana uygulama (güncel sürüm).** Claude’da yayınlanan, tek dosyalı web uygulaması. Claude çalışma ortamının paylaşımlı veritabanını kullanır. claude.ai dışında açılırsa **yerel deneme moduna** geçer (veriler yalnızca o tarayıcıda saklanır). |
| `supabase/qc-tracking-saas.html` | Çok şirketli (SaaS) sürümün istemcisi. Supabase Auth, Realtime ve Row Level Security kullanır. |
| `supabase/schema.sql` | Supabase kurulum şeması: tablolar, indexler, RLS politikaları. |
| `supabase/functions/admin-users/index.ts` | Şirket ve kullanıcı yönetimi için Edge Function. |
| `docs/QC-Tracking-Kilavuz.pdf` | Kurulum, görev/kullanıcı ve eğitim kılavuzu. |

> **Sürüm notu:** `supabase/` klasöründeki SaaS paketi, `app/` sürümündeki son özellikleri (stok numarası, malzeme kalitesine göre WPS/kaynakçı, modifikasyon ve tamir akışı, VT müfettişleri, Sistem / Alt Sistem / Test Paketi, NDT Gereklilik, yeni arayüz) henüz içermez. Canlıya almadan önce taşınmalıdır. Gerçek bir Supabase projesinde test edilmemiştir.

## Supabase kurulumu (özet)

1. Yeni bir Supabase projesi oluşturun.
2. `supabase/schema.sql` dosyasını SQL Editor’de çalıştırın.
3. Authentication’dan kendi kullanıcınızı oluşturun; `schema.sql` sonundaki e-postayı değiştirip süper admin bloğunu çalıştırın.
4. `supabase functions deploy admin-users` ile Edge Function’ı yayınlayın.
5. `qc-tracking-saas.html` en üstündeki `SUPABASE_URL` ve `SUPABASE_ANON_KEY` değerlerini girin ve kendi alan adınızda yayınlayın.
6. Authentication › Providers › Email bölümünde “Allow new users to sign up” seçeneğini kapatın.

**Güvenlik:** `service_role` anahtarını asla bu depoya veya istemci koduna koymayın. Yalnızca `anon` anahtarı istemcide kullanılır; veri izolasyonu RLS ile sağlanır.

## Lisans

Henüz bir lisans seçilmedi; depo sahibi tarafından belirlenmelidir.
