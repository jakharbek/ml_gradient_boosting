#!/usr/bin/env bash
# claude-server на Android-телефоне (Termux).
#
# Claude Code официально собирается для Linux (glibc), поэтому скрипт ставит в Termux
# Ubuntu (proot-distro) и запускает сервер внутри неё. Всё делается само при первом
# запуске; потом тот же скрипт просто стартует сервер.
#
#   bash start-android.sh          установить, что не хватает, войти (один раз) и запустить сервер
#   bash start-android.sh login    войти в Claude заново (другая подписка, истёк вход)
#   bash start-android.sh update   обновить Claude Code
#
# Одной командой из Termux (скачать сервер с сайта курса и запустить):
#   pkg install -y curl unzip && curl -fsSLo claude-server.zip https://jakharbek.github.io/math_lessons/claude-server.zip \
#     && unzip -oq claude-server.zip -d claude-server && bash claude-server/start-android.sh
#
# Сайт курса в Chrome на том же телефоне обращается к http://127.0.0.1:8137 — как на компьютере.
# Нужны: 64-битный телефон (aarch64), Termux из F-Droid или GitHub (не из Google Play),
# подписка Claude (Pro или Max) и ~1,5 ГБ свободного места.

set -euo pipefail

DISTRO="${CLAUDE_ANDROID_DISTRO:-ubuntu}"
INNER_DIR=/root/claude-server
CMD="${1:-start}"

say() { printf '\033[1;34m»\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m✗\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- внутри Ubuntu
if [ "${CLAUDE_ANDROID_INSIDE:-}" = 1 ]; then
  export PATH="$HOME/.local/bin:$PATH"
  cd "$INNER_DIR"

  need_apt=()
  command -v curl >/dev/null 2>&1 || need_apt+=(curl ca-certificates)
  command -v node >/dev/null 2>&1 || need_apt+=(nodejs)
  if [ ${#need_apt[@]} -gt 0 ]; then
    say "Ubuntu: ставлю ${need_apt[*]}…"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -q && apt-get install -yq "${need_apt[@]}"
  fi
  node_major="$(node -p 'process.versions.node.split(".")[0]')"
  [ "$node_major" -ge 18 ] || die "Нужен Node.js 18+, в Ubuntu нашёлся $(node -v). Обновите Ubuntu: proot-distro reset $DISTRO"

  if ! command -v claude >/dev/null 2>&1; then
    say "Ставлю Claude Code (официальный установщик claude.ai/install.sh)…"
    curl -fsSL https://claude.ai/install.sh | bash
    grep -q '.local/bin' "$HOME/.bashrc" 2>/dev/null || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
  fi
  command -v claude >/dev/null 2>&1 || die "Claude Code не установился. Попробуйте ещё раз: bash start-android.sh"

  case "$CMD" in
    update) claude update; exit 0 ;;
    login) rm -f "$HOME/.claude/.credentials.json" ;;
  esac

  if [ ! -s "$HOME/.claude/.credentials.json" ]; then
    say "Нужно один раз войти в Claude. Сейчас откроется Claude Code:"
    say "  выберите тему → «Claude account with subscription» → откройте ссылку в браузере,"
    say "  подтвердите вход и вставьте код в Termux. Когда увидите приглашение «>», наберите /exit."
    claude || true
    [ -s "$HOME/.claude/.credentials.json" ] || die "Вход не выполнен. Запустите ещё раз: bash start-android.sh login"
  fi

  export CLAUDE_BIN="$(command -v claude)"
  say "claude-server: http://127.0.0.1:${CLAUDE_SERVER_PORT:-8137} — откройте сайт курса в Chrome на этом телефоне."
  say "Не закрывайте Termux; остановить сервер — Ctrl+C (на клавиатуре Termux: CTRL, затем c)."
  exec node server.js
fi

# ---------------------------------------------------------------- в Termux
[ -n "${PREFIX:-}" ] && [ -d "${PREFIX:-}" ] && command -v pkg >/dev/null 2>&1 \
  || die "Этот скрипт для Termux на Android. На компьютере запускайте: node server.js"

case "$(uname -m)" in
  aarch64 | x86_64) ;;
  *) die "Claude Code работает только на 64-битных устройствах, а здесь $(uname -m)." ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$HERE/server.js" ] || die "Рядом со скриптом нет server.js: распакуйте claude-server целиком."

if ! command -v proot-distro >/dev/null 2>&1; then
  say "Ставлю proot-distro (Ubuntu внутри Termux)…"
  pkg update -y && pkg install -y proot-distro
fi

installed=0
if proot-distro list --installed 2>/dev/null | grep -qw "$DISTRO"; then installed=1; fi
if [ -d "$PREFIX/var/lib/proot-distro/installed-rootfs/$DISTRO" ]; then installed=1; fi
if [ "$installed" != 1 ]; then
  say "Скачиваю Ubuntu (~150 МБ, один раз)…"
  proot-distro install "$DISTRO"
fi

# Телефон не должен усыплять Termux, пока работает сервер.
if command -v termux-wake-lock >/dev/null 2>&1; then termux-wake-lock || true; fi

env_args=(CLAUDE_ANDROID_INSIDE=1)
for v in CLAUDE_SERVER_PORT CLAUDE_SERVER_TOKEN CLAUDE_SERVER_TIMEOUT_MS CLAUDE_SERVER_ALLOWED_ORIGINS; do
  if [ -n "${!v:-}" ]; then env_args+=("$v=${!v}"); fi
done

proot-distro login "$DISTRO" --bind "$HERE:$INNER_DIR" -- \
  env "${env_args[@]}" bash "$INNER_DIR/start-android.sh" "$CMD"
