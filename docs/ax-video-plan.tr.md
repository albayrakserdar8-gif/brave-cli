# Safari CLI için pencere, AX ve video düzeltme planı

17 Aralık 2026 · İncelenen sürüm `3bc8e2e` · İlgili değişiklikler `436944d` ve `6e4b553`

**Uygulama sonucu — 17 Aralık 2026**

- `make test` ile 193 kontrol, eklenti simülasyonu ve 4 XCTest geçti. Üç regresyon testi ayrıca Thread Sanitizer ile geçti.
- Canlı Safari turunda 234 kontrol geçti. Kurulu eklentide yeni XHR kodu bulunmadığı için iptal senaryosu ve ön plana geçiren grup atlandı. XHR iptali yeni kaynakla WKWebView içinde doğrulandı.
- Ayrı Safari penceresinde id’siz buton `isTrusted=true` üretti ve id kaldırıldı. Desteklenmeyen textarea da kimlik bırakmadı.
- Sentetik tek kare testi 8 saniyeyi doğruladı. Gerçek Safari penceresinde 8 saniyelik deneme 8,088 saniye çıktı. İkinci başlangıç ve yanlış sekmeden durdurma reddedildi. Kayıt sürerken eski hedef dosya korundu. Ayrı kayıtta paket DTS değerleri artan sıradaydı ve PTS değerleri benzersizdi.
- macOS 14, gerçek özel pencere ve tüm `--os` yolları ayrıca doğrulanmadı. Kurulu eklentinin güncellenmesi için `Extension/build.sh` gerekir.

Aşağıdaki tablolar düzeltme öncesi bulguları ve kabul ölçütlerini içerir. Hedef macOS 14+, SwiftPM ve ek çalışma zamanı bağımlılığı olmadan mevcut CLI söz dizimini korumak.

**Güncelleme** — [Neon incelemesi ve yeni iş paketleri](#neon-incelemesi) aynı sürüme eklendi. İlk beş aşama AX ve video kapsamını anlatıyor. Sürüm sırası için aşağıdaki birleşik öncelikleri kullan.

## Kanıtlar ve sınırlar

| Bulgu | Dayanak | Öncelik |
|---|---|---|
| Kayıt başlamadan eski hedef siliniyor. Aynı adlı klasör de riskte. | Kod incelemesi, `Video.swift:51–54`. Gerçek kullanıcı dosyasıyla denenmedi. | P0 |
| Durum dosyasındaki PID doğrudan sinyale dönüşebiliyor. | `Video.swift:31–38,79–85,94`. macOS `man 2 kill` belgesine göre sıfır ve negatif PID birden çok süreci hedefleyebilir. Yanlış sürece sinyal gönderilmedi. | P0 |
| Eksik pencere eşleşmesi daemon'ı düşürebilir. | `Tools.swift:119` değeri −1 yapıyor. `Capture.swift:12,23` işaretsiz türe dönüştürüyor. Canlı daemon çökertilmedi. | P0 |
| Aynı konumdaki ilk pencere seçiliyor, seçili sekme bilgisi eski olabilir. | `Browser.swift:130–144`, `Tools.swift:227–232,698–702`. Bridge v2 ile `relistOnce` atlanabiliyor. Yanlış pencere kaydı gözlemlenmedi. | P0 |
| Hata durumunda 7 baytlık dosya başarı sayıldı. | Geçici `SAFARI_CLI_HOME` altında sahte terminal durum ve dosya ile `video stop` çıkışı 0. | P1 |
| Sabit görüntüde kayıt süresi kayboluyor. | Ayrı test penceresinde 8 saniyelik süreç, 1 kare ve 0,066667 saniyelik MP4. Hareketli pencerede 40 kare ve 3,783 saniye. | P1 |
| İlk kare, yazıcı hatası ve kapanış sonucu güvenilir biçimde izlenmiyor. | `Video.swift:127–158,206–217`. Farklı kuyruklardan ortak durum erişimi, iki beklemede aynı semafor, ilk append öncesi başarı bildirimi. | P1 |
| Desteklenmeyen AX hedefi geçici kimlik bırakıyor. | Safari'de id'siz textarea hatasından hemen sonra `__smcp_ax2` okundu. 5 saniyelik yedek zamanlayıcı var. | P1 |

Önceki `make test` çalıştırmasında 189 kontrol geçti. Safari penceresi başka masaüstündeyken her iki komut da beklenen hatayı verdi. Bu sonuç seçili Safari sekmesinde başarılı AX işlemini veya tam video akışını kanıtlamıyor. Canlı test raporunda bu iki sonuç ayrı gösterilmeli.

### Süre deneyi

Bu makinede AVAssetWriter, HEVC Main, 400 × 250 BGRA piksel tamponu ve 60 birimlik zaman ölçeğiyle üç sentetik MP4 üretildi. İlk örnek zamanı 0. Her üçünde yazıcı `.completed` döndü ve ffprobe `Main / hvc1 / yuv420p` gösterdi.

| Yazılan karelerin zamanları (sn) | endSession (sn) | ffprobe video süresi (sn) |
|---|---:|---:|
| 0 | 0 | 0,066667 |
| 0 | 8 | 0,066667 |
| 0 ve 8, aynı görüntü | 8 | 8,000000 |

[Apple, SCFrameStatus.idle](https://developer.apple.com/documentation/screencapturekit/scframestatus/idle) görüntü değişmediğinde yeni kare üretilmeyebileceğini açıklıyor. [endSession](https://developer.apple.com/documentation/avfoundation/avassetwriter/endsession%28atsourcetime%3A%29) kaynak zaman eksenini kullanıyor. [Nonstrict'in ScreenCaptureKit örneği](https://nonstrict.eu/blog/2023/recording-to-disk-with-screencapturekit/) son kareyi tekrar zamanlıyor. Buradaki deney bu yaklaşımı destekliyor. Gerçek SCStream tamponları ve macOS 14 için ayrıca doğrulama gerekiyor.

## Uygulama sırası

Her adımda önce hatayı gösteren test, ardından düzeltme ve aynı testin başarılı sonucu kaydedilsin. P0 değişiklikleri tamamlanmadan yeni sürüm dağıtılmasın. İlk iki adım birbirinden bağımsızdır. Üçüncü adım birinciye, dördüncü adım ikinci ve üçüncüye, beşinci adım birinciye bağlı.

### 1. P0 · Pencereyi tekil ve güncel olarak doğrula

**Dosyalar** — `Browser.swift`, `Tools.swift`, `Capture.swift`, `BackgroundAX.swift`, `Video.swift`.

- `cg` içindeki −1 değerini kaldır. Bridge pencere kimliği ile Core Graphics kimliğini ayrı tut. [CGWindowID(exactly:)](https://developer.apple.com/documentation/swift/numeric/init%28exactly%3A%29) ve sıfır kontrolüyle geçerli kimlik oluştur. Eksik veri, eşleşme yok, birden fazla eşleşme ve ekran dışında olma için ayrı hata ver.
- `cgWindow` içindeki aday seçimini saf fonksiyona çıkar. Safari PID, katman 0, x, y, genişlik ve yükseklik için mevcut 2 puandan küçük toleransı uygula. Tek aday yoksa işlemi reddet. Başlık, sıra veya öndeki pencereyle tahmin yürütme. AX ve iletişim kutusu tarafındaki pencere eşleşmelerinde de dört boyutu ve tekilliği kontrol et.
- Video başlangıcında `resolve` sonrasında `sync` çağır. Sekmenin xid, seçili olma durumu ve pencere ilişkisini yeniden oku. Yardımcıda [SCWindow.windowID ve owningApplication](https://developer.apple.com/documentation/screencapturekit/scwindow) ile beklenen Safari PID ve uygulama kimliğini doğrula. İlk kareden sonra daemon tekrar kontrol etsin. Hedef değişmişse geçici kaydı iptal et.
- AX işleminde geçici kimlikten önce masaüstünü kontrol et, eylemden hemen önce pencereyi ve hedefi yeniden doğrula. `--os`, normal ve tam sayfa ekran görüntüsü, yerel diyalog yollarındaki tüm `cg` çağrılarını taşı. Fırlatılan hata, önceki sekme ve uygulamayı geri getiren temizliği atlamasın. Eklenti üzerinden çalışan `shot --background` yoluna yeni izin şartı ekleme.
- Kayıt bir pencereye aittir. Başladıktan sonra aynı pencerede sekme değişirse yeni içerik de kayda girer. Yardım metninde bunu açıkla ve ayrı pencere öner. Yalnız sekmeyi kaydetme garantisi verme.

**Kabul** — Eksik, −1, 0, UInt32 üstü, iki aynı dikdörtgen, farklı PID, tek aday, küçültme, başka Space ve başlangıç sırasında sekme değişimi. Hatalarda giriş gönderilmez, MP4 yayımlanmaz, daemon aynı PID ile sonraki `status` çağrısını yanıtlar. Tekil eşleşmede mevcut komutlar çalışır.

**Neon #3 ilavesi** — Başarılı `show` sonrasında seçimi yenile. `shot` geri yüklemesinden sonra önbelleği geçersiz kıl. Popup ve yerel diyalogdan önce seçili sekmeyi yeniden oku. Kullanıcı arada başka sekme seçmişse bu seçimi geri alma. Geri yükleme yalnız CLI’ın değiştirdiği ve hâlâ beklenen durumda olan pencereye uygulanmalı. İki test sekmesiyle `show → video start`, `shot → geri dönüş → video start`, elle sekme değişimi ve diyalog senaryolarını sınayıp ilkinde doğru sekmeyi, diğerlerinde yanlış hedefe işlem yapılmadığını doğrula. Bu senaryolar kod incelemesine dayanıyor.

### 2. P0 · Çıktı ve süreç sahipliği

**Dosyalar** — `Video.swift`, `Daemon.swift`, `CLI.swift`, `main.swift`. Mevcut `Paths.dir`, kilit ve JSON altyapısını kullan.

- İlk küçük değişiklikte hedefi silen satırı ve kayıtlı PID üzerinden sinyal göndermeyi kaldır. Eski biçimdeki durumu tanı, doğrulanamayan yardımcının bitmesini beklemeyi açıklayan hata ver. Eski kaydı yeni kayıtla ezme. PID okumak gerekiyorsa tam sayı aralığını doğrula, 1 ve altını reddet. PID'yi yalnız tanılama için sakla.
- Çıktıyı daemon tarafında da doğrula. Boş yol, klasör, sembolik bağlantı, özel dosya ve yazılamayan üst dizini reddet. Otomatik adlarda zamanın son basamakları yerine UUID kullan. Aynı dosya sisteminde özel, benzersiz bir geçici dizine yaz. Kayıt başarılı olana kadar hedefe dokunma.
- Mevcut normal dosyayı yalnız başarılı bitişte [FileManager.replaceItemAt](https://developer.apple.com/documentation/foundation/filemanager/replaceitem%28at%3Awithitemat%3Abackupitemname%3Aoptions%3A%29) ile değiştir. Değiştirmeden hemen önce hedefin kimliğini ve türünü tekrar denetle. Başlangıçtan beri hedef değişmişse işlemi reddet. Yeni hedef için sonradan oluşan dosyayı ezmeyen taşıma kullan. Yayınlama hatasında doğrulanmış geçici kaydın kurtarılabilir yolunu bildir. Yalnız oturumun oluşturduğu geçici verileri temizle.
- Tek kayıt kilidini yardımcı ömrü boyunca tut. Oturum UUID'si, sürüm, sekme, hedef, aşama ve hata bilgilerini atomik yaz. Oturuma özel durdurma isteğini özel dizinde yardımcıya ilet. Yardımcı yalnız kendi oturumuna ait isteği kabul etsin. Böylece daemon yeniden başladığında diskteki PID'ye sinyal gerekmez. Normal SIGINT/SIGTERM için de aynı kapanış yolunu kullan.
- Yardımcı başlarken durum yazımı başarısız olursa yetim kayıt bırakma. Daemon onayı gelmeden hedefi yayımlama. Takılan yardımcıda zaman aşımını hata say, kilit tutulurken ikinci kaydı açma. On dakikalık üst sınırı ve normal daemon çıkışında kaydı bitirme davranışını koru. Beklenmedik daemon kaybında yeni daemon oturumu devralabilsin.
- `video stop` etkin kaydı bitirir. Açıkça verilen farklı sekme kimliği için hata öneriliyor. Bu mevcut davranışa değişikliktir. Sekmesiz durdurma, kayıt sekmesi kapandığında da çalışmalı. `SAFARI_TAB` ile açık sekme argümanını ayır ve belgeye yaz.

**Kabul** — İzin reddi, başlangıç hatası, disk dolması, başarısız bitiş ve hedef çakışmasında eski dosya özeti aynı kalır. `.mp4` klasöründeki test dosyası korunur. Sahte, taşan, sıfır, negatif veya yeniden kullanılmış PID için sinyal çağrılarını kaydeden sahte bir işlev kullanılır. İki başlangıçtan en çok biri başarılı olur. Eski oturumdan kalan stop/done yeni kaydı etkileyemez.

### 3. P1 · Yazıcıyı ve hata bildirimini tek yerde yönet

**Dosyalar** — `Video.swift`, gerekirse ayrı bir `VideoRecorder.swift`, `Client.swift`, `Daemon.swift`.

- Durum sırası `starting → recording → stopping → completed`. Her geçişte `failed` mümkün. Son durum tek defa yazılır. Kare sayısı, zamanlar, son tampon, writer ve hata yalnız seri kayıt kuyruğunda işlenir. Delegate hataları da bu kuyruğa gelir. Ana döngü senkronize bir durum kopyası okur. Kuyruğun kendi üzerinde beklemesini engelle.
- Neon #5 için `startWriting` başarısızlığını anında kalıcı hata durumuna geçir. Sonraki kareler yazıcıyı tekrar başlatmasın. Testte ilk başlangıcı reddeden sahte yazıcıya iki kare ver ve başlangıcın bir kez çağrıldığını doğrula. Olası Objective-C istisnası canlı tetiklenmedi.
- İlk başarılı [append](https://developer.apple.com/documentation/avfoundation/avassetwriterinput/append%28_%3A%29?language=objc) sonrasında `recording` bildir. [Giriş hazır değilse](https://developer.apple.com/documentation/avfoundation/avassetwriterinput/isreadyformoremediadata) canlı kare atlanabilir. Append reddini, writer hatasını ve stream hatasını ayrı kaydet. Birkaç kare yazılmış olsa da sonradan oluşan hata kaybolmasın.
- Durdurma zamanını istek anında al. Yeni kareleri kapat, bekleyen işlemleri sırayla bitir. Stream durdurma ve [finishWriting](https://developer.apple.com/documentation/avfoundation/avassetwriter/finishwriting%28completionhandler%3A%29) için ayrı tamamlanma mekanizmaları kullan. Geç callback ikinci beklemeyi yanlışlıkla bitirmesin. Tüm append çağrıları bittikten sonra sonucu ve `writer.status == .completed` koşulunu doğrula.
- Başarı için doğru oturum, en az bir gerçek kare, tamamlanmış yazıcı, okunabilir video izi, pozitif ve beklenen süreyle tutarlı medya, başarılı hedef değişimi gerekir. AVFoundation ile doğrula. `ffprobe` sadece test aracıdır. Hata veya eksik sonuçta pozitif dosya boyutu başarı sayılmaz. Sonuç bildirimi yayınlamadan sonra kesilirse durumu belirsiz olarak bildir ve geçerli hedefi silme.
- `Daemon.serve` istekleri ana kuyrukta sıraya sokuyor. Mevcut 4 ve 10 saniyelik beklemeleri istemci tarafında oturum durumunu sorgulayacak biçimde taşı. Yardımcının 5 saniyelik pencere sorgusu, akışın başlaması, ilk kare ve kapanış için uyumlu monoton süre sınırları belirle. Daemon yeniden başlatma için istemcinin 10 saniyelik sınırını da test et.

**Kabul** — 7 bayt + hata, yazıcı reddi, sıfır kare, gecikmiş callback, kapanış zaman aşımı, çift stop, erken stop, otomatik bitiş ve daemon yeniden başlatma. Her hata exit 1 ve anlamlı stderr veya `--json` hata yanıtı üretir. Kayıt beklerken ikinci istemci `status` alabilir. [Thread Sanitizer](https://developer.apple.com/documentation/xcode/diagnosing-memory-thread-and-crash-issues-early) ile tekrarlı başlangıç ve kapanışta yarış görülmez.

### 4. P1 · Sabit görüntünün süresini koru

- İlk başarılı karenin PTS değerini ve o andaki monoton saat değerini birlikte sakla. Son başarılı kareyi ve PTS'yi güncelle. En fazla bir son görüntü tut, ScreenCaptureKit tampon havuzunu tüketmediğini ölç.
- Bitiş zamanını ilk PTS üzerine geçen monoton süreyi ekleyerek hesapla. Son PTS'den geriye gitme. Son kare ile bitiş arasında boşluk varsa görüntüyü yeni zaman damgasıyla bir kez daha yaz. Eşit veya geriye giden PTS üretme. Çok kısa kayıtta en az bir kare süresini koru. Son append için sınırlı bekle, başarısız olursa hata ver.
- Aynı bitiş zamanıyla oturumu kapat. CLI süresini son dosyadaki video izinden al. Gerçek ve tekrarlanan kare sayılarını testlerde ayır. macOS 14 desteği nedeniyle yerel SDK'da macOS 15+ işaretli SCRecordingOutput'a toplu geçiş yapma.

**Kabul** — Sentetik 8 saniyelik testte fark en çok 1/30 sn. Canlı sabit 8 sn, hareketli 3 sn, 2 sn hareket + 6 sn bekleme ve kısa kayıt için ilk başarılı kareden stop isteğine kadar ölçülen süreyle fark en çok 0,25 sn. Hem video izi hem kapsayıcı sürelerini kontrol et. İlk ve son bölümü çöz. HEVC Main, hvc1, yuv420p ve çift boyutlar korunur.

### 5. P1 · AX geçici kimliğinin yaşam süresini düzelt

**Dosyalar** — `PageAgent.swift:940–969`, `Tools.swift:1989–2025`, `BackgroundAX.swift`, `Tests/background.html`.

- Rol, görünürlük, etkinlik, belge kökü ve hassas alan kontrollerini kimlik atamadan önce yap. Mevcut benzersiz kimliği koru. Yinelenen ve açıkça boş `id=""` değerini değiştirmeden hata ver. [HTML id kuralları](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Global_attributes/id) doğrultusunda yeni kimliğin belgede kullanılmadığını doğrula.
- Geçici kayıtta öğe, atanan tam değer ve işlem anahtarını sakla. Yalnız aynı işlem ve aynı değer için temizle. Sayfanın işlem sırasında verdiği `__smcp_ax` önekli başka bir kimliği silme. Eski zamanlayıcı aynı öğedeki sonraki işlemi iptal edemesin.
- JS hata yolunda hemen temizle. Swift tarafında iptal güvencesini `axInfo` öncesine taşı. `axInfo / axStart / axEnd` işlemlerini aynı anahtarla eşleştir. İptal tekrar çağrılabilsin. Bağlantı kopması için yedek zamanlayıcı kalsın. Önceden açık sekmelerde `window.__smcp` yeniden yüklenmiyor. Yeni protokol desteği yoksa eylemden önce açık yenileme uyarısı ver.
- Trusted click ve alan değeri kontrollerini, popup ve odak korumasını koru. Belirsiz sonuçta ikinci kez tıklama veya otomatik `--os` geçişi yapma.

**Kabul** — Kimliği olmayan buton, checkbox ve metin alanı, normal id, yinelenen id, boş id, textarea, disabled, form submit, kimlik çakışması, sayfanın id değiştirmesi, geciken iptal, başka Space ve küçültme. Normal hata dönüşünde hemen DOM kontrolü yapılır. İletişim kopmasında yedek zamanlayıcı ayrıca sınanır. Başarılı gerçek tıklamada `isTrusted=true` ve Safari odağı değişmemiş olmalı.

## Test ve teslim sırası

1. `Sources/safari/SelfTest.swift` ile saf pencere seçimini, durum geçişlerini ve zaman hesabını test et. `Tests/smoke.sh` altında izole geçici dizinlerle dosya ve CLI hatalarını kapsa. `make test` önceki kontrolleri de geçmeli.
2. Yeni bir Swift test aracı üretim kodundaki zamanlama ve yazıcı yolunu kullansın. Ekran izni olmadan sentetik tek kare senaryosunu çalıştırsın. Encoder yoksa açıkça raporlasın. Çıktıyı aşağıdaki komutlarla bağımsız doğrula.

   ```sh
   ffprobe -v error -select_streams v:0 \
     -show_entries stream=codec_name,profile,codec_tag_string,pix_fmt,duration,nb_frames,width,height:format=duration \
     -of json "$file"
   ffmpeg -v error -xerror -i "$file" -map 0:v:0 -fps_mode passthrough -enc_time_base demux -f null -
   ```

3. `Tests/live.sh` içinde video testini ayrı `LIVE_VIDEO=1` seçeneğiyle de çalıştır. Mevcut `LIVE_INTRUSIVE=1` kapsamını koru. Yalnız testin başlattığı kaydı durdur. Başlangıç başarısızsa global stop çalıştırma. Mevcut kullanıcı kaydı varsa testi atla. Temizlik yalnız testin oluşturduğu dosya ve sekmelerle sınırlı olsun.
4. `LIVE_AX=1 make test-live` için Safari etkin olmadan, test sekmesi seçiliyken aynı Space'te pozitif denemeyi yap. Başka Space ve küçültülmüş pencereyi ayrı negatif denemeler olarak çalıştır. Mevcut betikteki `skip` başarılı AX doğrulaması sayılmasın. `LIVE_VIDEO=1` seçeneği eklendikten sonra ekran kaydı izniyle video akışını ayrı çalıştır.
5. macOS 14 ve geliştirme makinesindeki sürümde sonuçları kaydet. Sürümlerden biri denenemediyse raporda açık bırak. `CLI.swift` yardımı, README ve README.tr, AGENTS.md ve skill içindeki `forms-and-input.md` ile `storage-and-files.md` aynı davranışı anlatsın.

**Bitiş koşulu** — P0 ve P1 senaryolarının pozitif ve negatif sonuçları, atlanan testler, ölçülen süreler ve kalan platform sınırları ayrı raporlanır. Başka masaüstünde kayıt, Safari'yi otomatik öne getirme ve aksiyon etiketli video bu düzeltmelerin kapsamına girmez.

## Neon incelemesi

17 Aralık 2026 · Neon raporundaki numaralar korunmuştur. Testler bu çalışma ağacında yapıldı. Neon'un bildirdiği 229 canlı test bu turda tekrar çalıştırılmadı. Yerel `--selftest` sonucu 147/147. Hedefli testler için yalnız yeni test sekmeleri ve yerel HTTP sunucusu kullanıldı. Son kontrolde izlenen sekme sayısı 0'dı.

### Birleşik öncelik ve teslim sırası

1. **P0** — N1, N2, N4, N10h ve önceki aşama 1–2. Üretilen kod, kullanıcı pencereleri, özel gezinme, yanıt eşleştirme, süreç ve dosya güvenliği. N10h savunma amaçlı bir kontrol, gerçek bağlantılar arasında yanlış yanıt gözlenmedi.
2. **P1** — N9, N8, N6, N7, N10a–d ve önceki aşama 3–5. Her biri ayrı değişiklik ve regresyon testi olarak teslim edilebilir. N3, N5 ve N10e önceki aşamalara işlendi.
3. **P2** — N10f, N10g ve belge uyumu. İlgili komutun yardım metni ve kullanıcıya dönük hata mesajı o komutla birlikte düzeltilsin. İlk AX/video süre tahmini genişleyen kapsamı içermiyor.

### P0 · Üretilen kod ve kullanıcı sınırları

**N1 — Playwright yorumları, `Tools.recordLines`.** Üretim fonksiyonunu bağımsız Swift testinde iki zararsız metin parçasıyla çalıştırdım. U+2028 ve U+2029 ayrı ayrı ham olarak çıktı, her ikisinde de `dropped=0`. Üretilen kod çalıştırılmadı. Sayfa kaynaklı serbest yorumları Playwright çıktısından kaldır veya her iki ayırıcıyı görünür kaçışa çevir. URL doğrulamasındaki mevcut dize kodlayıcısını koru. Kabul testinde yorumların tek fiziksel JS satırı olarak kaldığını, beklenen komut listesinin değişmediğini ve normal Türkçe metnin korunduğunu denetle. Tek başına sözdizimi kontrolü yetersiz.

**N2 — `resize`, `Tools.swift:1699`.** Mevcut sahiplik koşulunu sahte sekmelerle çalıştırdım. CLI'ın açmadığı tek sekme kontrolden geçti, iki sekmede engellendi. Kullanıcı penceresi yeniden boyutlandırılmadı. `opened.contains(id)` kontrolünü pencere paylaşımı koşulunun önüne taşı. Taşıma ve yeniden boyutlandırma öncesi pencere ile sekme ilişkisini yeniden doğrula. Kabul testinde kullanıcı sekmesi için hem tek hem paylaşılan pencerede sıfır taşıma ve sıfır boyutlandırma çağrısı bekle. Agent sekmesinin kendi penceresi ve paylaşılan normal pencere yolları çalışmalı.

**N4a/b — `popOf`, `adoptPopups`, `openBlocked`, eklenti `newtab`.** Kodda iki farklı URL filtresi var. Eklentinin gerçek `newtab` fonksiyonunu sahte tarayıcıyla çalıştırınca pencere bulunamadığında normal pencereye geçip gezinmeyi çağırdı. Canlı özel veri aktarımı denenmedi. Daemon'ın kendi açtığı bağlantılar için tek bir HTTP(S) doğrulayıcısı kullan. Kaynak pencere ve gizlilik sınıfını isteğe bağla. Önce boş sekme aç, pencere kimliği ve gizlilik koşulu doğrulanınca gezin. Özel pencere kaybolduğunda normal pencereye geçişi reddet. Sekme oluşturma hatasıyla gezinme hatasını ayrı işle. Safari'nin kendisinin oluşturduğu popup'ı sahiplenirken de kaynak ve gizlilik uyumunu kontrol et. Testte izin verilmeyen şema, kapanan pencere ve gizlilik uyuşmazlığında sıfır URL yüklemesi, normal HTTP(S) işleminde tek yükleme bekle.

**N10h — `Bridge.receive`.** Kod incelemesinde bekleyen istek yalnız numarasıyla siliniyor. Önce `pending[id]` ve `p.via === c` koşullarını birlikte kontrol et. Yanlış bağlantıdaki yanıt isteği tüketmesin. Sahte iki bağlantıyla yanlış, doğru, tekrarlanan ve süresi geçmiş yanıtları dene. Tamamlama yalnız bir kez gerçekleşmeli.

### P1 · Canlı testlerde doğrulanan davranışlar

| No | Gözlem | Değişiklik ve kabul testi |
|---|---|---|
| N6 | İzole Swift deneyinde eski tek dosya yaklaşık 3 ms içinde sonuç olarak döndü. İkinci dosya eklenince ikisi de listelendi. Yalnız klasör ve plist kaynakları geçici dizine yönlendirildi. | `Client` eylemden hemen önce başlangıç zamanını ve indirme listesini alsın. `Downloads.afterAction` yalnız yeni kayıtları izlesin. Geçici dosyadan tamamlanmış dosyaya geçişi ve plist gecikmesini hesaba kat. Eşzamanlı indirmelerde kesin bağ kurulamıyorsa ilgisiz yolları `files` alanına yazma. 1 sn gecikmeli yeni dosya, önceden bitmiş dosya, aynı ad ve zaman aşımı testleri ekle. |
| N7 | Safari'de sistemin light sonucu false idi. A'da light açıldı, B'de kapandı. A'ya dönünce sonuç true ve `__smcp_media` geri geldi. | `Tools.sendMedia/followMedia` ve `PageAgent.mainSource` için sekme, origin ve ayar sürümünü izle. Eski kopyanın açılışta koşulsuz uygulanmasını engelle. Yalnız aktif origin'in depolamasını silmek yetersiz. A → B → off → A, geri/ileri önbelleği, yeni ayar ve daemon yeniden başlatması test edilsin. İlk sayfa betiği ile ilk CLI çağrısının sonuçlarını ayrı ölç. |
| N8 | Safari'de `maxlength=3` ve `readonly` alanları `abcdef` kabul etti. Her input olayında değeri sıfırlayan alanda sonuç boştu, CLI yine başarı bildirdi. Kontrollü alanda kalıcı zorla yazma bu örnekte doğrulanmadı. | `keydef/typeKeys` içinde değişmeyen değeri tek başına elle yazma gerekçesi sayma. Readonly, disabled, maxlength, seçim aralığı, iptal edilen giriş ve uygulamanın reddini koru. Kabul testinde sırasıyla `abc`, değişmeyen değer ve doğru ret/kısmi sonuç bildirimi bekle. Seçili metni aynı karakterle değiştirme ve emoji de sınansın. |
| N9 | `network slow 400` altında hemen iptal edilen XHR için yerel sunucu GET aldı, Safari 200 döndürdü. İkinci çalıştırmada log 409 ms gösterdi ve gecikme etiketi yoktu. | XHR başına bekleyen zamanlayıcı ve istek sürümü tut. `abort` ve yeniden `open` eski gönderimi iptal etsin. Bekleyen ikinci `send` ve senkron istek davranışlarını koru. Sunucu sayacı iptalde 0, normal istekte 1 olmalı. İptalde `load` çalışmasın. XHR ve fetch gecikme etiketlerini eşitle. |

### N10 · Komutlar ve küçük tutarsızlıklar

| No | Kanıt | Plan ve kabul |
|---|---|---|
| a | Ayrıştırıcı `open --private --window` kabul ediyor. Kodda mevcut özel pencere tercih ediliyor. | İki seçenek birlikteyken yeni özel pencere aç, özel olduğu doğrulanmadan URL yükleme. Önceden açık özel pencereyle farklı pencere kimliği bekle. |
| b | Safari'de `dblclick --answer accept` onayı reddetti ve false verdi. | İlk tıklamadan önce click ile aynı yanıt politikasını kur. İki click ve dblclick boyunca ilk uygun diyaloğu yanıtla. Sonraki işlemde politika kalmasın. |
| c | `fill` ve `type` için `--submit --popups` ayrıştırıcıda exit 2. Öneri metni kodda mevcut. | Desteklenmeyen seçeneği ve otomatik tekrar önerisini kaldır. Gönderilmiş formu yeniden çalıştırmaya yönlendirme. |
| d | `select e1 foo --os` ayrıştırıcıda exit 0. Gerçek pencere öne getirilmedi. | CLI'da exit 2 döndür. Daemon da odak değiştirmeden önce reddetsin. |
| e | Önceki canlı textarea testi. | Aşama 5 altında. |
| f | Sahte tarayıcıyla eklentide `newpriv` gezinirken işaret yoktu, `newtab` işaretliydi. Gerçek konsol kaybı ölçülmedi. | Ortak işaretleme fonksiyonuna portu geçir. Gizlilik onayından sonra ilk gezinmeden önce agent kaydı yapılsın. İlk yüklemede ve başarısız açılışta test et. |
| g | Safari'de slow + offline + kullanıcı rotası varken `unroute '*'` üç kaydı da kaldırdı. | Önerilen ayrım, desenli silmede yalnız kullanıcı rotalarını kaldırmak ve parametresiz `unroute` için belgelenmiş toplu temizliği korumak. Hem varlık kontrolünde hem silmede aynı filtreyi kullan. Bu bir davranış kararıdır. |
| h | Bağlantı kontrolü eksik. | P0 altında. |

### Belgeler ve yayımlama kontrolü

1. README ve README.tr izin tablolarına ve `storage-and-files.md` video bölümüne Ekran Kaydı iznini ekle.
2. `reading.md` içinde açık, betikle oluşturulan kapalı ve bildirimsel kapalı shadow root sınırlarını ayır. Erişilemeyen kök için JS garantisi verme.
3. `emulation.md` gecikme etiketi örneğini N9 sonucuyla eşleştir.
4. `js-and-logs.md` için `-p` filtresinin önce büyük/küçük harf duyarsız düzenli ifade denediğini ve geçersiz desende düz metne döndüğünü açıkla.
5. `storage-and-files.md` tam sayfa yakalama önerisinde otomatik ayrılabilen normal agent sekmesi ile özel pencere kısıtını ayır.
6. `scripting.md` için JSON örneklerini komut bazında test et. Yerel PDF denemesinde `ok` ve `text` geldi. Video yolu `text`, indirme yolları `files` içinde. Bunlar koddan kontrol edildi.
7. Genel yardımda `dblclick` ve `hover` görünsün. Ayrıştırıcıda kabul edilen `links --diff`, `storage --max`, `key --popups`, `dblclick --answer/--popups` ve sekmesiz `show` için yardım ile gerçek davranışı birlikte test et.
8. README'lerde erken konsol kaydını agent ve kullanıcı sekmesine göre ayır. `main.js` açıklamasında attachShadow sarmalaması ve medya kancalarının ne zaman etkin olduğunu belirt.

**Teslim kontrolü** — `PageAgent.mainSource` değişirse eklentideki `Resources/main.js` ile eşitliği denetle. Eklentiyi kullanan canlı doğrulamaları güncel derlemeyle yap. `make test`, `--selftest`, normal canlı test ve izin gerektiren AX/video testlerinin sonuçlarını ayrı yaz. Önceki 189 ve 147 sayıları başlangıç ölçümüdür. Yeni senaryolar bunlara eklenir. Derlemedeki `main.swift` ve `Daemon.swift` uyarılarını ayrı bakım değişikliğinde ele al.
