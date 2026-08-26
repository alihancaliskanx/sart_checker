#!/usr/bin/env bash
# sart_checker — ortak fonksiyonlar ve ayarlar.
# Bu dosya tek başına çalıştırılmaz, diğer betikler tarafından "source" edilir.

SART_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SART_COMMON_DIR/.." && pwd)"

CONFIG_DIR="$PROJECT_DIR/config"
DATA_DIR="$PROJECT_DIR/data"
PDF_DIR="$PROJECT_DIR/sartnameler"
LOG_DIR="$PROJECT_DIR/log"

SOURCES_FILE="$CONFIG_DIR/sources.conf"
SETTINGS_FILE="$CONFIG_DIR/settings.conf"
HASH_FILE="$DATA_DIR/hashes.txt"
LOG_FILE="$LOG_DIR/sart_checker.log"
LOG_PREFIX="[sart_checker]"

# ---------------------------------------------------------------------------
# Varsayılan ayarlar — config/settings.conf içinden ezilebilir.
# ---------------------------------------------------------------------------
BASE_URL="https://www.teknofest.org"
USER_AGENT="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
PROXY=""                  # Örn: "http://192.168.49.1:8000" — boşsa doğrudan bağlanılır
CURL_PAGE_TIMEOUT=30      # Yarışma sayfası indirme zaman aşımı (sn)
CURL_PDF_TIMEOUT=120      # PDF indirme zaman aşımı (sn)
CURL_RETRY=2
NOTIFY_TIMEOUT_MS=10000   # Bildirim ekranda kalma süresi (ms) — 10 sn
NOTIFY_MAX_WAIT_SEC=90    # Butonlu bildirimde en fazla beklenecek süre (sn)
NOTIFY_ACTION_LABEL="Güncelini Çek"
TIMER_INTERVAL="1h"       # systemd timer kontrol aralığı (setup.sh kullanır)

[[ -f "$SETTINGS_FILE" ]] && source "$SETTINGS_FILE"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

# ---------------------------------------------------------------------------
# Loglama — dosyaya ve journald'a renksiz, terminale renkli yazar.
# Tüm log çıktısı stderr'e gider ki fonksiyonların stdout dönüşleri kirlenmesin.
# ---------------------------------------------------------------------------
_log() {
  local level="$1" color="$2"; shift 2
  local line="$LOG_PREFIX [$level] $(date '+%Y-%m-%d %H:%M:%S') — $*"
  mkdir -p "$LOG_DIR" 2>/dev/null || true
  printf '%s\n' "$line" >>"$LOG_FILE" 2>/dev/null || true
  if [[ -t 2 ]]; then printf '%b\n' "${color}${line}${NC}" >&2; else printf '%s\n' "$line" >&2; fi
}
log_info()  { _log "INFO " "$GREEN"  "$@"; }
log_warn()  { _log "WARN " "$YELLOW" "$@"; }
log_error() { _log "ERROR" "$RED"    "$@"; }
log_step()  { _log "ADIM " "$BLUE"   "$@"; }

die() { log_error "$@"; exit 1; }

ensure_dirs() { mkdir -p "$CONFIG_DIR" "$DATA_DIR" "$PDF_DIR" "$LOG_DIR"; }

# ---------------------------------------------------------------------------
# Bağımlılık kontrolü — check_deps curl sha256sum ...
# ---------------------------------------------------------------------------
check_deps() {
  local missing=()
  for cmd in "$@"; do
    command -v "$cmd" &>/dev/null || missing+=("$cmd")
  done
  if ((${#missing[@]})); then
    log_error "Eksik komut(lar): ${missing[*]}"
    log_error "Kurulum için: ./setup.sh (bağımlılıkları listeler)"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Masaüstü bildirimi için DBUS/DISPLAY ortamını hazırlar (systemd timer'dan
# çalışırken bu değişkenler boş olabilir).
# ---------------------------------------------------------------------------
setup_display_env() {
  local uid; uid="$(id -u)"
  [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]] && export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus"

  # Wayland oturumunda DISPLAY gerekmez; yine de X11 için tahmin ediyoruz.
  if [[ -z "${WAYLAND_DISPLAY:-}" && -z "${DISPLAY:-}" ]]; then
    local x_sock
    x_sock=$(find /tmp/.X11-unix -name "X*" -type s 2>/dev/null | sort | head -n 1)
    if [[ -n "$x_sock" ]]; then export DISPLAY=":$(basename "$x_sock" | sed 's/X//')"; else export DISPLAY=":0"; fi
  fi

  if [[ -z "${XAUTHORITY:-}" ]]; then
    local xauth_file
    xauth_file=$(find "/run/user/$uid/" -maxdepth 1 -name "xauth_*" 2>/dev/null | head -n 1)
    if [[ -n "$xauth_file" ]]; then export XAUTHORITY="$xauth_file"
    elif [[ -f "$HOME/.Xauthority" ]]; then export XAUTHORITY="$HOME/.Xauthority"; fi
  fi
}

# ---------------------------------------------------------------------------
# Bildirimler
# ---------------------------------------------------------------------------
notify() { # notify <urgency> <icon> <başlık> <gövde>
  local urgency="$1" icon="$2" title="$3" body="$4"
  if notify-send --urgency="$urgency" --app-name="sart_checker" --icon="$icon" \
       --expire-time="$NOTIFY_TIMEOUT_MS" "$title" "$body" 2>/dev/null; then
    log_info "Bildirim gönderildi: $title"
  else
    log_warn "Bildirim gönderilemedi (DBUS/DISPLAY sorunu olabilir)."
  fi
}

# Butonlu bildirim. Kullanıcı butona basarsa stdout'a aksiyon anahtarını yazar.
# -A parametresi notify-send'i bekletir; NOTIFY_TIMEOUT_MS dolunca bildirim
# kapanır. Bildirim sunucusu kalıcı bildirim gösteriyorsa NOTIFY_MAX_WAIT_SEC
# sınırı devreye girer.
notify_action() { # notify_action <başlık> <gövde> <aksiyon_etiketi>
  local title="$1" body="$2" label="$3" out=""
  out=$(timeout "$NOTIFY_MAX_WAIT_SEC" notify-send --urgency=critical --app-name="sart_checker" \
        --icon=dialog-warning --expire-time="$NOTIFY_TIMEOUT_MS" \
        --action="update=$label" "$title" "$body" 2>/dev/null) || true
  printf '%s' "${out//[$'\n\r']/}"
}

# ---------------------------------------------------------------------------
# Kaynak listesi — config/sources.conf, satır formatı: SAYFA_URL|DOSYA_ADI
# ---------------------------------------------------------------------------
read_sources() {
  [[ -f "$SOURCES_FILE" ]] || { log_error "Kaynak dosyası yok: $SOURCES_FILE"; return 1; }
  grep -vE '^[[:space:]]*(#|$)' "$SOURCES_FILE" || true
}

source_count() { read_sources | wc -l; }

source_url_of() { # source_url_of <dosya_adı>
  read_sources | awk -F'|' -v n="$1" '$2==n {print $1; f=1; exit} END{exit !f}'
}

# ---------------------------------------------------------------------------
# İndirme yardımcıları
# ---------------------------------------------------------------------------
_curl() {
  local -a args=(-sL -A "$USER_AGENT" --retry "$CURL_RETRY" --retry-delay 2 --connect-timeout 15)
  [[ -n "${PROXY:-}" ]] && args+=(--proxy "$PROXY")
  curl "${args[@]}" "$@"
}

# Yarışma sayfasındaki güncel PDF bağlantısını bulur, mutlak URL döner.
# Dönüş kodları: 1 = sayfaya erişilemedi, 2 = sayfada PDF linki yok
find_pdf_url() { # find_pdf_url <sayfa_url>
  local page_url="$1" html pdf
  html=$(_curl --max-time "$CURL_PAGE_TIMEOUT" "$page_url") || return 1
  [[ -n "$html" ]] || return 1

  pdf=$(printf '%s' "$html" | grep -oP 'href=["'"'"']\K[^"'"'"']+/media/upload/[^"'"'"']+\.pdf' | head -n 1 || true)
  [[ -z "$pdf" ]] && pdf=$(printf '%s' "$html" | grep -oP 'href=["'"'"']\K[^"'"'"']+\.pdf' | head -n 1 || true)
  [[ -z "$pdf" ]] && return 2

  pdf="${pdf//&amp;/&}"
  case "$pdf" in
    http*) : ;;
    //*)   pdf="https:$pdf" ;;
    /*)    pdf="$BASE_URL$pdf" ;;
    *)     pdf="$BASE_URL/$pdf" ;;
  esac
  printf '%s\n' "$pdf"
}

# PDF'i indirir; içerik gerçekten PDF değilse (bot koruma sayfası vb.) reddeder.
# Dönüş kodları: 1 = indirme hatası, 2 = boş dosya, 3 = PDF değil
download_pdf() { # download_pdf <pdf_url> <hedef_dosya>
  local url="$1" dest="$2" tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/sart_checker.XXXXXX")"
  if ! _curl --max-time "$CURL_PDF_TIMEOUT" -o "$tmp" "$url"; then rm -f "$tmp"; return 1; fi
  if [[ ! -s "$tmp" ]]; then rm -f "$tmp"; return 2; fi
  if [[ "$(head -c 4 "$tmp" 2>/dev/null)" != "%PDF" ]]; then rm -f "$tmp"; return 3; fi
  mkdir -p "$(dirname "$dest")"
  mv -f "$tmp" "$dest"
  chmod 644 "$dest"
}

# ---------------------------------------------------------------------------
# Hash kayıt dosyası — data/hashes.txt
# Satır formatı: DOSYA_ADI|SHA256|GUNCELLEME_TARIHI
# ---------------------------------------------------------------------------
hash_of() { sha256sum "$1" | awk '{print $1}'; }

get_known_hash() { # stdout: sha256 ; kayıt yoksa dönüş kodu 1
  [[ -f "$HASH_FILE" ]] || return 1
  awk -F'|' -v n="$1" '$1==n {print $2; f=1; exit} END{exit !f}' "$HASH_FILE"
}

set_known_hash() { # set_known_hash <dosya_adı> <sha256>
  local name="$1" hash="$2" tmp existing=""
  mkdir -p "$DATA_DIR"
  tmp="$(mktemp)"
  [[ -f "$HASH_FILE" ]] && existing="$(grep -vE '^[[:space:]]*(#|$)' "$HASH_FILE" | awk -F'|' -v n="$name" '$1!=n' || true)"
  {
    printf '# sart_checker — bilinen (referans) şartname özetleri\n'
    printf '# Format: DOSYA_ADI|SHA256|GUNCELLEME_TARIHI\n'
    {
      [[ -n "$existing" ]] && printf '%s\n' "$existing"
      printf '%s|%s|%s\n' "$name" "$hash" "$(date '+%Y-%m-%d %H:%M:%S')"
    } | sort -t'|' -k1,1
  } >"$tmp"
  mv -f "$tmp" "$HASH_FILE"
}

del_known_hash() { # del_known_hash <dosya_adı>
  [[ -f "$HASH_FILE" ]] || return 0
  local tmp; tmp="$(mktemp)"
  awk -F'|' -v n="$1" '$1!=n' "$HASH_FILE" >"$tmp"
  mv -f "$tmp" "$HASH_FILE"
}
