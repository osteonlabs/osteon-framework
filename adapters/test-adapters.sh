#!/bin/sh
# adapters/test-adapters.sh - end-to-end verification for the multi-agent adapters.

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/osteon-adapter-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

PASS=0
ok() {
  PASS=$((PASS + 1))
  printf 'ok   %s\n' "$1"
}

fail() {
  printf 'FAIL %s\n' "$1" >&2
  exit 1
}

PY=$(command -v python3 2>/dev/null || command -v python 2>/dev/null || true)
[ -n "$PY" ] || fail "python or python3 required to validate JSON/YAML in tests"
if [ "$PY" = "/c/Users/${USERNAME:-}/AppData/Local/Microsoft/WindowsApps/python3" ] || ! "$PY" -c "import sys" >/dev/null 2>&1; then
  PY=$(command -v python 2>/dev/null || true)
fi
[ -n "$PY" ] || fail "working python interpreter not found"

AGY_OUT="$TMP/agy-osteon"
CODEX_OUT="$TMP/codex-home"
AGENTS_OUT="$TMP/agents-osteon"

# 1. Build all three targets (and verify non-destructive behavior on existing files)
mkdir -p "$AGY_OUT" "$AGENTS_OUT" "$CODEX_OUT/skills/my-custom-skill"
printf 'keep-agy\n' > "$AGY_OUT/.sentinel"
printf 'keep-agents\n' > "$AGENTS_OUT/.sentinel"
printf 'custom skill\n' > "$CODEX_OUT/skills/my-custom-skill/SKILL.md"
printf '# User Global Rules\n\nKeep tests fast.\n' > "$CODEX_OUT/AGENTS.md"
printf 'secret = true\n' > "$CODEX_OUT/auth.json"

sh "$ROOT/adapters/build.sh" --target antigravity --out "$AGY_OUT" --plugin-root "$AGY_OUT" >/dev/null
[ -f "$AGY_OUT/.sentinel" ] || fail "antigravity build wiped pre-existing file in OUT_DIR"
ok "build antigravity target non-destructively"

sh "$ROOT/adapters/build.sh" --target codex --out "$CODEX_OUT" --plugin-root "$CODEX_OUT" >/dev/null
# Re-run build to verify idempotent AGENTS.md block replacement
sh "$ROOT/adapters/build.sh" --target codex --out "$CODEX_OUT" --plugin-root "$CODEX_OUT" >/dev/null
[ -f "$CODEX_OUT/skills/my-custom-skill/SKILL.md" ] || fail "codex build deleted existing user skill"
[ -f "$CODEX_OUT/auth.json" ] || fail "codex build deleted auth.json"
[ -f "$CODEX_OUT/osteon/.installed-skills" ] || fail "missing codex .installed-skills manifest"
grep -q 'Keep tests fast\.' "$CODEX_OUT/AGENTS.md" || fail "codex build erased existing AGENTS.md content"
[ "$(grep -c 'OSTEON-ADAPTER:START' "$CODEX_OUT/AGENTS.md")" -eq 1 ] || fail "codex AGENTS.md block duplicated"
[ -x "$CODEX_OUT/osteon/hooks/codex-session-start.sh" ] || [ -f "$CODEX_OUT/osteon/hooks/codex-session-start.sh" ] || fail "missing codex-session-start.sh"
ok "build codex target idempotently while preserving user files"

sh "$ROOT/adapters/build.sh" --target agents --out "$AGENTS_OUT" --plugin-root "$AGENTS_OUT" >/dev/null
[ -f "$AGENTS_OUT/.sentinel" ] || fail "agents build wiped pre-existing file in OUT_DIR"
ok "build agents target non-destructively"

[ -f "$AGY_OUT/plugin.json" ] || fail "missing plugin.json"
[ -f "$AGY_OUT/hooks.json" ] || fail "missing hooks.json"
[ -f "$AGY_OUT/rules/AGENTS.md" ] || fail "missing rules/AGENTS.md"
[ -f "$AGENTS_OUT/AGENTS.md" ] || fail "missing agents/AGENTS.md"

# 2. Validate JSON schemas, Antigravity plugin.json allowed keys, no em-dash, skill frontmatter
"$PY" - "$AGY_OUT" "$ROOT/adapters" <<'PY' || fail "schema or lint validation failed"
import glob, json, os, sys

agy_out, adapters_src = sys.argv[1], sys.argv[2]

pj = json.load(open(os.path.join(agy_out, "plugin.json"), encoding="utf-8"))
allowed = {"name", "description", "logo", "suggestedPrompts", "displayName", "version", "author", "homepage", "repository", "disabled"}
extra = set(pj) - allowed
assert not extra, f"disallowed plugin.json keys: {extra}"
assert pj.get("name") == "osteon", pj
assert os.path.isfile(os.path.join(agy_out, pj["logo"])), "missing logo file"

hj = json.load(open(os.path.join(agy_out, "hooks.json"), encoding="utf-8"))
assert "osteon-session-start" in hj and "SessionStart" in hj["osteon-session-start"], hj
assert isinstance(hj["osteon-session-start"]["SessionStart"], list), "SessionStart must be flat list"

# No em-dash (U+2014) in any adapter source or generated text file
em = "\u2014"
for base in [adapters_src, agy_out]:
    for dirpath, _, files in os.walk(base):
        for fn in files:
            if fn.endswith((".png", ".jpg", ".jpeg", ".webp")):
                continue
            p = os.path.join(dirpath, fn)
            txt = open(p, encoding="utf-8", errors="ignore").read()
            assert em not in txt, f"em-dash found in {p}"

# Check all 15 skills have strictly name + description frontmatter
skills = sorted(glob.glob(os.path.join(agy_out, "skills", "*", "SKILL.md")))
assert len(skills) == 15, f"expected 15 skills, got {len(skills)}"
try:
    import yaml
except ImportError:
    yaml = None

for sp in skills:
    txt = open(sp, encoding="utf-8").read()
    assert txt.startswith("---\n"), f"missing frontmatter: {sp}"
    fm_raw = txt.split("---", 2)[1]
    d = os.path.basename(os.path.dirname(sp))
    if yaml:
        fm = yaml.safe_load(fm_raw)
        assert set(fm) == {"name", "description"}, f"unexpected frontmatter keys in {sp}: {set(fm)}"
        assert fm["name"] == d, f"name mismatch in {sp}"
    else:
        assert f"name: {d}" in fm_raw, f"name missing in {sp}"
        assert "allowed-tools:" not in fm_raw and "argument-hint:" not in fm_raw, f"claude-only key left in {sp}"

bone_init = open(os.path.join(agy_out, "skills", "bone-init", "SKILL.md"), encoding="utf-8").read()
assert "${CLAUDE_PLUGIN_ROOT}" not in bone_init, "unsubstituted CLAUDE_PLUGIN_ROOT in bone-init"
PY
ok "plugin.json, hooks.json, no em-dash, and 15 skill frontmatters valid"

# 3. Test bone-init.sh inside built plugin
BONE_DIR="$TMP/sample-bone"
sh "$AGY_OUT/scaffold/bone-init.sh" --lint-templates >/dev/null
ok "scaffold --lint-templates passes"

sh "$AGY_OUT/scaffold/bone-init.sh" --project "Sample Project" --prefix spj --dir "$BONE_DIR" --owner tester >/dev/null
[ -f "$BONE_DIR/MANIFEST.yaml" ] || fail "bone-init did not create MANIFEST.yaml"
ok "bone-init creates valid BONE repository"

# 4. Test hooks.json exact command on non-BONE folder -> {}
NON_BONE="$TMP/not-a-bone"
mkdir -p "$NON_BONE"
NON_JSON=$(printf '{"workspacePaths":["%s"],"cwd":"%s","hookEventName":"SessionStart"}' "$NON_BONE" "$NON_BONE")
OUT_NON=$(cd "$AGY_OUT" && printf '%s' "$NON_JSON" | git -c alias.osteon="!sh ./hooks/agy-session-start.sh" osteon)
[ "$OUT_NON" = "{}" ] || fail "expected {} for non-BONE, got: $OUT_NON"
ok "SessionStart hook is silent ({}) in non-BONE workspace"

# 5. Populate a minimal anchored claim + watched source so fresh BONE reports uninitialised
cat > "$BONE_DIR/docs/state/2026-12-05-runtime.md" <<'EOF'
# Runtime state

Verified local setup [verified: 2026-12-05].
EOF

cat > "$BONE_DIR/.claude/skills/spj-context/SKILL.md" <<'EOF'
---
name: spj-context
description: Canonical project facts for Sample Project.
---

# Sample Project Context

Runtime is verified locally [src: state/2026-12-05-runtime@2026-12-05].
EOF

# Test Windows-style backslash JSON path encoding if on Windows, or standard JSON path
WIN_PATH=$(printf '%s' "$BONE_DIR" | sed 's|/|\\\\|g')
BONE_JSON=$(printf '{"workspacePaths":["%s"],"cwd":"%s","hookEventName":"SessionStart"}' "$WIN_PATH" "$WIN_PATH")
OUT_INIT=$(cd "$AGY_OUT" && printf '%s' "$BONE_JSON" | git -c alias.osteon="!sh ./hooks/agy-session-start.sh" osteon)

"$PY" - "$OUT_INIT" <<'PY' || fail "invalid SessionStart JSON for uninitialised BONE: $OUT_INIT"
import json, sys
d = json.loads(sys.argv[1])
msg = d["injectSteps"][0]["systemMessage"]["systemMessage"]
assert "uninitialised" in msg or "CDI not computable" in msg, msg
PY
ok "SessionStart hook reports uninitialised state in injectSteps JSON"

# 5b. Verify upward BONE detection when cwd/workspacePath is a subdirectory of a BONE
SUB_PATH=$(printf '%s/docs/adr' "$BONE_DIR" | sed 's|/|\\\\|g')
SUB_JSON=$(printf '{"workspacePaths":["%s"],"cwd":"%s","hookEventName":"SessionStart"}' "$SUB_PATH" "$SUB_PATH")
OUT_SUB=$(cd "$AGY_OUT" && printf '%s' "$SUB_JSON" | git -c alias.osteon="!sh ./hooks/agy-session-start.sh" osteon)
"$PY" - "$OUT_SUB" <<'PY' || fail "failed upward BONE detection from subdirectory: $OUT_SUB"
import json, sys
d = json.loads(sys.argv[1])
msg = d["injectSteps"][0]["systemMessage"]["systemMessage"]
assert "uninitialised" in msg or "CDI not computable" in msg, msg
PY
ok "SessionStart hook detects BONE from subdirectory (upward walk)"

# 6. Seal baseline -> SessionStart must be silent ({})
BONE_ROOT="$BONE_DIR" sh "$BONE_DIR/.claude/hooks/cdi.sh" --seal >/dev/null
OUT_CLEAN=$(cd "$AGY_OUT" && printf '%s' "$BONE_JSON" | git -c alias.osteon="!sh ./hooks/agy-session-start.sh" osteon)
[ "$OUT_CLEAN" = "{}" ] || fail "expected {} after sealing baseline, got: $OUT_CLEAN"
ok "SessionStart hook is silent ({}) when baseline is sealed and clean"

# 7. Mutate watched source -> SessionStart must report decay warning!
printf '\nUpdated runtime note.\n' >> "$BONE_DIR/docs/state/2026-12-05-runtime.md"
OUT_DECAY=$(cd "$AGY_OUT" && printf '%s' "$BONE_JSON" | git -c alias.osteon="!sh ./hooks/agy-session-start.sh" osteon)

"$PY" - "$OUT_DECAY" <<'PY' || fail "expected decay warning, got: $OUT_DECAY"
import json, sys
d = json.loads(sys.argv[1])
msg = d["injectSteps"][0]["systemMessage"]["systemMessage"]
assert "decay" in msg.lower() and "CDI" in msg, msg
PY
ok "SessionStart hook detects decay when watched source changes"

# 8. Test codex-session-start.sh in decayed and non-BONE folders + safe uninstall
CODEX_NON=$(cd "$NON_BONE" && sh "$CODEX_OUT/osteon/hooks/codex-session-start.sh")
[ -z "$CODEX_NON" ] || fail "expected empty codex hook output in non-BONE, got: $CODEX_NON"
CODEX_DECAY=$(cd "$BONE_DIR" && sh "$CODEX_OUT/osteon/hooks/codex-session-start.sh")
case "$CODEX_DECAY" in
  *"CDI 0.2000"*|*"STALE"*) ;;
  *) fail "expected codex-session-start.sh to report decay, got: $CODEX_DECAY" ;;
esac
sh "$ROOT/adapters/install.sh" --target codex --dir "$CODEX_OUT" --uninstall >/dev/null
[ -f "$CODEX_OUT/skills/my-custom-skill/SKILL.md" ] || fail "codex uninstall removed custom skill"
[ -f "$CODEX_OUT/auth.json" ] || fail "codex uninstall removed auth.json"
grep -q 'Keep tests fast\.' "$CODEX_OUT/AGENTS.md" || fail "codex uninstall removed user AGENTS.md rules"
! grep -q 'OSTEON-ADAPTER:START' "$CODEX_OUT/AGENTS.md" || fail "codex uninstall left OSTEON block behind"
[ ! -d "$CODEX_OUT/osteon" ] && [ ! -d "$CODEX_OUT/skills/bone-init" ] || fail "codex uninstall left OSTEON files"
ok "Codex session-start wrapper and non-destructive uninstall work"

printf '\nALL %d ADAPTER TESTS PASSED.\n' "$PASS"
