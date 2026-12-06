#!/bin/sh
# adapters/build.sh - build multi-agent adapter bundles from plugins/osteon/ without duplicating
# skills or scaffold content in git.
#
# Usage:
#   sh adapters/build.sh --target antigravity|codex|agents --out DIR [--plugin-root PATH]

set -eu

ROOT=${OSTEON_REPO_ROOT:-$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)}
SRC_PLUGIN="$ROOT/plugins/osteon"

TARGET=""
OUT_DIR=""
PLUGIN_ROOT=""

die() {
  printf 'adapters/build.sh: %s\n' "$1" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target)
      shift
      [ $# -gt 0 ] || die "missing value for --target"
      TARGET="$1"
      ;;
    --out)
      shift
      [ $# -gt 0 ] || die "missing value for --out"
      OUT_DIR="$1"
      ;;
    --plugin-root)
      shift
      [ $# -gt 0 ] || die "missing value for --plugin-root"
      PLUGIN_ROOT="$1"
      ;;
    -h|--help)
      cat <<'EOF'
Usage: adapters/build.sh --target antigravity|codex|agents --out DIR [--plugin-root PATH]

Targets:
  antigravity   Build a complete Antigravity plugin bundle (plugin.json, hooks.json,
                rules/AGENTS.md, scaffold/, skills/).
  codex         Install/update OSTEON skills, helper hooks, and AGENTS.md block inside
                a Codex home directory (e.g. ~/.codex) without touching other files.
  agents        Build a portable .agents-compatible bundle (skills/, scaffold/, AGENTS.md).
EOF
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
  shift
done

[ -n "$TARGET" ] || die "--target is required (antigravity | codex | agents)"
[ -n "$OUT_DIR" ] || die "--out is required"
[ -d "$SRC_PLUGIN/skills" ] || die "missing source skills at $SRC_PLUGIN/skills"
[ -d "$SRC_PLUGIN/scaffold" ] || die "missing source scaffold at $SRC_PLUGIN/scaffold"

VERSION=$(LC_ALL=C sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$SRC_PLUGIN/.claude-plugin/plugin.json" | head -n 1)
[ -n "$VERSION" ] || VERSION="0.1.4"

# Normalize line endings on copied shell scripts in case checkout added CRLF on Windows.
strip_cr() {
  if [ -f "$1" ]; then
    LC_ALL=C tr -d '\r' < "$1" > "$1.tmp" && mv "$1.tmp" "$1"
  fi
}

adapt_bone_init() {
  _src="$1"
  _dst="$2"
  _root_expr="$3"
  LC_ALL=C awk -v root_raw="$_root_expr" '
    function escape_gsub(s) { gsub(/&/, "\\\\&", s); return s }
    BEGIN { in_fm = 0; fm_done = 0; root_esc = escape_gsub(root_raw) }
    NR == 1 && /^---[[:space:]]*$/ { in_fm = 1; print "---"; next }
    in_fm && /^---[[:space:]]*$/ { in_fm = 0; fm_done = 1; print "---"; next }
    in_fm {
      if ($0 ~ /^(allowed-tools|argument-hint):/) next
      print; next
    }
    {
      gsub(/\$\{CLAUDE_PLUGIN_ROOT\}/, root_esc)
      print
    }
    END {
      print ""
      print "- CONTEXT (Windows / cross-platform): if `sh` is not directly on `PATH`, run `bone-init.sh` with `git -c alias.run=\"!sh '"'"'" root_raw "/scaffold/bone-init.sh'"'"'\" run ...`."
    }
  ' "$_src" | LC_ALL=C tr -d '\r' > "$_dst"
}

mkdir -p "$OUT_DIR"

case "$TARGET" in
  antigravity)
    # Replace only OSTEON-owned paths; never wipe unrelated files in $OUT_DIR.
    rm -rf "$OUT_DIR/skills" "$OUT_DIR/scaffold" "$OUT_DIR/hooks" "$OUT_DIR/rules"
    rm -f "$OUT_DIR/plugin.json" "$OUT_DIR/hooks.json" "$OUT_DIR/assets/logo.png"
    ADAPTER_SRC="$ROOT/adapters/antigravity"
    [ -d "$ADAPTER_SRC" ] || die "missing adapter directory $ADAPTER_SRC"

    # Resolve plugin root path recorded in adapted skills.
    if [ -n "$PLUGIN_ROOT" ]; then
      RESOLVED_ROOT="$PLUGIN_ROOT"
    else
      RESOLVED_ROOT=$(CDPATH='' cd -- "$OUT_DIR" && pwd)
    fi

    # 1. plugin.json
    LC_ALL=C sed "s/{{VERSION}}/$VERSION/g" "$ADAPTER_SRC/plugin.json.tmpl" |
      LC_ALL=C tr -d '\r' > "$OUT_DIR/plugin.json"

    # 2. logo asset
    if [ -f "$SRC_PLUGIN/.claude-plugin/icon.png" ]; then
      mkdir -p "$OUT_DIR/assets"
      cp "$SRC_PLUGIN/.claude-plugin/icon.png" "$OUT_DIR/assets/logo.png"
    fi

    # 3. hooks.json + hooks/
    LC_ALL=C tr -d '\r' < "$ADAPTER_SRC/hooks.json" > "$OUT_DIR/hooks.json"
    mkdir -p "$OUT_DIR/hooks"
    cp "$SRC_PLUGIN/hooks/"*.sh "$OUT_DIR/hooks/"
    cp "$ADAPTER_SRC/hooks/agy-session-start.sh" "$OUT_DIR/hooks/agy-session-start.sh"
    for hf in "$OUT_DIR/hooks/"*.sh; do
      strip_cr "$hf"
      chmod +x "$hf"
    done

    # 4. rules/AGENTS.md
    mkdir -p "$OUT_DIR/rules"
    LC_ALL=C tr -d '\r' < "$ADAPTER_SRC/rules/AGENTS.md" > "$OUT_DIR/rules/AGENTS.md"

    # 5. scaffold/ and skills/
    cp -R "$SRC_PLUGIN/scaffold" "$OUT_DIR/scaffold"
    find "$OUT_DIR/scaffold" -type f -name '*.sh' | while IFS= read -r sf; do
      strip_cr "$sf"
      chmod +x "$sf"
    done

    cp -R "$SRC_PLUGIN/skills" "$OUT_DIR/skills"
    adapt_bone_init "$SRC_PLUGIN/skills/bone-init/SKILL.md" "$OUT_DIR/skills/bone-init/SKILL.md" "$RESOLVED_ROOT"
    find "$OUT_DIR/skills" -type f \( -name '*.sh' -o -name '*.py' \) | while IFS= read -r kf; do
      strip_cr "$kf"
    done
    ;;

  codex)
    CODEX_SRC="$ROOT/adapters/codex"
    [ -d "$CODEX_SRC" ] || die "missing codex adapter directory $CODEX_SRC"

    if [ -n "$PLUGIN_ROOT" ]; then
      CODEX_BASE="$PLUGIN_ROOT"
    else
      CODEX_BASE=$(CDPATH='' cd -- "$OUT_DIR" && pwd)
    fi
    OSTEON_HOME="$CODEX_BASE/osteon"
    SKILLS_DIR="$CODEX_BASE/skills"

    mkdir -p "$OUT_DIR/skills" "$OSTEON_HOME/hooks"

    # Install/refresh only OSTEON's skills and record them for dynamic uninstall.
    MANIFEST_SKILLS="$OSTEON_HOME/.installed-skills"
    : > "$MANIFEST_SKILLS"
    for sd in "$SRC_PLUGIN/skills"/*/; do
      [ -d "$sd" ] || continue
      sname=$(basename "${sd%/}")
      rm -rf "$OUT_DIR/skills/$sname"
      cp -R "${sd%/}" "$OUT_DIR/skills/$sname"
      printf '%s\n' "$sname" >> "$MANIFEST_SKILLS"
    done
    strip_cr "$MANIFEST_SKILLS"
    adapt_bone_init "$SRC_PLUGIN/skills/bone-init/SKILL.md" "$OUT_DIR/skills/bone-init/SKILL.md" "$OSTEON_HOME"
    find "$OUT_DIR/skills" -type f \( -name '*.sh' -o -name '*.py' \) | while IFS= read -r kf; do
      strip_cr "$kf"
    done

    rm -rf "$OSTEON_HOME/scaffold"
    cp -R "$SRC_PLUGIN/scaffold" "$OSTEON_HOME/scaffold"
    find "$OSTEON_HOME/scaffold" -type f -name '*.sh' | while IFS= read -r sf; do
      strip_cr "$sf"
      chmod +x "$sf"
    done

    cp "$SRC_PLUGIN/hooks/"*.sh "$OSTEON_HOME/hooks/"
    cp "$CODEX_SRC/hooks/codex-session-start.sh" "$OSTEON_HOME/hooks/codex-session-start.sh"
    for hf in "$OSTEON_HOME/hooks/"*.sh; do
      strip_cr "$hf"
      chmod +x "$hf"
    done

    # Idempotently insert/update the OSTEON block inside AGENTS.md, preserving user rules.
    BLOCK_TMP=$(mktemp "${TMPDIR:-/tmp}/osteon-codex-block.XXXXXX")
    AGENTS_TMP=$(mktemp "${TMPDIR:-/tmp}/osteon-codex-agents.XXXXXX")
    LC_ALL=C awk -v home_raw="$OSTEON_HOME" -v sdir_raw="$SKILLS_DIR" '
      function escape_gsub(s) { gsub(/&/, "\\\\&", s); return s }
      BEGIN { home = escape_gsub(home_raw); sdir = escape_gsub(sdir_raw) }
      {
        gsub(/\{\{OSTEON_HOME\}\}/, home)
        gsub(/\{\{SKILLS_DIR\}\}/, sdir)
        print
      }
    ' "$CODEX_SRC/AGENTS.md.tmpl" | LC_ALL=C tr -d '\r' > "$BLOCK_TMP"

    if [ -f "$OUT_DIR/AGENTS.md" ]; then
      LC_ALL=C awk '
        /<!-- OSTEON-ADAPTER:START -->/ { skip = 1; next }
        /<!-- OSTEON-ADAPTER:END -->/ { skip = 0; next }
        !skip { print }
      ' "$OUT_DIR/AGENTS.md" | LC_ALL=C tr -d '\r' > "$AGENTS_TMP"
      # Trim trailing blank lines before appending updated block.
      LC_ALL=C awk '
        { lines[NR] = $0; if ($0 ~ /[^[:space:]]/) last = NR }
        END { for (i = 1; i <= last; i++) print lines[i] }
      ' "$AGENTS_TMP" > "$OUT_DIR/AGENTS.md"
      [ -s "$OUT_DIR/AGENTS.md" ] && printf '\n' >> "$OUT_DIR/AGENTS.md"
      cat "$BLOCK_TMP" >> "$OUT_DIR/AGENTS.md"
    else
      cp "$BLOCK_TMP" "$OUT_DIR/AGENTS.md"
    fi
    rm -f "$BLOCK_TMP" "$AGENTS_TMP"
    ;;

  agents)
    # Replace only OSTEON-owned paths; never wipe unrelated files in $OUT_DIR.
    rm -rf "$OUT_DIR/scaffold"
    mkdir -p "$OUT_DIR/skills"
    if [ -n "$PLUGIN_ROOT" ]; then
      RESOLVED_ROOT="$PLUGIN_ROOT"
    else
      RESOLVED_ROOT=$(CDPATH='' cd -- "$OUT_DIR" && pwd)
    fi

    cp -R "$SRC_PLUGIN/scaffold" "$OUT_DIR/scaffold"
    find "$OUT_DIR/scaffold" -type f -name '*.sh' | while IFS= read -r sf; do
      strip_cr "$sf"
      chmod +x "$sf"
    done

    for sd in "$SRC_PLUGIN/skills"/*/; do
      [ -d "$sd" ] || continue
      sname=$(basename "${sd%/}")
      rm -rf "$OUT_DIR/skills/$sname"
      cp -R "${sd%/}" "$OUT_DIR/skills/$sname"
    done
    adapt_bone_init "$SRC_PLUGIN/skills/bone-init/SKILL.md" "$OUT_DIR/skills/bone-init/SKILL.md" "$RESOLVED_ROOT"

    cat > "$OUT_DIR/AGENTS.md" <<EOF
# OSTEON Adapter Rules

When working in a BONE knowledge repository (a workspace with \`MANIFEST.yaml\` declaring \`bone_version:\`):

1. Read \`CLAUDE.md\` first (L1 constitution), then \`MANIFEST.yaml\`, then \`.claude/skills/<prefix>-context/SKILL.md\`.
2. Do not copy rules from \`CLAUDE.md\` into \`AGENTS.md\` (OSTEON invariant R1: reference, never copy).
3. At the start of every session in a BONE, run \`sh .claude/hooks/decay-check.sh\` (with \`BONE_ROOT\` set to the BONE root and \`BONE_T0_ROOT\` set to \`$RESOLVED_ROOT/skills\`).
4. Map \`/osteon:<name>\` references in skills to \`$RESOLVED_ROOT/skills/<name>/SKILL.md\`.
EOF
    ;;

  *)
    die "unsupported target '$TARGET' (expected antigravity, codex, or agents)"
    ;;
esac

printf 'Built OSTEON adapter (%s, version %s) at %s\n' "$TARGET" "$VERSION" "$OUT_DIR"
