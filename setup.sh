#!/bin/bash
# setup.sh — manage the srtctl tool (srt-net + srt-run + srt-ask)
# usage:
#   ./setup.sh install [--prefix DIR] [--copy]
#   ./setup.sh uninstall [--prefix DIR]
#   ./setup.sh dirs | status | clean [--yes] | reset [--yes] | help
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_SRC="$SRC_DIR/bin"
TOOLS=(srt-net srt-run srt-ask)

PREFIX_DEFAULT="${HOME}/.local/bin"
PREFIX="$PREFIX_DEFAULT"
COPY=1
YES=0
COMPLETION="auto"
CMD="${1:-help}"
if [ "$CMD" != "help" ] && [ "$CMD" != "-h" ] && [ "$CMD" != "--help" ]; then shift || true; fi
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX="${2:?--prefix needs a dir}"; shift 2;;
    --prefix=*) PREFIX="${1#--prefix=}"; shift;;
    --copy) COPY=1; shift;;
    --symlink|--link) COPY=0; shift;;
    --completion) COMPLETION="${2:?--completion needs auto|bash|zsh|fish|none}"; shift 2;;
    --completion=*) COMPLETION="${1#--completion=}"; shift;;
    --no-completion) COMPLETION="none"; shift;;
    --yes|-y) YES=1; shift;;
    -h|--help|help) CMD="help"; shift;;
    *) echo "setup.sh: unknown option: $1 (see ./setup.sh help)" >&2; exit 2;;
  esac
done

SRT_CONFIG="${SRT_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/srt}"
SRT_STATE="${SRT_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/srt}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "setup.sh: missing dependency: $1" >&2; return 1; }; }

make_dirs() {
  mkdir -p "$SRT_CONFIG/profiles" "$SRT_STATE/sessions" "$PREFIX"
}

CFG_SRC="$SRC_DIR/profiles"

seed_configs() {
  local src="$CFG_SRC/base.json" dst="$SRT_CONFIG/base.json"
  if [ ! -f "$dst" ]; then
    if [ -f "$src" ]; then cp "$src" "$dst"; else echo "setup.sh: no seed: $src" >&2; return 1; fi
    echo "created: $dst"
  else
    echo "exists:  $dst (not overwritten)"
  fi
  local f
  for f in "$CFG_SRC/"*.json; do
    [ -f "$f" ] || continue
    local name; name="$(basename "$f")"
    [ "$name" = "base.json" ] && continue
    if [ ! -f "$SRT_CONFIG/profiles/$name" ]; then
      cp "$f" "$SRT_CONFIG/profiles/$name"
      echo "created: $SRT_CONFIG/profiles/$name"
    else
      echo "exists:  $SRT_CONFIG/profiles/$name (not overwritten)"
    fi
  done
}

do_install() {
  need jq || exit 1
  command -v srt >/dev/null || echo "warning: 'srt' not found on PATH (srt-run needs it at runtime)" >&2
  for t in "${TOOLS[@]}"; do
    [ -f "$BIN_SRC/$t" ] || { echo "setup.sh: missing source: $BIN_SRC/$t" >&2; exit 1; }
    chmod +x "$BIN_SRC/$t"
  done
  make_dirs
  seed_configs
  for t in "${TOOLS[@]}"; do
    if [ "$COPY" -eq 1 ]; then
      cp -f "$BIN_SRC/$t" "$PREFIX/$t"
      chmod +x "$PREFIX/$t"
      echo "installed (copy): $PREFIX/$t"
    else
      ln -sf "$BIN_SRC/$t" "$PREFIX/$t"
      echo "installed (symlink): $PREFIX/$t -> $BIN_SRC/$t"
    fi
  done
  case ":$PATH:" in
    *":$PREFIX:"*) ;;
    *) echo "note: $PREFIX is not on PATH. Add: export PATH=\"$PREFIX:\$PATH\"" >&2;;
  esac
  install_completion "$COMPLETION"
  echo "config: $SRT_CONFIG   state: $SRT_STATE"
}

install_completion() {
  local which="$1" src dst
  case "$which" in
    none) return 0 ;;
    auto)
      case "${SHELL:-}" in
        *fish) which="fish" ;;
        *zsh) which="zsh" ;;
        *bash) which="bash" ;;
        *) echo "completion: skipped (unknown SHELL=${SHELL:-unset}, use --completion bash|zsh|fish)"; return 0 ;;
      esac ;;
  esac
  src="$SRC_DIR/completions/$which"
  [ -f "$src" ] || { echo "completion: no source: $src" >&2; return 1; }
  case "$which" in
    bash)
      dst="${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/srtctl"
      mkdir -p "$(dirname "$dst")"; cp -f "$src" "$dst" ;;
    zsh)
      if [ -n "${ZSH_CUSTOM:-}" ]; then dst="$ZSH_CUSTOM/completions/_srtctl"
      else dst="$HOME/.oh-my-zsh/custom/completions/_srtctl"; fi
      mkdir -p "$(dirname "$dst")"; cp -f "$src" "$dst"
      echo "completion: zsh installed — restart the shell or run: rm -f ~/.zcompdump && exec zsh" ;;
    fish)
      dst="${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions/srtctl.fish"
      mkdir -p "$(dirname "$dst")"; cp -f "$src" "$dst" ;;
    *) echo "completion: unknown shell: $which (want bash|zsh|fish|none)" >&2; return 2 ;;
  esac
  echo "installed (completion/$which): $dst"
}

do_uninstall() {
  for t in "${TOOLS[@]}"; do
    if [ -L "$PREFIX/$t" ] || [ -f "$PREFIX/$t" ]; then
      rm -f "$PREFIX/$t"
      echo "removed: $PREFIX/$t"
    else
      echo "absent:  $PREFIX/$t"
    fi
  done
  for c in "${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/srtctl" \
           "${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/completions/_srtctl" \
           "${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions/srtctl.fish"; do
    if [ -f "$c" ]; then rm -f "$c"; echo "removed: $c"; fi
  done
}

do_clean() {
  local sess="$SRT_STATE/sessions"
  if [ ! -d "$sess" ]; then echo "nothing to clean: $sess missing"; return 0; fi
  if [ "$(ls -A "$sess" 2>/dev/null || true)" = "" ]; then echo "already clean: $sess"; return 0; fi
  if [ "$YES" -eq 0 ]; then
    echo "about to delete all sessions in: $sess"
    printf 'type YES to confirm: '; read -r ans
    [ "$ans" = "YES" ] || { echo "aborted"; exit 1; }
  fi
  rm -rf "${sess:?}/"*
  echo "cleared: $sess"
}

do_remove_data() {
  if [ "$YES" -eq 0 ]; then
    echo "about to delete:"
    echo "  $SRT_CONFIG"
    echo "  $SRT_STATE"
    printf 'type YES to confirm: '; read -r ans
    [ "$ans" = "YES" ] || { echo "aborted"; exit 1; }
  fi
  rm -rf "${SRT_CONFIG:?}" "${SRT_STATE:?}"
  echo "removed config + state dirs"
}

do_status() {
  echo "src:    $SRC_DIR/bin"
  echo "prefix: $PREFIX"
  echo "config: $SRT_CONFIG"
  echo "state:  $SRT_STATE"
  echo
  for t in "${TOOLS[@]}"; do
    if [ -L "$PREFIX/$t" ]; then echo "$t: symlink -> $(readlink "$PREFIX/$t")"
    elif [ -f "$PREFIX/$t" ]; then
      if diff -q "$BIN_SRC/$t" "$PREFIX/$t" >/dev/null 2>&1; then echo "$t: file at $PREFIX/$t (in sync)"
      else echo "$t: file at $PREFIX/$t (STALE — run ./setup.sh install)"; fi
    else echo "$t: NOT INSTALLED in $PREFIX"
    fi
  done
  echo
  echo "deps: jq=$([ -x "$(command -v jq 2>/dev/null || echo /nonexistent)" ] && echo ok || echo MISSING) srt=$([ -x "$(command -v srt 2>/dev/null || echo /nonexistent)" ] && echo ok || echo MISSING)"
  echo "dirs: config=$([ -d "$SRT_CONFIG" ] && echo ok || echo missing) profiles=$([ -d "$SRT_CONFIG/profiles" ] && echo ok || echo missing) sessions=$([ -d "$SRT_STATE/sessions" ] && echo ok || echo missing)"
  local n=0
  if [ -d "$SRT_STATE/sessions" ]; then n=$(ls -1 "$SRT_STATE/sessions" 2>/dev/null | wc -l | tr -d ' '); fi
  echo "live sessions: $n"
}

do_help() {
  cat <<EOF
setup.sh — manage srtctl (srt-net + srt-run + srt-ask)

  ./setup.sh install [--prefix DIR] [--symlink] [--completion auto|bash|zsh|fish|none]
      copy (default) bin/* into DIR (default: $PREFIX_DEFAULT),
      create config/state dirs, seed base.json + profiles (no overwrite),
      install shell completion for the current shell (from \$SHELL).
      Use --symlink for dev loop (link instead of copy).
      Use --no-completion (or --completion none) to skip completions.

  ./setup.sh uninstall [--prefix DIR]
      remove installed tools from DIR (leaves config/state alone).

  ./setup.sh dirs
      only create required dirs (no install, no seeding).

  ./setup.sh status
      show install/dirs/deps/session state.

  ./setup.sh clean [--yes]
      delete old session data under \$SRT_STATE/sessions.

  ./setup.sh reset [--yes]
      uninstall + delete config/state dirs and files.

env: SRT_CONFIG (default ~/.config/srt), SRT_STATE (default ~/.local/state/srt)
EOF
}

case "$CMD" in
  install) do_install;;
  uninstall) do_uninstall;;
  dirs) make_dirs; echo "dirs ok: $SRT_CONFIG/profiles $SRT_STATE/sessions $PREFIX";;
  status) do_status;;
  clean) do_clean;;
  reset) do_uninstall; do_remove_data;;
  help|-h|--help) do_help;;
  *) echo "setup.sh: unknown command: $CMD (see ./setup.sh help)" >&2; exit 2;;
esac
