# Süpürge (Xiaomi/Mijia) Kurulumu — Detaylı Kayıt

Bu doküman, Wonna Home'un Vacuum sekmesine bir Xiaomi/Mijia süpürgenin nasıl bağlandığını, hangi protokolün kullanıldığını ve gerektiğinde aynı kurulumu nasıl tekrar yapabileceğini anlatıyor.

Test edilen cihaz: **Süpürge**, model `mijia.vacuum.v2`, IP `192.168.1.124`.

## Neden Wiz/Yeelight'tan farklı

Wiz ve Yeelight tamamen açık, token gerektirmeyen yerel protokoller kullanıyor. Xiaomi/Mijia cihazları ise **miIO** adlı, her cihaza özel bir **yerel token** ile şifrelenen bir protokol kullanıyor. Bu token:

- Mi Home / Xiaomi Home uygulamasının arayüzünde **gösterilmiyor** (Xiaomi bilerek gizliyor, cloud kontrolünü teşvik etmek için).
- Cihazı LAN üzerinden kontrol edebilmek için (hatta sadece durumunu okumak için bile) **zorunlu**.
- Xiaomi'nin cloud hesabından, hesaba bağlı cihazların token'larını çeken bir araçla çıkarılabiliyor.

## Adım 1 — Yerel Token'ı Çıkarma

Kullanılan araç: **[Xiaomi Cloud Tokens Extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor)** (Piotr Machowski, Home Assistant topluluğunda yaygın kullanılan güvenilir açık kaynak araç). Bu depoya `tools/xiaomi-cloud-tokens-extractor/` altında **gömülü bir kopyası** var (upstream repo silinir/değişirse token'ı yeniden çıkarabilmek için) — normalde bunu kullan:

```bash
cd tools/xiaomi-cloud-tokens-extractor
pip3 install -r requirements.txt --break-system-packages   # macOS'ta gerekebilir
python3 token_extractor.py
```

(Güncel sürümü çekmek istersen `tools/xiaomi-cloud-tokens-extractor/README.md`'deki güncelleme komutlarına bak. Ya da doğrudan upstream'den de indirebilirsin: `wget https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor/releases/latest/download/token_extractor.zip`.)

Çalıştırınca:

1. Giriş yöntemi sorar (`p` = şifre ile, `q` = QR kod ile). QR kod şifre yazmaya gerek bırakmadığı için daha güvenli, ama şifreyle de (captcha + 2FA ile) sorunsuz çalışıyor.
2. Sunucu seçimi sorar (`cn, de, us, ru, tw, sg, in, i2`) — **boş bırakıp Enter'a basmak** en güvenlisi, hesabın kayıtlı olduğu her sunucuyu otomatik tarıyor.
3. Hesaba bağlı tüm cihazları (ampuller dahil) şu bilgilerle listeliyor:
   - `NAME`, `ID`, `MAC`, `IP`, **`TOKEN`** (32 haneli hex), `MODEL`

Süpürge için çıkan bilgiler:
```
NAME:    Süpürge
MAC:     54:48:E6:E9:F6:2B
IP:      192.168.1.124
TOKEN:   (32 haneli hex — bkz. uygulama içi Vacuum sekmesi / UserDefaults)
MODEL:   mijia.vacuum.v2
```

**Not:** Token'ı hiçbir zaman kaynak koduna hardcode etmedik — sadece uygulamanın kendi arayüzündeki "Süpürge Ekle" formu üzerinden girildi ve `UserDefaults`'a kaydedildi (bkz. aşağıda "Kalıcılık").

## Adım 2 — Protokolü Doğru Modeli Bulma

`mijia.vacuum.v2` modelinin hangi komut setini kullandığını **[python-miio](https://github.com/rytilahti/python-miio)** kütüphanesinden araştırdık. İki farklı Xiaomi süpürge protokol ailesi var:

1. **Legacy miIO (Roborock tarzı)**: `app_start`, `app_stop`, `app_charge` gibi düz metod isimleri. Orijinal Mi Robot Vacuum ve türevleri kullanıyor.
2. **MIoT-spec**: `action` / `get_properties` / `set_properties` gibi genel metodlarla, servis-id (`siid`) + aksiyon/özellik-id (`aiid`/`piid`) üzerinden adresleme. Daha yeni cihazlar kullanıyor.

`mijia.vacuum.v2`, python-miio'da `G1Vacuum` sınıfı (`miio/integrations/mijia/vacuum/g1vacuum.py`) ile eşleşiyor — yani **MIoT-spec** kullanıyor, legacy `app_start` değil. Bu dosyadan çıkardığımız komut haritası:

| İsim | Tür | siid | aiid/piid | Açıklama |
|---|---|---|---|---|
| `start` | action | 2 | aiid 1 | Temizliği başlat |
| `stop` | action | 2 | aiid 2 | Temizliği durdur |
| `home` | action | 2 | aiid 3 | Şarj istasyonuna dön |
| `find` | action | 6 | aiid 1 | Cihazı sesli bul |
| `battery` | property | 3 | piid 1 | Pil yüzdesi |
| `state` | property | 2 | piid 1 | Durum kodu (aşağıda) |
| `fan_speed` | property | 2 | piid 6 | Emiş gücü (aşağıda) — okuma `get_properties`, yazma `set_properties` ile |

**Durum kodu (`state`) değerleri:**

| Değer | Anlamı |
|---|---|
| 1 | Boşta |
| 2 | Temizliyor |
| 3 | Duraklatıldı |
| 4 | Hata |
| 5 | Şarj oluyor |
| 6 | Şarja gidiyor |

**Emiş gücü (`fan_speed`) değerleri** — python-miio'nun `G1FanSpeed` enum'ıyla birebir:

| Değer | Anlamı |
|---|---|
| 0 | Sessiz (Mute) |
| 1 | Standart |
| 2 | Orta (Medium) |
| 3 | Turbo (High) |

## Resmi MIoT Spec'i — Tam Servis Haritası

`miot-spec.org`'dan çekilen resmi spec (`urn:miot-spec-v2:device:vacuum:0000A006:mijia-v2:1`), python-miio'nun reverse-engineer ettiğinden daha fazla servis içeriyor:

| siid | Servis | piid/aiid | Property/Action | Not |
|---|---|---|---|---|
| 2 | Robot Cleaner | piid 4 | Mode (1=Auto, 2=Spot, 3=Wallflow) | kullanılmıyor |
| 2 | Robot Cleaner | piid 5 | Target Water Level (1/2/3) | uygulandı — "Su Seviyesi" |
| 8 | Sanal Kumanda | piid 1 (write) | Direction key | uygulandı — "Yön Kumandası". Spec'te etiketsizdi, gerçek cihazda elle doğrulandı: **0=Sol, 1=Sağ, 2=İleri**. 3 ve 4'ün gözlemlenen bir etkisi yok, kaldırıldı. |
| 9 | Temizlik Kaydı | piid 1-5 | clean-area, clean-time, total-clean-area, total-clean-time, total-clean-count | uygulandı — istatistik satırı |
| 7 | Harita | piid 1 (yalnızca `notify`) | "points" — canlı koordinat akışı | **kullanılamıyor**, bkz. aşağıda |

Robot Cleaner servisinin (siid 2) eylemleri sadece **Start Sweep / Stop Sweeping / Start Charge** — bölgesel/oda temizleme, sanal duvar gibi bir aksiyon **hiç yok**. Yani orijinal Mi Home'daki harita da bu cihazda tamamen dekoratif (dokunup oda seçme gibi bir işlevi yok).

## Harita (Map) — Neden Uygulanamadı

Denendi, başarısız oldu; ileride tekrar denemeyi düşünen biri için özet:

1. **iPhone MITM (mitmproxy) ile uygulama trafiğini dinleme** → Mi Home / Xiaomi Home uygulaması sertifika pinning kullanıyor, cihaz sertifikayı sistem düzeyinde "tam güvenilir" yapsak bile uygulama TLS handshake'i reddediyor (`sg.api.io.mi.com`'a bağlanırken).
2. **Bulut dosya deposundan statik harita çekme** (`Xiaomi Cloud Map Extractor` projesindeki `/v2/home/get_interim_file_url` mekanizması, `tools/xiaomi-cloud-tokens-extractor`'daki aynı giriş/imzalama akışıyla) → kimlik doğrulama ve imzalama **çalıştı**, geçerli presigned URL'ler alındı, ama her denemede `Object Not Found` — çünkü:
3. **Resmi MIoT spec'i incelenince sebebi anlaşıldı**: harita, servis 7'nin "points" property'si üzerinden **sadece `notify` erişimiyle**, yani cihaz temizlik sırasında anlık koordinat push'u yapıyor — `read` erişimi yok, bulutta kalıcı bir dosya da hiç oluşmuyor.
4. **Yerel UDP push testi**: süpürge gerçekten çalıştırılıp aynı miIO soketi 90 saniye açık tutuldu, hiç unsolicited paket gelmedi → push tamamen Xiaomi'nin özel/şifreli bulut kanalından gidiyor, yerelde yakalanamıyor.
5. Bu noktadan sonrası (Xiaomi'nin private push/WebSocket protokolünü kırmak) ancak jailbreak'li bir cihazla mümkün — bilinçli olarak yapılmadı (risk/fayda oranı kötü).

`viomi.vacuum.*` / `dreame.vacuum.*` gibi (Mijia markalı ama farklı üreticilerin ürettiği) modellerde extractor projeleri çalışıyor çünkü o cihazlar ya yerelden `get_map_v1` destekliyor ya da bulutta gerçek bir harita dosyası tutuyor — `mijia.vacuum.v2` (bu cihaz, Xiaomi'nin kendi ürettiği ayrı bir aile) ikisini de yapmıyor.

## Adım 3 — miIO Protokolünü Native Swift ile Uygulama

`forMac/WonnaHome/MiioService.swift` dosyası, bu protokolü ham POSIX soketleriyle uyguluyor (Yeelight'ta olduğu gibi shell/`nc` kullanmadan). Protokolün özeti:

### Handshake
- 32 baytlık bir "hello" paketi UDP 54321 portuna gönderiliyor: `21 31 00 20` + 28 bayt `0xFF`.
- Cihaz, kendi **device ID**'sini ve o anki **stamp** (sayaç) değerini içeren 32 baytlık bir cevap dönüyor. Bu ikisi sonraki her komutta gerekiyor.

### Şifreli komut gönderme
- AES anahtarı: `MD5(token)`
- AES IV: `MD5(anahtar + token)`
- Komut JSON'u (`{"id":...,"method":"...","params":...}`) AES-128-CBC + PKCS7 padding ile şifreleniyor.
- Paket: `magic(2) + uzunluk(2) + unknown(4, handshake'ten) + deviceId(4, handshake'ten) + stamp(4, handshake_stamp+1) + checksum(16) + şifreli_veri`
- `checksum = MD5(header[0:16] + token + şifreli_veri)`

### Üç komut tipi
- **`action`**: tek bir eylemi tetiklemek için (`{"did":"call-2-1","siid":2,"aiid":1,"in":[]}`, params = **tek obje**, dizi değil).
- **`get_properties`**: bir veya daha fazla özelliği okumak için (`[{"did":"3-1","siid":3,"piid":1}, ...]`, params = **dizi**).
- **`set_properties`**: bir özelliği yazmak için (`[{"did":"2-6","siid":2,"piid":6,"value":2}]`, params = **dizi**, her öğede `value` de var). Emiş gücü ayarı bunu kullanıyor.

Bu üçünün `params` formatı farklı olduğu için `MiioService.send()` fonksiyonu `params: Any` alıyor (bazen dizi, bazen obje).

### Test edilen ve doğrulanan komutlar
```
miIO.info                          → model, firmware, MAC doğrulandı
get_properties (battery, state)    → %100 pil, state=5 (şarj oluyor) doğrulandı
action (start / stop / home)       → uygulama üzerinden elle tetiklendi
```

## Adım 4 — Uygulamaya Ekleme

Kod tarafında üç dosya:

- **`MiioService.swift`** — protokol implementasyonu (handshake, şifreleme, `action`/`get_properties`/`set_properties`/`miIO.info` gönderme).
- **`VacuumService.swift`** — `VacuumDevice` modeli (ip, token, isim, model, pil, durum, emiş gücü), `VacuumFanSpeed` enum'ı (Sessiz/Standart/Orta/Turbo = 0/1/2/3), `UserDefaults` kalıcılığı, `startCleaning`/`stopCleaning`/`returnHome`/`refreshStatus`/`setFanSpeed` fonksiyonları.
- **`ContentView.swift`** içindeki `VacuumRow` / `VacuumAddForm` — Vacuum sekmesindeki arayüz (ekleme formu, kart, Sessiz/Standart/Orta/Turbo emiş gücü seçici, Başlat/Durdur/Şarja Git butonları, pil/durum gösterimi).

Arayüzden ekleme: Vacuum sekmesi → "Süpürge Ekle" formuna isim, IP, token gir → **Bağlan**'a bas. Uygulama `miIO.info` ile bağlantıyı doğrular, başarılıysa cihazı kaydeder ve pil/durum bilgisini çeker.

## Kalıcılık

`VacuumDevice` listesi (ip, token, isim, model, son bilinen pil/durum), `UserDefaults`'ta `"vacuums"` anahtarı altında JSON olarak saklanıyor — tıpkı ampullerin isim/renk/parlaklık bilgisi gibi. Token da dahil olmak üzere bu bilgiler sadece bu Mac'in yerel `UserDefaults` deposunda duruyor, hiçbir yere gönderilmiyor.

## Yeniden Kurulum Adımları (özet)

1. Yukarıdaki Xiaomi Cloud Tokens Extractor adımlarıyla süpürgenin **IP**'sini ve **Token**'ını al.
2. Wonna Home'u aç → **Vacuum** sekmesi → "Süpürge Ekle" formunu doldur → **Bağlan**.
3. Bağlantı doğrulanırsa süpürge kartı belirir; Başlat/Durdur/Şarja Git butonlarıyla kontrol edebilirsin.
4. Süpürgenin IP'si zamanla değişirse (router DHCP), aynı formu yeni IP ile tekrar doldurup **Bağlan**'a basman yeterli — aynı token geçerli kalır.

Bu akış macOS ve iOS'ta birebir aynı — `VacuumService.swift`/`MiioService.swift`/`KeychainService.swift` iki platform arasında hiç değişmeden kopyalandı (bkz. `README.md` → Proje yapısı).

## Sorun Giderme: "Bağlanamadı ❌" (doğru IP/token'a rağmen)

**2026-07-18'de tespit edildi:** IP/token doğru girilse bile handshake paketine (UDP 54321) hiç cevap gelmiyordu — hem iPhone'dan hem de aynı ağdaki Mac'ten. Bunun **uygulama hatası değil, süpürgenin o an o IP'de ağda olmaması** olduğu şu şekilde doğrulandı:

1. Aynı 32 baytlık "hello" handshake paketini (token gerekmez, sadece `21 31 00 20` + 28×`0xFF`) doğrudan Mac'ten Python ile o IP:54321'e gönderip cevap bekle:
   ```python
   import socket
   s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
   s.settimeout(3.0)
   s.sendto(bytes([0x21,0x31,0x00,0x20]) + b'\xff'*28, ("192.168.1.124", 54321))
   print(s.recvfrom(64))   # zaman aşımı olursa cihaz o IP'de cevap vermiyor demektir
   ```
2. `arp -a` çıktısında o IP `(incomplete)` görünüyorsa (MAC çözülememiş), o an o adrese cevap veren hiçbir cihaz yok demektir.
3. Bu durumda: süpürge kapalı/uykuda olabilir, ya da router DHCP ile farklı bir IP atamış olabilir (bkz. yukarıdaki "Yeniden Kurulum Adımları" madde 4). Router'ın yönetim panelinden bağlı cihazlar listesinde `54:48:E6:E9:F6:2B` MAC adresini arayarak güncel IP'yi bulabilirsin, ya da Mi Home/Xiaomi Home uygulamasından bakabilirsin.

## Kullanılan GitHub Kaynakları

- **[PiotrMachowski/Xiaomi-cloud-tokens-extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor)** — yerel token'ı Xiaomi hesabından çıkarmak için kullanılan araç. Bu reponun `tools/xiaomi-cloud-tokens-extractor/` klasöründe MIT lisansıyla gömülü bir kopyası var, bkz. Adım 1.
- **[rytilahti/python-miio](https://github.com/rytilahti/python-miio)** — `mijia.vacuum.v2` modelinin MIoT-spec komut setini (siid/aiid/piid haritası, durum enum'ı) doğrulamak için incelenen referans kütüphane. Özellikle `miio/integrations/mijia/vacuum/g1vacuum.py` ve `miio/miot_device.py` dosyaları.
- **[xs0521/EasyYeelight](https://github.com/xs0521/EasyYeelight)** — bu süpürge entegrasyonuyla doğrudan ilgili değil, ama Yeelight entegrasyonunda kullanılan native soket yaklaşımının ilham kaynağı (bkz. `README.md`).
