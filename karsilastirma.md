# Tarayıcı otomasyonu karşılaştırması (16 Aralık 2026, ikinci tur)

Dört araç aynı yerel test sayfasında ([test-bench/index.html](test-bench/index.html), `localhost:8767`; cross-origin iframe `127.0.0.1:8766`) yeniden denendi. İlk turdan sonra safari-cli'ye popup sahiplenme, closed shadow, erken console ve istek başlıkları geldi (04dc980), çalışma ağacında da `--background`/`--ax` var; bu tur o hali ölçüyor.

| Araç | Sürüm / motor |
|---|---|
| playwright-cli | @playwright/cli 0.1.22 (npm'de 0.1.26 var), headless Chromium 159; `--browser webkit` ile WebKit (Safari 26.6 UA) |
| safari-cli | çalışma ağacı (04dc980 + commit edilmemiş değişiklikler), Safari 27.2 + Safari CLI Bridge |
| Claude in Chrome | kullanıcının Chrome'u, MCP tab group |
| Built-in browser | Claude uygulamasının paneli, Electron/Chromium 156 |

## 1. Test sonuçları

✅ çalıştı · ⚠️ kısmen / şartlı · ❌ çalışmadı ya da araç yok

| Test | playwright-cli | safari-cli | Claude in Chrome | Built-in |
|---|---|---|---|---|
| Input, textarea, select, checkbox, date | ✅ ayrı komutlar | ✅ tek komutta `fill e3=… e4=…` | ✅ `form_input` | ✅ `form_input` |
| contenteditable | ✅ | ✅ | ✅ | ✅ |
| `isTrusted` (click/keydown) | ✅ true | ⚠️ **false** (`--os` ile true ama Safari öne geliyor; `--background --ax` id'siz denetimlerde de çalışıyor ama pencere bu masaüstünde olmalı, 436944d) | ✅ true | ✅ true |
| `type` keydown üretiyor mu | ✅ | ✅ **karakter başına keydown/keypress/keyup** (a3e3403); sayfanın iptal ettiği tuş yazılmıyor ve sayılıyor | ✅ | ✅ |
| Open shadow DOM ağaçta | ✅ | ✅ | ❌ `find`/`read_page` yok | ❌ |
| Closed shadow DOM | ⚠️ ağaçta yok, `run-code` + `mouse.click` koordinatla ✅ | ✅ **ağaçta ref'li, tıklandı** (yeni) | ⚠️ koordinatla ✅ | ⚠️ koordinatla ✅ |
| Same-origin iframe | ✅ `f1e2` | ✅ `f1e1` | ⚠️ ağaçta yok, koordinatla ✅ | ⚠️ aynı |
| Cross-origin iframe | ✅ `f2e2` | ✅ `f2e1` | ⚠️ koordinatla ✅ | ⚠️ koordinatla ✅ |
| Hover menüsü | ✅ `hover` + `find` | ✅ `:hover` kuralını emüle edip yeni metni bildiriyor | ✅ | ✅ (menü açılınca layout kaydı, sonraki koordinatlar şaştı) |
| HTML5 drag & drop | ⚠️ `drag e37 e38` ❌, `run-code` içinde `dragTo` ✅ trusted | ✅ sentetik (trusted=false) | ✅ trusted | ✅ trusted |
| Dosya yükleme | ✅ `upload` (önce click ile file chooser) | ✅ `upload` | ✅ `file_upload` (≤10 MB) | ✅ **`file_upload` artık var** (≤10 MB, tek dosya, batch'te çalışmıyor, `origin` şart) |
| alert | ✅ `dialog-accept` ayrı komut | ✅ otomatik kabul, `⚠ dialog` satırı | ⚠️ sayfa duruyor, ayrı `key Return` | ⚠️ sessizce kapatılıyor, console'a uyarı |
| confirm | ✅ modal state; kapatılmadan başka komut hata veriyor | ✅ varsayılan dismiss, `--answer accept` | ⚠️ `key Return/Escape`, batch dışında | ❌ hep `false` |
| prompt | ✅ `dialog-accept Bob` | ✅ `--answer Bob` | ⚠️ aynı yol | ❌ `prompt() is not supported` hatası fırlatıyor |
| Console | ✅ dosyaya da yazıyor, kaynak satırıyla | ✅ yükleme başından ~193 ms sonra başlıyor (agent sekmelerinde erken arm) | ✅ satır:sütun ile | ✅ yükleme başından, dialog uyarılarıyla |
| Network listesi | ✅ numaralı, static gizli | ✅ süreleriyle, frame'ler dahil | ⚠️ izleme ilk çağrıda başlıyor (ilk fetch yine kaçtı) | ✅ yüklemeden itibaren |
| Response body / header | ✅ `request`, `*-headers`, `*-body` | ✅ `logs --id n1` (başlıklar + body) | ❌ sadece url/metot/durum | ⚠️ `requestId` ile body; header yok |
| Network mock | ✅ `route` + offline | ✅ `route` (sayfa içi), `--global`; **`network offline\|slow MS`** (9196c15, sadece fetch/XHR) | ❌ | ❌ |
| `target=_blank` | ✅ yeni tab listede | ✅ **`→ opened t1723`** (yeni) | ✅ gruba ekleniyor | ❌ aynı sekmede açılıyor |
| `window.open` | ✅ | ✅ `click --popups` ile agent sekmesinde açılıyor, `window.opener` yok (0b07f31); bayraksız hâli bildiriyor | ✅ | ❌ aynı sekmede |
| İndirme | ✅ `.playwright-cli/` altına kaydetti | ✅ **tıklama sonucu `· downloaded: PATH`** (`download` linki ve attachment/octet-stream yanıtı, 0,6-0,8 sn) (2c408f8) | ? doğrulanamadı | ❌ (ilk tur: görünmeyen kaydet diyaloğu) |
| Gecikmeli içerik | ✅ | ✅ `wait TEXT` | ⚠️ sadece `wait N` | ⚠️ aynı |
| Screenshot | ✅ PNG | ✅ JPEG, `--full` (5 ekran), `--region` | ✅ ölçekli | ✅ ölçekli |
| PDF | ✅ | ✅ (4 sayfa) | ❌ | ❌ |
| Viewport | ✅ `resize`, `--device`, `--mobile` | ✅ `resize` sekmeyi kendi penceresine taşıyıp boyutlandırıyor (cc80ae9); mobil UA/touch yok | ❌ `resize_window` innerWidth'i değiştirmedi (1920 kaldı) | ✅ mobil preset (Pixel UA, 5 touch point) |
| Medya emülasyonu | ✅ dark, reduced-motion, forced-colors, contrast, print | ✅ `emulate dark\|light reduced-motion print` (968aee6); cross-origin stylesheet'ler ve form kontrol renkleri değişmiyor | ❌ | ⚠️ sadece dark/light |
| Cookie / storage | ✅ cookie/local/session CRUD, `state-save` | ✅ httpOnly dahil, `state save/load` | ⚠️ JS ile, httpOnly yok | ⚠️ JS ile |
| Kayıt / video | ✅ video, trace, recording → kod | ✅ `record --stop --as playwright` (4bcf781), `video start\|stop` HEVC .mp4 (6e4b553; pencere bu masaüstünde olmalı) | ✅ GIF | ❌ |
| Komut başına süre | ~0,68 sn | **~0,03 sn** | MCP turu, `browser_batch` | aynı |
| UA'dan bot izi | **`HeadlessChrome`** | gerçek Safari | gerçek Chrome | **`Claude/19.x`** |
| Odak | ayrı headless süreç, kullanıcıya dokunmuyor | arka plan sekmesi, kullanıcıya dokunmuyor (`--os` hariç) | grup ayrı pencerede | uygulama paneli |

## 2. Araçların güçlü yanları ve sınırları

### playwright-cli
- En geniş kapsam: üç motor, ayrı oturumlar (`-s=`), `--persistent`/`--profile`, `attach` ile çalışan tarayıcıya bağlanma, WebMCP araçları.
- Her aksiyonun Playwright kodunu basıyor; `generate-locator`, `recording-stop` doğrudan test kodu veriyor. `run-code` CLI komutlarının yetmediği yerde (closed shadow koordinatı, `dragTo`) kurtarıyor.
- Debug: `tracing`, aksiyon etiketli `video`, `pause-at`/`step-over`, `show`.
- Sınırlar: girişli oturum yok, headless UA belli. Dialog açıkken başka komut "does not handle the modal state" hatası veriyor. `drag` CLI komutu bu sayfada çalışmadı. Komut başına ~0,7 sn. Snapshot'lar her seferinde dosyaya yazılıyor; `--raw` olmadan çıktı uzun.

### safari-cli
- En hızlı (~30 ms) ve en kısa çıktı. Aksiyon sonucu aynı satırda: `· new text:`, `⚠ dialog … → accepted`, `→ opened t1723`, `popup blocked: … (repeat with --os)`.
- Bu turdan sonra closed shadow ve `target=_blank` Chrome tabanlı araçlardan iyi: ağaçta ref'li erişim, açılan sekmeyi agent sekmesi saymak.
- Dialog yönetimi en iyisi; network detayında Playwright'a yakın; httpOnly cookie, `crawl`, `table`, `rate`, blok sayfası tespiti tek bu araçta.
- Sınırlar: varsayılan olaylar `isTrusted=false`; `type` keydown üretmiyor. `window.open` sentetik tıklamada engelleniyor. `--background --ax` bu ortamda "Safari has no windows accessible on this desktop" verdi (pencere başka Space'te) ve unique HTML id istiyor. Viewport sadece agent penceresinde, medya emülasyonu yok. `downloads` tıklamadan hemen sonra boş dönüyor.

### Claude in Chrome
- Gerçek Chrome oturumu, trusted olaylar, popup'lar gruba ekleniyor, `browser_batch` ile çok adım tek turda.
- `find` doğal dil sorgusu kabul ediyor ama shadow ve iframe içeriğini döndürmüyor; oralara screenshot + koordinatla gidiliyor.
- Sınırlar: dialog sayfayı kilitliyor, cevabı batch dışında ayrı çağrı. Network izleme ilk çağrıda başlıyor ve body/header vermiyor. `resize_window` viewport'u değiştirmiyor. Mock, PDF, cookie aracı yok. JS çıktısı yine `[BLOCKED: Cookie/query string data]` filtresine takıldı (sadece `navigator.userAgent` istendi).

### Built-in browser
- Kurulum yok; `preview_start`/`launch.json` ile dev server, `preview_logs`. Mobil preset UA + touch + layout viewport'u doğru emüle ediyor, dark/light var. Network yüklemeden itibaren, `requestId` ile response body okunabiliyor. `file_upload` bu turda geldi.
- `find` düz metin eşleşmesi (çok terimli sorgu "no matches"), shadow/iframe içini görmüyor.
- Sınırlar: confirm hep false, prompt hata fırlatıyor; `target=_blank` ve `window.open` aynı sekmede açılıyor (sayfanın durumu kayboluyor). Emülasyon tur sonunda sıfırlanıyor. UA'da `Claude/`. Mock, PDF, cookie aracı yok. Koordinat çerçevesi (800×600) viewport'tan (1024×768) farklı; ölçek elle hesaplanmalı.

## 3. safari-cli'ye eklenenler (16 Aralık, aynı gün)

Hepsi `feat/parity-popups-shadow-logs` dalında, her biri ayrı commit; `make test` ve `make test-live` (229 ok) geçti.

| # | Özellik | Commit | Kalan sınır |
|---|---|---|---|
| 1 | `type` karakter başına tuş olayları | a3e3403 | 500 karakterden uzun metin tek seferde yazılır |
| 2 | `click --popups` ile engellenen `window.open` | 0b07f31 | Yeni sekmede `window.opener` yok; OAuth popup'ı için `--os` |
| 3 | İndirmeyi tıklama sonucunda bildirmek | 2c408f8 | Safari izin sorarsa "download started" der |
| 4 | `emulate` (dark/light, reduced-motion, print) | 968aee6 | Cross-origin CSS, form kontrol renkleri, `<picture media>` değişmez |
| 5 | `resize` sekmeyi kendi penceresine taşıyor | cc80ae9 | Mobil UA/touch yok (DNR tüm sekmeleri etkilerdi) |
| 6 | `network offline\|online\|slow MS\|fast` | 9196c15 | Sadece sayfanın fetch/XHR'ı; görsel/script/WebSocket etkilenmez |
| 7 | `record --stop --as playwright` | 4bcf781 | Kayıt yalnız kullanıcının gerçek olaylarını alır |
| 8 | `--background --ax`: id'siz denetim, başka-Space hatası | 436944d | Pencere bu masaüstünde olmalı; burada canlı denenemedi |
| 9 | `video start\|stop` (HEVC Main, 8-bit, hvc1) | 6e4b553 | Pencere bu masaüstünde olmalı; en çok 10 dk |

Hâlâ açık: varsayılan olayların `isTrusted=false` olması (odak çalmadan trusted input için `--ax` tek yol), offline modda başarısız fetch'in tıklama sonucunda `· failed` olarak görünmemesi (ERR satırları bilerek dışarıda), aksiyon etiketli video.

## 4. Bu turda doğrulanamayanlar
- Claude in Chrome'un indirmesi: `~/Downloads/dl.txt` Safari testinin zamanına (22:42:13) ait; Chrome tıklamasının (22:44) bir dosya bıraktığı görülmedi.
- `--os` modu bu turda denenmedi (kullanıcının önüne Safari'yi getiriyor); ilk turdaki sonuçlar geçerli.
- Built-in browser'ın indirmesi bu turda tekrar denenmedi.
- safari-cli `--background --ax` ve `video start` bu makinede Safari penceresi başka bir masaüstünde açıldığı için uçtan uca denenemedi: ikisi de doğru hatayı verdi. Kayıt yardımcısı bu masaüstündeki bir pencerede ayrıca denendi (ffprobe: hevc, Main, hvc1, yuv420p). `LIVE_AX=1` ve `LIVE_INTRUSIVE=1 make test-live` bu yolları kapsıyor.
