#!/usr/bin/env bash
# shellcheck shell=bash
#
# claude-server на Android-телефоне (Termux).
#
# Claude Code собирается только для Linux с glibc, а Android — не такой Linux. Поэтому скрипт ставит в Termux
# Ubuntu (proot-distro), внутри неё — Node.js и Claude Code, и запускает server.js там же. Порт 127.0.0.1:8137
# общий у Termux и Ubuntu, так что сайт курса в Chrome на этом телефоне видит сервер, как на компьютере.
#
# Одной командой из Termux (скачать сервер с сайта курса и запустить):
#   pkg install -y curl unzip && curl -fsSLo claude-server.zip https://jakharbek.github.io/ml_gradient_boosting/claude-server.zip \
#     && unzip -oq claude-server.zip -d claude-server && bash claude-server/start-android.sh
#
# Нужны: 64-битный телефон (aarch64), Termux из F-Droid или GitHub, подписка Claude (Pro или Max), ~1,5 ГБ места.
# Команды — bash start-android.sh help.

set -Eeuo pipefail

readonly SCRIPT_VERSION=2
readonly DISTRO="${CLAUDE_ANDROID_DISTRO:-ubuntu}"
readonly INNER_DIR=/opt/claude-server
readonly PORT="${CLAUDE_SERVER_PORT:-8137}"
readonly MIN_FREE_MB=1500
readonly UBUNTU_BASE="${CLAUDE_ANDROID_UBUNTU_BASE:-https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release}"
# Переменные, которые уходят внутрь Ubuntu: настройки сервера и необязательный вход без браузера.
readonly PASS_ENV=(CLAUDE_SERVER_PORT CLAUDE_SERVER_TOKEN CLAUDE_SERVER_TIMEOUT_MS CLAUDE_SERVER_ALLOWED_ORIGINS
  CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY HTTPS_PROXY HTTP_PROXY NO_PROXY https_proxy http_proxy no_proxy)

if [ -t 1 ]; then B=$'\033[1m' BLUE=$'\033[1;34m' GREEN=$'\033[1;32m' YEL=$'\033[1;33m' RED=$'\033[1;31m' N=$'\033[0m'
else B='' BLUE='' GREEN='' YEL='' RED='' N=''; fi
say() { printf '%s»%s %s\n' "$BLUE" "$N" "$*"; }
ok() { printf '%s✓%s %s\n' "$GREEN" "$N" "$*"; }
warn() { printf '%s!%s %s\n' "$YEL" "$N" "$*" >&2; }
die() { printf '%s✗%s %s\n' "$RED" "$N" "$*" >&2; exit 1; }
trap 'die "Ошибка в строке $LINENO. Подробности — выше; диагностика: bash start-android.sh doctor"' ERR

usage() {
  cat <<EOF
${B}claude-server на Android${N} (скрипт v$SCRIPT_VERSION)

  bash start-android.sh [команда]

  ${B}start${N}          (по умолчанию) поставить, чего не хватает, войти в Claude (один раз) и запустить сервер
  ${B}login${N}          войти в Claude заново (другая подписка или вход истёк)
  ${B}update${N}         обновить Claude Code
  ${B}doctor${N}         проверить телефон, Termux, Ubuntu, Node.js, Claude Code, вход и сервер
  ${B}autostart on${N}   запускать сервер при включении телефона (нужно приложение Termux:Boot)
  ${B}autostart off${N}  не запускать при включении
  ${B}uninstall${N}      удалить Ubuntu вместе с Claude Code и автозапуск (папка сервера остаётся)
  ${B}help${N}           эта справка

Настройки сервера — переменные CLAUDE_SERVER_PORT, CLAUDE_SERVER_TOKEN, CLAUDE_SERVER_TIMEOUT_MS,
CLAUDE_SERVER_ALLOWED_ORIGINS (см. README.md); они передаются внутрь Ubuntu.
Вход без браузера: CLAUDE_CODE_OAUTH_TOKEN (выдаёт «claude setup-token» на компьютере).
EOF
}

health() { curl -fsS --max-time 2 "http://127.0.0.1:$PORT/health" 2>/dev/null; }

# ============================================================================ внутри Ubuntu
inner_logged_in() {
  if claude auth status >/dev/null 2>&1; then return 0; fi
  [ -s "$HOME/.claude/.credentials.json" ] || [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] || [ -n "${ANTHROPIC_API_KEY:-}" ]
}

inner_login() {
  say "Вход в Claude по подписке: появится ссылка."
  say "  Откройте её в браузере (долгое нажатие → «Открыть»), подтвердите вход и вставьте код сюда."
  if claude auth --help >/dev/null 2>&1; then
    claude auth login --claudeai || true
  else
    say "  Эта версия Claude Code входит из своего окна: после входа наберите /exit."
    claude || true
  fi
  inner_logged_in || die "Вход не выполнен. Повторите: bash start-android.sh login"
  ok "Вход выполнен."
}

inner_main() {
  export PATH="$HOME/.local/bin:$PATH"
  cd "$INNER_DIR"

  local need=()
  command -v curl >/dev/null 2>&1 || need+=(curl ca-certificates)
  command -v node >/dev/null 2>&1 || need+=(nodejs)
  if [ ${#need[@]} -gt 0 ]; then
    say "Ubuntu: ставлю ${need[*]}…"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -q || die "apt-get update не прошёл — проверьте интернет и повторите."
    apt-get install -yq --no-install-recommends "${need[@]}"
  fi
  local major
  major="$(node -p 'process.versions.node.split(".")[0]')"
  [ "$major" -ge 18 ] || die "Нужен Node.js 18+, в Ubuntu — $(node -v). Переустановите Ubuntu: bash start-android.sh uninstall, затем start."

  if ! command -v claude >/dev/null 2>&1; then
    say "Ставлю Claude Code (официальный установщик claude.ai/install.sh, несколько минут)…"
    curl -fsSL https://claude.ai/install.sh | bash
    # shellcheck disable=SC2016  # строка для .bashrc, раскрывается при входе в Ubuntu
    grep -qs '.local/bin' "$HOME/.bashrc" || echo 'export PATH="$HOME/.local/bin:$PATH"' >>"$HOME/.bashrc"
    hash -r
  fi
  command -v claude >/dev/null 2>&1 || die "Claude Code не установился. Повторите: bash start-android.sh"

  case "$CMD" in
    update)
      claude update
      exit 0 ;;
    login)
      claude auth logout >/dev/null 2>&1 || rm -f "$HOME/.claude/.credentials.json"
      inner_login ;;
    doctor)
      echo "  Ubuntu:      $(. /etc/os-release && echo "$PRETTY_NAME")"
      echo "  Node.js:     $(node -v)"
      echo "  Claude Code: $(claude --version 2>/dev/null | head -1)"
      if inner_logged_in; then ok "Вход в Claude выполнен"; else warn "Вход в Claude не выполнен: bash start-android.sh login"; fi
      exit 0 ;;
  esac

  if ! inner_logged_in; then
    [ -t 0 ] || die "Нужен вход в Claude, а терминала нет (автозапуск?). Запустите один раз вручную: bash start-android.sh"
    inner_login
  fi

  CLAUDE_BIN="$(command -v claude)"
  export CLAUDE_BIN
  echo
  ok "claude-server запускается: http://127.0.0.1:$PORT"
  say "Откройте сайт курса в Chrome на этом телефоне и нажмите в панели наставника «Проверить снова»."
  say "Termux можно свернуть, но не закрывать. Остановить сервер — Ctrl+C (клавиши CTRL, затем c)."
  echo
  exec node server.js
}

if [ "${CLAUDE_ANDROID_INSIDE:-}" = 1 ]; then
  CMD="${1:-start}"
  inner_main
fi

# ============================================================================ в Termux
is_termux() { [ -n "${PREFIX:-}" ] && [ -d "$PREFIX" ] && command -v pkg >/dev/null 2>&1; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BOOT_FILE="$HOME/.termux/boot/claude-server.sh"

distro_installed() {
  if proot-distro list -q 2>/dev/null | grep -qx "$DISTRO"; then return 0; fi
  # proot-distro 4.x и 5.x хранят Ubuntu в разных местах
  [ -d "$PREFIX/var/lib/proot-distro/installed-rootfs/$DISTRO/usr" ] || [ -d "$PREFIX/var/lib/proot-distro/containers/$DISTRO/rootfs/usr" ]
}

free_mb() { df -Pm "$PREFIX" 2>/dev/null | awk 'NR==2 {print $4}'; }

# Ubuntu Base от Canonical (cdimage.ubuntu.com) с проверкой SHA-256 — запасной путь, если proot-distro не может
# скачать образ (Docker Hub ограничивает анонимные загрузки по адресу, а у мобильных сетей адрес общий).
install_from_ubuntu_base() {
  local arch tmp name sum
  case "$(uname -m)" in aarch64) arch=arm64 ;; x86_64) arch=amd64 ;; *) return 1 ;; esac
  tmp="$(mktemp -d)"
  curl -fsSL "$UBUNTU_BASE/SHA256SUMS" -o "$tmp/SHA256SUMS" || { rm -rf "$tmp"; return 1; }
  name="$(grep -o "ubuntu-base-[0-9.]*-base-$arch\.tar\.gz" "$tmp/SHA256SUMS" | sort -V | tail -1)"
  [ -n "$name" ] || { rm -rf "$tmp"; return 1; }
  say "Скачиваю $name с cdimage.ubuntu.com…"
  curl -fL --retry 3 -o "$tmp/$name" "$UBUNTU_BASE/$name" || { rm -rf "$tmp"; return 1; }
  sum="$(grep -F "$name" "$tmp/SHA256SUMS" | awk 'NR==1 {print $1}')"
  echo "$sum  $tmp/$name" | sha256sum -c --quiet - || { warn "Контрольная сумма архива не сошлась."; rm -rf "$tmp"; return 1; }
  proot-distro install --name "$DISTRO" "$tmp/$name" || { rm -rf "$tmp"; return 1; }
  rm -rf "$tmp"
}

ensure_distro() {
  if ! command -v proot-distro >/dev/null 2>&1; then
    say "Ставлю proot-distro (Ubuntu внутри Termux)…"
    pkg install -y proot-distro
  fi
  distro_installed && return 0
  local free
  free="$(free_mb)"
  if [ -n "$free" ] && [ "$free" -lt "$MIN_FREE_MB" ]; then
    die "Свободно $free МБ, а нужно около $MIN_FREE_MB МБ (Ubuntu, Node.js и Claude Code). Освободите место и повторите."
  fi
  say "Ставлю Ubuntu (один раз, ~150 МБ)…"
  if proot-distro install "$DISTRO"; then return 0; fi
  warn "proot-distro не скачал Ubuntu. Пробую официальный архив Ubuntu Base."
  install_from_ubuntu_base || die "Ubuntu не установилась. Проверьте интернет и повторите через несколько минут."
  distro_installed || die "Ubuntu не установилась (не найдена после установки)."
}

run_inside() {
  local envs=(CLAUDE_ANDROID_INSIDE=1) v
  for v in "${PASS_ENV[@]}"; do
    if [ -n "${!v:-}" ]; then envs+=("$v=${!v}"); fi
  done
  proot-distro login "$DISTRO" --bind "$HERE:$INNER_DIR" -- env "${envs[@]}" bash "$INNER_DIR/start-android.sh" "$@"
}

cmd_doctor() {
  echo "${B}claude-server на Android — диагностика${N} (скрипт v$SCRIPT_VERSION)"
  echo "  Android:     $(getprop ro.build.version.release 2>/dev/null || echo '?') · $(uname -m)"
  echo "  Termux:      ${TERMUX_VERSION:-?} (${TERMUX_APK_RELEASE:-источник неизвестен})"
  if [ "${TERMUX_APK_RELEASE:-}" = GOOGLE_PLAY_STORE ]; then
    warn "Termux из Google Play — неофициальная сборка; если что-то не работает, поставьте его из F-Droid или GitHub."
  fi
  case "$(uname -m)" in aarch64 | x86_64) ok "64-битное устройство" ;; *) warn "Claude Code нужен 64-битный телефон." ;; esac
  echo "  Свободно:    $(free_mb) МБ"
  local sdk
  sdk="$(getprop ro.build.version.sdk 2>/dev/null || echo 0)"
  if [ "${sdk:-0}" -ge 31 ] 2>/dev/null; then
    say "Android 12+: если Termux закрывается сам («Process completed (signal 9)»), снимите для него ограничения батареи."
  fi
  if command -v proot-distro >/dev/null 2>&1 && distro_installed; then
    ok "Ubuntu установлена"
    run_inside doctor || true
  else
    warn "Ubuntu не установлена (поставится при запуске)"
  fi
  if [ -f "$BOOT_FILE" ]; then ok "Автозапуск включён"; fi
  local h
  if h="$(health)"; then ok "Сервер отвечает на 127.0.0.1:$PORT: $h"; else say "Сервер на 127.0.0.1:$PORT сейчас не запущен."; fi
}

cmd_autostart() {
  case "${1:-}" in
    on)
      mkdir -p "$(dirname "$BOOT_FILE")"
      cat >"$BOOT_FILE" <<EOF
#!$PREFIX/bin/sh
# claude-server: запуск при включении телефона (Termux:Boot). Журнал — ~/claude-server.log
termux-wake-lock
exec bash "$HERE/start-android.sh" >"\$HOME/claude-server.log" 2>&1
EOF
      chmod 700 "$BOOT_FILE"
      ok "Автозапуск включён: $BOOT_FILE"
      say "Поставьте приложение Termux:Boot (из того же источника, что Termux) и один раз откройте его."
      say "Сначала войдите в Claude вручную (bash start-android.sh): при автозапуске окна для входа нет." ;;
    off)
      rm -f "$BOOT_FILE"
      ok "Автозапуск выключен." ;;
    *) die "Укажите on или off: bash start-android.sh autostart on" ;;
  esac
}

cmd_uninstall() {
  printf 'Удалить Ubuntu (%s) вместе с Claude Code и входом в Claude? [y/N] ' "$DISTRO"
  local a=''
  read -r a || true
  case "$a" in y | Y | yes | д | Д | да) ;; *) say "Отменено."; return 0 ;; esac
  rm -f "$BOOT_FILE"
  if command -v proot-distro >/dev/null 2>&1 && distro_installed; then proot-distro remove "$DISTRO"; fi
  ok "Удалено. Папка $HERE осталась — её можно удалить вручную."
}

main() {
  local cmd="${1:-start}"
  case "$cmd" in
    help | -h | --help) usage; return 0 ;;
    start | login | update | doctor | autostart | uninstall) ;;
    *) usage >&2; die "Неизвестная команда: $cmd" ;;
  esac
  is_termux || die "Этот скрипт — для Termux на Android. На компьютере запускайте: node server.js"
  case "$(uname -m)" in
    aarch64 | x86_64) ;;
    *) die "Claude Code работает только на 64-битных устройствах, а здесь $(uname -m)." ;;
  esac
  [ -f "$HERE/server.js" ] || die "Рядом со скриптом нет server.js: распакуйте claude-server целиком."
  command -v curl >/dev/null 2>&1 || pkg install -y curl

  case "$cmd" in
    doctor) cmd_doctor; return 0 ;;
    autostart) cmd_autostart "${2:-}"; return 0 ;;
    uninstall) cmd_uninstall; return 0 ;;
  esac

  if [ "$cmd" = start ] && health >/dev/null; then
    ok "claude-server уже запущен на 127.0.0.1:$PORT — откройте сайт курса и нажмите «Проверить снова»."
    return 0
  fi
  ensure_distro
  # Телефон не должен усыплять Termux, пока работает сервер.
  if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock || true
    trap 'termux-wake-unlock 2>/dev/null || true' EXIT
  fi
  # Ошибки внутри Ubuntu уже описаны там; Ctrl+C (130) — обычная остановка сервера.
  local rc=0
  run_inside "$cmd" || rc=$?
  [ "$rc" -eq 130 ] && rc=0
  exit "$rc"
}

main "$@"
