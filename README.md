# Wonna Home

Wonna Home, yerel Wi-Fi ağındaki akıllı ampulleri bulup kontrol eden native bir SwiftUI uygulamasıdır — bulut yok, hesap yok, internet gerekmiyor. Şu anda **Wiz** ve **Yeelight** ampullerini aynı arayüzden birlikte destekliyor. **macOS** (`forMac/`) ve **iOS** (`forIphone/`) için ayrı ama aynı özelliklere sahip iki uygulama olarak geliştiriliyor; protokol katmanları (Yeelight, Xiaomi/Mijia, Keychain) iki platform arasında birebir aynı kod, sadece platforma özgü kısımlar (Wiz protokolü, arayüz) ayrı.

Uygulama, sadece Wiz ampulleri destekleyen bir başlangıç noktasından ([AdityaBhadang/WizRemoteApp](https://github.com/AdityaBhadang/WizRemoteApp)'tan esinlenerek/temel alınarak) yola çıktı ve genel bir yerel akıllı aydınlatma kontrolcüsüne dönüştü.

## Özellikler

- Ağdaki her Wiz ve Yeelight ampulünü otomatik buluyor — elle IP girmeye gerek yok.
- Ampul başına kontrol: aç/kapat, RGB renk (renk çarkı veya elle hex kod girişi), parlaklık (0–100%).
- Her ampule özel isim verilebiliyor, yeniden başlatmalarda kalıcı.
- Tüm ağ için tek tuşla "Tümünü Aç" / "Tümünü Kapat".
- **Hızlı Eylemler**: her ampul için ayrı ayrı aç/kapat + renk durumu belirleyip isimlendirilmiş bir kısayol olarak kaydetme (tek eylemde Wiz ve Yeelight ampullerini karıştırabilirsin), sonra tek tıkla çalıştırma. Sonradan düzenlenebilir ve silinebilir.
- Bulunan ampulleri açılışlar arasında hatırlıyor (normal açılışta taramayı atlıyor; yenile butonu yeni/taşınmış ampuller için tam taramayı zorluyor).
- **Manuel IP ile ekleme** (şu an sadece iOS): otomatik tarama bir ampulü bulamazsa (bazı ağlarda SSDP multicast düşebiliyor, ya da Wiz ampulü taranan subnet dışında olabilir), "Ampuller" başlığındaki **+** ile IP'yi elle girip doğrudan bağlanabiliyorsun — ekleme sırasında uygulama gerçekten cevap alıp almadığını test edip ona göre ekliyor/reddediyor.
- Her şey yerel ağ üzerinden çalışıyor — uygulama hiçbir bulut servisiyle konuşmuyor.

## Proje yapısı

```
forMac/                   macOS uygulaması (Wonna Home)
  WonnaHome/
    WonnaHomeApp.swift    Uygulama giriş noktası, pencere kurulumu
    ContentView.swift     Tüm SwiftUI görünümleri (ampul listesi, süpürge sekmesi,
                           renk/parlaklık kontrolleri, Hızlı Eylemler arayüzü)
    BulbService.swift     Ampul modeli, kalıcılık (UserDefaults), tarama orkestrasyonu
                           ve Wiz protokolü uygulaması
    YeelightService.swift Yeelight LAN Control protokolünün native soket uygulaması
                           (keşif + cihaz komutları)
    MiioService.swift     Xiaomi/Mijia miIO protokolünün native soket uygulaması
                           (AES-128-CBC şifreli komutlar — bkz. VACUUM_SETUP.md)
    VacuumService.swift   Süpürge modeli, kalıcılık, temizlik kontrolleri
    KeychainService.swift Süpürge token'ının Keychain'de saklanması
    DriveSyncService.swift Google Drive üzerinden opsiyonel ayar senkronu — model
                            + indirme (bkz. "Cihazlar Arası Senkron" bölümü)
    MusicSyncService.swift ScreenCaptureKit ile sistem sesi yakalama + bas/vuruş
                            analizine göre Wiz ampullerini süren müzik senkronu
                            (bkz. "Müzik Senkronu" bölümü) — sadece macOS
  build/                  Derlenmiş .app çıktısı

forIphone/                iOS uygulaması (Wonna Home)
  project.yml             XcodeGen proje tanımı (bundle id, Info.plist ayarları,
                           signing) — WonnaHome.xcodeproj buradan üretiliyor
  WonnaHome.xcodeproj/    `xcodegen generate` ile project.yml'den üretilen gerçek
                           Xcode projesi (elle düzenlenmiyor; WonnaHome/ altına
                           dosya eklenince ya da project.yml değişince yeniden
                           üretilir — bkz. "Çalıştırma (iOS)")
  Generated-Info.plist    xcodegen'in project.yml'den ürettiği Info.plist
  WonnaHome/
    WonnaHomeApp.swift    Uygulama giriş noktası (sade — pencere yönetimi yok, tam ekran çalışıyor)
    ContentView.swift     forMac ile aynı SwiftUI arayüzü, UIKit'e uyarlanmış
                           (NSColor yerine UIColor, sabit sheet genişlikleri yerine
                           presentationDetents, AVAudioSession kurulumu) + BulbAddForm
                           (manuel IP ile ampul ekleme arayüzü, sadece iOS'ta var)
    BulbService.swift     forMac ile aynı model/kalıcılık — Wiz komutları artık
                           WizService üzerinden native soketle gönderiliyor (nc yok)
                           + addManualBulb() (elle girilen IP'yi test edip ekleme)
    WizService.swift      Wiz protokolünün native UDP soket uygulaması (forMac'te
                           bu iş `nc` shell komutuyla yapılıyor — Process/NSTask
                           iOS'ta yok, o yüzden burada raw socket'e taşındı) +
                           cihazın kendi Wi-Fi IP'sinden dinamik subnet tespiti
    YeelightService.swift forMac'tekiyle birebir aynı (zaten platform bağımsız)
    MiioService.swift     forMac'tekiyle birebir aynı (zaten platform bağımsız)
    VacuumService.swift   forMac'tekiyle birebir aynı
    KeychainService.swift forMac'tekiyle birebir aynı
    DriveSyncService.swift forMac'tekiyle birebir aynı (platform bağımsız)

tools/
  xiaomi-cloud-tokens-extractor/  Süpürge token'ı çıkarmak için kullanılan
                                   üçüncü parti aracın gömülü (vendored) kopyası
                                   — bkz. VACUUM_SETUP.md
```

## Her protokol nasıl çalışıyor

### Wiz

Wiz ampulleri **UDP 38899 portu** üzerinden basit bir JSON-RPC benzeri protokol konuşuyor. Wiz için standart bir keşif mekanizması olmadığından, uygulama **`/24` subnet'ini baştan sona deniyor** (`192.168.1.2`–`192.168.1.254`, `OperationQueue` ile en fazla 32 eşzamanlı deneme sınırlı olacak şekilde) — her adrese bir `getProp` isteği gönderip hangilerinin cevap verdiğine bakıyor.

Gönderilen örnek komutlar (`nc -u` üzerinden — çünkü bu, Yeelight için eklenen native soket katmanından önce yazıldı):

```json
{"id":1,"method":"getProp","params":["power"]}                                          // keşif denemesi
{"id":1,"method":"setPilot","params":{"sceneId":11,"dimming":100}}                      // açma (sıcak beyaz)
{"id":1,"method":"setPilot","params":{"r":255,"g":0,"b":0,"c":0,"w":0,"dimming":100}}   // açma + doygun renk (kırmızı)
{"id":1,"method":"setPilot","params":{"r":0,"g":0,"b":0,"c":255,"w":255,"dimming":100}} // açma + beyaza yakın renk seçimi
{"id":1,"method":"setState","params":{"state":false}}                                  // kapama
{"id":1,"method":"setPilot","params":{"dimming":50}}                                    // sadece parlaklık
```

**Renk gönderirken `c`/`w` (soğuk/sıcak beyaz kanalı) ile `r`/`g`/`b` birbirini dışlayacak şekilde gönderiliyor** (`BulbService.wizChannels()` / iOS'ta `WizService.setColor()`):

- **Doygun renkler** (kırmızı, mavi, yeşil vb.): `r/g/b` gönderiliyor, `c`/`w` açıkça `0` — aksi halde ampul önceki komuttan kalan beyaz kanal seviyesini renge karıştırmaya devam edip rengi soluklaştırıyor/kaydırıyor.
- **Beyaza yakın renkler** (kanallar arası fark ≤20 ve parlaklık ≥200, ör. renk çarkından tam beyaz seçmek): tam tersi — `r/g/b` sıfırlanıp `c`/`w` tam güce (255) çekiliyor. Sebep: Wiz ampuller RGB LED'lerini tam güçte karıştırarak "beyaz" üretmeye çalıştığında sonuç gerçek beyaz LED'ler kadar temiz çıkmıyor (genelde mavimsi/morumsu bir ton alıyor) — bu yüzden beyaz isteğini pürüzsüz karışım yerine ampulün kendi beyaz LED'lerine yönlendiriyoruz.

`dimming`-only ve `sceneId` (varsayılan açma) komutları bundan etkilenmiyor.

**Bilinen sınırlama (sadece forMac):** subnet `192.168.1.x` olarak sabitlenmiş. Router'ın farklı bir aralıkta IP dağıtması durumunda (ör. `192.168.0.x`, `10.0.0.x`) tarama hiçbir şey bulamaz. iOS tarafında (`forIphone/WonnaHome/WizService.swift`) bu sınırlama yok — telefon farklı ağlar arasında sık gezdiği için subnet, `getifaddrs` ile cihazın kendi Wi-Fi (`en0`) IP'sinden her taramada dinamik olarak okunuyor.

### Yeelight

Yeelight ampullerinin önce Yeelight/Mi Home uygulamasında **elle "LAN Kontrolü" açılması** gerekiyor (Ayarlar → Ağ → LAN Kontrolü) — varsayılan olarak kapalı, açılmadan hiçbir komuta cevap vermiyor.

Açıldıktan sonra kontrol, `YeelightService.swift` içinde ham POSIX soketleriyle uygulanan iki kanal üzerinden yürüyor (shell/`nc` kullanılmıyor — bu, yaklaşımı sağlam kılan şey: non-blocking `connect()` + `poll()` ile güvenilir bağlantı zaman aşımı, ve keşifte birden fazla cevabı güvenilir şekilde yakalama):

1. **Keşif — SSDP multicast.** `239.255.255.250:1982` adresine tek bir `M-SEARCH` UDP paketi gönderiliyor; ağdaki her Yeelight ampulü kendi IP'si ve kontrol portuyla doğrudan cevap veriyor (`Location: yeelight://ip:port` başlığından ayrıştırılıyor). Bu, Yeelight'ın kendi uygulamalarının kullandığı aynı mekanizma — Yeelight ampullerinin neredeyse anında bulunurken Wiz'in tüm subnet'i taramaya ihtiyaç duymasının sebebi de bu.
2. **Kontrol — 55443 portunda TCP JSON-RPC.** Her komut kısa ömürlü bir TCP bağlantısı açıyor, `\r\n` ile sonlanan tek bir JSON satırı gönderiyor ve bağlantıyı kapatıyor.

Örnek komutlar:

```json
{"id":1,"method":"set_power","params":["on","smooth",500]}
{"id":1,"method":"set_power","params":["off","smooth",500]}
{"id":1,"method":"set_rgb","params":[16711680,"smooth",500]}    // 0xRRGGBB'nin ondalık tam sayı hali
{"id":1,"method":"set_bright","params":[50,"smooth",500]}
```

Native soket yaklaşımı (daha önce denenen `nc` tabanlı yönteme kıyasla), çalıştığı doğrulanmış native bir macOS Yeelight kontrolcüsü olan [xs0521/EasyYeelight](https://github.com/xs0521/EasyYeelight)'ın incelenmesine dayanıyor — yukarıdaki tam protokolü/metod isimlerini doğruladı ve Yeelight ampullerini bulmanın doğru yolunun IP taraması değil, gerçek bir keşif protokolü (SSDP) olduğunu netleştirdi.

### Müzik Senkronu — Wiz, sadece macOS

Light sekmesindeki **🎵 Müzik Senkronu** kartı, Wiz ampulleri Mac'in kendi çaldığı sese (mikrofon değil, sistem çıkışı) göre renk/parlaklık olarak sürüyor — `MusicSyncService.swift`. Sistem sesini yakalamak için **ScreenCaptureKit**'in ses-özel akışı kullanılıyor (`SCStreamConfiguration.capturesAudio`), bu yüzden BlackHole/Loopback gibi sanal bir ses sürücüsü kurmaya gerek yok; ilk çalıştırmada macOS **Ekran ve Sistem Sesi Kaydı** izni ister.

Analiz bilerek **bas'a özel değil, geniş bant** — hedef, sadece müzik ritmi değil oyun sesleri de (silah sesi, patlama, ayak sesi gibi geniş spektrumlu, ani sesler) olduğundan tek bir frekans bandına odaklanmak yanlış olurdu. Parlaklık, genel ses seviyesi (RMS) üzerinde **hızlı-atak/hızlı-sönüş bir zarf takibiyle (`punchEnvelope`)** sürülüyor: herhangi bir ses aniden yükseldiğinde parlaklık anında tam güce sıçrıyor, hiçbir şey olmazsa birkaç yüz milisaniye içinde tekrar karanlığa düşüyor — sürekli/yumuşatılmış bir seviye göstergesi değil, sönen bir flaş. Bu, kısa süreli bir "sesin ne kadar yüksek olduğu" tavanına (`recentPeak`, birkaç saniyelik bir zaman sabitiyle uyarlanıyor) göre normalize ediliyor, böylece sessiz diyalog da yüksek sesli bir çatışma da kullanılabilir bir aralığa düşüyor; gerçek sessizlikte (`silenceFloor` altı) parlaklık doğrudan sıfıra sabitleniyor. Renk tonu (hue), aynı türden ani bir sıçrama (bas olsun olmasın) her yakalandığında ileri sarıyor. Wiz'e gönderim `WizService.setColorFast()` üzerinden — `ack` beklemeyen (sadece `sendto`, `recv` yok) bir varyant, çünkü diğer komutlarda kullanılan `recv`'li `send()` her karede beklemeye girip gerçek zamanlı döngüyü tıkardı. Ampul başına gönderim ~20 Hz'e (50ms) sınırlanıyor, çünkü Wiz'in gömülü çipi bunun çok üstünde bir hızda güvenilir kalmıyor.

Sadece Wiz destekleniyor — Yeelight'ın her komut için ayrı TCP bağlantısı açıp kapatması (`smooth` geçiş süresiyle birlikte) saniyede ~12 güncellemelik bu döngüye uygun değil.

### Manuel IP ile ekleme (sadece iOS)

Gerçek bir cihazda (iPhone) test ederken, SSDP multicast keşfi bazı denemelerde bulmakta gecikti/başarısız oldu (aynı bulb birkaç tarama denemesinden sonra bulundu) — telefonun Wi-Fi güç yönetimi veya ağın multicast'i işleme biçimi masaüstünden farklı davranabiliyor. Bunun için `BulbService.addManualBulb(ip:kind:name:)` eklendi: kullanıcı IP'yi elle girip **Bağlan**'a bastığında uygulama o IP'ye gerçek bir durum sorgusu gönderiyor (Wiz için `WizService.getPilot`, Yeelight için `YeelightService.getPower`) — cevap gelirse ampulü ekliyor, gelmezse "Bağlanamadı" gösteriyor. Bu, taramayı değiştirmiyor/kaldırmıyor, sadece taramanın başarısız olduğu anlar için bir kaçış yolu.

## Kalıcılık

Her şey `UserDefaults` içinde saklanıyor (harici veritabanı yok):

- Ampul ismi, son renk, son parlaklık — IP adresine göre anahtarlanmış.
- Son bilinen ampul listesi (IP + tür), böylece uygulama her seferinde yeniden taramak yerine açılışta anında yükleyebiliyor.
- Hızlı Eylemler, JSON kodlanmış `QuickAction` kayıtları olarak.

Durum, sabit bir cihaz kimliği (MAC adresi) yerine IP adresine göre anahtarlandığından, router'ın DHCP ile farklı bir IP verdiği bir ampul "yeni" olarak görünecek ve yeniden isimlendirilmesi/ayarlanması gerekecektir — bu bilinen bir basitleştirme, hata değil.

## Cihazlar Arası Senkron (opsiyonel, Google Drive)

macOS ve iOS uygulamaları tamamen ayrı `UserDefaults` depoları kullanıyor — birinde yapılan bir değişiklik diğerine otomatik yansımıyor. Bunu isteğe bağlı olarak çözmek için, kullanıcının kendi Google Drive'ındaki paylaşılan bir JSON dosyası üzerinden **tek yönlü, elle tetiklenen** bir senkron var (`DriveSyncService.swift`).

**Neden Google OAuth yok:** Drive API'sini uygulamaya gömmek (kimlik doğrulama akışı, token yenileme, redirect URI) bu özelliğin boyutuna göre aşırı büyük bir iş olurdu. Bunun yerine Drive dosyası **"Bağlantıya sahip olan herkes → Görüntüleyici"** olarak paylaşılıyor ve uygulama `https://drive.google.com/uc?export=download&id=<ID>` adresine kimlik doğrulamasız düz bir HTTP GET atarak okuyor. **Yazma otomatik değil** — "Dışa Aktar" butonu güncel JSON'u panoya kopyalıyor, kullanıcı bunu Drive dosyasına kendi yapıştırıp kaydediyor; diğer cihazda "Senkronize Et" bu güncellenmiş dosyayı indirip uyguluyor.

### Kurulum

1. Google Drive'da boş bir `.json` dosyası oluştur (içeriği önemli değil, uygulama ilk Dışa Aktar'da dolduracak).
2. Paylaş → **"Bağlantıya sahip olan herkes"** → **Görüntüleyici**.
3. Paylaşım linkini (`.../file/d/BURASI_ID/view` biçiminde) kopyala, uygulamada Light ya da Vacuum sekmesindeki "Senkronizasyon" kutusuna yapıştır — `DriveSyncService.parseFileID` linkten ID'yi kendisi ayıklıyor, ham ID de girilebilir. Bu ID her iki sekmede de aynı, tek dosya paylaşılıyor.

### Ne senkronlanıyor, ne senkronlanmıyor

Ampul ve süpürge senkronu **birbirinden bağımsız** çalışıyor — biri diğerini asla etkilemiyor, iki ayrı buton çifti (her sekmede kendi Dışa Aktar/Senkronize Et'i) ve JSON içinde iki ayrı üst-seviye alan (`bulbs`, `vacuum`) var.

- **Ampuller (`bulbs`) — tam eşitleme:** bilinen ampul listesi, özel isimler, son renkler, son parlaklıklar, Hızlı Eylemler. Senkronize Et, yerel veriyi Drive'daki ile **değiştirir**. Bunun güvenli olmasının sebebi: yanlış giderse tek maliyeti bir "yenile" ile yeniden taramak.
- **Süpürge (`vacuum`) — sadece ekleme:** IP + isim + model. Senkronize Et, yerelde **zaten var olan hiçbir süpürge girdisine dokunmaz** — sadece Drive'da olup yerelde olmayan IP'leri ekler. Sebep: süpürge kurulumu (Xiaomi cloud'dan token çıkarma, bkz. `VACUUM_SETUP.md`) zahmetli, yanlışlıkla silinmesi/üzerine yazılması pahalıya patlar.
- **Süpürge token'ı asla senkronlanmıyor** — `SyncVacuumEntry` yapısında token alanı hiç yok (yapısal olarak imkansız), zaten `VacuumDevice`'ın kendi `Codable` uygulaması da token'ı hariç tutuyor (bkz. yukarıdaki "Kalıcılık"). Eklenen bir süpürge girdisi token'sız gelir, o cihazda çalışması için "Süpürge Ekle" formundan aynı IP ile token'ı elle girmen gerekir.
- **Senkronlanmayan:** ampul/süpürgenin anlık açık-kapalı/pil/temizlik durumu — bunlar her cihaz kendi taramasıyla öğreniyor, senkronla taşınması anlamsız/yanıltıcı olurdu.

### Dışa Aktar'ın "diğer bölümü bozmama" garantisi

Dışa Aktar, panoya kopyalamadan önce Drive'daki **mevcut** JSON'u indirir, sadece kendi bölümünü (`bulbs` ya da `vacuum`) yerel veriyle değiştirir, diğer bölümü **olduğu gibi** bırakır — böylece Ampul sekmesinden Dışa Aktar edip Drive dosyasının tamamını değiştirsen bile Süpürge bölümü (ya da tam tersi) kaybolmaz.

## Referanslar

- [AdityaBhadang/WizRemoteApp](https://github.com/AdityaBhadang/WizRemoteApp) — bu projenin yola çıktığı orijinal, sadece Wiz destekleyen uygulama.
- [xs0521/EasyYeelight](https://github.com/xs0521/EasyYeelight) — Yeelight protokolünü ve native soket yaklaşımını doğru yapmak için kullanılan referans uygulama. İleride eklenecek özellikler için tekrar incelemeye değer (bu uygulamada flow efektleri, müzik senkronu, renk sıcaklığı gibi Wonna Home'da henüz olmayan özellikler var).

## Çalıştırma (macOS)

Bu depoda `.xcodeproj` yok (bu projenin geliştirildiği bazı ortamlarda Xcode kurulu değildi). Derlemek için:

1. Xcode'da yeni bir macOS App projesi oluştur (SwiftUI, Swift), `forMac/WonnaHome/` içindeki `.swift` dosyalarını, `on.wav`/`off.wav` dosyalarını ve `Assets.xcassets`'i ekle.
2. Signing & Capabilities'te **App Sandbox'ı kapat** — uygulama Wiz protokolü için `nc` çalıştırması, Yeelight/Xiaomi için de ham soket açması gerekiyor, hiçbirine sandbox izin vermiyor.
3. Derle ve çalıştır. İlk açılışta çıkan yerel ağ izni isteğini onayla.

## Çalıştırma (iOS)

**Güncel durum (bu Mac'te):** Xcode artık kurulu (`/Applications/Xcode.app`, iOS 26.5 platform desteğiyle), Apple ID (`fatihgayberii@icloud.com`) Xcode → Settings → Accounts'a eklenmiş durumda, ve `forIphone/WonnaHome.xcodeproj` gerçek, çalışan bir Xcode projesi olarak duruyor — `forIphone/project.yml`'den [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) ile üretildi. `WonnaHome/` altına yeni bir `.swift` dosyası eklenirse veya `project.yml` değişirse, `forIphone/` içinde `xcodegen generate` çalıştırıp projeyi yeniden üretmek yeterli — elle `.xcodeproj` düzenlemeye gerek yok.

- **Bundle ID:** `com.gayberi.wonnahome`
- **Signing:** Otomatik, ücretsiz (kişisel) Apple ID takımı — bkz. aşağıdaki "7 günlük süre" notu.
- **Bilinen cihaz:** "Wonnasmith" (iPhone 13 mini) — daha önce bu Mac'e USB ile bağlanıp güvenildi. Farklı/yeni bir cihaz bağlanırsa `xcrun devicectl list devices` ile UDID'sini bul.
- **`NSLocalNetworkUsageDescription`** zaten `project.yml` üzerinden Info.plist'e gömülüyor, elle eklemeye gerek yok.

### Telefona (yeniden) build alıp kurma

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd forIphone

# Cihazın UDID'sini teyit et (isim değişmediyse aynı kalır):
xcrun devicectl list devices
DEVICE_ID="69D139C0-C76B-59E1-A6D5-27E0B54F1786"   # yukarıdaki çıktıdan doğrula

xcodebuild -project WonnaHome.xcodeproj -scheme WonnaHome -configuration Debug \
  -destination "id=$DEVICE_ID" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  build

# .app'in DerivedData'daki tam yolunu bul:
APP_PATH=$(xcodebuild -project WonnaHome.xcodeproj -scheme WonnaHome -configuration Debug -showBuildSettings 2>/dev/null \
  | awk -F'= ' '/ TARGET_BUILD_DIR/{tbd=$2} / FULL_PRODUCT_NAME /{fpn=$2} END{print tbd"/"fpn}')

xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"
xcrun devicectl device process launch --device "$DEVICE_ID" com.gayberi.wonnahome
```

İlk kurulumda olduğu gibi telefonda **Ayarlar → Genel → VPN ve Cihaz Yönetimi → geliştirici sertifikasına güven** onayı tekrar istenebilir (özellikle imzalayan sertifika/profil değiştiyse) — o zaman uygulama telefonda direkt açılmaz, önce o onay verilmeli.

### 7 günlük süre — neden ve ne yapılmalı

Ücretsiz Apple ID ile imzalanan geliştirme build'lerinin provisioning profili **tam 7 gün** geçerli (Xcode'un otomatik ürettiği "iOS Team Provisioning Profile"). Süre dolunca uygulama telefonda **açılmayı reddeder** ("güvenilir değil" tarzı bir hata) — sadece uygulamayı açmaya çalışmak yetmez, yukarıdaki build+install adımlarının **yeniden** çalıştırılması gerekir (kod değişmemiş olsa bile). Kalıcı çözüm: Apple Developer Program'a kaydolmak (~$99/yıl) → profil süresi ~1 yıla çıkar. Bu, ödeme ve Apple ID onayı gerektirdiğinden Xcode → Settings → Accounts → "Enroll" üzerinden hesap sahibinin kendisi tarafından yapılmalı.

Yeelight/Xiaomi protokol tarafı forMac ile birebir aynı (bkz. yukarıdaki bölümler ve `VACUUM_SETUP.md`); tek fark Wiz'in `nc` yerine native soket (`WizService.swift`) kullanması ve subnet taramasının sabit değil dinamik olması.
