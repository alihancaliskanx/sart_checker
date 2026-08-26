#!/usr/bin/env bash
# sart_checker — takip listesine yeni şartname ekler.
#
# Kullanım:
#   ./add.sh <YARISMA_SAYFA_URL> [DOSYA_ADI.pdf]
#   ./add.sh --list                  Takip edilen kaynakları listeler
#   ./add.sh --force <URL> [AD]      PDF bağlantısı bulunamasa da listeye ekler
#
# Örnek:
#   ./add.sh https://www.teknofest.org/tr/yarismalar/su-alti-roket-yarismasi/ AUR_REPORT.pdf
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src/common.sh"

FORCE=0
ARGS=()

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }

list_sources() {
  ensure_dirs
  printf '%-24s %-20s %s\n' "DOSYA" "REFERANS OZET" "SAYFA"
  printf '%-24s %-20s %s\n' "------------------------" "--------------------" "-----"
  local url name h
  while IFS='|' read -r url name; do
    [[ -n "$url" && -n "$name" ]] || continue
    if h="$(get_known_hash "$name" 2>/dev/null)"; then h="${h:0:17}..."; else h="(kayit yok)"; fi
    printf '%-24s %-20s %s\n' "$name" "$h" "$url"
  done < <(read_sources)
}

# URL slug'ından dosya adı üretir: .../su-alti-roket-yarismasi/ -> SU_ALTI_ROKET_YARISMASI.pdf
name_from_url() {
  local slug
  slug="$(printf '%s' "${1%/}" | awk -F'/' '{print $NF}')"
  slug="$(printf '%s' "$slug" | tr '[:lower:]-' '[:upper:]_' | tr -cd 'A-Z0-9_')"
  [[ -n "$slug" ]] || slug="SARTNAME_$(date '+%Y%m%d%H%M%S')"
  printf '%s.pdf\n' "$slug"
}

while (($#)); do
  case "$1" in
    -h|--help)  usage; exit 0 ;;
    -l|--list)  list_sources; exit 0 ;;
    -f|--force) FORCE=1 ;;
    -*)         die "Bilinmeyen seçenek: $1" ;;
    *)          ARGS+=("$1") ;;
  esac
  shift
done

((${#ARGS[@]})) || { usage; exit 1; }

URL="${ARGS[0]}"
NAME="${ARGS[1]:-$(name_from_url "$URL")}"
[[ "$NAME" == *.pdf ]] || NAME="${NAME}.pdf"

[[ "$URL" == http://* || "$URL" == https://* ]] || die "Geçersiz URL (http/https olmalı): $URL"

check_deps curl grep sed awk sha256sum || exit 1
ensure_dirs
[[ -f "$SOURCES_FILE" ]] || printf '# Format: YARISMA_SAYFA_URL|KAYDEDILECEK_DOSYA_ADI.pdf\n' >"$SOURCES_FILE"

# --- Aynı kayıt zaten var mı? -------------------------------------------------
if read_sources | awk -F'|' -v n="$NAME" '$2==n {exit 0} END{exit 1}'; then
  die "Bu dosya adı zaten takip ediliyor: $NAME  (mevcut kaynak: $(source_url_of "$NAME"))"
fi
if read_sources | awk -F'|' -v u="$URL" '$1==u {print $2; exit}' | grep -q .; then
  die "Bu URL zaten takip ediliyor: $URL"
fi

log_step "Yeni şartname ekleniyor: $NAME"
log_info "Sayfa: $URL"

# --- Sayfadan PDF bağlantısını bul -------------------------------------------
rc=0
PDF_URL="$(find_pdf_url "$URL")" || rc=$?
if ((rc != 0)); then
  case $rc in
    1) msg="Sayfaya erişilemedi: $URL" ;;
    2) msg="Sayfada PDF bağlantısı bulunamadı: $URL" ;;
    *) msg="Sayfa taranamadı (hata kodu $rc): $URL" ;;
  esac
  if ((FORCE)); then
    log_warn "$msg"
    log_warn "--force verildiği için kaynak yine de eklendi; referans özet ilk kontrolde oluşacak."
    printf '%s|%s\n' "$URL" "$NAME" >>"$SOURCES_FILE"
    log_info "Eklendi: $NAME → $SOURCES_FILE"
    exit 0
  fi
  log_error "$msg"
  log_error "Yine de eklemek için: ./add.sh --force \"$URL\" \"$NAME\""
  exit 1
fi
log_info "PDF bulundu: $PDF_URL"

# --- İndir, referans özeti kaydet --------------------------------------------
rc=0
download_pdf "$PDF_URL" "$PDF_DIR/$NAME" || rc=$?
if ((rc != 0)); then
  case $rc in
    1) die "İndirme başarısız: $PDF_URL" ;;
    2) die "İndirilen dosya boş: $NAME" ;;
    3) die "İndirilen içerik PDF değil (bot koruması olabilir): $NAME" ;;
  esac
fi

HASH="$(hash_of "$PDF_DIR/$NAME")"
printf '%s|%s\n' "$URL" "$NAME" >>"$SOURCES_FILE"
set_known_hash "$NAME" "$HASH"

log_info "Eklendi: $NAME"
log_info "  Kaynak     : $SOURCES_FILE"
log_info "  PDF        : $PDF_DIR/$NAME"
log_info "  Referans   : ${HASH:0:32}…"
log_info "Artık ./src/check.sh her çalıştığında bu şartname de kontrol edilecek."
