# SART Checker (Şartname Takip Sistemi)

Teknofest yarışma şartnamelerini (PDF) otomatik takip eden, dosya içeriğinde en ufak değişiklik olduğunda **butonlu masaüstü bildirimi** gönderen Bash + systemd aracı. Bildirimdeki düğmeye basmanız güncel şartnameyi indirmek için yeterlidir.

## Nasıl Çalışır

1. `config/sources.conf` içindeki yarışma sayfaları taranır.
2. Sayfadaki güncel PDF bağlantısı bulunur ve dosya geçici dizine indirilir.
3. İndirilen dosyanın SHA-256 özeti, `data/hashes.txt` içindeki **referans özet** ile karşılaştırılır.
4. Özetler farklıysa 10 saniye ekranda kalan, **“Güncelini Çek”** düğmeli bir bildirim gönderilir.
5. Düğmeye basılırsa `update.sh` çalışır: yeni PDF `sartnameler/` içine indirilir ve referans özet güncellenir.
6. Düğmeye basılmazsa hiçbir şey değişmez; bir sonraki kontrolde bildirim tekrar gelir.

Referans için ayrı bir PDF klasörü tutulmaz — karşılaştırma tek bir özet dosyası (`data/hashes.txt`) üzerinden yapılır.

## Özellikler

- **Web Scraping:** Yarışma sayfasındaki güncel PDF bağlantısını otomatik bulur.
- **Akıllı İndirme:** User-Agent taklidi ile bot korumasını aşar; indirilen içerik gerçekten PDF değilse (koruma sayfası vb.) reddeder.
- **Değişiklik Tespiti:** SHA-256 özeti ile bayt düzeyinde değişikliği yakalar.
- **Aksiyonlu Bildirim:** 10 sn görünen kritik bildirim + tek tıkla güncelleme düğmesi.
- **Tek Komutla Kurulum:** `setup.sh` bağımlılık kontrolü, ilk referanslar ve systemd zamanlayıcısını halleder.
- **Loglama:** Tüm işlemler `log/sart_checker.log` ve journald'a yazılır.

## Dizin Yapısı

```text
sart_checker/
├── setup.sh                # Kurulum (bağımlılık + referans + systemd)
├── update.sh               # Güncel şartnameleri indirir, referans özetleri günceller
├── add.sh                  # Takip listesine yeni şartname ekler
├── src/
│   ├── check.sh            # Kontrol betiği (systemd timer bunu çağırır)
│   └── common.sh           # Ortak fonksiyonlar/ayarlar (source edilir)
├── config/
│   ├── sources.conf        # Takip edilen kaynaklar: SAYFA_URL|DOSYA_ADI.pdf
│   └── settings.conf       # Proxy, bildirim süresi, timer aralığı vb.
├── data/
│   └── hashes.txt          # Referans SHA-256 kayıtları (known/ klasörünün yerine geçer)
├── sartnameler/            # Elinizdeki referans PDF kopyaları (git'e girmez)
├── log/
│   └── sart_checker.log    # İşlem kayıtları (git'e girmez)
├── sart_checker.service    # systemd servis şablonu
└── sart_checker.timer      # systemd zamanlayıcı şablonu
```

## Gereksinimler

| Dağıtım | Komut |
|---------|-------|
| Arch Linux | `sudo pacman -S --needed curl libnotify coreutils grep sed gawk` |
| Ubuntu / Debian | `sudo apt install curl libnotify-bin coreutils grep sed gawk` |
| Fedora | `sudo dnf install curl libnotify coreutils grep sed gawk` |
| openSUSE | `sudo zypper install curl libnotify-tools coreutils grep sed gawk` |

Bildirim düğmesinin görünmesi için bildirim sunucunuzun **actions** yeteneğini desteklemesi gerekir (dunst, mako, swaync, quickshell, KDE Plasma, GNOME Shell destekler). Kontrol:

```bash
gdbus call --session --dest org.freedesktop.Notifications \
  --object-path /org/freedesktop/Notifications \
  --method org.freedesktop.Notifications.GetCapabilities
```

### Masaüstü Desteği

| Masaüstü | Görüntü Sunucusu | Bildirim Altyapısı |
|----------|------------------|--------------------|
| KDE Plasma | X11 / Wayland | Plasma Notifications |
| GNOME | X11 / Wayland | GNOME Shell built-in |
| XFCE | X11 | xfce4-notifyd |
| Hyprland / Sway | Wayland | dunst, mako, swaync, quickshell |

## Kurulum

```bash
git clone git@github.com:alihancaliskanx/sart_checker.git
cd sart_checker
./setup.sh
```

`setup.sh` sırasıyla şunları yapar:

1. Bağımlılıkları kontrol eder, eksikse dağıtımınıza uygun kurulum komutunu yazar.
2. `sartnameler/`, `data/`, `log/` dizinlerini oluşturur.
3. Referans özeti olmayan şartnameleri indirip `data/hashes.txt` dosyasına kaydeder.
4. systemd kullanıcı servisi ve zamanlayıcısını kurar, yolları otomatik ayarlar ve zamanlayıcıyı başlatır.

Seçenekler:

```bash
./setup.sh --interval 30min   # Kontrol aralığını değiştir (varsayılan 1h)
./setup.sh --no-systemd       # Sadece dosya/referans hazırlığı yap
./setup.sh --no-init          # İlk indirmeyi atla
./setup.sh --uninstall        # Servis ve zamanlayıcıyı kaldır (PDF/kayıtlar durur)
```

## Kullanım

### Kontrol (referansları değiştirmez)

```bash
./src/check.sh
```

### Güncelleri çek (referansları günceller)

```bash
./update.sh                     # Tüm şartnameler
./update.sh AUV_REPORT.pdf      # Sadece belirtilenler
./update.sh --missing           # Sadece referans kaydı olmayanlar
./update.sh --quiet             # Bildirim gönderme
```

Aynı işi bildirimdeki **“Güncelini Çek”** düğmesi de yapar.

### Yeni şartname ekleme

```bash
./add.sh https://www.teknofest.org/tr/yarismalar/ornek-yarisma/
./add.sh https://www.teknofest.org/tr/yarismalar/ornek-yarisma/ ORNEK.pdf
./add.sh --list                 # Takip edilenleri göster
./add.sh --force <URL> [AD]     # PDF bağlantısı bulunamasa da ekle
```

Dosya adı verilmezse URL'den üretilir (`.../su-alti-roket-yarismasi/` → `SU_ALTI_ROKET_YARISMASI.pdf`). `add.sh` PDF'i indirir, referans özetini kaydeder ve kaynağı `config/sources.conf` dosyasına ekler.

### Takip listesinden çıkarma

```bash
# config/sources.conf içinden ilgili satırı silin, ardından:
sed -i '/^DOSYA_ADI.pdf|/d' data/hashes.txt
rm -f sartnameler/DOSYA_ADI.pdf
```

## Yapılandırma

`config/settings.conf`:

| Ayar | Varsayılan | Açıklama |
|------|-----------|----------|
| `PROXY` | `""` | Boşsa doğrudan bağlanır. Örn: `http://192.168.49.1:8000` |
| `NOTIFY_TIMEOUT_MS` | `10000` | Bildirimin ekranda kalma süresi (10 sn) |
| `NOTIFY_MAX_WAIT_SEC` | `90` | Butonlu bildirimde en fazla bekleme süresi |
| `NOTIFY_ACTION_LABEL` | `Güncelini Çek` | Bildirim düğmesinin yazısı |
| `TIMER_INTERVAL` | `1h` | Kontrol aralığı (`setup.sh` kullanır) |
| `CURL_PAGE_TIMEOUT` | `30` | Sayfa indirme zaman aşımı (sn) |
| `CURL_PDF_TIMEOUT` | `120` | PDF indirme zaman aşımı (sn) |

Aralığı değiştirdikten sonra `./setup.sh --interval <süre>` çalıştırın.

## İzleme

```bash
systemctl --user list-timers sart_checker.timer   # Sıradaki kontrol
systemctl --user status sart_checker.service      # Son çalışma durumu
journalctl --user -u sart_checker.service -n 50   # systemd günlükleri
tail -f log/sart_checker.log                      # Canlı log
./add.sh --list                                   # Takip listesi + referans özetler
```

## Sorun Giderme

| Belirti | Çözüm |
|---------|-------|
| “Sayfaya erişilemedi” | `config/settings.conf` içindeki `PROXY` değerini kontrol edin; erişilemeyen bir proxy tanımlıysa boşaltın. |
| “İndirilen içerik PDF değil” | Site bot koruması döndürmüş olabilir; bir süre sonra tekrar deneyin. |
| Bildirim gelmiyor | Bildirim sunucusu çalışıyor mu bakın; `notify-send test` deneyin. systemd'den çalışırken `DBUS_SESSION_BUS_ADDRESS` betik tarafından otomatik ayarlanır. |
| Bildirimde düğme yok | Bildirim sunucunuz `actions` yeteneğini desteklemiyor olabilir (yukarıdaki `gdbus` komutuyla bakın). Bu durumda `./update.sh` ile elle güncelleyin. |
| Sürekli “değişiklik” bildirimi | Düğmeye basmadıysanız referans güncellenmez. `./update.sh` ile referansı güncelleyin. |

## Devre Dışı Bırakma

```bash
./setup.sh --uninstall
```

## Lisans

[MIT](LICENSE)
