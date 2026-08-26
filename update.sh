#!/usr/bin/env bash
# sart_checker — güncel şartnameleri indirir ve referans özetleri günceller.
#
# Kullanım:
#   ./update.sh                       Tüm kaynakları günceller
#   ./update.sh AUV_REPORT.pdf ...    Sadece verilen dosyaları günceller
#   ./update.sh --missing             Sadece referans kaydı olmayanları indirir
#   ./update.sh --quiet               Bildirim göndermez (check.sh bunu kullanır)
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src/common.sh"

QUIET=0
ONLY_MISSING=0
TARGETS=()

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }

while (($#)); do
  case "$1" in
    --quiet|-q)   QUIET=1 ;;
    --missing|-m) ONLY_MISSING=1 ;;
    -h|--help)    usage; exit 0 ;;
    -*)           die "Bilinmeyen seçenek: $1" ;;
    *)            TARGETS+=("$1") ;;
  esac
  shift
done

wanted() { # wanted <dosya_adı>
  local name="$1"
  if ((${#TARGETS[@]})); then
    local t; for t in "${TARGETS[@]}"; do [[ "$t" == "$name" ]] && return 0; done
    return 1
  fi
  if ((ONLY_MISSING)); then
    get_known_hash "$name" >/dev/null 2>&1 && return 1
  fi
  return 0
}

main() {
  check_deps curl grep sed awk sha256sum || exit 1
  ((QUIET)) || setup_display_env
  ensure_dirs

  local updated=() unchanged=() errors=() rc

  while IFS='|' read -r url name; do
    [[ -n "$url" && -n "$name" ]] || continue
    wanted "$name" || continue

    log_info "Güncelleniyor: $name ($url)"

    local pdf_url
    pdf_url="$(find_pdf_url "$url")" && rc=0 || rc=$?
    if ((rc != 0)); then
      ((rc == 1)) && log_error "Sayfaya erişilemedi: $url" || log_warn "Sayfada PDF bağlantısı yok: $url"
      errors+=("$name"); continue
    fi

    local old_hash="" new_hash
    old_hash="$(get_known_hash "$name" 2>/dev/null || true)"

    download_pdf "$pdf_url" "$PDF_DIR/$name" && rc=0 || rc=$?
    if ((rc != 0)); then
      case $rc in
        1) log_error "İndirme başarısız: $pdf_url" ;;
        2) log_error "İndirilen dosya boş: $name" ;;
        3) log_error "İndirilen içerik PDF değil: $name" ;;
      esac
      errors+=("$name"); continue
    fi

    new_hash="$(hash_of "$PDF_DIR/$name")"
    set_known_hash "$name" "$new_hash"

    if [[ -n "$old_hash" && "$old_hash" == "$new_hash" ]]; then
      log_info "Zaten günceldi: $name (${new_hash:0:16}…)"
      unchanged+=("$name")
    else
      log_info "Güncellendi: $name (${old_hash:0:16}… → ${new_hash:0:16}…)"
      updated+=("$name")
    fi
  done < <(read_sources)

  if ((${#TARGETS[@]})); then
    local t
    for t in "${TARGETS[@]}"; do
      source_url_of "$t" >/dev/null 2>&1 || log_warn "Kaynak listesinde yok, atlandı: $t"
    done
  fi

  local IFS=', '
  ((${#updated[@]}))   && log_info  "Yeni sürüm indirilenler: ${updated[*]}"
  ((${#unchanged[@]})) && log_info  "Değişmemiş olanlar: ${unchanged[*]}"
  ((${#errors[@]}))    && log_error "Hata alınanlar: ${errors[*]}"

  if ((QUIET == 0)) && command -v notify-send >/dev/null; then
    if ((${#errors[@]})); then
      notify critical dialog-error "❌ Güncelleme Kısmen Başarısız" "Hata: ${errors[*]}
Ayrıntı: $LOG_FILE"
    elif ((${#updated[@]})); then
      notify normal document-save "✅ Şartnameler Güncellendi" "Güncellenen: ${updated[*]}
Konum: $PDF_DIR"
    else
      notify low dialog-information "Şartnameler zaten güncel" "Kontrol edilen: $((${#unchanged[@]})) dosya"
    fi
  fi

  ((${#errors[@]} == 0))
}

main
