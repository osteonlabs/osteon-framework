#!/bin/sh
# codex-session-start.sh - Codex / CLI session-start wrapper for OSTEON BONE repositories.
#
# Usage: sh codex-session-start.sh [DIR]
# Runs OSTEON's remote fast-forward pull (session-start.sh) and the BONE's
# decay-check.sh in plain text. Silent when healthy or outside a BONE. Always exits 0.

set -u

OSTEON_HOME=$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd) || exit 0
SKILLS_DIR=${BONE_T0_ROOT:-}
if [ -z "$SKILLS_DIR" ]; then
  PARENT_DIR=$(CDPATH='' cd -- "$OSTEON_HOME/.." 2>/dev/null && pwd) || PARENT_DIR=""
  if [ -n "$PARENT_DIR" ] && [ -d "$PARENT_DIR/skills/bone-init" ]; then
    SKILLS_DIR="$PARENT_DIR/skills"
  elif [ -d "$OSTEON_HOME/skills" ]; then
    SKILLS_DIR="$OSTEON_HOME/skills"
  fi
fi

CAND=${1:-${BONE_ROOT:-${CLAUDE_PROJECT_DIR:-$PWD}}}
P=""
_d="$CAND"
while [ -n "$_d" ]; do
  if [ -f "$_d/MANIFEST.yaml" ] && grep -q '^bone_version:' "$_d/MANIFEST.yaml" 2>/dev/null; then
    P=$(CDPATH='' cd -- "$_d" 2>/dev/null && pwd) || P="$_d"
    break
  fi
  _parent=$(dirname "$_d")
  [ "$_parent" = "$_d" ] && break
  _d="$_parent"
done

[ -n "$P" ] || exit 0

export CLAUDE_PROJECT_DIR="$P"
export BONE_ROOT="$P"
export CLAUDE_PLUGIN_ROOT="$OSTEON_HOME"
[ -n "$SKILLS_DIR" ] && export BONE_T0_ROOT="$SKILLS_DIR"

RAW1=""
if [ -r "$OSTEON_HOME/hooks/session-start.sh" ]; then
  RAW1=$(printf '{}' | sh "$OSTEON_HOME/hooks/session-start.sh" 2>/dev/null || true)
fi

MSG1="$RAW1"
case "$RAW1" in
  *'{"hookSpecificOutput":'*)
    MSG1=$(printf '%s' "$RAW1" | LC_ALL=C awk '
      { buf = buf $0 }
      END {
        if (match(buf, /"additionalContext":"([^"\\]|\\.)*"/)) {
          s = substr(buf, RSTART + 21, RLENGTH - 22)
          gsub(/\\n/, "\n", s)
          gsub(/\\r/, "\r", s)
          gsub(/\\t/, "\t", s)
          gsub(/\\"/, "\"", s)
          gsub(/\\\\/, "\\", s)
          print s
        }
      }
    ')
    ;;
esac

MSG2=""
if [ -f "$P/.claude/hooks/decay-check.sh" ] && [ "${BONE_DECAY_CHECK:-on}" != "off" ]; then
  MSG2=$(sh "$P/.claude/hooks/decay-check.sh" </dev/null 2>/dev/null || true)
fi

[ -n "$MSG1" ] && printf '%s\n' "$MSG1"
[ -n "$MSG2" ] && printf '%s\n' "$MSG2"
exit 0
