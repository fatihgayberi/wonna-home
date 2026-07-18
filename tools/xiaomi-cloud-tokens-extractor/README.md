# Xiaomi Cloud Tokens Extractor (vendored copy)

Bu klasör, [PiotrMachowski/Xiaomi-cloud-tokens-extractor](https://github.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor)'ın 2026-07-18 itibarıyla alınmış bir kopyasıdır — süpürgenin (ve diğer Xiaomi/Mijia cihazlarının) yerel miIO token'ını çıkarmak için kullanılıyor (bkz. `../../VACUUM_SETUP.md`).

**Neden vendored (repoya gömülü):** Bu araç harici bir GitHub deposuna bağımlı; o depo silinir/taşınır/değişirse süpürge token'ını yeniden çıkarmanın bir yolu kalmasın diye çalışan bir kopyası burada, bu reponun içinde tutuluyor.

MIT lisanslı (bkz. `LICENSE`), telif hakkı Piotr Machowski'ye ait — bu sadece bir kopya, bu proje tarafından yazılmadı.

## Kullanım

```bash
cd tools/xiaomi-cloud-tokens-extractor
pip3 install -r requirements.txt --break-system-packages   # macOS'ta gerekebilir
python3 token_extractor.py
```

Etkileşimli çalışır (Xiaomi hesap girişi — şifre veya QR kod ister), bu yüzden gerçek bir terminalden çalıştırılmalı; otomatik/arka planda çalıştırılamaz. Detaylı adımlar için `../../VACUUM_SETUP.md` → "Adım 1"e bak.

## Güncelleme

Upstream'de yeni bir sürüm çıkarsa, güncellemek için:

```bash
curl -fsSL https://raw.githubusercontent.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor/master/token_extractor/token_extractor.py -o token_extractor.py
curl -fsSL https://raw.githubusercontent.com/PiotrMachowski/Xiaomi-cloud-tokens-extractor/master/token_extractor/requirements.txt -o requirements.txt
```
