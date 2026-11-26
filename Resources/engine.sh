#!/bin/bash
#
#   CyberClean — kişisel macOS temizlik aracı
#
#   temizle              menü
#   temizle hizli        güvenli kategoriler (şifre istemez)
#   temizle derin        hepsi: + sistem, Time Machine yerel kopyaları, bakım
#   temizle analiz       sadece ölçer, hiçbir şey silmez
#   temizle buyuk        500 MB üstü dosyaları listeler
#   temizle gecmis       önceki temizlikler
#   -y                   onay sormadan çalış (Çöp Kutusu ve açık uygulamalar yine de atlanır)
#
#   Temizlik kuralları:
#     1. Önce önbellek ve yedek/artık dosyalar, kullanıcı verisi (Çöp Kutusu) en son ve ayrı onayla.
#        Sohbet geçmişi ya da ayar içeren hiçbir şeye dokunulmaz.
#     2. Açık bir uygulamanın dosyası silinmez: önce ⌘Q ile kapatılır, kapatılmazsa atlanır.
#     3. Her silme doğrulanır (yol gerçekten gitti mi), sonunda boş alan df ile ölçülür.
#     4. Program ana klasörde (cd ~) çalışır, silinen bir klasörün içinde kalmaz.
#     5. "Operation not permitted" veren macOS korumalı yolları zorlanmaz, atlanır.
#
#   macOS'un yerleşik bash 3.2'si ile çalışır, ek kurulum istemez.

VERSION="4.2"
DATA_DIR="${MT_DATA:-$HOME/.cyberclean}"
# Eski "Mac Temizlik" verilerini (geçmiş, hariç tutulanlar) bir kez taşı
if [ ! -d "$DATA_DIR" ] && [ -d "$HOME/.mac-temizlik" ] && [ "$(id -u)" -ne 0 ]; then
  mkdir -p "$DATA_DIR" 2>/dev/null
  cp "$HOME/.mac-temizlik/gecmis.log" "$HOME/.mac-temizlik/haric.txt" "$DATA_DIR/" 2>/dev/null
fi
HISTORY="$DATA_DIR/gecmis.log"
# Kullanıcının "temizleme" dediği yollar (satır başına bir yol)
EXCL="${MT_EXCL:-$DATA_DIR/haric.txt}"

AUTO_YES=0
API_MODE=""
DL_OK=0
INTERACTIVE=0
MEASURED=0
REOPEN_APPS=""
SUDO_PID=""
WORK=""
ORIG_PWD="$PWD"

if [ "$(uname -s)" != "Darwin" ] && [ -z "$MT_TEST" ]; then
  echo "Bu araç yalnızca macOS içindir."
  exit 1
fi
if [ "$(id -u)" -eq 0 ]; then
  # Yalnızca uygulamanın yönetici izniyle çağırdığı sistem bölümleri root olarak çalışabilir
  if [ "$MT_ROOT_OK" = 1 ] && [ "$1" = "--api" ]; then
    sudo() {
      case "$1" in -k | -v) return 0 ;; -n) shift ;; esac
      "$@"
    }
  else
    echo "sudo ile çalıştırma — gerektiğinde şifreyi kendisi sorar."
    exit 1
  fi
fi

# Kural 4: silinecek bir klasörün içinde durma
cd "$HOME" 2>/dev/null || cd /

# ── Tema ─────────────────────────────────────────────────────────────
# Uygulamadan açılınca pencere koyu temayla gelir (MT_THEME=dark).
# Terminal'den çalışınca macOS görünümüne (Açık/Koyu) uyar.
THEME="$MT_THEME"
if [ -z "$THEME" ]; then
  THEME=dark
  if command -v defaults >/dev/null 2>&1 && [ "$(defaults read -g AppleInterfaceStyle 2>/dev/null)" != "Dark" ]; then
    THEME=light
  fi
fi
if [ -t 1 ]; then
  B=$'\033[1m'; R=$'\033[0m'
  if [ "$THEME" = light ]; then
    RED=$'\033[38;5;160m'; GRN=$'\033[38;5;28m'; YEL=$'\033[38;5;130m'
    CYN=$'\033[38;5;31m';  GRY=$'\033[38;5;243m'
  else
    RED=$'\033[38;5;203m'; GRN=$'\033[38;5;114m'; YEL=$'\033[38;5;221m'
    CYN=$'\033[38;5;80m';  GRY=$'\033[38;5;245m'
  fi
  CLR=$'\r\033[K'
else
  B=""; R=""; RED=""; GRN=""; YEL=""; CYN=""; GRY=""
  CLR=$'\r'
fi
LINE="━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# ── Kategoriler (temizlik bu sırayla yapılır) ────────────────────────
CAT_IDS=(caches browsers apps pkg dev xcarch mail logs docker system snapshots maint trash dl)
CAT_NAMES=(
  "Kullanıcı önbellekleri"
  "Tarayıcı önbellekleri"
  "Uygulama önbellekleri"
  "Paket yöneticisi önbellekleri"
  "Xcode / iOS artıkları"
  "Eski Xcode arşivleri"
  "Mail ek önbelleği"
  "Log ve çökme raporları"
  "Docker artıkları"
  "Sistem önbellek ve logları 🔒"
  "Time Machine yerel kopyaları 🔒"
  "Bakım: DNS · RAM · QuickLook 🔒"
  "Çöp Kutusu ✋"
  "Eski indirilenler ✋"
)
CAT_DESC=(
  "~/Library/Caches — açık uygulamalarınki ve iCloud/Bul gibi hassas klasörler hariç"
  "Chrome, Brave, Edge, Arc, Firefox, Safari… — çerez, geçmiş ve şifreler kalır"
  "Slack, Discord, VS Code, Cursor, Notion, Figma, Claude… — sohbetler kalır"
  "Homebrew, npm, pip, uv, Yarn, pnpm, CocoaPods, Gradle, Go, Bun, Cargo"
  "DerivedData, eski DeviceSupport, simülatör önbelleği, .ipsw — Archives kalır"
  "90 günden eski .xcarchive paketleri — yeni arşivlerin kalır"
  "Mail'de açtığın eklerin kopyaları — e-postaların ve ekleri Mail'de kalır"
  "~/Library/Logs ve DiagnosticReports"
  "Asılı (dangling) imajlar + build cache — konteynerler ve volume'lar kalır"
  "/Library/Caches, sistem çökme raporları, arşivlenmiş /var/log dosyaları"
  "Mac'te tutulan yerel TM kopyaları — harici yedek diski etkilenmez"
  "DNS önbelleği yenilenir, RAM boşaltılır, QuickLook küçük resimleri sıfırlanır"
  "Senin attığın dosyalar — en son, ayrıca onay verirsen kalıcı silinir"
  "İndirilenler'de 90 günden eski öğeler — onayınla Çöp Kutusu'na taşınır, geri alınabilir"
)
CAT_QUICK=(1 1 1 1 1 0 0 1 0 0 0 0 1 0)
CAT_SUDO=(0 0 0 0 0 0 0 0 0 1 1 1 0 0)
N_CAT=${#CAT_IDS[@]}

# Uygulama adı | ~/Library/Caches altındaki klasör | Application Support altındaki profil kökü
BROWSERS=(
  "Google Chrome|Google|Google/Chrome"
  "Brave Browser|BraveSoftware|BraveSoftware/Brave-Browser"
  "Microsoft Edge|Microsoft Edge|Microsoft Edge"
  "Arc|company.thebrowser.Browser|Arc/User Data"
  "Vivaldi|Vivaldi|Vivaldi"
  "Opera|com.operasoftware.Opera|com.operasoftware.Opera"
  "Chromium|Chromium|Chromium"
  "Firefox|Firefox|"
  "Safari|com.apple.Safari|"
)
BROWSER_ROOT_CACHES=("GrShaderCache" "GraphiteDawnCache" "ShaderCache")
BROWSER_PROFILE_CACHES=("Cache" "Code Cache" "GPUCache" "DawnCache" "DawnGraphiteCache"
  "DawnWebGPUCache" "Service Worker/CacheStorage" "Service Worker/ScriptCache")

# Uygulama adı | Application Support altındaki klasör
ELECTRON_APPS=(
  "Slack|Slack"
  "Discord|discord"
  "Visual Studio Code|Code"
  "Cursor|Cursor"
  "Windsurf|Windsurf"
  "Notion|Notion"
  "Postman|Postman"
  "Figma|Figma"
  "Obsidian|obsidian"
  "Claude|Claude"
)
ELECTRON_CACHES=("Cache" "Code Cache" "GPUCache" "DawnCache" "DawnGraphiteCache" "DawnWebGPUCache"
  "Service Worker/CacheStorage" "Service Worker/ScriptCache" "CachedData" "CachedExtensionVSIXs" "logs")

# ── Yardımcılar ──────────────────────────────────────────────────────
has() { command -v "$1" >/dev/null 2>&1; }

fmt_kb() {
  LC_ALL=C awk -v k="${1:-0}" 'BEGIN{
    if (k >= 1048576)   printf "%.1f GB", k/1048576
    else if (k >= 1024) printf "%.0f MB", k/1024
    else if (k > 0)     printf "%d KB", k
    else                printf "0 MB"
  }'
}

lpad() {  # sağa yaslı
  local s="$1" n=${#1}
  while [ "$n" -lt "$2" ]; do s=" $s"; n=$((n + 1)); done
  printf '%s' "$s"
}

rpad() {  # sola yaslı
  local s="$1" n=${#1}
  while [ "$n" -lt "$2" ]; do s="$s "; n=$((n + 1)); done
  printf '%s' "$s"
}

note() { [ -n "$WORK" ] && printf '%s  ' "$*" >> "$WORK/note"; }

notify() {
  has osascript && osascript -e "display notification \"$1\" with title \"CyberClean\" sound name \"Glass\"" >/dev/null 2>&1
}

pause() {
  [ "$INTERACTIVE" = 1 ] || return 0
  printf '\n  %sMenüye dönmek için Enter…%s' "$GRY" "$R"
  read -r _ || true
}

ask() {  # ask "soru" → e/E ise 0. -y bunu GEÇMEZ (kullanıcı verisi ve uygulama kapatma için)
  local a
  [ "$AUTO_YES" = 1 ] && return 1
  printf '%s %s[e/H]%s ' "$1" "$GRY" "$R"
  read -r a || return 1
  case "$a" in e|E|evet|Evet|EVET|y|Y|yes) return 0 ;; esac
  return 1
}

confirm() {  # genel onay: -y ile geçilir
  [ "$AUTO_YES" = 1 ] && return 0
  local a
  printf '%s %s[e/H]%s ' "$1" "$GRY" "$R"
  read -r a || return 1
  case "$a" in e|E|evet|Evet|EVET|y|Y|yes) return 0 ;; esac
  return 1
}

spin() {  # spin "etiket" komut…  — komutu arkada çalıştırıp dönen gösterge basar
  local label="$1" pid i=0
  local frames=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
  shift
  "$@" &
  pid=$!
  printf '\033[?25l'
  while kill -0 "$pid" 2>/dev/null; do
    printf '%s  %s%s%s %s' "$CLR" "$CYN" "${frames[$((i % 10))]}" "$R" "$label"
    i=$((i + 1))
    sleep 0.1
  done
  wait "$pid"
  printf '%s\033[?25h' "$CLR"
}

VOL="/"
[ -d /System/Volumes/Data ] && VOL="/System/Volumes/Data"
disk_avail_kb() { df -Pk "$VOL" 2>/dev/null | awk 'NR==2{print $4}'; }
disk_total_kb() { df -Pk "$VOL" 2>/dev/null | awk 'NR==2{print $2}'; }

app_running() { pgrep -f "/$1\.app/Contents/MacOS/" >/dev/null 2>&1; }

# ── Güvenlik kilidi ──────────────────────────────────────────────────
# Silinecek her yol buradan geçer. İzin listesinde olmayan hiçbir yol silinmez.
is_safe_path() {
  local p="$1"
  [ -n "$p" ] || return 1
  case "$p" in *"/../"* | *"/..") return 1 ;; esac
  # Mail'in açılan eklerden tuttuğu kopyalar (asıl ekler Mail'de kalır)
  case "$p" in "$HOME/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/"?*) return 0 ;; esac
  # Kural 1: sohbet geçmişi, ayar, oturum, şifre içerebilecek her şey kilitli
  case "$p" in
    *"/Preferences"* | *"/IndexedDB"* | *"/Local Storage"* | *"/Session Storage"* | *"/Cookies"* | \
    *"/History"* | *"/Login Data"* | *"/Messages"* | *"/Keychains"* | *"/Mail"* | *"/Mobile Documents"* | \
    *"/MobileSync"* | *"/Group Containers"* | *"/Containers/"* | *.plist | *.sqlite | *.db) return 1 ;;
  esac
  case "$p" in
    "$HOME/Library/Application Support/"*/*)
      case "${p##*/}" in
        Cache | "Code Cache" | GPUCache | DawnCache | DawnGraphiteCache | DawnWebGPUCache | \
        CacheStorage | ScriptCache | CachedData | CachedExtensionVSIXs | logs | \
        GrShaderCache | GraphiteDawnCache | ShaderCache) return 0 ;;
      esac
      return 1 ;;
    "$HOME/Library/Caches/"?* | "$HOME/Library/Logs/"?* | "$HOME/Library/Developer/"?* | \
    "$HOME/Library/iTunes/"?* | "$HOME/.Trash/"?*) return 0 ;;
    "$HOME/.npm/_cacache" | "$HOME/.npm/_logs" | "$HOME/.gradle/caches" | "$HOME/.cache/pip" | \
    "$HOME/.cache/uv" | "$HOME/.bun/install/cache" | "$HOME/.cargo/registry/cache" | \
    "$HOME/.yarn/berry/cache") return 0 ;;
    /Library/Caches/?* | /Library/Logs/DiagnosticReports/?* | /private/var/log/?*) return 0 ;;
  esac
  return 1
}

rm_path() {  # rm_path yol [sudo=1] — siler, doğrular, sonucu kaydeder
  local p="$1" err
  if ! is_safe_path "$p"; then
    echo "lock" >> "$WORK/res"
    return 1
  fi
  [ -e "$p" ] || [ -L "$p" ] || return 0
  if [ "$2" = 1 ]; then
    err=$(sudo -n rm -rf -- "$p" 2>&1 >/dev/null)
  else
    err=$(rm -rf -- "$p" 2>&1 >/dev/null)
  fi
  # Kural 3: gerçekten gitti mi?  Kural 5: korumalıysa zorlamadan geç
  if [ -e "$p" ] || [ -L "$p" ]; then
    case "$err" in
      *"not permitted"* | *"Permission denied"* | *"Read-only"*) echo "prot" >> "$WORK/res" ;;
      *) echo "fail" >> "$WORK/res" ;;
    esac
  else
    echo "ok" >> "$WORK/res"
  fi
  return 0
}

list_entries() {  # klasörün içindekileri (gizliler dahil) satır satır yazar
  local d="$1" e
  [ -d "$d" ] || return 0
  for e in "$d"/* "$d"/.[!.]* "$d"/..?*; do
    if [ -e "$e" ] || [ -L "$e" ]; then printf '%s\n' "$e"; fi
  done
}

measure_paths() {  # stdin'den gelen yolların toplam boyutu (KB)
  local arr=() p
  while IFS= read -r p; do [ -n "$p" ] && arr+=("$p"); done
  if [ ${#arr[@]} -eq 0 ]; then echo 0; return; fi
  if [ "$MEASURE_SUDO" = 1 ]; then
    sudo -n du -sk "${arr[@]}" 2>/dev/null | awk '{s+=$1} END{print s+0}'
  else
    du -sk "${arr[@]}" 2>/dev/null | awk '{s+=$1} END{print s+0}'
  fi
}

# ── Hedef listeleri ──────────────────────────────────────────────────
cache_keep() {  # ~/Library/Caches içinde dokunulmayacaklar
  case "$1" in
    # iCloud, Apple Kimliği, Bul, Cüzdan, Ev, Fotoğraf analizi, arka plan indirmeleri
    CloudKit | FamilyCircle | com.apple.bird | com.apple.akd | com.apple.nsurlsessiond | \
    com.apple.containermanagerd | com.apple.homed | com.apple.HomeKit | com.apple.passd | \
    com.apple.ap.adprivacyd | com.apple.findmy* | com.apple.icloud* | com.apple.iCloud* | \
    com.apple.cloud* | com.apple.Cloud* | com.apple.mediaanalysisd | com.apple.photoanalysisd | \
    com.apple.appstore* | com.apple.softwareupdate* | com.apple.Messages | com.apple.MobileSMS) return 0 ;;
    # silinince kendiliğinden geri gelmeyen tarayıcı motorları (test araçları)
    ms-playwright* | Cypress) return 0 ;;
    # kendi kategorilerinde temizleniyor
    Google | BraveSoftware | "Microsoft Edge" | Firefox | Mozilla | company.thebrowser.Browser | \
    Vivaldi | com.operasoftware.Opera | Chromium | com.apple.Safari) return 0 ;;
    Homebrew | pip | Yarn | CocoaPods | go-build | node-gyp | pnpm) return 0 ;;
  esac
  return 1
}

t_caches() {
  local e
  list_entries "$HOME/Library/Caches" | while IFS= read -r e; do
    cache_keep "${e##*/}" || printf '%s\n' "$e"
  done
}

browser_paths() {  # tek tarayıcının önbellek yolları
  local app cdir adir base prof c
  IFS='|' read -r app cdir adir <<< "$1"
  # macOS'un korumalı tuttuğu (okunamayan) klasörler hedeflenmez
  if [ -e "$HOME/Library/Caches/$cdir" ] && ls "$HOME/Library/Caches/$cdir" >/dev/null 2>&1; then
    printf '%s\n' "$HOME/Library/Caches/$cdir"
  fi
  [ -n "$adir" ] || return 0
  base="$HOME/Library/Application Support/$adir"
  [ -d "$base" ] || return 0
  for c in "${BROWSER_ROOT_CACHES[@]}"; do
    [ -e "$base/$c" ] && printf '%s\n' "$base/$c"
  done
  for prof in "$base" "$base"/*; do
    [ -d "$prof" ] || continue
    if [ "$prof" != "$base" ]; then
      case "${prof##*/}" in Default | "Profile "* | "Guest Profile" | "System Profile") ;; *) continue ;; esac
    fi
    for c in "${BROWSER_PROFILE_CACHES[@]}"; do
      [ -e "$prof/$c" ] && printf '%s\n' "$prof/$c"
    done
  done
}

electron_paths() {  # tek uygulamanın önbellek yolları
  local app dir base c
  IFS='|' read -r app dir <<< "$1"
  base="$HOME/Library/Application Support/$dir"
  [ -d "$base" ] || return 0
  for c in "${ELECTRON_CACHES[@]}"; do
    [ -e "$base/$c" ] && printf '%s\n' "$base/$c"
  done
}

t_browsers() { local e; for e in "${BROWSERS[@]}"; do browser_paths "$e"; done; }
t_apps() { local e; for e in "${ELECTRON_APPS[@]}"; do electron_paths "$e"; done; }

t_pkg() {
  local p
  for p in "$HOME/Library/Caches/"{Homebrew,pip,Yarn,CocoaPods,go-build,node-gyp,pnpm} \
           "$HOME/.npm/_cacache" "$HOME/.npm/_logs" "$HOME/.gradle/caches" \
           "$HOME/.cache/pip" "$HOME/.cache/uv" "$HOME/.bun/install/cache" \
           "$HOME/.cargo/registry/cache" "$HOME/.yarn/berry/cache"; do
    [ -e "$p" ] && printf '%s\n' "$p"
  done
}

t_dev() {
  local dev="$HOME/Library/Developer" x d f
  list_entries "$dev/Xcode/DerivedData"
  # DeviceSupport: en son kullanılan sürüm kalır, eskiler gider
  for x in "iOS DeviceSupport" "watchOS DeviceSupport" "tvOS DeviceSupport" \
           "visionOS DeviceSupport" "xrOS DeviceSupport" "macOS DeviceSupport"; do
    d="$dev/Xcode/$x"
    [ -d "$d" ] || continue
    ls -1t "$d" 2>/dev/null | sed 1d | while IFS= read -r f; do
      [ -n "$f" ] && printf '%s\n' "$d/$f"
    done
  done
  list_entries "$dev/CoreSimulator/Caches"
  for f in "$HOME/Library/iTunes/"*"Software Updates"/*.ipsw; do
    [ -e "$f" ] && printf '%s\n' "$f"
  done
}

t_logs() { list_entries "$HOME/Library/Logs"; }

MAIL_DL="$HOME/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"

t_xcarch() {  # 90 günden eski Xcode arşivleri
  local a="$HOME/Library/Developer/Xcode/Archives"
  [ -d "$a" ] || return 0
  find "$a" -mindepth 2 -maxdepth 2 -name '*.xcarchive' -mtime +90 2>/dev/null
}

t_mail() {
  ls "$MAIL_DL" >/dev/null 2>&1 || return 0
  list_entries "$MAIL_DL"
}

t_dl() {  # İndirilenler'e 90 günden önce gelmiş öğeler (ctime ≈ indirilme anı)
  local d="$HOME/Downloads"
  ls "$d" >/dev/null 2>&1 || return 0
  find "$d" -mindepth 1 -maxdepth 1 ! -name '.*' -ctime +90 2>/dev/null
}

t_system() {
  local e
  list_entries /Library/Caches | while IFS= read -r e; do
    case "${e##*/}" in com.apple.iconservices* | com.apple.amsengagementd*) continue ;; esac
    printf '%s\n' "$e"
  done
  list_entries /Library/Logs/DiagnosticReports
  for e in /private/var/log/*.gz /private/var/log/*.bz2 /private/var/log/asl/*.asl; do
    [ -e "$e" ] && printf '%s\n' "$e"
  done
}

t_trash() { list_entries "$HOME/.Trash"; }

targets_raw() {
  case "$1" in
    caches) t_caches ;;
    browsers) t_browsers ;;
    apps) t_apps ;;
    pkg) t_pkg ;;
    dev) t_dev ;;
    logs) t_logs ;;
    system) t_system ;;
    trash) t_trash ;;
    xcarch) t_xcarch ;;
    mail) t_mail ;;
    dl) t_dl ;;
  esac
}

not_excluded() {  # hariç tutulan yolları süzer
  if [ -s "$EXCL" ]; then
    awk 'NR == FNR { if ($0 != "") x[$0] = 1; next } !($0 in x)' "$EXCL" -
  else
    cat
  fi
}

targets() { targets_raw "$1" | not_excluded; }

# ── Kural 2: açık uygulama / kullanımdaki dosya tespiti ──────────────
# $WORK/gui   pid \t ad \t bundleID \t tür        (lsappinfo)
# $WORK/ps    pid ppid                             (ps)
# $WORK/open  yol \t pid \t komut                  (lsof)
# $WORK/busy  yol \t app|sys \t sahip \t bundleID  (atlanacaklar)

ANCESTORS=""
find_ancestors() {  # bu programı çalıştıran zincir (Terminal vb.) asla kapatılmaz
  local p=$$ k=0
  while [ -n "$p" ] && [ "$p" != 0 ] && [ "$p" != 1 ] && [ $k -lt 40 ]; do
    ANCESTORS="$ANCESTORS $p"
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    k=$((k + 1))
  done
}

scan_all() {
  : > "$WORK/gui"
  if has lsappinfo; then
    lsappinfo list 2>/dev/null | awk '
      function flush() { if (name != "" && pid != "") print pid "\t" name "\t" bid "\t" typ }
      /^ *[0-9]+\) "/ { flush(); name=$0; sub(/^ *[0-9]+\) "/, "", name); sub(/".*/, "", name); pid=""; bid=""; typ="" }
      /bundleID="/ { b=$0; sub(/.*bundleID="/, "", b); sub(/".*/, "", b); bid=b }
      /pid = [0-9]/ { p=$0; sub(/.*pid = /, "", p); sub(/[^0-9].*/, "", p); pid=p }
      / type="/ { t=$0; sub(/.* type="/, "", t); sub(/".*/, "", t); typ=t }
      END { flush() }' > "$WORK/gui"
  fi
  ps -axo pid=,ppid= 2>/dev/null > "$WORK/ps"
  : > "$WORK/open"
  if has lsof; then
    local pre=""
    sudo -n true 2>/dev/null && pre="sudo -n"
    $pre lsof -nP -w +c 0 -F pcn 2>/dev/null | awk -v h="$HOME/" '
      /^p/ { pid=substr($0, 2); next }
      /^c/ { cmd=substr($0, 2); next }
      /^n/ { n=substr($0, 2)
             if (index(n, h) == 1 || index(n, "/Library/") == 1 || index(n, "/private/var/log/") == 1)
               print n "\t" pid "\t" cmd }' | sort -u > "$WORK/open"
  fi
}

known_busy() {  # bilinen uygulamalar açıksa önbelleklerinin tamamı onlara ait sayılır
  local i e app
  for ((i = 0; i < N_CAT; i++)); do
    [ "${SEL[$i]}" = 1 ] || continue
    case "${CAT_IDS[$i]}" in
      browsers)
        for e in "${BROWSERS[@]}"; do
          app=${e%%|*}
          app_running "$app" && browser_paths "$e" | awk -v a="$app" '{print $0 "\tapp\t" a "\t"}'
        done ;;
      apps)
        for e in "${ELECTRON_APPS[@]}"; do
          app=${e%%|*}
          app_running "$app" && electron_paths "$e" | awk -v a="$app" '{print $0 "\tapp\t" a "\t"}'
        done ;;
      dev)
        for app in Xcode Simulator; do
          app_running "$app" && t_dev | awk -v a="$app" '{print $0 "\tapp\t" a "\t"}'
        done ;;
    esac
  done
}

find_busy() {  # stdin: hedef yollar → kullanımda olanlar
  awk -v guif="$WORK/gui" -v psf="$WORK/ps" -v openf="$WORK/open" -v anc="$ANCESTORS" \
      -v cache="$HOME/Library/Caches/" '
    BEGIN {
      FS = "\t"
      while ((getline l < guif) > 0) { split(l, a, "\t"); gname[a[1]] = a[2]; gbid[a[1]] = a[3]; gtyp[a[1]] = a[4]; if (a[3] != "") bidpid[a[3]] = a[1] }
      while ((getline l < psf) > 0) { split(l, a, " "); k = 0; for (j in a) k++; if (k >= 2) { ppid[a[1]] = a[2] } }
      n = 0
      while ((getline l < openf) > 0) { split(l, a, "\t"); n++; op[n] = a[1]; opid[n] = a[2]; ocmd[n] = a[3] }
      m = split(anc, x, " "); for (j = 1; j <= m; j++) isanc[x[j]] = 1
    }
    function gui_of(p,   k) { for (k = 0; k < 60 && p != "" && p != "0" && p != "1"; k++) { if (p in gname) return p; p = ppid[p] } return "" }
    function quittable(p) { return (p in gname) && gtyp[p] == "Foreground" && gname[p] != "Finder" && !(p in isanc) }
    function emit(t, p, fallback) {
      if (p != "" && quittable(p)) print t "\tapp\t" gname[p] "\t" gbid[p]
      else print t "\tsys\t" ((p != "") ? gname[p] : fallback) "\t"
    }
    {
      t = $0; if (t == "") next; done = 0
      if (index(t, cache) == 1) {
        base = substr(t, length(cache) + 1)
        for (b in bidpid) if (base == b || index(base, b ".") == 1) { emit(t, bidpid[b], ""); done = 1; break }
      }
      if (done) next
      tp = t "/"
      for (i = 1; i <= n; i++) if (op[i] == t || index(op[i], tp) == 1) { emit(t, gui_of(opid[i]), ocmd[i]); break }
    }'
}

compute_busy() {
  { known_busy; find_busy < "$WORK/tgt"; } |
    awk -F'\t' -v ef="$EXCL" 'BEGIN { while ((getline l < ef) > 0) x[l] = 1 } !($1 in x) && !seen[$1]++' > "$WORK/busy"
}

app_is_running() {  # ad bundleID
  has osascript || return 0
  local r
  if [ -n "$2" ]; then
    r=$(osascript -e "application id \"$2\" is running" 2>/dev/null)
  else
    r=$(osascript -e "application \"$1\" is running" 2>/dev/null)
  fi
  [ "$r" = "true" ]
}

quit_app() {  # ad bundleID — ⌘Q ile aynı: uygulamaya kibarca kapanmasını söyler
  if [ -n "$2" ]; then
    osascript -e "tell application id \"$2\" to quit" >/dev/null 2>&1
  else
    osascript -e "tell application \"$1\" to quit" >/dev/null 2>&1
  fi
}

prepare_busy() {
  local i id apps="" pretty="" name bid t still nsys
  : > "$WORK/busy"
  : > "$WORK/tgt"
  for ((i = 0; i < N_CAT; i++)); do
    [ "${SEL[$i]}" = 1 ] || continue
    id=${CAT_IDS[$i]}
    case "$id" in caches | browsers | apps | pkg | dev | logs | system) targets "$id" >> "$WORK/tgt" ;; esac
  done
  [ -s "$WORK/tgt" ] || return 0

  spin "Açık uygulamalar ve kullanımdaki dosyalar kontrol ediliyor…" scan_all
  compute_busy

  apps=$(awk -F'\t' '$2 == "app" { k = $3 "\t" $4; if (!s[k]++) print k }' "$WORK/busy")
  if [ -n "$apps" ]; then
    while IFS=$'\t' read -r name bid; do
      [ -n "$name" ] && pretty="${pretty:+$pretty, }$name"
    done <<< "$apps"
    printf '\n  %s!%s Açık uygulamalar: %s%s%s\n' "$YEL" "$R" "$B" "$pretty" "$R"
    printf '    %sAçıkken dosyalarını silmek bozulmaya ya da dosyaların hemen geri oluşmasına yol açar.%s\n' "$GRY" "$R"
    if [ "$AUTO_YES" = 1 ]; then
      printf '    %sOnay olmadan kapatılmaz — bunların dosyaları bu sefer atlanacak.%s\n' "$GRY" "$R"
    elif ask "    ⌘Q ile kapatılsın mı? İş bitince yeniden açılırlar."; then
      while IFS=$'\t' read -r name bid; do
        [ -n "$name" ] && quit_app "$name" "$bid"
      done <<< "$apps"
      t=0
      while [ $t -lt 40 ]; do
        still=""
        while IFS=$'\t' read -r name bid; do
          [ -n "$name" ] && app_is_running "$name" "$bid" && still=1
        done <<< "$apps"
        [ -z "$still" ] && break
        sleep 0.5
        t=$((t + 1))
      done
      while IFS=$'\t' read -r name bid; do
        [ -n "$name" ] || continue
        if app_is_running "$name" "$bid"; then
          printf '    %s%s kapanmadı — dosyaları atlanacak.%s\n' "$YEL" "$name" "$R"
        else
          REOPEN_APPS="$REOPEN_APPS$name"$'\t'"$bid"$'\n'
        fi
      done <<< "$apps"
      spin "Tekrar kontrol ediliyor…" scan_all
      compute_busy
    else
      printf '    %sTamam, bunların dosyaları bu sefer atlanacak.%s\n' "$GRY" "$R"
    fi
  fi
  nsys=$(awk -F'\t' '$2 == "sys"' "$WORK/busy" | wc -l | tr -d ' ')
  if [ "${nsys:-0}" -gt 0 ]; then
    printf '  %sℹ%s  %s öğe sistem/arka plan süreçlerince kullanılıyor — dokunulmayacak.\n' "$CYN" "$R" "$nsys"
  fi
}

reopen_apps() {
  [ -n "$REOPEN_APPS" ] || return 0
  local name bid
  while IFS=$'\t' read -r name bid; do
    [ -n "$name" ] || continue
    if [ -n "$bid" ]; then open -g -b "$bid" >/dev/null 2>&1; else open -g -a "$name" >/dev/null 2>&1; fi
  done <<< "$REOPEN_APPS"
  REOPEN_APPS=""
}

skip_busy() {  # stdin'den gelen yollardan kullanımda olanları çıkarır
  if [ -s "$WORK/busy" ]; then
    awk -F'\t' 'NR == FNR { b[$1] = 1; next } !($0 in b)' "$WORK/busy" -
  else
    cat
  fi
}

count_busy() {  # bir kategoride atlanan (kullanımdaki) öğe sayısı
  [ -s "$WORK/busy" ] || { echo 0; return; }
  targets "$1" | awk -F'\t' 'NR == FNR { b[$1] = 1; next } ($0 in b) { c++ } END { print c + 0 }' "$WORK/busy" -
}

# ── Komutla yapılan temizlikler ──────────────────────────────────────
trash_count() {
  has osascript || { echo ""; return; }
  osascript -e 'tell application "Finder" to count items of trash' 2>/dev/null
}

x_trash() {
  if has osascript; then
    osascript >/dev/null 2>&1 <<'APPLESCRIPT'
tell application "Finder"
	set w to warns before emptying of trash
	set warns before emptying of trash to false
	try
		empty trash
	end try
	set warns before emptying of trash to w
end tell
APPLESCRIPT
    local n
    n=$(trash_count)
    if [ "$n" = 0 ]; then note "Finder ile boşaltıldı · doğrulandı: 0 öğe"; else note "Finder ile boşaltıldı · ${n:-?} öğe kaldı"; fi
  fi
}

x_dev() {
  has xcode-select || return 0
  xcode-select -p >/dev/null 2>&1 || return 0
  xcrun --find simctl >/dev/null 2>&1 || return 0
  if app_running Xcode || app_running Simulator; then
    note "Xcode açık, simülatörlere dokunulmadı"
    return 0
  fi
  xcrun simctl delete unavailable >/dev/null 2>&1
  xcrun simctl --set previews delete all >/dev/null 2>&1
  note "kullanılmayan simülatörler silindi"
}

x_pkg() {
  local b brew=""
  for b in brew /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if command -v "$b" >/dev/null 2>&1; then brew=$(command -v "$b"); break; fi
  done
  if [ -n "$brew" ]; then
    HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 "$brew" cleanup -s --prune=all >/dev/null 2>&1
    note "brew cleanup"
  fi
  if has pnpm; then
    pnpm store prune >/dev/null 2>&1
    note "pnpm prune"
  fi
}

x_docker() {
  if ! has docker; then note "Docker yüklü değil"; return 0; fi
  if ! docker info >/dev/null 2>&1; then note "Docker çalışmıyor, atlandı"; return 0; fi
  local a b
  a=$(docker image prune -f 2>/dev/null | awk '/reclaimed/{print $NF}')
  b=$(docker builder prune -f 2>/dev/null | awk '/^Total/{print $NF}')
  note "imaj: ${a:-0B} · build cache: ${b:-0B}"
}

x_snapshots() {
  if ! has tmutil; then note "tmutil yok"; return 0; fi
  local d n=0 left
  for d in $(tmutil listlocalsnapshotdates / 2>/dev/null | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}$'); do
    sudo -n tmutil deletelocalsnapshots "$d" >/dev/null 2>&1 && n=$((n + 1))
  done
  left=$(tmutil listlocalsnapshotdates / 2>/dev/null | grep -cE '^[0-9]{4}-')
  if [ "$n" -gt 0 ]; then note "$n yerel kopya silindi · kalan: ${left:-0}"; else note "silinecek yerel kopya yok"; fi
}

to_trash() {  # to_trash yol — Çöp Kutusu'na taşır, doğrular
  local p="$1" base dest err
  case "$p" in "$HOME/Downloads/"?*) ;; *) echo "lock" >> "$WORK/res"; return 1 ;; esac
  [ -e "$p" ] || [ -L "$p" ] || return 0
  mkdir -p "$HOME/.Trash" 2>/dev/null
  base=${p##*/}
  dest="$HOME/.Trash/$base"
  [ -e "$dest" ] && dest="$HOME/.Trash/$base $(date +%H%M%S)-$RANDOM"
  err=$(mv -- "$p" "$dest" 2>&1 >/dev/null)
  if [ -e "$p" ] || [ -L "$p" ]; then
    case "$err" in
      *"not permitted"* | *"Permission denied"*) echo "prot" >> "$WORK/res" ;;
      *) echo "fail" >> "$WORK/res" ;;
    esac
  else
    echo "ok" >> "$WORK/res"
  fi
  return 0
}

x_dl() {
  if [ -n "$API_MODE" ]; then
    if [ "$DL_OK" != 1 ]; then note "onay verilmedi, dokunulmadı"; return 0; fi
  else
    ask "90 günden eski indirilenler Çöp Kutusu'na taşınsın mı? (geri alınabilir) [e/H] " || {
      note "onay verilmedi, dokunulmadı"; return 0; }
  fi
  targets dl | skip_busy | while IFS= read -r p; do to_trash "$p"; done
  note "Çöp Kutusu'na taşındı, geri alınabilir"
}

x_maint() {
  if has dscacheutil; then
    sudo -n dscacheutil -flushcache 2>/dev/null
    sudo -n killall -HUP mDNSResponder 2>/dev/null
  fi
  has purge && sudo -n purge 2>/dev/null
  has qlmanage && qlmanage -r cache >/dev/null 2>&1
  note "DNS yenilendi · RAM boşaltıldı · QuickLook sıfırlandı"
}

clean_cat() {  # clean_cat kimlik sudo(0/1)
  local id="$1" s="$2"
  case "$id" in
    dev) x_dev ;;
    pkg) x_pkg ;;
    trash) x_trash ;;
    docker) x_docker; return ;;
    snapshots) x_snapshots; return ;;
    maint) x_maint; return ;;
    dl) x_dl; return ;;
  esac
  targets "$id" | skip_busy | while IFS= read -r p; do rm_path "$p" "$s"; done
}

# ── Ölçüm ────────────────────────────────────────────────────────────
measure_cat() {  # KB yazar; ölçülemiyorsa -1
  case "$1" in
    trash)
      if ls "$HOME/.Trash" >/dev/null 2>&1; then t_trash | measure_paths; else echo -1; fi ;;
    docker | snapshots | maint) echo -1 ;;
    system)
      if sudo -n true 2>/dev/null; then t_system | MEASURE_SUDO=1 measure_paths; else t_system | measure_paths; fi ;;
    *) targets "$1" | measure_paths ;;
  esac
}

na_label() {
  local n
  case "$1" in
    trash)
      n=$(trash_count)
      if [ -z "$n" ]; then echo "?"; elif [ "$n" = 0 ]; then echo "boş"; else echo "$n öğe"; fi ;;
    docker)
      if ! has docker; then echo "yok"; elif docker info >/dev/null 2>&1; then echo "hazır"; else echo "kapalı"; fi ;;
    snapshots)
      n=0
      has tmutil && n=$(tmutil listlocalsnapshotdates / 2>/dev/null | grep -cE '^[0-9]{4}-')
      if [ "${n:-0}" -gt 0 ]; then echo "$n adet"; else echo "yok"; fi ;;
    maint) echo "bakım" ;;
    *) echo "—" ;;
  esac
}

measure_one() {
  local i="$1"
  SIZE[$i]=$(measure_cat "${CAT_IDS[$i]}")
  if [ "${SIZE[$i]}" = -1 ]; then
    LABEL[$i]=$(na_label "${CAT_IDS[$i]}")
  else
    LABEL[$i]=$(fmt_kb "${SIZE[$i]}")
  fi
}

measure_set() {  # measure_set all|sel
  local i k=0 n=0
  for ((i = 0; i < N_CAT; i++)); do
    if [ "$1" = all ] || [ "${SEL[$i]}" = 1 ]; then n=$((n + 1)); fi
  done
  printf '\033[?25l'
  for ((i = 0; i < N_CAT; i++)); do
    if [ "$1" = all ] || [ "${SEL[$i]}" = 1 ]; then
      k=$((k + 1))
      printf '%s  %s⠿%s Ölçülüyor %s(%d/%d)%s %s' "$CLR" "$CYN" "$R" "$GRY" "$k" "$n" "$R" "${CAT_NAMES[$i]}"
      measure_one "$i"
    fi
  done
  printf '%s\033[?25h' "$CLR"
}

# ── sudo ─────────────────────────────────────────────────────────────
start_sudo() {
  if ! sudo -n true 2>/dev/null; then
    printf '\n  🔒 Sistem bölümleri için Mac giriş şifren gerekiyor %s(yazarken görünmez)%s\n' "$GRY" "$R"
    sudo -v -p "     Şifre: " || return 1
  fi
  if [ -z "$SUDO_PID" ]; then
    ( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) &
    SUDO_PID=$!
  fi
  return 0
}

on_exit() {
  [ -t 1 ] && printf '\033[?25h'
  if [ -n "$SUDO_PID" ]; then
    kill "$SUDO_PID" 2>/dev/null
    sudo -k 2>/dev/null
  fi
  [ -n "$WORK" ] && rm -rf "$WORK"
}
trap on_exit EXIT
trap 'printf "\n\n  İptal edildi.\n"; exit 130' INT

# ── Geçmiş ───────────────────────────────────────────────────────────
log_history() {  # log_history mod kb
  mkdir -p "$DATA_DIR" 2>/dev/null
  printf '%s|%s|%s|%s\n' "$(date +%s)" "$(date '+%d.%m.%Y %H:%M')" "$1" "$2" >> "$HISTORY"
}

last_line() {
  if [ ! -s "$HISTORY" ]; then
    printf '  %sSon   henüz temizlik yapılmadı%s\n' "$GRY" "$R"
    return
  fi
  local ep dt mode kb total now days ago
  IFS='|' read -r ep dt mode kb <<< "$(tail -n 1 "$HISTORY")"
  total=$(awk -F'|' '{s+=$4} END{print s+0}' "$HISTORY")
  now=$(date +%s)
  days=$(((now - ep) / 86400))
  case $days in 0) ago="bugün" ;; 1) ago="dün" ;; *) ago="$days gün önce" ;; esac
  printf '  Son   %s %s(%s, %s)%s · %s%s%s açıldı   %sToplam: %s%s\n' \
    "$dt" "$GRY" "$ago" "$mode" "$R" "$GRN" "$(fmt_kb "$kb")" "$R" "$GRY" "$(fmt_kb "$total")" "$R"
}

history_view() {
  show_header
  printf '  %sGeçmiş%s\n\n' "$B" "$R"
  if [ ! -s "$HISTORY" ]; then
    printf '  %sHenüz kayıt yok.%s\n' "$GRY" "$R"
  else
    tail -n 15 "$HISTORY" | awk '{a[NR]=$0} END{for(i=NR;i>0;i--) print a[i]}' |
      while IFS='|' read -r _ dt mode kb; do
        printf '  %s  %s  %s%s%s\n' "$dt" "$(lpad "$(fmt_kb "$kb")" 9)" "$GRY" "$mode" "$R"
      done
  fi
  pause
}

# ── Ekranlar ─────────────────────────────────────────────────────────
show_header() {
  [ "$INTERACTIVE" = 1 ] && printf '\033[H\033[2J\033[3J'
  local total avail used pct fill i full="" empty="" col
  total=$(disk_total_kb)
  avail=$(disk_avail_kb)
  printf '\n  %s🧹  CYBERCLEAN%s  %sv%s%s\n' "$B" "$R" "$GRY" "$VERSION" "$R"
  printf '  %s%s%s\n' "$GRY" "$LINE" "$R"
  if [ -n "$total" ] && [ "$total" -gt 0 ] 2>/dev/null; then
    used=$((total - avail))
    pct=$((used * 100 / total))
    fill=$((pct * 30 / 100))
    col=$GRN
    [ $pct -ge 75 ] && col=$YEL
    [ $pct -ge 90 ] && col=$RED
    for ((i = 0; i < 30; i++)); do
      if [ $i -lt $fill ]; then full="$full█"; else empty="$empty░"; fi
    done
    printf '  Disk  %s%s%s%s%s%s %s%%   %s%s boş%s / %s\n' \
      "$col" "$full" "$R" "$GRY" "$empty" "$R" "$pct" "$B" "$(fmt_kb "$avail")" "$R" "$(fmt_kb "$total")"
  fi
  last_line
  printf '  %s%s%s\n\n' "$GRY" "$LINE" "$R"
}

menu_item() {
  printf '   %s%s%s  %s  %s%s%s\n' "$CYN$B" "$1" "$R" "$(rpad "$2" 17)" "$GRY" "$3" "$R"
}

analyze() {
  show_header
  printf '  %sAnaliz — hiçbir şey silinmez%s\n\n' "$B" "$R"
  measure_set all
  local i quick=0 all=0 mark bk kb
  for ((i = 0; i < N_CAT; i++)); do
    mark="  "
    [ "${CAT_QUICK[$i]}" = 1 ] && mark="${CYN}⚡${R}"
    printf '  %s %s  %s%s%s\n' "$mark" "$(lpad "${LABEL[$i]}" 9)" "$B" "${CAT_NAMES[$i]}" "$R"
    printf '  %s              %s%s\n' "$GRY" "${CAT_DESC[$i]}" "$R"
    if [ "${SIZE[$i]}" -gt 0 ] 2>/dev/null; then
      all=$((all + SIZE[i]))
      [ "${CAT_QUICK[$i]}" = 1 ] && quick=$((quick + SIZE[i]))
    fi
  done
  printf '\n  %s%s%s\n' "$GRY" "$LINE" "$R"
  printf '  %s⚡ Hızlı temizlik:%s %s%s%s     %sDerin temizlik:%s %s%s%s %s(+ ölçülemeyenler)%s\n' \
    "$B" "$R" "$GRN$B" "$(fmt_kb "$quick")" "$R" "$B" "$R" "$GRN$B" "$(fmt_kb "$all")" "$R" "$GRY" "$R"

  bk="$HOME/Library/Application Support/MobileSync/Backup"
  if [ -d "$bk" ]; then
    if ls "$bk" >/dev/null 2>&1; then
      kb=$(du -sk "$bk" 2>/dev/null | awk '{print $1}')
      printf '\n  %sℹ%s  iPhone/iPad yedekleri: %s%s%s %s— silinmez (Finder › cihaz › Yedekleri Yönet)%s\n' \
        "$CYN" "$R" "$B" "$(fmt_kb "$kb")" "$R" "$GRY" "$R"
    else
      printf '\n  %sℹ%s  iPhone/iPad yedekleri ölçülemedi %s(Terminal için Tam Disk Erişimi gerekir)%s\n' "$CYN" "$R" "$GRY" "$R"
    fi
  fi
  if ! ls "$HOME/.Trash" >/dev/null 2>&1; then
    printf '  %sℹ%s  %sİpucu: Sistem Ayarları › Gizlilik ve Güvenlik › Tam Disk Erişimi › Terminal açılırsa%s\n' "$CYN" "$R" "$GRY" "$R"
    printf '     %sSafari önbelleği ve Çöp Kutusu da tam ölçülür.%s\n' "$GRY" "$R"
  fi
  pause
}

do_clean() {  # SEL dizisindeki kategorileri temizler; $1 = geçmişe yazılacak mod adı
  local mode="$1" i id cnt=0 total=0 need_sudo=0 trash_i=-1 before_free after_free
  local freed_total=0 after freed cell note nok nprot nbusy t_ok=0 t_prot=0 t_busy=0 gain

  if [ "$MEASURED" != 1 ]; then
    printf '\n'
    measure_set sel
  fi
  MEASURED=0

  for ((i = 0; i < N_CAT; i++)); do
    [ "${CAT_IDS[$i]}" = trash ] && trash_i=$i
    [ "${SEL[$i]}" = 1 ] || continue
    cnt=$((cnt + 1))
    [ "${SIZE[$i]}" -gt 0 ] 2>/dev/null && total=$((total + SIZE[i]))
    [ "${CAT_SUDO[$i]}" = 1 ] && need_sudo=1
  done
  if [ $cnt -eq 0 ]; then
    printf '  Hiçbir kategori seçilmedi.\n'
    pause
    return
  fi

  printf '  %sTemizlenecek%s %s(bu sırayla)%s\n\n' "$B" "$R" "$GRY" "$R"
  for ((i = 0; i < N_CAT; i++)); do
    [ "${SEL[$i]}" = 1 ] || continue
    if [ "$i" = "$trash_i" ]; then
      printf '    %s  %s  %s← ayrıca sorulacak%s\n' "$(lpad "${LABEL[$i]}" 9)" "${CAT_NAMES[$i]}" "$GRY" "$R"
    else
      printf '    %s  %s\n' "$(lpad "${LABEL[$i]}" 9)" "${CAT_NAMES[$i]}"
    fi
  done
  printf '\n    %s%s%s %stoplam (tahmini)%s\n\n' "$GRN$B" "$(lpad "$(fmt_kb "$total")" 9)" "$R" "$GRY" "$R"

  if ! confirm "  Başlansın mı?"; then
    printf '  Vazgeçildi.\n'
    pause
    return
  fi

  WORK=$(mktemp -d "${TMPDIR:-/tmp}/mactemizlik.XXXXXX")

  if [ $need_sudo = 1 ] && ! start_sudo; then
    printf '  %s!%s Şifre alınamadı — 🔒 bölümler atlanıyor.\n' "$YEL" "$R"
    for ((i = 0; i < N_CAT; i++)); do
      [ "${CAT_SUDO[$i]}" = 1 ] && SEL[$i]=0
    done
  fi

  # Kural 1: kullanıcı verisi (Çöp Kutusu) sadece açık onayla, en son
  local trash_note=""
  if [ "$trash_i" -ge 0 ] && [ "${SEL[$trash_i]}" = 1 ]; then
    if [ "${SIZE[$trash_i]}" = 0 ] || [ "${LABEL[$trash_i]}" = "boş" ]; then
      SEL[$trash_i]=0
      trash_note="zaten boş"
    elif [ "$AUTO_YES" = 1 ]; then
      SEL[$trash_i]=0
      trash_note="onay gerekiyor, -y ile atlandı"
    else
      printf '\n  ✋ %sÇöp Kutusu%s: %s%s%s — bunlar senin attığın dosyalar, kalıcı silinir, geri alınamaz.\n' \
        "$B" "$R" "$B" "${LABEL[$trash_i]}" "$R"
      if ask "     Boşaltılsın mı?"; then
        trash_note=""
      else
        SEL[$trash_i]=0
        trash_note="onay verilmedi, dokunulmadı"
      fi
    fi
  fi

  # Kural 2: açık uygulamalar
  find_ancestors
  prepare_busy

  # Kural 4: güvenli klasörde ol
  cd "$HOME" 2>/dev/null || cd /

  before_free=$(disk_avail_kb)
  printf '\n'
  for ((i = 0; i < N_CAT; i++)); do
    id=${CAT_IDS[$i]}
    if [ "${SEL[$i]}" != 1 ]; then
      if [ "$id" = trash ] && [ -n "$trash_note" ]; then
        printf '  %s–%s %s  %s  %s%s%s\n' "$GRY" "$R" "$(lpad "atlandı" 9)" "${CAT_NAMES[$i]}" "$GRY" "$trash_note" "$R"
      fi
      continue
    fi
    : > "$WORK/note"
    : > "$WORK/res"
    nbusy=$(count_busy "$id")
    spin "${CAT_NAMES[$i]}…" clean_cat "$id" "${CAT_SUDO[$i]}"
    nok=$(grep -c '^ok$' "$WORK/res" 2>/dev/null)
    nprot=$(grep -cE '^(prot|fail|lock)$' "$WORK/res" 2>/dev/null)
    t_ok=$((t_ok + ${nok:-0}))
    t_prot=$((t_prot + ${nprot:-0}))
    t_busy=$((t_busy + ${nbusy:-0}))
    note=$(cat "$WORK/note")
    [ "${nok:-0}" -gt 0 ] && note="$note${nok} silindi  "
    [ "${nprot:-0}" -gt 0 ] && note="$note${nprot} korumalı, atlandı  "
    [ "${nbusy:-0}" -gt 0 ] && note="$note${nbusy} kullanımda, atlandı  "
    if [ "${SIZE[$i]}" -ge 0 ] 2>/dev/null; then
      after=$(measure_cat "$id")
      [ "$after" -ge 0 ] 2>/dev/null || after=0
      freed=$((SIZE[i] - after))
      [ $freed -lt 0 ] && freed=0
      freed_total=$((freed_total + freed))
      cell=$(fmt_kb "$freed")
    else
      cell="tamam"
    fi
    printf '  %s✓%s %s  %s  %s%s%s\n' "$GRN" "$R" "$(lpad "$cell" 9)" "${CAT_NAMES[$i]}" "$GRY" "$note" "$R"
  done
  after_free=$(disk_avail_kb)

  reopen_apps

  gain=$((after_free - before_free))
  printf '\n  %s%s%s\n' "$GRY" "$LINE" "$R"
  if [ $freed_total -lt 1024 ] && [ $gain -lt 1024 ]; then
    printf '  ✨ %sZaten tertemizdi.%s\n' "$B" "$R"
  else
    printf '  ✨ %sTemizlendi: %s%s%s\n' "$B" "$GRN" "$(fmt_kb "$freed_total")" "$R"
  fi
  printf '     %sDoğrulama:%s %s%d öğe silindi%s' "$GRY" "$R" "$GRN" "$t_ok" "$R"
  [ $t_prot -gt 0 ] && printf ' · %s%d korumalı (macOS izin vermedi, zorlanmadı)%s' "$YEL" "$t_prot" "$R"
  [ $t_busy -gt 0 ] && printf ' · %s%d kullanımda (atlandı)%s' "$YEL" "$t_busy" "$R"
  printf '\n'
  printf '     %sBoş alan (df):%s %s → %s%s%s' "$GRY" "$R" "$(fmt_kb "$before_free")" "$B" "$(fmt_kb "$after_free")" "$R"
  [ $gain -gt 0 ] && printf ' %s(+%s)%s' "$GRN" "$(fmt_kb "$gain")" "$R"
  printf '\n'
  if [ -n "$ORIG_PWD" ] && [ ! -d "$ORIG_PWD" ]; then
    printf '\n  %s!%s Terminal'"'"'de bulunduğun klasör silindi — önce %scd ~%s yaz.\n' "$YEL" "$R" "$B" "$R"
  fi

  if [ "$gain" -gt "$freed_total" ] 2>/dev/null; then freed_total=$gain; fi
  log_history "$mode" "$freed_total"
  notify "$(fmt_kb "$freed_total") yer açıldı"
  rm -rf "$WORK"
  WORK=""
  pause
}

select_quick() { local i; for ((i = 0; i < N_CAT; i++)); do SEL[$i]=${CAT_QUICK[$i]}; done; }
select_all() { local i; for ((i = 0; i < N_CAT; i++)); do SEL[$i]=1; done; }

custom() {
  show_header
  measure_set all
  select_quick
  local i line tok idx total box any
  while true; do
    show_header
    printf '  %sTemizlenecekleri seç%s\n\n' "$B" "$R"
    total=0
    for ((i = 0; i < N_CAT; i++)); do
      if [ "${SEL[$i]}" = 1 ]; then
        box="${GRN}[x]${R}"
        [ "${SIZE[$i]}" -gt 0 ] 2>/dev/null && total=$((total + SIZE[i]))
      else
        box="${GRY}[ ]${R}"
      fi
      printf '   %s %s  %s  %s\n' "$box" "$(lpad $((i + 1)) 2)" "$(lpad "${LABEL[$i]}" 9)" "${CAT_NAMES[$i]}"
    done
    printf '\n   Seçili: %s%s%s   %s🔒 şifre ister · ✋ ayrıca onay ister%s\n\n' "$GRN$B" "$(fmt_kb "$total")" "$R" "$GRY" "$R"
    printf '   %sNumara yaz → seç/kaldır (örn: 3 8 10) · h = hepsi · s = hiçbiri%s\n' "$GRY" "$R"
    printf '   %sEnter = temizle · 0 = geri%s\n   › ' "$GRY" "$R"
    read -r line || return 0
    case "$line" in
      "")
        any=0
        for ((i = 0; i < N_CAT; i++)); do [ "${SEL[$i]}" = 1 ] && any=1; done
        [ $any = 1 ] || continue
        printf '\n'
        MEASURED=1
        do_clean "seçmeli"
        return ;;
      0 | q | Q) return ;;
      h | H) select_all ;;
      s | S) for ((i = 0; i < N_CAT; i++)); do SEL[$i]=0; done ;;
      *)
        for tok in ${line//,/ }; do
          case "$tok" in "" | *[!0-9]*) continue ;; esac
          idx=$((10#$tok - 1))
          if [ $idx -ge 0 ] && [ $idx -lt $N_CAT ]; then
            if [ "${SEL[$idx]}" = 1 ]; then SEL[$idx]=0; else SEL[$idx]=1; fi
          fi
        done ;;
    esac
  done
}

big_files() {
  show_header
  local tmp n=0 kb p short sel
  local paths=()
  tmp=$(mktemp "${TMPDIR:-/tmp}/mactemizlik.XXXXXX")
  printf '  %s500 MB üstü dosyalar%s %s— hiçbir şey silinmez, sadece listelenir%s\n' "$B" "$R" "$GRY" "$R"
  printf '  %s(Birkaç dakika sürebilir. macOS klasör izni sorarsa İzin Ver de, Reddet de olur.)%s\n\n' "$GRY" "$R"
  spin "Ana klasör taranıyor…" sh -c '
    find "$1" -xdev \( -path "$1/.Trash" -o -path "$1/Library/CloudStorage" \) -prune -o \
      -type f -size +500M -exec du -k {} + 2>/dev/null |
      awk -F "\t" "\$1 >= 512000" | sort -rn | head -n 25 > "$2"' _ "$HOME" "$tmp"
  while IFS=$'\t' read -r kb p; do
    [ -n "$p" ] || continue
    n=$((n + 1))
    paths+=("$p")
    case "$p" in "$HOME"/*) short="~${p#"$HOME"}" ;; *) short=$p ;; esac
    if [ ${#short} -gt 62 ]; then short="…${short: -61}"; fi
    printf '   %s  %s  %s\n' "$(lpad "$n" 2)" "$(lpad "$(fmt_kb "$kb")" 8)" "$short"
  done < "$tmp"
  rm -f "$tmp"
  if [ $n -eq 0 ]; then
    printf '  %s500 MB üstü dosya bulunamadı.%s\n' "$GRN" "$R"
    pause
    return
  fi
  [ "$INTERACTIVE" = 1 ] || return 0
  while true; do
    printf '\n  %sFinder’da göstermek için numara yaz · Enter = menü%s\n  › ' "$GRY" "$R"
    read -r sel || return 0
    [ -n "$sel" ] || return 0
    case "$sel" in *[!0-9]*) continue ;; esac
    if [ "$sel" -ge 1 ] && [ "$sel" -le $n ]; then
      open -R "${paths[$((sel - 1))]}" 2>/dev/null
    fi
  done
}

usage() {
  cat <<EOF
CyberClean v$VERSION

  temizle              menü
  temizle hizli        güvenli kategoriler (şifre istemez)
  temizle derin        hepsi: + sistem, Time Machine yerel kopyaları, bakım
  temizle analiz       sadece ölçer, hiçbir şey silmez
  temizle buyuk        500 MB üstü dosyaları listeler
  temizle gecmis       önceki temizlikler
  -y                   onay sormadan çalış (Çöp Kutusu ve açık uygulamalar yine atlanır)
EOF
}

menu() {
  INTERACTIVE=1
  local ch
  while true; do
    show_header
    menu_item 1 "Hızlı temizlik" "güvenli kategoriler · şifre istemez"
    menu_item 2 "Analiz" "hiçbir şey silmeden ölçer"
    menu_item 3 "Seçerek temizle" "kategori kategori sen seç"
    menu_item 4 "Derin temizlik" "hepsi + sistem + Time Machine · şifre ister"
    menu_item 5 "Büyük dosyalar" "500 MB üstü dosyaları bul"
    menu_item 6 "Geçmiş" "önceki temizlikler"
    menu_item 0 "Çıkış" ""
    printf '\n   › '
    read -r -n 1 ch || { printf '\n'; exit 0; }
    printf '\n'
    case "$ch" in
      1) show_header; select_quick; do_clean "hızlı" ;;
      2) analyze ;;
      3) custom ;;
      4) show_header; select_all; do_clean "derin" ;;
      5) big_files ;;
      6) history_view ;;
      0 | q | Q) printf '\n  Temiz iş. 👋\n\n'; exit 0 ;;
    esac
  done
}

# ── Uygulama (CyberClean.app) arayüzü ─────────────────────────────
# Satır satır, sekmeyle ayrılmış çıktı verir; uygulama bunu okur.
api_set_sel() {
  local i id
  for ((i = 0; i < N_CAT; i++)); do
    SEL[$i]=0
    for id in "$@"; do
      if [ "${CAT_IDS[$i]}" = "$id" ]; then
        # root olarak yalnızca sistem bölümleri
        if [ "$(id -u)" -ne 0 ] || [ "${CAT_SUDO[$i]}" = 1 ]; then SEL[$i]=1; fi
      fi
    done
  done
}

api_name() { local n="$1"; n=${n% 🔒}; n=${n% ✋}; printf '%s' "$n"; }

api_targets() {  # seçili, yol tabanlı kategorilerin hedefleri → $WORK/tgt
  local i
  : > "$WORK/tgt"
  for ((i = 0; i < N_CAT; i++)); do
    [ "${SEL[$i]}" = 1 ] || continue
    case "${CAT_IDS[$i]}" in caches | browsers | apps | pkg | dev | xcarch | mail | logs | system | dl) targets "${CAT_IDS[$i]}" >> "$WORK/tgt" ;; esac
  done
}

api_olc() {
  local i
  printf 'DISK\t%s\t%s\n' "$(disk_total_kb)" "$(disk_avail_kb)"
  for ((i = 0; i < N_CAT; i++)); do
    measure_one "$i"
    printf 'CAT\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${CAT_IDS[$i]}" "$(api_name "${CAT_NAMES[$i]}")" \
      "${CAT_DESC[$i]}" "${CAT_QUICK[$i]}" "${CAT_SUDO[$i]}" "${SIZE[$i]}" "${LABEL[$i]}"
  done
}

api_mesgul() {  # açık uygulamalar: APP ad bundleID / SYS sayı
  api_set_sel "$@"
  find_ancestors
  api_targets
  if [ -s "$WORK/tgt" ]; then scan_all; compute_busy; else : > "$WORK/busy"; fi
  awk -F'\t' '$2 == "app" { k = $3 "\t" $4; if (!s[k]++) print "APP\t" k }
              $2 == "sys" { n++ } END { print "SYS\t" n + 0 }' "$WORK/busy"
}

api_temizle() {  # kategorileri sırayla temizler: START / DONE olayları
  local cop=0 a i id nbusy nok nprot after freed note
  local ids=()
  for a in "$@"; do
    case "$a" in --cop-onay) cop=1 ;; --dl-onay) DL_OK=1 ;; *) ids+=("$a") ;; esac
  done
  api_set_sel "${ids[@]}"
  find_ancestors
  api_targets
  if [ -s "$WORK/tgt" ]; then scan_all; compute_busy; else : > "$WORK/busy"; fi
  cd "$HOME" 2>/dev/null || cd /
  for ((i = 0; i < N_CAT; i++)); do
    [ "${SEL[$i]}" = 1 ] || continue
    id=${CAT_IDS[$i]}
    if [ "$id" = trash ] && [ $cop != 1 ]; then
      printf 'DONE\ttrash\t0\t0\t0\t0\tonay verilmedi, dokunulmadı\n'
      continue
    fi
    printf 'START\t%s\n' "$id"
    measure_one "$i"
    : > "$WORK/note"
    : > "$WORK/res"
    nbusy=$(count_busy "$id")
    clean_cat "$id" "${CAT_SUDO[$i]}" >/dev/null 2>&1
    nok=$(grep -c '^ok$' "$WORK/res" 2>/dev/null)
    nprot=$(grep -cE '^(prot|fail|lock)$' "$WORK/res" 2>/dev/null)
    freed=0
    if [ "${SIZE[$i]}" -ge 0 ] 2>/dev/null; then
      after=$(measure_cat "$id")
      [ "$after" -ge 0 ] 2>/dev/null || after=0
      freed=$((SIZE[i] - after))
      [ $freed -lt 0 ] && freed=0
    fi
    note=$(sed 's/  *$//' "$WORK/note")
    printf 'DONE\t%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$freed" "${nok:-0}" "${nprot:-0}" "${nbusy:-0}" "$note"
  done
}

api_buyuk() {
  find "$HOME" -xdev \( -path "$HOME/.Trash" -o -path "$HOME/Library/CloudStorage" \) -prune -o \
    -type f -size +500M -exec du -k {} + 2>/dev/null |
    awk -F'\t' '$1 >= 512000 { print "BIG\t" $1 "\t" $2 }' | sort -t$'\t' -k2,2nr | head -n 50
}

api_detay() {  # bir kategorinin içindekiler: ITEM kb yol hariç(0/1)
  local p kb ex
  targets_raw "$1" | while IFS= read -r p; do
    kb=$(du -sk "$p" 2>/dev/null | awk '{print $1}')
    ex=0
    if [ -s "$EXCL" ] && grep -Fxq -- "$p" "$EXCL"; then ex=1; fi
    printf 'ITEM\t%s\t%s\t%s\n' "${kb:-0}" "$p" "$ex"
  done | sort -t$'\t' -k2,2nr | head -n 80
}

api_main() {
  local sub="$1"
  shift
  AUTO_YES=1
  API_MODE=1
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/mactemizlik.XXXXXX")
  case "$sub" in
    olc) api_olc ;;
    disk) printf 'DISK\t%s\t%s\n' "$(disk_total_kb)" "$(disk_avail_kb)" ;;
    mesgul) api_mesgul "$@" ;;
    temizle) api_temizle "$@" ;;
    buyuk) api_buyuk ;;
    detay) api_detay "$1" ;;
    gecmis) [ -s "$HISTORY" ] && tail -n 30 "$HISTORY" | awk -F'|' '{ print "H\t" $2 "\t" $3 "\t" $4 }' ;;
    kaydet) log_history "$1" "$2" ;;
    *) printf 'ERR\tbilinmeyen komut: %s\n' "$sub"; return 1 ;;
  esac
  return 0
}

if [ "$1" = "--api" ]; then
  shift
  api_main "$@"
  exit $?
fi

# ── Giriş ────────────────────────────────────────────────────────────
if [ "$MT_APP" = 1 ]; then
  printf '\033]0;CyberClean\007'
  printf '\033[8;42;100t'
fi

CMD=""
for a in "$@"; do
  case "$a" in
    -y | --yes | --evet) AUTO_YES=1 ;;
    -h | --help | yardim | yardım) usage; exit 0 ;;
    -v | --version) echo "CyberClean v$VERSION"; exit 0 ;;
    *) CMD="$a" ;;
  esac
done

case "$CMD" in
  "") menu ;;
  hizli | hızlı | quick) show_header; select_quick; do_clean "hızlı" ;;
  derin | deep) show_header; select_all; do_clean "derin" ;;
  analiz | analyze) analyze ;;
  buyuk | büyük | big) big_files ;;
  gecmis | geçmiş | history) history_view ;;
  *) usage; exit 1 ;;
esac
