# brave-cli

[![Kurulum: make install](https://img.shields.io/badge/kurulum-make%20install-fb542b?logo=brave&logoColor=white)](#kurulum) [![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#kurulum) [![Lisans: MIT](https://img.shields.io/badge/lisans-MIT-blue)](LICENSE)

[English](README.md) · [GitHub](https://github.com/albayrakserdar8-gif/brave-cli)

Kod ajanlarının (Claude Code, opencode, kabuğu olan herhangi bir ajan) senin açık Brave'ini, açık oturumlarınla kullanmasını sağlayan bir `brave` komutu. Tek bir Swift ikili dosyası, bağımlılığı yok. safari-cli'den çatallandı; o da [safari-mcp](https://github.com/sadopc/safari-mcp)'den çatallanmıştı: aynı motor ve komutlar, Safari yerine Brave için.

Brave ile zorunlu **Brave CLI Bridge** eklentisi üzerinden konuşur: eklenti her sekmeye ve çerçeveye ulaşır, ağ trafiğine de müdahale edebilir.

Anthropic ya da Brave ile bağlantısı olmayan bağımsız bir projedir.

## Ne zaman kullanılır

Giriş yaptığın sitelerde günlük işler için uygundur: okuma, arama, form doldurma, gezinme. Web uygulaması testi, CI ve tekrarlanabilir otomasyon için Playwright daha doğru araçtır; [playwright-cli](https://github.com/microsoft/playwright-cli) aynısını ayrı bir tarayıcıda bir ajana sunar. Sayfalarda işlem yapmak yerine kaynak gösteren araştırılmış cevaplar istiyorsan [Vane](https://github.com/ItzCrazyKns/Vane) gibi bir arama motoru daha uygundur.

| | brave-cli | Playwright | playwright-cli | Vane |
|---|---|---|---|---|
| Ne | Brave'ini süren komut satırı aracı | Tarayıcı otomasyon kütüphanesi | Playwright'ın kodlama ajanları için komut satırı aracı | Kendi sunucunda çalışan yapay zekâ cevap motoru |
| Kim yönetir | Claude Code, opencode, kabuğu olan her ajan | Senin betiklerin ya da Playwright MCP üzerinden bir ajan | Claude Code, Copilot, kabuğu olan her ajan (skill'i üzerinden) | Kendi LLM akışı; web arayüzünden ya da API'den |
| Tarayıcı | Senin açık Brave'in | Kendi başlattığı ayrı tarayıcı | Kendi Chromium, Firefox ya da WebKit'i (varsayılan başsız) ya da bağlandığı Chrome/Edge | Başsız Chromium (Playwright ile), yalnızca sayfa okumak için |
| Açık oturumların | Var | Yalnızca kayıtlı profil ya da oturum durumuyla | Kalıcı profille ya da Chrome'una bağlanarak | Yok |
| Tıklama, yazma, form | Var | Var | Var | Yok, yalnızca okur |
| İletişim kutusu, dosya yükleme, iframe | Var | Var | Var | — |
| Ağ müdahalesi | Sekme başına: fetch/XHR'yi taklit etme, engelleme, yönlendirme ya da başlıklarını değiştirme. `--global`: her istek (betikler, stiller, görseller, çerçeveler, sayfanın kendisi), bütün sekmelerde (`route`) | Var | Var (`route`) | — |
| Çerezler, kayıtlı oturum, PDF | Var (`cookies`, `state`, `pdf`) | Var | Var | — |
| Kaynak gösteren web araması | Açtığı siteler üzerinden | Yok | Açtığı siteler üzerinden | Var (SearxNG) |
| LLM | Ajanınki | Kendi LLM'i yok | Ajanınki | Herhangi biri: Ollama, OpenAI, Claude, Gemini, Groq |
| Kurulum | Swift derlemesi ve paketlenmemiş bir Brave eklentisi | npm ya da pip paketi | npm paketi (Node 18+), skill `install --skills` ile | Docker imajı (SearxNG dahil) |
| Platform | macOS 14+ | macOS, Windows, Linux | macOS, Windows, Linux | Docker çalışan her yer |
| En uygun iş | Giriş yaptığın sitelerde günlük işler | Test, CI, tekrarlanabilir otomasyon | Ayrı bir tarayıcıda ajanla test ve otomasyon | Kaynak gösteren, gizli araştırma soruları |

## CLI ve MCP

Tek istemciyle 100 adıma kadar komut çalıştırabilirsin. Argümanları JSON dizileri olarak ver. İstemci önce tüm adımları doğrular. İlk hatada durur, `--continue` ile devam eder. Tamamlanan işlemler geri alınmaz.

```sh
echo '[["t3","fill","--sel","#name","Ada"],["t3","read","--diff"]]' | brave batch
```

Güvendiğin yerel MCP istemcisinde komut olarak `brave`, argüman olarak `["mcp"]` kullan. `brave` aracını `{"steps":[["help"]]}` ile çağır. CLI ile aynı sayfa, dosya ve oturum erişimine sahiptir. JS kodunu doğrudan ver. Video, stop ve relaunch komutlarını ayrı çalıştır.

- Çıktı kabukta süzülüp kaydedilebilir (`| grep`, `| head`, `> sayfa.md`); uzun sayfaların konuşmaya girmesi gerekmez.
- Bilinen adımlar `&&` ile tek komutta çalışır; döngüler her sonucu modele göstermeden sayfaları tarar.
- Sunucu kaydı yok: komut çalıştırabilen her ajan kullanabilir, yeniden derleme bir sonraki komutta devreye girer.
- Kullanım kılavuzu yalnızca tarayıcı işlerinde yüklenen bir skill'dedir.

## Nasıl çalışır

`brave` fiili çözümler, arka plandaki daemon'a unix soket üzerinden tek bir istek gönderir ve yanıtı yazar. Daemon, Brave'i eklentinin service worker'ı üzerinden sürer; worker ona `127.0.0.1` üzerinde bir WebSocket ile bağlanır. Sayfada iki betikle çalışır: biri sayfanın kendi dünyasında (konsol ve fetch kancaları, iletişim kutuları, `js`, route'lar), diğeri eklentinin kullanıcı betiği dünyasında (ref'ler, okuma, işlemler). `docs/architecture.png` resmi safari-cli'deki hâliyle gösterir; parçalar aynıdır.

## Kurulum

macOS 14 ya da üstü, Command Line Tools ve Brave gerekir. Xcode gerekmez.

```bash
git clone https://github.com/albayrakserdar8-gif/brave-cli.git brave-cli
cd brave-cli && make install
```

`make install` programı derler, `/opt/homebrew/bin`'e (ya da `/usr/local/bin`'e; başka bir yer için `PREFIX=`) bağlar, skill'i Claude Code ile opencode için bağlar, eklentinin native messaging host'unu kaydeder ve eklenti bağlıysa onu yeniden yükler. `make uninstall` bunların hepsini kaldırır.

Arka plandaki bir süreç (daemon), sekme kimliklerini ve eklenti bağlantısını komutlar arasında tutar. İlk `brave` komutu onu başlatır (yaklaşık 0,2 sn), sonraki komutlar birkaç milisaniye sürer ve 30 dakika boşta kalınca kapanır. Yeniden derledikten sonraki ilk komut onu yeni sürümle yeniden başlatır. `brave status` durumunu gösterir, `brave stop` durdurur.

### Skill

`Skill/brave-browser/SKILL.md`, ajana temel komutları ve kuralları öğretir: kendi sekmesinde çalışmak, ekran görüntüsü yerine `read` kullanmak, gönderme, satın alma ya da silmeden önce sormak. Ayrıntılar (formlar, tarama, `js`, çerez ve depolama, taklit, kayıt) ajanın yalnızca gerektiğinde okuduğu `references/` dosyalarındadır. `make install` onu `~/.claude/skills` ve `~/.config/opencode/skills` içine bağlar.

Claude Code'da `~/.claude/settings.json` içindeki `permissions.allow` listesine `"Bash(brave:*)"` eklersen her komutta izin sorulmaz.

### Brave eklentisi (zorunlu)

Her komut eklentiden geçer; eklenti yoksa komutlar, neyin eksik olduğunu söyleyen bir hatayla durur. Bağlı olup olmadığını `brave status` gösterir, kapalı bir anahtarı da adıyla söyler. Eklenti bu klasörden paketlenmemiş olarak bir kez yüklenir:

1. `brave://extensions` sayfasını aç ve **Developer mode**'u aç.
2. **Load unpacked** ile `Extension/bridge` klasörünü seç.
3. Eklentinin **Details** sayfasında **Allow User Scripts**'i aç. Her şey buna bağlı: brave'in sayfa betikleri `chrome.userScripts` ile çalışır; Manifest V3 eklentisinin kendisine gönderilen kodu çalıştırmasının tek yolu budur. `--private` için **Allow in Private**'ı da aç.
4. Henüz çalıştırmadıysan `make install` çalıştır: native messaging host bildirimini Brave'in baktığı yere, `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/` klasörüne yazar.

Eklentinin dosyaları değişince `make install` ya da `brave --ext reload` onları yükler; önceden açık sayfaları yenile.

Eklentinin service worker'ı ile daemon `127.0.0.1` üzerinden (47411–47419 portları) konuşur. Daemon yalnızca bu eklentinin origin'ini kabul eder ve iki taraf da `~/.config/brave-cli/token` dosyasındaki anahtarı bildiğini kanıtlar; başka sayfalar ya da yerel programlar bağlanamaz. `brave` programı aynı zamanda eklentinin native messaging host'udur: Brave onu başlatır, o da eklentiye anahtarı verir, hangi portlarda daemon olduğunu bildirir ve service worker'ı uyanık tutar. `route`, taklit yanıtları `127.0.0.1` üzerindeki ikinci bir dinleyiciden (47421–47429 portları), tahmin edilemeyen yollardan verir.

Eklentinin `file://` sayfalarına erişimi yoktur, bu yüzden brave onları reddeder; klasörü HTTP ile sun (`python3 -m http.server`). `brave://` sayfalarında ve Web Store'da betik çalıştırılamaz.

## İzinler

| İzin | Ne için | Gerekli mi |
|---|---|---|
| Brave eklentisi, Allow User Scripts açık | Her şey | Gerekli |
| Ekran Kaydı | `video start` ve pencere yakalama gerektiren `shot` işlemleri | Bu işlemler için |
| Erişilebilirlik | `--os`, yerel iletişim kutuları | İsteğe bağlı |

Bu izinler ajanı çalıştıran uygulamaya (terminaline) verilir.

## Kullanım

Ajana doğrudan söylemen yeterli:

- "Brave'de açık sekmelerimi listele."
- "Wikipedia'da Boğaziçi Köprüsü'nü ara, açılış yılını söyle."
- "Bu sayfadaki formu şu bilgilerle doldur ama gönderme."

## Komutlar

`brave help` hepsini listeler. `T` bir sekme kimliği (`t3`), `R` `read`'den gelen bir ref'tir (`e12`).

| Komut | İş |
|---|---|
| `tabs`, `open URL [--private] [--window]`, `[T] show`, `T close`, `close --agents` | Sekmeleri listeler, (arka planda ya da kendi penceresinde) açar, gösterir, kapatır; `--agents` ekranda olmayan bütün ajan sekmelerini kapatır |
| `T go URL\|back\|forward\|reload [--delay S]` | Yükler ve bekler |
| `T read`, `T text`, `T links` | Ref'li öğeler, markdown olarak sayfa, bağlantılar; `-q` ile arama (`-q '/regex/i'` de olur), `--diff` ile yalnızca değişen |
| `T table [--rows CSS] [--json]` | Bir tabloyu ya da kart listesini TSV/JSON olarak verir; her satırın bağlantısı ve kimliği (`data-id`, `data-asin`…; tekrar eden kimlik bir kez) de eklenir; `--rows` verilmezse tekrar eden kartları kendisi bulur |
| `T crawl [--next METİN] [--pages N]` | Sayfalı bir listenin her sayfasında `table` çalıştırır, "Sonraki"yi izler; sonuçları birleştirir, tekrarları atar |
| `rate [SİTE [S\|off\|reset]]` | Site başına sayfa yüklemeleri arası saniye (`rate example.com 8-14`); kalıcıdır; `reset` engel sayfasından sonraki bekletmeyi bitirir |
| `T click R`, `dblclick`, `hover`, `fill`, `type`, `select`, `key`, `scroll`, `wait`, `upload`, `drop`, `dialog` | Sayfada işlem yapar (`drop` dosyaları bir bırakma alanına bırakır) |
| `T locator R`, `T highlight R` | R için sayfa yüklemelerinden sonra da geçerli bir CSS seçici; senin ekranında R'nin çevresine çerçeve |
| `T js KOD [R]` | Sayfada JavaScript çalıştırır (async işlev gövdesi, 15 sn sınırı; `-` stdin'den okur); koddan sonra verilen öğe kodda `el` olur |
| `T shot [--full]` | Görünüm alanının, bir öğenin, bir bölgenin ya da bütün sayfanın JPEG'i; dosya yolunu yazar |
| `T resize G Y` | Bir ajan sekmesinin görünüm alanı boyutu; pencereyi paylaşan sekme önce kendi penceresine taşınır (telefon user agent'ı ve dokunma yok; 500 px'ten dar istenirse sekme, sekme şeridi olmayan bir açılır pencereye taşınır) |
| `T route DESEN`, `T unroute` | Sekmenin fetch/XHR isteklerini taklit eder (`--status`, `--body`, `--resp-header`, `--delay`), `--block` ile engeller, `--redirect` ile yönlendirir ya da `--header` ile başlıklarını değiştirir. `--global` aynısını her tür istek için, bütün sekmelerde yapar; `--doc` sayfanın kendisini ekler |
| `T storage`, `T cookies` | localStorage/sessionStorage'ı ya da sitenin çerezlerini listeler, okur, yazar, siler (HttpOnly çerezler de) |
| `T state save\|load DOSYA` | Sitenin çerezlerini ve web depolamasını bir dosyaya (izin 0600) yazar ve geri yükler |
| `T check R`, `T uncheck R` | Onay kutusunu ya da radyo düğmesini ayarlar; tekrar çalıştırmak güvenlidir |
| `T pdf` | Sayfayı, DOM'unun anlık kopyasından arka planda üretilen sayfalı bir PDF olarak kaydeder |
| `T record`, `T record --stop [--as playwright]` | Bir sekmede yaptıklarını kaydeder, tekrar oynatılacak `brave` komutları ya da bir Playwright testi olarak yazar |
| `[T] video start [-o FILE.mp4]`, `video stop` | Bu masaüstündeki pencereyi HEVC olarak kaydeder. Sekme değişirse yeni içerik de kayda girer. Mevcut dosya yalnızca doğrulama sonrası değiştirilir. |
| `[T] network offline\|online`, `network slow MS\|fast` | Sekmenin fetch/XHR istekleri başarısız olur (`navigator.onLine` false), ya da gönderilmeden önce MS bekler |
| `[T] emulate dark\|light reduced-motion print`, `emulate off` | Sekme için medya özelliklerini taklit eder: `@media` kuralları ve `matchMedia` (cross-origin stylesheet'ler gerçek değerde kalır) |
| `T logs` | Konsol ve ağ kayıtları; `--id` ile yanıt gövdesi |
| `downloads [--wait]` | Brave'in listesinden (eklenti üzerinden) son indirmeler; `--wait` bitmelerini bekler, sonra kaydedilen yolları yazar. İndirme başlatan bir tıklama dosyayı kendisi yazar (`· downloaded: PATH`) ya da Brave'in nereye kaydedileceğini sorduğunu söyler |

Sonuçlar stdout'a gider; hatalar stderr'e, çıkış kodu 1 ile (yanlış kullanımda 2). Uzun sonuçlar kırpılır (`--max N`, hepsi için `--max 0`); `… N more chars; --offset K` gibi notlar ve satır sayıları stderr'e gider, böylece yönlendirilen veri temiz kalır. stderr ile stdout aynı boruya gidiyorsa (komutları bir betikten çalıştıran ajan ortamları), notlar verinin ardından `note: ` önekiyle gelir. `-o DOSYA`, `read`, `text`, `links`, `table` ve `js` sonucunun tamamını dosyaya yazar.

`--json` her komutla çalışır: stdout'a tek bir JSON nesnesi yazar, stderr'e hiçbir şey yazmaz; çıkış kodu aynı kalır. Nesnede `ok`, sekme kimliği, sekmenin `url`'i (`title` çoğunlukla sayfa yükleyen çağrılardan sonra, `nav` sayfa yüklendiyse), `text` ve `notes` bulunur; hata durumunda `kind` (`gone`, `timeout`, `check`, `blocked`, `offline`, `noanswer`, `usage` ya da `error`) ve `error`. `table` ve `crawl` satırları `rows` içinde verir. Bu Kasım 2026'da değişti: `table --json` ve `crawl --json` eskiden çıplak bir dizi yazıyordu; `jq '.[]'` artık `jq '.rows[]'` olur (`-o DOSYA` ile dosyada yine dizi durur).

Aynı adlı sütunlara `Price_2` gibi ekler verilir. `table --json` ile `--max` değeri 0 veya en az 2 olabilir. Sınıra yalnızca tam satırlar dahil edilir. Hiçbir satır sığmazsa boş dizi döner ve atlanan satır sayısı notlarda belirtilir. Karakter konumu (`--offset`) yalnızca TSV için geçerlidir. `crawl`, TSV sütunlarını ada göre hizalar ve sütun eklenir veya çıkarılırsa durur. Sütunlar değişiyorsa `--json` kullanın. `crawl -o DOSYA` başarı durumunda dosyayı atomik olarak değiştirir. Veri toplama sırasında hata olursa dosya korunur ve o ana kadar toplanan satırlar stdout'a yazılır.

Nasıl davranır:

- **Ref'ler.** `read` her öğeye `e12` gibi bir ref verir, işlemler bunu kullanır. Ref'ler yalnızca o sayfa için geçerlidir.
- **Sekmeler.** Sekmeler `t3` gibi kalıcı kimlikler alır. Eklenti her işlemden önce sekmenin hâlâ beklenen sekme olduğunu doğrular; brave yanlış sekmede işlem yapmaz. Sekme kimliği verilmeyen komutlar son kullanılan sekmeye gider; yeni sekmeler arka planda açılır. `open --private` gizli pencere açar (Allow in Private ister; brave'in açtığı pencere kendi boyutunu ve yerini alır, en çok 1280x900; sonraki gizli sekmeler ona eklenir); `tabs` bu sekmeleri `(private)` diye işaretler. `open` ile açılan sekmeler ve onlardaki tıklamaların açtığı sekmeler (`→ opened t6`) `(agent)` diye işaretlenir; 30 dakika boyunca hiçbir komut kullanmazsa daemon onu kapatır (senin pencerelerinden birinde görünen sekme ve `show` ile öne getirilen sekme hariç). Ortamdaki `BRAVE_TAB=t3`, sekme belirtmeyen komutlar için t3'ü kullandırır.
- **Zengin metin.** `select R "kelimeler"` bir alanda ya da editörde metni seçer; ardından `key cmd+b R` (ya da `cmd+i`, `cmd+u`) onu biçimlendirir. Bu, odak alamayan frame'lerdeki editörlerde de çalışır.
- **Sonuçlar.** İşlemler sayfa yüklenmesini bekler ve sayfa değişince `→ başlık | adres` bildirir. Yeni beliren metni, başarısız istekleri (4xx/5xx) ve değişen diğer alanları da yazar. İşlem, geç gelen bir değişikliği 1,2 sn'ye kadar bekler.
- **Arka plan.** Girdi komutlarına `--background` ekleyin. Örneğin `brave t5 fill --sel '#name' Ada --background`. Bu modda CLI sekme seçmez, Brave’i öne getirmez ve sistem geneline girdi göndermez. İşlem sırasında açılır pencere, pencere odağı ve yazdırma isteklerini engeller. Sayfa politikası korumaların kurulmasını önlerse işlem durur. Sayfanın kendi kodu daha sonra başka işlemler yapabilir. Bir istek engellenmeden önce sayfa değişmiş olabileceğinden tekrar denemeden önce sonucu kontrol edin. `shot --background` yalnızca seçili sekmede uzantıyla görüntü alır. `--os` ve `--background` birlikte kullanılamaz.
- **Güvenilir girdi.** `--silent-debugger-extension-api` ile başlatılmış bir Brave'de brave, gerçek fare ve klavye girdisini sekmeye olduğu yerde, uzantının hata ayıklayıcısı üzerinden gönderir: `click`, `dblclick`, `hover`, `type`, `key` ve metin alanında `fill` bunu kendiliğinden kullanır, Brave arka planda kalır, imleç sende kalır. `brave relaunch` Brave'i böyle yeniden başlatır ve pencerelerini geri açar (kendin, bir terminalde çalıştır; özel pencereler ve sayfalara yazılmış metin kaybolur; Brave başka bir yoldan, örneğin Dock'tan açılana kadar sürer). `brave status` `input: trusted` ya da `input: in-page` der. `--cdp` sayfa içi olaylara düşmek yerine hata verir (ayrıca `scroll` ve işaretçiyle `drag` ekler); `--synthetic` sayfa içi olayları zorlar. Bu anahtar olmadan Brave, bir hata ayıklayıcı bağlıyken her pencerede "started debugging this browser" çubuğu gösterir; brave o durumda hiç bağlanmaz. Anahtar bu çubuğu yalnızca bu uzantı için değil, debugger izni olan her uzantı için susturur.
- **Girdi.** Güvenilir girdi yokken tıklama ve yazma sayfa içi olaylardır: Brave arka planda kalır, imleç sende kalır, ama bazı siteler bunları yok sayar. `--os` son çare olarak gerçek sistem fare/klavye olayı gönderir ve Brave'i kısa süre öne getirir.
- **İletişim kutuları.** `alert` onaylanır; `confirm`/`prompt`, önceden `dialog` ya da `click --answer` ile yanıt verilmediyse reddedilir. Her biri sonuçta bildirilir. Yalnızca brave'in çalıştığı sekmeler etkilenir; kendi gezinmende kutular normal çıkar.
- **Ekran görüntüsü.** Brave başka bir masaüstündeyse ya da tam ekrandaysa yaklaşık bir saniye öne getirilir, sonra önceki uygulamaya dönülür.
- **Bot doğrulamaları.** `open`, `go` ve `wait --load` doğrulama sayfalarını (Cloudflare "Just a moment…"/"Bir dakika lütfen", PerimeterX, captcha) tanır ve kendiliğinden geçmeleri için en çok 20 sn bekler; sonuç gerçek sayfayı anlatır. Geçmeyen bir doğrulama, sekmeyi adıyla anan bir hatadır: sekmeyi göster, çöz, sonra `wait --load`. Engel sayfası (Cloudflare'in "Sorry, you have been blocked" sayfası, HTTP 403 ile "Access denied") doğrulama değildir: `go`, `open`, `wait --load` ve böyle bir sayfa yükleyen `click` ya da `js` hemen `blocked` hatası verir; o sitenin sonraki yüklemeleri ve yenilemeleri 15 dakika reddedilir (`brave rate SİTE reset` bunu bitirir; geri ve ileri yine çalışır). brave engelleri aşmaya çalışmaz: parmak izi değiştirmez, yeniden denemez.
- **Hız sınırı.** `brave rate SİTE 8-14` (ya da `go --delay 8-14`) bir sitedeki sayfa yüklemelerini aralıklandırır. Daemon zaman dilimi dağıtır, her komut kendi dilimini kendisi bekler; böylece aynı sitedeki birkaç ajan sıraya girer ve daemon serbest kalır. Kuralı olmayan bir sitede yüklemeler arasında 2-4 sn bırakılır (ilk yükleme hemen gider; `localhost` ve `127.*` muaftır, `--delay 0` bunu atlar). Bir bot doğrulaması ya da 429/503 yanıtı o siteyi oturum boyunca yavaşlatır (kural yoksa 4-8 sn, varsa iki katı).

### Ekran görüntüsü karşılaştırma

`brave diff-shot once.jpg sonra.jpg --threshold 10 -o fark.png` aynı boyuttaki iki yerel görüntüyü karşılaştırır. Herhangi bir 8 bitlik kanalın farkı eşiği aşarsa piksel değişmiş sayılır. Varsayılan eşik 0. Sonuçta sayı, oran ve sol üstten ölçülen `[x,y,genişlik,yükseklik]` alanı bulunur. İsteğe bağlı kırmızı maske yeni dosyaya yazılır. Fark olsa da başarılı karşılaştırma 0 ile çıkar.

### Paralel ajanlar ve profiller

```sh
export BRAVE_OWNER=research
a=$(brave open https://example.org --id-only)
b=$(brave open https://example.com --id-only)
brave "$a" group "$b"
brave "$a" ax -q link
brave "$a" metrics
brave "$a" ungroup "$b"
brave "$a" handoff
```

İsimli ajan yalnızca kendi açtığı sekmeleri ve bunların açtığı pencereleri görüp yönetir. `handoff` sekmeyi açık bırakıp kullanıcıya devreder. `close --agents` yalnızca çağıranın sekmelerini kapsar. Bu özellik yanlışlıkla başka sekmeye müdahaleyi önler. Çerezler, indirmeler, hız kuralları ve genel ağ kuralları ortaktır. Gruplama aynı penceredeki sabitlenmemiş ajan sekmelerinde çalışır.

Birden fazla Brave profili için her profilde Bridge eklentisinin seçeneklerinden ayrı bir etiket belirle. En fazla birini boş bırak. `BRAVE_PROFILE=work brave status` ile etiketi seç. İlgili profilde eklenti çalışıyor olmalı. Sekme kimlikleri profile özeldir.

Güvenilir girdi etkinse `ax` üst belgedeki erişilebilirlik rollerini, adları ve durumları verir. İşlem yapılacak ref’ler için `read` kullan. `metrics` DOM düğümü sayısı ve JS bellek kullanımı dahil Chromium sayaçlarının anlık değerlerini döndürür. `brave t3 metrics --samples 10 --interval 500` sayaçları 500 ms arayla 10 kez okur. İşlev başına CPU süresi ölçülmez. Etiketli bağlantı geçici ikinci bir Brave profilinde sınandı.

## Kullanım kaydı

Her komut yerelde `~/.config/brave-cli/usage.jsonl` dosyasına kaydedilir: komut, seçeneklerin adları, çıkış kodu, hata türü ve mesajı, notlar, süre, sitenin alan adı ve komutu kimin çalıştırdığı (Claude Code, opencode, terminal). Seçenek değerleri, yazılan metin, sayfa içeriği ve tam URL'ler hiç yazılmaz; mesajlardaki URL'ler alan adına indirilir. `brave usage` son 7 günü özetler (`--days N`, hepsi için `0`): komutlar ve hataları, süreleri, seçenekler, kullanım hataları, başarısızlıklar, hatadan sonra yeniden denemeler, sık notlar, siteler ve hiç kullanılmayan komutlar. `BRAVE_USAGE=0` kaydı kapatır; test takımları bunu kullanır. Dosya 20 MB'ta döndürülür.

## Kaynak kullanımı

Tek bir Mac'te ölçüldü:

| | |
|---|---|
| Skill | yaklaşık 1.190 token, yalnızca tarayıcı işlerinde yüklenir; on üç `references/` dosyası (her biri 300-1.000 token) yalnızca iş gerektirince okunur (ilk Safari MCP sürümü her oturumda yaklaşık 875 token araç şeması gönderiyordu, skill'i de ayrıca) |
| Varsayılan `read` | yaklaşık 500 token (Wikipedia ana sayfa), 1.100 (Hacker News) |
| Çağrı süresi | `read` 7–60 ms, işlemler 170–470 ms, `shot` 0,9–2,1 sn; komut başına yaklaşık 10 ms daha, daemon'u başlatan ilk komutta 0,2 sn |
| Bellek | Boşta 9 MB, kullanımdan sonra yaklaşık 34 MB |
| Boşta CPU | 0 |

Tek bir daemon bütün ajanlara ve oturumlara hizmet eder; 30 dakika boşta kalınca kapanır.

## Sınanma durumu

Brave'de (17 Aralık 2026; Brave 1.101.63, Chromium 159, macOS 27.2, tek bir Mac):

- `make test` geçiyor.
- `make test-live` geçiyor: 255 denetim geçti, 2 denetim atlandı (Brave her dosyanın nereye kaydedileceğini sorduğu için indirmeler; bir de Brave'i öne getiren grup). Daha önceki `LIVE_INTRUSIVE=1` turunda 247 denetimden biri atlandı.
- Elle denendi: gizli pencere, `pdf`, `shot`, `video` ve https bir sayfada taklitler (düz ve `--global`).
- Güvenilir girdi (hata ayıklayıcı, Aralık 2026): anahtarla başlatılmış bir Brave'de `LIVE_INTRUSIVE=1 LIVE_FOCUS=1 make test-live` 260 kontrolün hepsini, hiçbiri atlanmadan geçti; içlerindeki her tıklama, tuş ve yazı hata ayıklayıcıdan, görünmeyen sekmelere gitti ve Brave hiç öne gelmedi. Anahtar olmadan aynı betik sayfa içi girdiyle geçer. Ardından sekiz Claude Haiku ajanı gerçek sitelerde (the-internet, iki TodoMVC sürümü, automationexercise, Wikipedia, Hacker News, toscrape, httpbin) paralel çalıştı ve 48 görevin 44'ünü geçti; buldukları ya düzeltildi ya da Sınırlar'da yazıyor. Altı ajanlık ikinci tur (çerçeve içi editörler, arka plan ekran görüntüleri, açılır pencereler, Vue ve Angular TodoMVC, Selenium'un web formu, bir MUI slider) 41 görevin 34'ünü geçti ve başka şeylerin yanında `--background` girdisinin, Hacker News gibi CSP'si eval'i yasaklayan sayfalarda çalışmadığını buldu; bu düzeltildi. Görünmeyen bir sekmenin ekran görüntüsü de hata ayıklayıcıyla, sekme seçilmeden alınır.
- Yerel ajan testi başka ajanın sekmesine erişimin reddini, gruplamayı, devri, AX çıktısını, performans ölçümünü, toplu komutları, iki MCP çağrısını ve tarih ile metin alanlarını birlikte sınar. Ayrı bir geçici profil kendi etiketiyle bağlandı. Farklı profillerde aynı anda oturum açılmış hesaplarla çalışma henüz sınanmadı.
- Sınanmadı: sormadan kaydedilen indirmeler, bir sitenin ilk yüklenişindeki yerel JavaScript iletişim kutuları, Tor pencereleri, diğer Chromium tarayıcıları.

### Fork'tan önce (safari-cli, Safari'de)

Aşağıdaki turlar aynı sayfa motorunu ve komutları Safari'de, `safari` komut adıyla sınadı; neyin bulunup düzeltildiğinin geçmişi olarak duruyor. Komut adları bugünkü hâliyle yazıldı.

Sayfa motoru safari-mcp'de, Claude Haiku ajanlarının araçları yalnızca açıklamalarından kullanarak gerçek görevler yaptığı altı turda sınandı: Wikipedia, Hacker News, MDN, GitHub, DuckDuckGo, demo mağazalarda hesap açma, sepet ve ödeme (automationexercise, Toolshop/Angular, saucedemo/React, demowebshop), the-internet ve TodoMVC. Her turda bulunan hatalar düzeltildi; son turlarda bütün görevler, işlemler için `js` ya da `os: true`'ya başvurmadan doğru bitti ve en zor görevlerde çağrı sayısı yaklaşık yarıya indi. CLI ardından, yalnızca skill'i bilen ve tek bir daemon'u paylaşan sekiz paralel Claude Haiku ajanıyla bir turda sınandı: Wikipedia, Hacker News, MDN site içi arama, GitHub (sürüm, issue arama, dosya ağacı), ekran görüntülü DuckDuckGo, saucedemo ödeme akışı, the-internet bileşenleri ve TodoMVC. Sekizi de `--os` kullanmadan, 7–37 komutta doğru bitti. `js` yalnızca CLI'nin göstermediği metni okumak için gerekti: tam bir Hacker News yorumu, bir öznitelikte duran tarih yılı ve bir GitHub kod görünümü. Bunlardan ilk ikisi ardından düzeltildi: düzen tabloları ve `<article>` sonuç listeleri artık tam okunuyor, tek bir alanda `read --ref` bütün değeri gösteriyor. Sekiz zor görevlik ikinci tur (tarih seçicili, otomatik tamamlamalı ve React select'li demoqa formu; Toolshop/Angular sepeti; the-internet'te TinyMCE, iç içe frame'ler, yükleme, hover, sonsuz kaydırma ve shadow DOM; books.toscrape'te sayfalı tarama ve dosyaya yazma; beş makalelik Wikipedia karşılaştırması; automationexercise'da kayıt, sipariş ve hesap silme; GitHub'da sürüm notu, kaynak kod, birleştirilmiş PR ve katkıcılar; Hacker News ve dış makaleler), o sırada komutu olmayan sağ tık dışında doğru bitti. Ardından `click --right`, yalnızca simgeden oluşan butonlar için adlar (bir ajan "btn" diye listelenen bir butonla sepetten ürün silmişti), `open --id-only`, düz metin `js` sonuçları ve daha açıklayıcı `select` hataları eklendi. Üçüncü tur başka alanları kapsadı: aynı anda birden çok sekme, gizli pencere (oturum sızmadı), hata ayıklama (JS hataları, kırık görseller, 404/500, yanıt gövdeleri), Quill ve CodeMirror editörleri, slider ve sürükle-bırak, Türkçe siteler (karakter bozulmadı), ekran görüntüsünden okunan canvas içeriği ve hatalı kullanım (bilinmeyen kimlik ve ref, erişilemeyen adres, zaman aşımı, yanlış argüman). Ardından `drag`, yüklenemeyen gezinme ve `js` zaman aşımı için çıkış kodu 1, çakışan öğe argümanları için kullanım hatası ve daemon yeniden başlasa da korunan sekme kimlikleri eklendi. Biçimlendirme, sayfanın odak alamadığı başka kökenli bir frame'deki Quill'de başarısız olmuştu. Ardından alanlar ve editörler için `select R "metin"`, sayfa almazsa tarayıcının düzenleme komutlarına düşen biçimlendirme kısayolları, ve sonuçta seçimin ve biçim durumunun gösterilmesi eklendi. İndirmeler (`brave downloads`) ve unutulan ajan sekmelerinin kapatılması da aynı turdan çıktı.

Dördüncü tur, sahibinden.com'da yapılan gerçek bir tarama oturumunun ardından geldi ve `table`, `crawl`, `rate`, bot doğrulaması yönetimi ile temiz stdout'u (notlar stderr'e, `-o DOSYA`) ekledi. Ardından üç paralel Claude Haiku ajanı sahibinden.com'u sayfa başına 8-14 sn arayla taradı (3 sayfada 111 ilan, engel yok, tekrar yok), books.toscrape.com ve Wikipedia tablolarını okudu, yerel doğrulama ve hız sınırı sayfalarını sınadı. colspan/rowspan'li tablolarda kayan sütunlar ve kart listelerinde kısalan başlıklar bu turdan sonra düzeltildi. `table`, sayfa düzeni için kullanılan tabloları (Hacker News) hâlâ iyi okumuyor.

Beşinci tur, playwright-cli'den alınan özellikleri sınadı: `locator`, `highlight`, öğeyle `js`, `open --window` ve `resize`, `BRAVE_TAB`, `close --agents`, `route`, `storage`, `drop`, `record`, `shot --full`. Her biri önce yerel test sayfalarında (`fixture.html`, `route.html`, `drop.html`) ve Wikipedia'da elle denendi. Ardından yalnızca skill'i ve `references/` dosyalarını bilen dört Claude Haiku ajanı tek bir daemon üzerinde paralel çalıştı:
- the-internet'e, sayfa yeniden yüklendikten sonra `locator`'dan gelen seçicilerle, ref kullanmadan giriş;
- demo.playwright.dev/api-mocking'in meyve API'sini ve yerel `route.html`'i taklit etme, 500 döndürme ve engelleme;
- TodoMVC görevlerini localStorage üzerinden düzenleme, the-internet'in sürükle-bırak yükleme alanına dosya bırakma ve bir Wikipedia makalesinin tam sayfa görüntüsü;
- Bootstrap sitesi, kendi penceresinde 1280x800 ve 390x844 boyutlarında, `BRAVE_TAB` betikleriyle birlikte.

Beşinci bir ajan the-internet'te giriş ve çıkışı gerçek girdiyle (`--os`) kaydetti ve yeni bir sekmede tekrar oynattı. Bütün görevler 22–56 komutta bitti.

Bu turdan sonra düzeltilenler:
- `resize`, boyutu Safari'nin araç çubuğu oturmadan bildiriyordu (806 yerine 844).
- `shot --full`, kesilmiş bir sayfaya "whole page" diyordu.
- Üretilen ve kaydedilen seçiciler çıplak bir etiket (`button`) olabiliyordu.
- Formda Enter, gönder butonuna fazladan bir tıklama kaydediyordu.
- `go` boş bir sekmeden çalışmıyordu, bu yüzden tekrar oynatma oradan başlayamıyordu.

Safari'nin yerel menüsünde gerçek girdiyle bir `<select>` seçeneği seçilemedi; bu yüzden `<select>` değişikliklerinin kaydı sınanmadı.

Altıncı tur, playwright-cli'den alınan ikinci grubu (`check`/`uncheck`, regex `-q`, `cookies`, `state`, `pdf`) sınadı; skill bu turdan önce yaklaşık 1.450 token'lık bir çekirdeğe indirilmiş, ayrıntılar `references/` dosyalarına taşınmıştı. Beş Claude Haiku ajanı, her birine skill'in yolu verilerek, tek daemon üzerinde paralel çalıştı: yeni özellikler (fixture, Wikipedia, GitHub, TodoMVC); formlar ve akışlar (saucedemo ödeme, demoqa, uyarılar, dosya yükleme); tarama (yavaşlatmalı books.toscrape, Wikipedia tabloları, Hacker News); hata ayıklama ve taklit (loglar, kırık görseller, 404/500, `route`, `locator`, ekran görüntüleri); birkaç sekmede günlük araştırma (GitHub, MDN araması, DuckDuckGo, bir Türk haber sitesi, TinyMCE'de kalın yazı). Yanıtı 404 olan bir GitHub sayfası dışında bütün görevler 32-80 komutta bitti. Form ajanı hiçbir `references/` dosyasını açmadı; prompt'a yanıt verme, tarih seçiciler ve react-select açılır listelerinin yolunu deneyerek buldu. Bunun üzerine skill'deki görev listesi konu adları yerine durumlarla ("tarih seçicili, açılır listeli bir form…") yeniden yazıldı.

Yedinci turda dört ajana yalnızca görev ve "kullanıcının Safari'sini kullan" denildi; skill'in yolu, adı ya da references'tan söz edilmedi; siteler de daha önce kullanılmamış sitelerdi: alışılmadık girdiler (Selenium'un renk, aralık, datalist ve tarih alanlı formu; çerçeve içindeki jQuery UI tarih seçicisi; tuş basma, kaydırıcı, hover, sürükle-bırak), dinamik sayfalar (geç gelen içerik, sonsuz kaydırma, shadow DOM, sıralanabilir tablo, scrapethissite'ta sayfalı tarama ve AJAX taklidi), girişler ve oturumlar (deneme girişi, saucedemo oturumunu gizli pencereye taşıma, httpbin ile doğrulanan çerezler, bir MDN PDF'i), paralel sekmeler ve dayanıklılık (üç sekmeli betik, quotes.toscrape taraması, 390 ve 1280 px'te Bootstrap, hepsiburada'da arama, kasıtlı hatalar). Her ajan skill'i kendisi yükledi; dördünden üçü görevine uyan reference'ı okudu, dördüncüsü `brave help` ile yetindi. Gizli pencereye taşınan giriş dışında bütün görevler yaklaşık 60-80 komutta bitti.

Bu turlardan sonra düzeltilenler:
- Blok gövdeli arrow fonksiyonlu `js` (`map(r => { …; return x })`) `undefined` döndürüyordu: koddaki herhangi bir `return`, kodu işlev gövdesi saydırıyordu.
- Onay kutusu ya da radyo olmayan bir öğede `check` ve seçili bir radyoda `uncheck` "not changed" deyip 0 ile çıkıyordu; ikisi de artık nedenini yazıp 1 ile çıkar.
- Ulaşılamayan bir adreste `open` 0 ile çıkıp sekme kimliği veriyordu; artık 1 ile çıkar ve sekmeyi kapatır.
- `crawl`, aynı satırlara geri götüren bir "Next" bağlantısını (scrapethissite'ın ilk sayfası) sayfa sayıyordu; bu tür sayfalar artık atlanır.
- Gizli pencerede `cookies` ve `state load` normal pencerenin çerezlerine yazıyordu, bu yüzden taşınan giriş tutmuyordu; eklenti artık gizli sekmenin çerez deposunu kullanır.
- `drag --to` ref'in yanında CSS seçici de alır; "eşleşme yok" iletilerinde regex desenleri yazıldığı gibi görünür; skill `go reload` der (bir ajan `reload` denemişti).

Sekizinci tur (Kasım 2026), Apple Events altyapısının kaldırılmasının ve `route`'un yeniden yazılmasının ardından yapıldı. Her adım önce Safari 27.2'de `route.html`, `fixture.html`, example.com ve httpbin.org üzerinde elle denendi; CLAUDE.md'deki ağ kuralı tuhaflıkları böyle bulundu. Ardından Claude Haiku ajanları tek daemon üzerinde paralel çalıştı: bütün günlük komutların gerileme sınaması (hepsi geçti), `route` için iki tur özellik sınaması ve iki tur saldırgan sınama. İlk saldırgan tur, Safari'nin ağ kurallarını her sekmeye uyguladığını gösterdi; sekme başına route ile `--global` ayrımı bundan doğdu.

Bu turlardan sonra düzeltilenler:
- Düz taklitler https sayfalarında çalışmıyordu (karışık içerik); artık taklit sunucusuna gizli bir işarete bağlı bir ağ kuralı yönlendirmesiyle ulaşıyorlar.
- Boş desen her isteğe uyuyordu, satır sonu içeren bir başlık değeri iki başlık oluyordu; ikisi de, her şeye uyan bir `--global` desen de reddedilir.
- Başka bir porta geçişte ya da betikle yapılan gezinmede kurallar yeniden uygulanmıyordu; `#parça` içeren adresler ve kuraldan önce yüklenen iframe'ler kaçıyordu; yeniden kullanılan bir XHR başarısız diye kaydediliyordu.
- Kapanan bir daemon'un genel kuralları 5 sn sonra kaldırılır; böylece ölü bir taklit sunucusu kullanıcının sekmelerini bozamaz.

Dokuzuncu tur (Kasım 2026) brave'i dört görevde playwright-cli ile karşılaştırdı; her araç ve görev için bir Claude Haiku ajanı çalıştı. İkisi de her soruyu doğru yanıtladı; brave TodoMVC'de (`type` bir öğe istiyordu) ve books.toscrape'te (`table` kart ızgarasını görmüyordu) daha çok komut harcadı. Bunun sonucunda `type` odaktaki alana yazar oldu, `fill` ve `type`'a `--submit` eklendi, `table` tekrar eden kartları kendisi bulur (sabitlemek için seçiciyi de verir) ve hücrelerden buton yazılarını atar. İki kez yeniden koşulduğunda TodoMVC 16 yerine 10–13, books.toscrape 10 yerine 5–9 komut sürdü.

Onuncu tur (Kasım 2026) görev turu değil, kodun baştan sona gözden geçirilmesiydi. Bu turda gerçek Safari'yi yerel test sayfalarıyla süren canlı bir regresyon betiği (134 kontrol: okuma, işlem, iletişim kutuları ve çerçeveler, `wait`, `js`, loglar, depolama, çerezler, `state`, `route` ve yaşam döngüsü, `challenge.html` ile `captcha.html`) ve saf fonksiyonlar için `brave --selftest` eklendi. İlk koşular üç gerçek hata buldu ve düzeltildi: üst sayfada verilen bir iletişim kutusu yanıtı alt çerçevelerde kurulu kalıyor, sonraki bir çerçeve `confirm`'ü kabul ediyordu; `fill`'den hemen sonraki `click` zamanlayıcının değişikliğini beklemeden dönüyordu; `js` bayat bir route kopyasını yerinde bırakıyordu. Aynı turda düz route'lara etiket ve 37 dakikalık kira eklendi (hiçbir daemon'un yenilemediği kopya istekleri değiştirmeyi bırakır) ve eklenti yeniden bağlandığında sekme kimlikleri sayfadaki handle ile korunur oldu.

On birinci tur (Kasım 2026) iki oturumdan çıktı. Kabuk komutlarını bir JavaScript REPL'inden çalıştıran bir ortamdaki ajanlar (stderr stdout'a karışıyor, sıfır olmayan çıkış kodu hata olarak fırlatılıyor, her çağrı yeni bir kabuk) notları verinin ortasında buldu ve hata türünü metinden çıkarmak zorunda kaldı; sıralı ve işaretli notlar, her komutta `--json` ve `references/scripting.md` bundan doğdu. cimri.com'da bir Cloudflare engel sayfası geçecek bir doğrulama sanıldı: brave 20 sn bekleyip kullanıcıdan çözmesini istedi, bir tıklamadan sonra ise hiçbir sorun bildirmedi. Engel sayfaları artık hemen hata verir ve siteyi bekletir, kuralı olmayan sitelere 2-4 sn aralık uygulanır ve `go`, `cimri.com/arama?q=a:b` gibi bir adrese `https://` ekler. Bunları `make test` ve yeni `make test-live` kontrolleri (`Tests/blocked.html`, karışık çıktı, `--json`) kapsıyor; o zamandan beri gerçek sitelerde ajan turu yapılmadı.

## Sınırlar

- Script ile kurulan kapalı shadow root'lar okunur (sayfa onları yine kapalı görür); HTML'de bildirilenler (`shadowrootmode="closed"`) okunmaz. En çok 8 iframe okunur.
- Güvenilir girdi yokken bazı siteler brave'in sayfa içi olaylarını yok sayar; `hover` yalnızca okunabilen CSS `:hover` kurallarını taklit eder. `brave relaunch` çalıştır ya da orada `--os` kullan.
- `--os` tuşları klavye düzenini izler (karakter tuşları etkin düzende bulunur), böylece `cmd+i` Türkçe Q'da da AZERTY'de de doğru tuşa gider; `key A` büyük A yazar.
- Katı CSP'li sitelerde (GitHub, Gmail) `js` eklentinin kendi betik dünyasında çalışır: DOM'u görür, sayfanın JavaScript değişkenlerini görmez.
- `--os` tıklamaları tarayıcı arayüzünün tamamının sayfanın üstünde olduğunu varsayar. Sayfanın altında bir araç çubuğu ya da panel varsa tıklama hedefi kaçırabilir.
- Brave'in penceresi ya da sekme önden çekilirse `--os` durur; yakalama sırasında sekme değişirse ekran görüntüsü atılır.
- Sayfa içi tıklamayla çağrılan `window.open` Brave'in popup engelleyicisine takılır; sonuç bunu söyler. `click --popups` adresi arka planda bir agent sekmesinde açar, ama `window.opener` olmadan. `target=_blank` linklerini brave kendisi arka planda açar.
- Agent sekmelerinde console yakalama her sayfa commit edilince başlar; hızlı bir sayfanın inline çıktısı bundan önce kalabilir.
- brave'in henüz girmediği bir sitenin ilk yüklenişinde açılan iletişim kutuları Brave'in kendisinindir ve çağrıları 20 sn bekletir. `dialog` bunları Erişilebilirlik üzerinden yanıtlar, ama yalnızca o sekmede bir çağrı zaman aşımına uğradıktan sonra; bu yüzden görünen sekmedeki bir kutu önce bir kez 20 sn bekletebilir. Bu yol Brave'de sınanmadı.
- Özel bir prompt yanıtı yalnızca aynı kökenli çerçevelere ulaşır; diğerleri için çerçeve ref'i kullan.
- XHR route'ları istek başlığı silmez ve yanıt başlıklarını değiştirmez.
- Bir profil tek daemon kullanır. Paralel çalışan her ajana farklı bir `BRAVE_OWNER` ver. Aynı ajanın birden fazla sekmesi varsa kimliklerini kullan.
- Düz `route` yalnızca sekmenin kendi fetch/XHR isteklerini sayfanın içinde yakalar (Worker, `sendBeacon` ve `EventSource` kapsanmaz). Brave, bu Mac'ten sunulmayan bir sayfanın `http://127.0.0.1`'den yükleme yapmasına izin vermez; bu yüzden taklit yanıtını eklenti alır ve sayfaya verir (fetch ve eşzamansız XHR; eşzamanlı XHR bunun yerine taklit sunucusuna yönlendirilir, bu da yalnızca bu Mac'ten sunulan sayfalarda çalışır). Betikler, stiller, görseller, çerçeveler ve sayfalar `--global` ister; o da `unroute`'a, yönlendiren sekme kapanana ya da daemon durana kadar kullanıcınınkiler dahil bütün sekmelerde geçerlidir. Gecikmesi ve ek başlığı olmayan, 64 KB'a kadar düz bir 200 olan `--global` taklidi kurala `data:` adresi olarak konur ve her yerde çalışır; diğer `--global` taklitleri `127.0.0.1`'den yanıtlanır ve yalnızca bu Mac'ten sunulan sayfalarda çalışır (sonuç bunu söyler). Düz route'lar da daemon ile biter (`brave stop`, yeni derleme için yeniden başlatma, 30 dakika komutsuz kalma): daemon çıkarken onları temizler, ondan haber alamayan sayfa en geç 37 dakikada bırakır ve sekmeye yapılan bir sonraki brave çağrısı artık arkasında durulmayanları hemen kaldırır. `--global` ile bir `--block`, çakışan bir taklidi yener; `--doc` sayfası taklidin origin'ini taşır, sitenin çerezleri olmadan. Worker'lar, service worker'lar ve WebSocket iletileri taklit edilmez.
- `logs`, metin ve JSON yanıt gövdelerinin ilk 4000 karakterini tutar; akış yanıtlarında (`text/event-stream`, NDJSON) hiçbiri tutulmaz. Konsol nesneleri tam JSON olarak değil, kısa bir önizleme olarak gösterilir (3 düzey, 10 anahtar ya da öğe). Ajan sekmelerinde konsol kaydı sayfa yüklenmeye başladığında devreye girer. İlk betiklerin iletileri kaçabilir. Diğer sekmelerde kayıt ilk kullanımla başlar. Dokunulan sekme kancayı aynı sitedeki yüklemelerde de korur ve orada DevTools konsol satırlarını `main.js`'e bağlar.
- `record` tek sekmede tek siteyi kapsar; zengin metin editörlerini ve parola değerlerini kaydetmez.
- `shot --full` sayfanın kendisini kaydırır; içteki bir kutuyu kaydıran sayfalarda yalnızca ilk ekran çıkar.
- `pdf`, sayfanın anlık kopyasını JavaScript kapalıyken yeniden dizer: kullanıcının girişini isteyen görseller, yüklemeden sonra betiklerin çizdiği içerik ve başka kaynaklı canvas'lar eksik çıkabilir.
- Gizli pencereler eklentinin Details sayfasında Allow in Private ister; yoksa `open --private` hata verir ve gizli sekmeler listelenmez. Tor pencereleri sınanmadı.
- `brave://` sayfaları ve Web Store okunamaz, betik de çalıştırılamaz; `tabs` onları listeler.
- Bot doğrulamaları ve engel sayfaları başlık ve işaretlemeleriyle tanınır; başkaları fark edilmeden geçer. Hız sınırı ve engel sayfasından sonraki bekletme `go`, `open` ve `crawl` için geçerlidir, sayfa yükleyen tıklamalar için değil; bekletme yalnızca daemon çalıştığı sürece sürer. brave engelleri aşmaz; bir site tarayıcıyı engellediğinde ne yapılacağına kullanıcı karar verir.
- `main.js` (konsol ve ağ kancaları, iletişim kutusu yerine geçenler, kaydedici, route kopyaları, attachShadow sarmalaması ve medya emülasyonu desteği) ve `relay.js` (taklit yanıtını taşır) yalnızca brave'in çalıştığı sayfalarda değil, gezdiğin her sayfada çalışır. Tuttukları sınırlıdır (önizlemeler, 4000 karakterlik gövdeler); iletişim kutuları ve route'lar yalnızca brave'in dokunduğu sekmelerde etkilidir.
- Düz bir route'un sayfadaki kopyası, çöken ya da öldürülen bir daemon'dan sonra da yaşar: kirası bitene (en çok 37 dk) ya da sekmeye bir sonraki brave çağrısına kadar, bir taklide uyan fetch/XHR istekleri başarısız olur, çünkü taklit için yanıt veren kalmamıştır.
- Brave, görünmeyen bir sekmenin zamanlayıcılarını en çok saniyede bir çalıştırır, `requestAnimationFrame`'i hiç çalıştırmaz; ajan sekmeleri çoğunlukla böyledir. brave'in çalıştığı sayfalarda bu zamanlayıcıları eklenti tutar (ölçüm: on tane 50 ms'lik zamanlayıcı yaklaşık 1 sn; Brave tek başına 10 sn) ve her 50 ms'de bir animasyon karesi verir. brave sayfaya ilk dokunmadan önce kurulan zamanlayıcılar yavaş kalır, CSS geçişleri ilerlemez, ekranda görünenleri izleyen gözlemciler tetiklenmez. Önemliyse sekmeyi `show` ile göster.
- Brave pencereleri en az 500 px genişliğindedir. Daha dar bir `resize`, sekmeyi sekme şeridi olmayan bir açılır pencereye taşır; gizli sekmeler oraya taşınamaz.
- "İndirmeden önce her dosyanın nereye kaydedileceğini sor" açıkken (Brave'in varsayılanı) indirme kullanıcının kaydetme penceresini bekler; sonuç bunu söyler. İndirmelerin kendiliğinden kaydedilmesi için `brave://settings/downloads` sayfasından kapat. `downloads` Brave'in kendi listesini eklenti üzerinden okur, yani eklentinin bağlı olması gerekir.
- Güvenilir girdi sayfaya ve doğrudan içindeki çerçevelere ulaşır, çerçeve içindeki çerçevelere ulaşmaz. Başka bir öğenin örttüğü hedefler, onay kutuları, seçim listeleri ve seçiciler sayfa içi olay alır (`--cdp` ile: hata); `--cdp` verilmedikçe `scroll` ve `drag` de öyle. Dosya ya da renk girdisine tıklama reddedilir, çünkü gerçek tıklama sistem paneli açar. Yeni sekme bağlantısını brave kendisi, arka planda açar; güvenilir tıklamadan sonra pencere açan bir sayfa betiği Brave'i yaklaşık yarım saniye öne getirir, sonra içinde olduğun uygulama geri gelir. `--background` ile, açılır pencere ya da yeni pencere isteyen tıklama eskisi gibi reddedilir ve ileti `--background` olmadan yinelemeyi söyler.
- Brave Shields: parmak izi koruması sayfanın bildirdiği değerleri (`outerWidth`, `outerHeight`, ekran konumu, canvas) rastgeleleştirir; brave'in çalıştırdığı betikler için de. De-AMP, debouncing ve izleme parametrelerinin silinmesi, yüklemenin vardığı adresi istenenden farklı yapabilir.
- `text` kipi bağlantı metinlerini ve veri tablosu hücrelerini kırpar (200 karakter, 60 satır); karmaşık tablolarda düzen bozulabilir. Sayfa düzeni için kullanılan tablolar metin olarak okunur.
- Hata ayıklayıcı girdi, ekran görüntüsü, erişilebilirlik ağacı ve performans sayaçlarını destekler. Tüm ağ yanıtlarının gövdelerini kaydetmez.

## Geliştirme

```bash
make test                                                   # derleme, sayfa betiği sözdizimi, selftest, CLI ve daemon testi
make test-live                                              # gerçek Brave'de canlı sınamalar (eklenti açık; kendi arka plan sekmeleri)
LIVE_INTRUSIVE=1 make test-live                             # ayrıca shot, video, --os girdisi ve kaydetme paneli; Brave'i öne getirir
(cd Tests && python3 -m http.server 8765 --bind 127.0.0.1)  # test sayfalarını sun
```

`make test` Brave gerektirmez. `make test-live` gerçek Brave'i test sayfalarıyla sürer, eklenti bağlı değilse 77 ile çıkar ve Brave her dosyanın nereye kaydedileceğini sorduğu sürece indirme denetimlerini atlar. `brave --selftest` yalnızca saf işlev sınamalarını çalıştırır.

Elle sınama için `http://127.0.0.1:8765/fixture.html`'i `brave open` ile aç (form, iletişim kutuları, gecikmeli öğe, tablo, fetch, iframe). `route.html` (fetch/XHR/Worker butonları; `route` taklit edene kadar eksik olan bir betik, stil dosyası ve görsel) ile `drop.html` (bir bırakma alanı) `route` ve `drop` içindir.

## Lisans

[MIT](LICENSE)
