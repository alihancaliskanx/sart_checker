#!/usr/bin/env bash
# sart_checker — kurulum betiği.
# Bağımlılıkları kontrol eder, dizinleri ve referans özetleri oluşturur,
# systemd kullanıcı servisi + zamanlayıcısını kurar.
#
# Kullanım:
#   ./setup.sh                     Tam kurulum
#   ./setup.sh --no-systemd        systemd kurulumunu atla
#   ./setup.sh --no-init           İlk indirme/referans oluşturmayı atla
#   ./setup.sh --interval 30min    Kontrol aralığını belirle (varsayılan: settings.conf)
#   ./setup.sh --uninstall         systemd servis ve zamanlayıcıyı kaldırır
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/src/common.sh"

DO_SYSTEMD=1
DO_INIT=1
UNINSTALL=0
SYSTEMD_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }

while (($#)); do
  case "$1" in
    --no-systemd) DO_SYSTEMD=0 ;;
    --no-init)    DO_INIT=0 ;;
    --uninstall)  UNINSTALL=1 ;;
    --interval)   shift; TIMER_INTERVAL="${1:?--interval için değer gerekli}" ;;
    -h|--help)    usage; exit 0 ;;
    *)            die "Bilinmeyen seçenek: $1" ;;
  esac
  shift
done

# ---------------------------------------------------------------------------
install_hint() {
  local pkgs_pacman="curl libnotify coreutils grep sed gawk"
  local pkgs_apt="curl libnotify-bin coreutils grep sed gawk"
  local pkgs_dnf="curl libnotify coreutils grep sed gawk"
  local pkgs_zypper="curl libnotify-tools coreutils grep sed gawk"
  if   command -v pacman  &>/dev/null; then echo "sudo pacman -S --needed $pkgs_pacman"
  elif command -v apt     &>/dev/null; then echo "sudo apt install $pkgs_apt"
  elif command -v dnf     &>/dev/null; then echo "sudo dnf install $pkgs_dnf"
  elif command -v zypper  &>/dev/null; then echo "sudo zypper install $pkgs_zypper"
  else echo "Paket yöneticinizle curl, libnotify (notify-send) ve coreutils kurun."
  fi
}

check_requirements() {
  log_step "Bağımlılıklar kontrol ediliyor..."
  local required=(curl grep sed awk sha256sum mktemp date find)
  local optional=(notify-send systemctl)
  local missing=()

  for cmd in "${required[@]}"; do command -v "$cmd" &>/dev/null || missing+=("$cmd"); done
  if ((${#missing[@]})); then
    log_error "Zorunlu komutlar eksik: ${missing[*]}"
    log_error "Kurulum komutu: $(install_hint)"
    exit 1
  fi

  for cmd in "${optional[@]}"; do
    if command -v "$cmd" &>/dev/null; then
      log_info "  ✓ $cmd"
    else
      log_warn "  ✗ $cmd bulunamadı."
      [[ "$cmd" == "notify-send" ]] && log_warn "    Masaüstü bildirimi çalışmaz. Kurulum: $(install_hint)"
      [[ "$cmd" == "systemctl"   ]] && { log_warn "    Otomatik zamanlayıcı kurulamaz."; DO_SYSTEMD=0; }
    fi
  done
  log_info "  ✓ Zorunlu komutların tamamı mevcut."
}

uninstall_systemd() {
  command -v systemctl &>/dev/null || die "systemctl yok, kaldırılacak bir şey bulunamadı."
  log_step "systemd birimleri kaldırılıyor..."
  systemctl --user disable --now sart_checker.timer 2>/dev/null || true
  systemctl --user stop sart_checker.service 2>/dev/null || true
  rm -f "$SYSTEMD_DIR/sart_checker.service" "$SYSTEMD_DIR/sart_checker.timer"
  systemctl --user daemon-reload
  log_info "Kaldırıldı. Şartname dosyaları ve kayıtlar silinmedi."
}

install_systemd() {
  log_step "systemd kullanıcı birimleri kuruluyor (aralık: $TIMER_INTERVAL)..."
  mkdir -p "$SYSTEMD_DIR"
  sed -e "s|__PROJECT_DIR__|$PROJECT_DIR|g" "$PROJECT_DIR/sart_checker.service" >"$SYSTEMD_DIR/sart_checker.service"
  sed -e "s|__INTERVAL__|$TIMER_INTERVAL|g"  "$PROJECT_DIR/sart_checker.timer"   >"$SYSTEMD_DIR/sart_checker.timer"
  chmod 644 "$SYSTEMD_DIR/sart_checker.service" "$SYSTEMD_DIR/sart_checker.timer"

  systemctl --user daemon-reload
  systemctl --user enable --now sart_checker.timer
  log_info "  ✓ $SYSTEMD_DIR/sart_checker.service"
  log_info "  ✓ $SYSTEMD_DIR/sart_checker.timer"
  systemctl --user list-timers sart_checker.timer --no-pager 2>/dev/null | sed -n '1,3p' >&2 || true
}

main() {
  if ((UNINSTALL)); then uninstall_systemd; exit 0; fi

  log_step "sart_checker kurulumu başlıyor — $PROJECT_DIR"
  check_requirements

  log_step "Dizinler ve yapılandırma hazırlanıyor..."
  ensure_dirs
  chmod +x "$PROJECT_DIR"/*.sh "$PROJECT_DIR"/src/*.sh 2>/dev/null || true
  [[ -f "$SOURCES_FILE" ]] || die "Kaynak listesi yok: $SOURCES_FILE"
  log_info "  ✓ $(source_count) kaynak tanımlı ($SOURCES_FILE)"
  log_info "  ✓ PDF dizini: $PDF_DIR"
  log_info "  ✓ Özet kaydı: $HASH_FILE"

  if ((DO_INIT)); then
    log_step "Referans özeti olmayan şartnameler indiriliyor..."
    if "$PROJECT_DIR/update.sh" --missing --quiet; then
      log_info "  ✓ Referanslar hazır."
    else
      log_warn "  ! Bazı kaynaklar indirilemedi; internet/proxy ayarını kontrol edin (config/settings.conf)."
    fi
  else
    log_info "İlk indirme atlandı (--no-init)."
  fi

  if ((DO_SYSTEMD)); then
    install_systemd
  else
    log_info "systemd kurulumu atlandı."
  fi

  if command -v notify-send &>/dev/null; then
    setup_display_env
    notify normal dialog-information "sart_checker kuruldu" \
      "$(source_count) şartname takip ediliyor.
Kontrol aralığı: $TIMER_INTERVAL"
  fi

  cat >&2 <<SUMMARY

$(printf '\033[0;32m')Kurulum tamamlandı.$(printf '\033[0m')

  Elle kontrol      : ./src/check.sh
  Güncelleri çek    : ./update.sh
  Yeni şartname ekle: ./add.sh <yarisma_sayfa_url> [DOSYA_ADI.pdf]
  Takip listesi     : ./add.sh --list
  Zamanlayıcı durumu: systemctl --user list-timers sart_checker.timer
  Loglar            : tail -f log/sart_checker.log

SUMMARY
}

main
