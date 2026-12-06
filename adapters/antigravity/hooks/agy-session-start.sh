#!/bin/sh
# agy-session-start.sh - Antigravity SessionStart bridge for OSTEON BONE repositories.
#
# Reads Antigravity's JSON payload on stdin, detects whether any active workspace
# (or cwd) is a BONE (contains MANIFEST.yaml declaring bone_version:), runs
# OSTEON's session-start pull + the BONE's decay check, and prints an
# Antigravity SessionStart JSON response on stdout.
#
# Always exits 0 so a hook error never blocks a session.

set -u

PLUGIN_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." 2>/dev/null && pwd) || {
  printf '{}\n'
  exit 0
}

# Read stdin JSON only when stdin is open and not a terminal.
if [ -t 0 ] || ! ( : 3<&0 ) 2>/dev/null; then
  IN=""
else
  IN=$(cat 2>/dev/null || true)
fi

# Extract candidate directory paths from workspacePaths[] and cwd using POSIX awk.
# Converts JSON escaped backslashes (\\) to forward slashes (/) so Windows paths
# work seamlessly inside Git Bash / POSIX sh.
extract_candidates() {
  printf '%s' "$1" | LC_ALL=C awk '
    function unescape(s,    out, i, c, n) {
      out = ""
      n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == "\\" && i < n) {
          i++
          c = substr(s, i, 1)
          if (c == "\\") out = out "/"
          else if (c == "/") out = out "/"
          else if (c == "\"") out = out "\""
          else out = out c
        } else {
          out = out c
        }
      }
      return out
    }
    function emit_strings(chunk,    rest, i, ch, esc, str, in_str) {
      rest = chunk
      in_str = 0
      esc = 0
      str = ""
      for (i = 1; i <= length(rest); i++) {
        ch = substr(rest, i, 1)
        if (!in_str) {
          if (ch == "\"") {
            in_str = 1
            str = ""
          }
        } else {
          if (esc) {
            str = str "\\" ch
            esc = 0
          } else if (ch == "\\") {
            esc = 1
          } else if (ch == "\"") {
            in_str = 0
            if (length(str) > 0) print unescape(str)
          } else {
            str = str ch
          }
        }
      }
    }
    { buf = buf $0 "\n" }
    END {
      if (match(buf, /"workspacePaths"[ \t\r\n]*:[ \t\r\n]*\[[^\]]*\]/)) {
        wp = substr(buf, RSTART, RLENGTH)
        sub(/^"workspacePaths"[ \t\r\n]*:[ \t\r\n]*\[/, "", wp)
        sub(/\]$/, "", wp)
        emit_strings(wp)
      }
      if (match(buf, /"cwd"[ \t\r\n]*:[ \t\r\n]*"([^"\\]|\\.)*"/)) {
        cw = substr(buf, RSTART, RLENGTH)
        sub(/^"cwd"[ \t\r\n]*:[ \t\r\n]*"/, "", cw)
        sub(/"$/, "", cw)
        if (length(cw) > 0) print unescape(cw)
      }
    }
  '
}

find_bone_upward() {
  _d="$1"
  while [ -n "$_d" ]; do
    if [ -d "$_d" ] && [ -f "$_d/MANIFEST.yaml" ] && grep -q '^bone_version:' "$_d/MANIFEST.yaml" 2>/dev/null; then
      CDPATH='' cd -- "$_d" 2>/dev/null && pwd && return 0
      printf '%s\n' "$_d"
      return 0
    fi
    _parent=$(dirname "$_d")
    [ "$_parent" = "$_d" ] && break
    _d="$_parent"
  done
  return 1
}

P=""
CANDIDATES=$(extract_candidates "$IN" 2>/dev/null || true)
if [ -n "$CANDIDATES" ]; then
  while IFS= read -r cand; do
    [ -n "$cand" ] || continue
    if P=$(find_bone_upward "$cand"); then
      break
    fi
  done <<EOF
$CANDIDATES
EOF
fi

# Fallback when invoked manually outside Antigravity stdin.
if [ -z "$P" ]; then
  for cand in "${BONE_ROOT:-}" "${CLAUDE_PROJECT_DIR:-}" "$PWD"; do
    [ -n "$cand" ] || continue
    if P=$(find_bone_upward "$cand"); then
      break
    fi
  done
fi

if [ -z "$P" ]; then
  printf '{}\n'
  exit 0
fi

export CLAUDE_PROJECT_DIR="$P"
export BONE_ROOT="$P"
export CLAUDE_PLUGIN_ROOT="$PLUGIN_DIR"
export BONE_T0_ROOT="$PLUGIN_DIR/skills"

# Run upstream OSTEON session-start (handles fast-forward pull + fallback decay-check).
RAW1=""
if [ -r "$PLUGIN_DIR/hooks/session-start.sh" ]; then
  RAW1=$(printf '{}' | sh "$PLUGIN_DIR/hooks/session-start.sh" 2>/dev/null || true)
fi

# Unwrap Claude JSON envelope if session-start.sh emitted reloadSkills JSON.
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

# Run the BONE repository's own decay-check.sh if present (session-start.sh defers to it).
MSG2=""
if [ -f "$P/.claude/hooks/decay-check.sh" ] && [ "${BONE_DECAY_CHECK:-on}" != "off" ]; then
  MSG2=$(sh "$P/.claude/hooks/decay-check.sh" </dev/null 2>/dev/null || true)
fi

MSG=""
if [ -n "$MSG1" ] && [ -n "$MSG2" ]; then
  MSG="$MSG1
$MSG2"
elif [ -n "$MSG1" ]; then
  MSG="$MSG1"
elif [ -n "$MSG2" ]; then
  MSG="$MSG2"
fi

if [ -z "$MSG" ]; then
  printf '{}\n'
  exit 0
fi

J=$(printf '%s' "$MSG" | LC_ALL=C tr -d '\000-\010\013\014\016-\037\177' |
  LC_ALL=C sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e "s/$(printf '\t')/\\\\t/g" -e "s/$(printf '\r')/\\\\r/g" |
  LC_ALL=C awk 'NR > 1 { printf "\\n" } { printf "%s", $0 }')

printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}\n' "$J"
exit 0
