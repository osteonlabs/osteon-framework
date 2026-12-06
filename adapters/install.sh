#!/bin/sh
# adapters/install.sh - install OSTEON for Antigravity, Codex, or generic AGENTS.md agents
# from GitHub or a local checkout.
#
# Usage (remote one-liner):
#   curl -fsSL https://raw.githubusercontent.com/osteonlabs/osteon-framework/main/adapters/install.sh | sh
#
# Options:
#   --target antigravity|codex|agents  Target agent (default: antigravity)
#   --dir PATH                         Destination directory (defaults: ~/.gemini/config/plugins/osteon, ~/.codex, ~/.agents/osteon)
#   --ref REF                          Git branch or tag on github.com/osteonlabs/osteon-framework (default: main)
#   --local PATH                       Install from an existing local osteon-framework checkout instead of downloading
#   --uninstall                        Remove the installed OSTEON files from --dir

set -eu

REPO_URL="https://github.com/osteonlabs/osteon-framework"
TARGET="antigravity"
DEST=""
REF="main"
LOCAL_REPO=""
UNINSTALL=0

die() {
  printf 'osteon-install: %s\n' "$1" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target)
      shift; [ $# -gt 0 ] || die "missing value for --target"
      TARGET="$1"
      ;;
    --dir)
      shift; [ $# -gt 0 ] || die "missing value for --dir"
      DEST="$1"
      ;;
    --ref)
      shift; [ $# -gt 0 ] || die "missing value for --ref"
      REF="$1"
      ;;
    --local)
      shift; [ $# -gt 0 ] || die "missing value for --local"
      LOCAL_REPO="$1"
      ;;
    --uninstall)
      UNINSTALL=1
      ;;
    -h|--help)
      cat <<'EOF'
Install the OSTEON adapter for Antigravity, Codex, or generic agents.

Usage:
  install.sh [--target antigravity|codex|agents] [--dir PATH] [--ref REF] [--local PATH] [--uninstall]
EOF
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
  shift
done

if [ -z "$DEST" ]; then
  case "$TARGET" in
    antigravity) DEST="$HOME/.gemini/config/plugins/osteon" ;;
    codex)       DEST="$HOME/.codex" ;;
    agents)      DEST="$HOME/.agents/osteon" ;;
    *)           die "unsupported target '$TARGET'" ;;
  esac
fi

OSTEON_SKILLS="bone-adr bone-contract bone-curator bone-git bone-init bone-onboard bone-review bone-standup osteon-capture osteon-framework osteon-ossification-delivery-teaching osteon-ossification-plan-implementor osteon-ossification-plan-starter osteon-ossification-planner-project-daily osteon-single-session-ossification"

if [ "$UNINSTALL" -eq 1 ]; then
  if [ "$TARGET" = "codex" ]; then
    SKILLS_FILE="$DEST/osteon/.installed-skills"
    if [ -f "$SKILLS_FILE" ]; then
      while IFS= read -r sname; do
        [ -n "$sname" ] || continue
        rm -rf "$DEST/skills/$sname"
      done < "$SKILLS_FILE"
    else
      for sname in $OSTEON_SKILLS; do
        rm -rf "$DEST/skills/$sname"
      done
    fi
    rm -rf "$DEST/osteon"
    if [ -f "$DEST/AGENTS.md" ]; then
      TMP_AGENTS=$(mktemp "${TMPDIR:-/tmp}/osteon-uninstall.XXXXXX")
      LC_ALL=C awk '
        /<!-- OSTEON-ADAPTER:START -->/ { skip = 1; next }
        /<!-- OSTEON-ADAPTER:END -->/ { skip = 0; next }
        !skip { print }
      ' "$DEST/AGENTS.md" > "$TMP_AGENTS"
      if grep -q '[^[:space:]]' "$TMP_AGENTS" 2>/dev/null; then
        mv "$TMP_AGENTS" "$DEST/AGENTS.md"
      else
        rm -f "$TMP_AGENTS" "$DEST/AGENTS.md"
      fi
    fi
    printf 'Removed OSTEON (codex) from %s (preserved existing Codex files)\n' "$DEST"
  elif [ -d "$DEST" ]; then
    rm -rf "$DEST"
    printf 'Removed OSTEON (%s) from %s\n' "$TARGET" "$DEST"
  else
    printf 'Nothing installed at %s\n' "$DEST"
  fi
  exit 0
fi

command -v git >/dev/null 2>&1 || die "git is required"

TMP=""
cleanup() {
  [ -n "$TMP" ] && rm -rf "$TMP"
}
trap cleanup EXIT

if [ -n "$LOCAL_REPO" ]; then
  SRC_DIR=$(CDPATH='' cd -- "$LOCAL_REPO" && pwd)
else
  TMP=$(mktemp -d "${TMPDIR:-/tmp}/osteon-install.XXXXXX")
  printf 'Downloading osteon-framework (%s)...\n' "$REF"
  git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP/repo" >/dev/null 2>&1 ||
    die "failed to clone $REPO_URL (ref: $REF)"
  SRC_DIR="$TMP/repo"
fi

[ -f "$SRC_DIR/adapters/build.sh" ] || die "adapters/build.sh not found in $SRC_DIR"

mkdir -p "$(dirname "$DEST")"
sh "$SRC_DIR/adapters/build.sh" --target "$TARGET" --out "$DEST" --plugin-root "$DEST"

# Verify the scaffold templates inside the installed copy.
if [ "$TARGET" = "codex" ]; then
  sh "$DEST/osteon/scaffold/bone-init.sh" --lint-templates >/dev/null
else
  sh "$DEST/scaffold/bone-init.sh" --lint-templates >/dev/null
fi

printf '\nInstalled OSTEON (%s) to: %s\n' "$TARGET" "$DEST"
if [ "$TARGET" = "antigravity" ]; then
  printf 'Antigravity discovers the plugin automatically on next turn/session.\n'
  printf 'To scaffold a BONE, ask Antigravity: "Use bone-init to create a BONE for <project> with prefix <pfx> in <dir>"\n'
elif [ "$TARGET" = "codex" ]; then
  printf 'Codex discovers the 15 skills in %s/skills and adapter rules in %s/AGENTS.md.\n' "$DEST" "$DEST"
  printf 'To scaffold a BONE, ask Codex: "Use bone-init to create a BONE for <project> with prefix <pfx> in <dir>"\n'
fi
