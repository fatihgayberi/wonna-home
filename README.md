# Wonna Home

Wonna Home, yerel Wi-Fi ağındaki akıllı ampulleri bulup kontrol eden native bir macOS (SwiftUI) uygulamasıdır — bulut yok, hesap yok, internet gerekmiyor. Şu anda **Wiz** ve **Yeelight** ampullerini aynı arayüzden birlikte destekliyor.

Uygulama, sadece Wiz ampulleri destekleyen bir başlangıç noktasından ([AdityaBhadang/WizRemoteApp](https://github.com/AdityaBhadang/WizRemoteApp)'tan esinlenerek/temel alınarak) yola çıktı ve genel bir yerel akıllı aydınlatma kontrolcüsüne dönüştü.

## Özellikler

- Ağdaki her Wiz ve Yeelight ampulünü otomatik buluyor — elle IP girmeye gerek yok.
- Ampul başına kontrol: aç/kapat, RGB renk (renk çarkı veya elle hex kod girişi), parlaklık (0–100%).
- Her ampule özel isim verilebiliyor, yeniden başlatmalarda kalıcı.
- Tüm ağ için tek tuşla "Tümünü Aç" / "Tümünü Kapat".
- **Hızlı Eylemler**: her ampul için ayrı ayrı aç/kapat + renk durumu belirleyip isimlendirilmiş bir kısayol olarak kaydetme (tek eylemde Wiz ve Yeelight ampullerini karıştırabilirsin), sonra tek tıkla çalıştırma. Sonradan düzenlenebilir ve silinebilir.
- Bulunan ampulleri açılışlar arasında hatırlıyor (normal açılışta taramayı atlıyor; yenile butonu yeni/taşınmış ampuller için tam taramayı zorluyor).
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
  build/                  Derlenmiş .app çıktısı

forIphone/                iOS uygulaması (Wonna Home)
  WonnaHome/
    WonnaHomeApp.swift    Uygulama giriş noktası (sade — pencere yönetimi yok, tam ekran çalışıyor)
    ContentView.swift     forMac ile aynı SwiftUI arayüzü, UIKit'e uyarlanmış
                           (NSColor yerine UIColor, sabit sheet genişlikleri yerine
                           presentationDetents, AVAudioSession kurulumu)
    BulbService.swift     forMac ile aynı model/kalıcılık — Wiz komutları artık
                           WizService üzerinden native soketle gönderiliyor (nc yok)
    WizService.swift      Wiz protokolünün native UDP soket uygulaması (forMac'te
                           bu iş `nc` shell komutuyla yapılıyor — Process/NSTask
                           iOS'ta yok, o yüzden burada raw socket'e taşındı) +
                           cihazın kendi Wi-Fi IP'sinden dinamik subnet tespiti
    YeelightService.swift forMac'tekiyle birebir aynı (zaten platform bağımsız)
    MiioService.swift     forMac'tekiyle birebir aynı (zaten platform bağımsız)
    VacuumService.swift   forMac'tekiyle birebir aynı
    KeychainService.swift forMac'tekiyle birebir aynı
```

## Her protokol nasıl çalışıyor

### Wiz

Wiz ampulleri **UDP 38899 portu** üzerinden basit bir JSON-RPC benzeri protokol konuşuyor. Wiz için standart bir keşif mekanizması olmadığından, uygulama **`/24` subnet'ini baştan sona deniyor** (`192.168.1.2`–`192.168.1.254`, `OperationQueue` ile en fazla 32 eşzamanlı deneme sınırlı olacak şekilde) — her adrese bir `getProp` isteği gönderip hangilerinin cevap verdiğine bakıyor.

Gönderilen örnek komutlar (`nc -u` üzerinden — çünkü bu, Yeelight için eklenen native soket katmanından önce yazıldı):

```json
{"id":1,"method":"getProp","params":["power"]}                                  // keşif denemesi
{"id":1,"method":"setPilot","params":{"sceneId":11,"dimming":100}}              // açma (sıcak beyaz)
{"id":1,"method":"setPilot","params":{"r":255,"g":0,"b":0,"dimming":100}}       // açma + renk
{"id":1,"method":"setState","params":{"state":false}}                          // kapama
{"id":1,"method":"setPilot","params":{"dimming":50}}                            // sadece parlaklık
```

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

## Kalıcılık

Her şey `UserDefaults` içinde saklanıyor (harici veritabanı yok):

- Ampul ismi, son renk, son parlaklık — IP adresine göre anahtarlanmış.
- Son bilinen ampul listesi (IP + tür), böylece uygulama her seferinde yeniden taramak yerine açılışta anında yükleyebiliyor.
- Hızlı Eylemler, JSON kodlanmış `QuickAction` kayıtları olarak.

Durum, sabit bir cihaz kimliği (MAC adresi) yerine IP adresine göre anahtarlandığından, router'ın DHCP ile farklı bir IP verdiği bir ampul "yeni" olarak görünecek ve yeniden isimlendirilmesi/ayarlanması gerekecektir — bu bilinen bir basitleştirme, hata değil.

## Referanslar

- [AdityaBhadang/WizRemoteApp](https://github.com/AdityaBhadang/WizRemoteApp) — bu projenin yola çıktığı orijinal, sadece Wiz destekleyen uygulama.
- [xs0521/EasyYeelight](https://github.com/xs0521/EasyYeelight) — Yeelight protokolünü ve native soket yaklaşımını doğru yapmak için kullanılan referans uygulama. İleride eklenecek özellikler için tekrar incelemeye değer (bu uygulamada flow efektleri, müzik senkronu, renk sıcaklığı gibi Wonna Home'da henüz olmayan özellikler var).

## Çalıştırma (macOS)

Bu depoda `.xcodeproj` yok (bu projenin geliştirildiği bazı ortamlarda Xcode kurulu değildi). Derlemek için:

1. Xcode'da yeni bir macOS App projesi oluştur (SwiftUI, Swift), `forMac/WonnaHome/` içindeki `.swift` dosyalarını, `on.wav`/`off.wav` dosyalarını ve `Assets.xcassets`'i ekle.
2. Signing & Capabilities'te **App Sandbox'ı kapat** — uygulama Wiz protokolü için `nc` çalıştırması, Yeelight/Xiaomi için de ham soket açması gerekiyor, hiçbirine sandbox izin vermiyor.
3. Derle ve çalıştır. İlk açılışta çıkan yerel ağ izni isteğini onayla.

## Çalıştırma (iOS)

`forIphone/`'da da `.xcodeproj` yok, aynı sebepten (bu ortamda tam Xcode/iOS SDK kurulu değil, sadece Command Line Tools var — bu yüzden burada gerçek bir derleme/simülatör testi yapılamadı). Kurulum:

1. Xcode'da yeni bir **iOS App** projesi oluştur (Interface: SwiftUI, Language: Swift), `forIphone/WonnaHome/` içindeki tüm `.swift` dosyalarını, `on.wav`/`off.wav` dosyalarını ve `Assets.xcassets`'i projeye ekle (mevcut `Assets.xcassets`'in üzerine yaz, ya da içeriğini birleştir).
2. **Info'ya (veya proje ayarlarının "Info" sekmesine) `Privacy - Local Network Usage Description` (`NSLocalNetworkUsageDescription`) ekle** ve bir açıklama yaz (ör. "Wonna Home, aynı Wi-Fi ağındaki ampulleri ve süpürgeyi bulup kontrol etmek için yerel ağa erişir."). Bu olmadan iOS 14+'ta uygulama yerel ağdaki cihazlara erişemez ve tarama sessizce hiçbir şey bulamaz.
3. App Sandbox derdi yok (iOS'ta zaten yok) — ama `Process`/shell çalıştırma da yok, bu yüzden Wiz protokolü burada `WizService.swift` ile tamamen native UDP soket üzerinden konuşuyor (bkz. proje yapısı bölümü).
4. Derle ve gerçek bir cihaza veya simülatöre çalıştır — telefonun ampuller/süpürgeyle **aynı Wi-Fi ağında** olması gerekiyor (hücresel veri üzerinden çalışmaz). İlk taramada çıkan yerel ağ izni isteğini onayla.
5. Yeelight/Xiaomi tarafı forMac ile birebir aynı protokolü konuşuyor (bkz. yukarıdaki bölümler ve `VACUUM_SETUP.md`); tek fark Wiz'in artık `nc` yerine native soket kullanması ve subnet taramasının sabit değil dinamik olması.
