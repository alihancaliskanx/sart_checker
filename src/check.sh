#!/usr/bin/env bash
# sart_checker — şartname değişiklik kontrolü.
# Kaynakları tarar, indirdiği PDF'in SHA256 özetini data/hashes.txt içindeki
# referans özetle karşılaştırır. Değişiklik varsa butonlu bildirim gönderir;
# butona basılırsa update.sh ile güncel sürüm çekilir.
#
# Bu betik referans kayıtlarını KENDİLİĞİNDEN güncellemez (ilk kayıt hariç).
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

TMP_DIR=""
cleanup() { [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"; }
trap cleanup EXIT

main() {
  check_deps curl grep sed awk sha256sum notify-send || exit 1
  setup_display_env
  ensure_dirs
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/sart_checker.XXXXXX")"

  log_info "Tarama başlatılıyor... ($(source_count) kaynak)"

  local changed=() errors=() first_seen=()

  while IFS='|' read -r url name; do
    [[ -n "$url" && -n "$name" ]] || continue
    log_info "Kontrol ediliyor: $name ($url)"

    local pdf_url rc
    pdf_url="$(find_pdf_url "$url")" && rc=0 || rc=$?
    if ((rc != 0)); then
      case $rc in
        1) log_error "Sayfaya erişilemedi: $url" ;;
        2) log_warn  "Sayfada PDF bağlantısı bulunamadı: $url" ;;
      esac
      errors+=("$name")
      continue
    fi
    log_info "PDF bulundu: $pdf_url"

    local tmp_pdf="$TMP_DIR/$name"
    download_pdf "$pdf_url" "$tmp_pdf" && rc=0 || rc=$?
    if ((rc != 0)); then
      case $rc in
        1) log_error "İndirme başarısız: $pdf_url" ;;
        2) log_error "İndirilen dosya boş: $name" ;;
        3) log_error "İndirilen içerik PDF değil (bot koruması olabilir): $name" ;;
      esac
      errors+=("$name")
      continue
    fi

    local new_hash known_hash
    new_hash="$(hash_of "$tmp_pdf")"

    if ! known_hash="$(get_known_hash "$name")"; then
      # Kaydı olmayan yeni kaynak: mevcut sürüm referans olarak alınır.
      mv -f "$tmp_pdf" "$PDF_DIR/$name"
      set_known_hash "$name" "$new_hash"
      log_warn "Referans kaydı yoktu, mevcut sürüm referans alındı: $name"
      first_seen+=("$name")
      continue
    fi

    if [[ "$new_hash" != "$known_hash" ]]; then
      log_warn "⚠️ DEĞİŞİKLİK TESPİT EDİLDİ: $name"
      log_warn "   referans: ${known_hash:0:16}…  güncel: ${new_hash:0:16}…"
      changed+=("$name")
    else
      log_info "Dosya güncel: $name"
      # Yerel kopya silinmişse referans özet değişmeden geri koyalım.
      [[ -f "$PDF_DIR/$name" ]] || { mv -f "$tmp_pdf" "$PDF_DIR/$name"; log_info "Yerel kopya yeniden oluşturuldu: $name"; }
    fi
  done < <(read_sources)

  if ((${#first_seen[@]})); then
    log_info "İlk kez kaydedilenler: $(join_list "${first_seen[@]}")"
  fi

  if ((${#errors[@]})); then
    log_error "Hata alınan kaynaklar: $(join_list "${errors[@]}")"
  fi

  if ((${#changed[@]})); then
    local list; list="$(join_list "${changed[@]}")"
    log_warn "DEĞİŞENLER: $list"
    handle_change "$list" "${changed[@]}"
  else
    log_info "Hiçbir değişiklik tespit edilmedi."
  fi

  log_info "İşlem tamamlandı."
}

join_list() { local IFS=', '; printf '%s' "$*"; }

# Değişiklik bildirimi + "Güncelini Çek" butonu.
handle_change() {
  local list="$1"; shift
  local body="Değişen şartname(ler): ${list}

Güncel sürümü indirmek için bildirimdeki \"${NOTIFY_ACTION_LABEL}\" düğmesine bas.
(Elle: ${PROJECT_DIR}/update.sh)"

  local action; action="$(notify_action "⚠️ Şartname Değişikliği Tespit Edildi!" "$body" "$NOTIFY_ACTION_LABEL")"

  if [[ "$action" == "update" ]]; then
    log_info "Bildirim düğmesine basıldı — güncel sürümler indiriliyor."
    if "$PROJECT_DIR/update.sh" --quiet "$@"; then
      notify normal document-save "✅ Şartnameler Güncellendi" "Güncellenen: ${list}
Konum: ${PDF_DIR}"
    else
      notify critical dialog-error "❌ Güncelleme Başarısız" "Ayrıntılar için: ${LOG_FILE}"
    fi
  else
    log_info "Bildirim düğmesine basılmadı; referans kayıtları değiştirilmedi."
  fi
}

main "$@"
