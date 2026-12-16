# safari-cli geliştirme planı (2026-11-02)

Kaynak: sahibinden.com'da Togg T10F ilanlarını yavaş tarama oturumu. 3 sayfa, 113 ilan.
Engele takılmadık ama dört sorun çıktı. Bu plan onları sırayla çözer.

| # | Sorun | Ne oldu | Öncelik |
|---|---|---|---|
| 1 | `js` çıktısı sessizce kesildi | 4000 karakter sınırı. `… N more chars` notu stdout'a, verinin içine yazıldı. Çıkış kodu 0 döndü, dosyaya yarım veri gitti. Fark edilince 3 sayfa yeniden çekildi. | Yüksek |
| 2 | Bot doğrulama sayfası "yüklendi" sayıldı | `open` şunu döndürdü: `Bir dakika lütfen... (HTTP 403)`. Sayfa birkaç saniye sonra kendi geçti. Ajan bunu ancak tekrar okuyunca anladı. | Yüksek |
| 3 | Yavaş tarama elle yapıldı | Kabuk betiğinde `sleep $((8 + RANDOM % 6))` kullanıldı. Site başına hız sınırı yok. Birden çok ajan aynı siteye aynı anda gidebilir. | Orta |
| 4 | Tablo çıkarmak için JS yazmak gerekti | `text` tabloyu markdown'a çeviriyor ama satırları, linkleri ve `data-id` alanlarını TSV/JSON olarak vermiyor. | Orta |
| 5 | Çok sayfalı listeyi tek komutla çekmek | 3 ve 4 birleşince tek komut olur. | Düşük (isteğe bağlı) |

Kısıtlar (CLAUDE.md'den):
- `SKILL.md` şu an **12488 / 12500** karakter. Skill'e eklenen her satır için başka bir yerden kısaltma gerekir.
- Daemon istekleri main queue'da sırayla işler. **Daemon içinde uzun süre `sleep` yapılamaz**, yoksa diğer ajanlar bekler.
- Bağımlılık yok, Command Line Tools ile derlenmeli. Hata mesajları stderr'e, sonuç stdout'a.
- `CLI.verbs` yardım metni, `SKILL.md`, `README.md` ve `README.tr.md` birlikte güncellenir.

---

## Faz 1: Kesilen çıktı (madde 1)

**Hedef:** Kesilme notu hiçbir zaman verinin içine karışmasın. Tam veriyi almanın açık bir yolu olsun.

1. **Notu ayrı alana taşı.** `Tools.js` (`Tools.swift:1150`) ve `text`/`read`/`links` (`PageAgent.swift:324`) notu metne eklemesin. Yanıt şu alanı taşısın: `more: {chars: N, offset: K}`.
   - Daemon cevabında `text` yanına `more` alanı eklenir (`Daemon.swift` → `Client.show`).
   - `Client.show` veriyi stdout'a, notu **stderr'e** yazsın: `… N more chars; --offset K` (js için: `--max N` veya `-o FILE`).
   - Çıkış kodu 0 kalsın: kesilmiş bir okuma hata değil, `&&` zincirleri bozulmamalı.
   - Ajan stderr'i de görür, yani uyarı kaybolmaz. Dosyaya giden veri ise temiz kalır.
2. **`-o FILE` ekle** (`js`, `text`, `read`, `links`; ileride `table`).
   - Sınır uygulanmaz, client tam sonucu dosyaya yazar ve yalnızca şunu basar: `wrote 18234 chars → FILE`.
   - `-o` zaten `shot` için var, CLI ayrıştırmasını genişlet.
   - Daemon'dan client'a gidecek veri büyüyebilir: tek JSON satırı sorun değil, ama `readLine`'ın üst sınırını kontrol et.
3. **`--max 0` = sınırsız.**
4. **Yardım metni varsayılanları göstersin:** `js CODE|- [--max N (4000; 0 = all)] [-o FILE]`, `text` için 6000.
5. **Test:** `smoke.sh` içinde `--parse` ile `-o` ve `--max 0` eşlemeleri. Elle test: `Tests/fixture.html` üzerinde 10 bin karakter döndüren bir `js` çalıştır. `> f` ile stdout temiz kalmalı, not stderr'e düşmeli.

## Faz 2: Bot doğrulama sayfaları (madde 2)

**Hedef:** `open`/`go` doğrulama sayfasını tanısın, kendi geçerse beklesin, geçmezse açıkça söylesin.

1. **Tanıma:** `waitLoad` (`Tools.swift:651`) bittikten sonra `stateJS`'e küçük bir imza kontrolü ekle. Dönüş değerleri: `cf` / `px` / `captcha` / `""`.
   - Başlık: `Just a moment`, `Bir dakika lütfen`, `Attention Required`, `Checking your browser`, `Access denied`.
   - DOM: `#challenge-form`, `#cf-challenge-running`, `script[src*="/cdn-cgi/challenge-platform"]`, `#px-captcha`, `iframe[src*="hcaptcha"]`, `iframe[src*="recaptcha"]`, `iframe[src*="turnstile"]`.
   - Yanlış pozitifi azaltmak için koşul: imza **ve** (HTTP 403/429/503 **veya** sayfada 3'ten az kontrol).
2. **Otomatik geçişi bekle:**
   - Doğrulama sayfası tespit edilirse `waitLoad` en fazla 20 sn daha bekler. Bu sürede URL/başlık değişmeli ya da imza kaybolmalı.
   - Sayfa kendi kendini yeniden yükler, bunu `marked: true` ile yeni bir yükleme olarak yakalarız.
   - Bekleme daemon'u meşgul eder ama zaten `go` 15 sn bekliyor; aynı model.
   - Geçerse sonuç normal olur ve sonuna ` (passed a bot check)` eklenir.
3. **Geçmezse** (etkileşimli CAPTCHA):
   - `ToolError` dön (çıkış 1, `&&` zinciri durur): `bot check on <host> (captcha); run 'safari T show' and ask the user to solve it, then 'safari T wait --gone --sel …'`.
   - Sekme açık kalır. Bu davranış [[captcha-handoff]] kuralıyla aynıdır.
4. **HTTP durum kodu:** Doğrulama geçildiğinde 403 notu düşsün, son belgenin kodu raporlansın.
5. **Test:** `Tests/challenge.html`. Başlığı "Just a moment...", 3 sn sonra `location.replace('fixture.html')` yapar; `go` sonucu `(passed a bot check)` içermeli. `Tests/captcha.html` hiç geçmez; `go` çıkış 1 vermeli.

## Faz 3: Site başına hız sınırı (madde 3)

**Hedef:** Yavaş tarama komut satırında tek ayar olsun. Birden çok ajan aynı siteye giderken de sınır korunsun. Daemon hiçbir zaman uyumasın.

1. **Rezervasyon modeli:**
   - Client bir `go`/`open`/`reload` göndermeden önce daemon'a `reserve host` sorar.
   - Daemon host'un "bir sonraki serbest anı"nı hesaplar: `son + min + rastgele(0…jitter)`. Bu anı rezerve eder ve kalan süreyi döner.
   - **Client uyur**, sonra asıl isteği gönderir. Daemon main queue'su boş kalır. Aynı host'a giden iki ajan otomatik sıraya girer.
2. **Ayar:**
   - Kalıcı: `safari rate sahibinden.com 8-14` (saniye aralığı). `safari rate` listeler, `safari rate HOST off` kaldırır. Saklama yeri: `~/.config/safari-cli/rate.json`.
   - Tek seferlik: `safari T go URL --delay 8-14`.
   - Alt alan adları ana alanı devralır (`www.sahibinden.com` → `sahibinden.com`).
3. **Otomatik geri çekilme:**
   - Bir host 429/503 döndürürse ya da Faz 2 doğrulama sayfası görürse, o host'un aralığı oturum boyunca 2 katına çıkar (üst sınır 60 sn).
   - Sonuçta not: ` (rate: sahibinden.com now 16-28 s)`.
4. **Sonuç satırı:** Bekleme yapıldıysa ` (waited 9.4 s: rate limit)` eklenir. Ajan neden yavaş olduğunu görür.
5. **Bash zaman aşımı:** Tek komutta bekleme 30 sn'yi geçerse client bunu söyler ve beklemeye devam eder. Skill notu: uzun taramaları arka planda çalıştır.
6. **Test:** `smoke.sh`, ayrı daemon (`SAFARI_CLI_HOME`) ile Safari'siz çalışır. Gizli bir `--reserve host` çağrısı iki kez yapılır; ikincisi ≥ min gecikme döndürmeli. `rate` ekleme, listeleme ve silme de test edilir.

## Faz 4: `table` komutu (madde 4)

**Hedef:** Liste ve tablo sayfalarını tek komutla TSV/JSON'a çevirmek.

```
safari [T] table [--sel CSS | --ref R] [--rows CSS] [--json] [--max N] [--offset K] [-o FILE]
```

1. **Tablo seçimi:**
   - Varsayılan: sayfadaki en çok görünür satırı olan `<table>`.
   - `--sel` / `--ref` ile belirli bir tablo seçilir.
   - `--rows CSS` tablo olmayan listeler içindir (kart grid'leri). Her eşleşen eleman bir satırdır, doğrudan çocukları hücrelerdir.
2. **Satırlar:**
   - `td`/`th` metni boşlukları sadeleştirilmiş olarak alınır.
   - Başlık satırı `thead` ya da ilk `th` satırından gelir.
   - Gizli satırlar (reklam/doping şablonları, `display:none`) atlanır.
3. **Ek sütunlar** (sona eklenir):
   - `link`: satırdaki ilk anlamlı `<a>`, mutlak URL.
   - `id`: satırın `data-id`'si ya da ilk `data-*-id` alanı.
4. **Biçim:**
   - TSV: başlık satırı + satırlar. Hücre içindeki tab ve satır sonu boşluğa çevrilir.
   - `--json`: nesne dizisi.
   - Sınır ve not davranışı Faz 1'deki gibi.
5. **Yerleşim:**
   - Page agent'a `tbl(root, rowsSel)` eklenir (`PageAgent.swift`).
   - `Tools`'ta `read`'e benzer yeni bir mod tanımlanır, frame desteği `inFrame` ile gelir.
   - CLI'de yeni fiil olur. Sahibinden testinde `--parse` ve fixture tablosu kullanılır (`Tests/fixture.html` içinde tablo var).
6. **Skill:** Bu fiil özel JS ihtiyacını kaldırır. "Reading" tablosuna bir satır eklenir, karşılığında başka satırlar kısaltılır (12500 sınırı).

## Faz 5 (isteğe bağlı): `crawl`

```
safari T crawl --next "Sonraki" [--pages N] [table seçenekleri] [-o FILE]
```

- Döngü **client'ta** çalışır: `table` → `links -q NEXT` → `go`.
- Her `go` Faz 3 rezervasyonundan geçer. Bot doğrulamasında Faz 2 davranışıyla durur.
- Başlık bir kez yazılır, `id` sütununa göre tekrar edenler atılır.
- İlerleme stderr'e yazılır: `page 2/3 · 50 rows`.
- Sınırlar: `--pages` varsayılanı 5. Bash'in 2 dk limiti için skill'de arka planda çalıştırma önerisi.

## Faz 6 (küçük)

- `wait --load`: bir sonraki yüklemenin bitmesini bekler. Metin tahmini gerekmez.
- `wait TEXT` "already present" dediğinde, metnin hangi bölgede bulunduğunu kısa bir notla göstermek.

---

## Sıra ve tahmini iş

| Faz | Dosyalar | Boyut |
|---|---|---|
| 1 | `Tools.swift`, `PageAgent.swift`, `Client.swift`, `Daemon.swift`, `CLI.swift` | Küçük |
| 2 | `Tools.swift` (`waitLoad`, `navigate`), `Tests/challenge.html`, `Tests/captcha.html` | Küçük-orta |
| 3 | `Client.swift`, `Daemon.swift`, `Tools.swift`, `CLI.swift`, `smoke.sh` | Orta |
| 4 | `PageAgent.swift`, `Tools.swift`, `CLI.swift` | Orta |
| 5 | `Client.swift`, `CLI.swift` | Küçük (3 ve 4'e dayanır) |

Her fazın sonunda:
- `make test` çalıştırılır.
- Page agent değiştiyse JS sözdizimi kontrol edilir (CLAUDE.md'deki `awk … | node --check`; yol `Sources/safari/PageAgent.swift`).
- `SKILL.md`, `CLI.verbs`, `README.md` ve `README.tr.md` güncellenir.
- Gerçek bir sitede kısa bir deneme yapılır.
- Ayrı bir commit atılır.

## Kabul testi

Aşağıdaki iki komut ilk oturumdaki işi tek seferde, özel JS yazmadan, yarım veri ve engel olmadan tamamlamalı:

```bash
safari rate sahibinden.com 8-14
T=$(safari open "https://www.sahibinden.com/togg-t10f?pagingSize=50" --id-only)
safari $T crawl --next "Sonraki" --pages 3 -o ilanlar.tsv && safari $T close
```
