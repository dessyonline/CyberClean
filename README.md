# CyberClean 4.1

Kişisel macOS temizlik ve hızlandırma uygulaması. Sade, koyu grafit tema; tek ve yumuşak bir vurgu rengi.

## İndirme (GitHub'da derlenmiş hali)

Her `main` güncellemesinde GitHub'ın macOS makinesi uygulamayı derler (Apple Silicon + Intel):

- **Releases › son-surum › CyberClean.dmg**, ya da
- **Actions › son çalıştırma › Artifacts › CyberClean-dmg**

DMG'yi aç, CyberClean'i Applications'a sürükle. Uygulama Apple'a kayıtlı bir geliştirici imzası taşımadığı için
ilk açılışta macOS engeller: **Sistem Ayarları › Gizlilik ve Güvenlik › "Yine de Aç"**. Ya da Terminal'de:

```bash
xattr -dr com.apple.quarantine /Applications/CyberClean.app
```

## Kendi Mac'inde derleme

```bash
bash derle.sh
```

→ `build/CyberClean.dmg`. Gereken: Xcode Komut Satırı Araçları (`xcode-select --install`).
Hem Intel hem Apple Silicon için: `ARCHS="arm64 x86_64" bash derle.sh`

## Sekmeler (⌘1 … ⌘4)

1. **Temizlik**: kategoriler, dağılım çubuğu, › ile içerik ve hariç tutma. ⌘R tara, ⌘⏎ temizle.
2. **Hızlandır**: canlı sistem durumu (işlemci, bellek, takas, ısı, açık kalma süresi, disk), öneriler,
   kaynak tüketen uygulamalar (onayınla ⌘Q), açılışta çalışan öğeler (kapatılan silinmez,
   `~/.cyberclean/devre-disi-ajanlar`'a taşınır, geri açılabilir), "Belleği ve DNS'i yenile" (şifre ister, etkisi geçicidir).
3. **Büyük dosyalar**: 500 MB üstü dosyalar; onayınla Çöp Kutusu'na taşınır (geri alınabilir).
4. **Geçmiş**: grafik ve liste.

## Temizlik kuralları

1. Önce önbellek ve artık dosyalar; Çöp Kutusu en son ve ayrı onayla. Sohbet geçmişi ve ayar içeren hiçbir şeye dokunulmaz.
2. Açık uygulamanın dosyası silinmez: önce ⌘Q ile kapatmayı önerir, olmazsa atlar.
3. Her silme doğrulanır, boş alan `df` ile ölçülür.
4. Motor ana klasörde (`cd ~`) çalışır.
5. "Operation not permitted" veren korumalı yollar zorlanmaz, atlanır.

## İzinler (ilk kullanımda sorulabilir)

- Finder ve loginwindow'u denetleme: Çöp Kutusu ve yeniden başlatma penceresi için.
- Bildirimler: düşük disk uyarısı ve "temizlik bitti" için.
- Belgeler / Masaüstü / İndirilenler: yalnızca büyük dosya taraması için.
