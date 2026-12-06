# OSTEON Adapter Rules for Antigravity

This plugin provides the OSTEON framework (T0 skills and BONE scaffold) for Antigravity.

## Active BONE Detection and Load Order

When an active workspace contains `MANIFEST.yaml` with a top-level `bone_version:` key, treat that workspace as a **BONE** knowledge repository and follow the constitution in `CLAUDE.md` at the BONE root:

1. Read `CLAUDE.md` first (L1 constitution).
2. Read `MANIFEST.yaml` (repos, environments, owners, gates, watched sources).
3. Read `.claude/skills/<prefix>-context/SKILL.md` (project fact hub).
4. Load only the task-specific skill needed.

Do not copy `CLAUDE.md` rules into `AGENTS.md` or another file inside the BONE (OSTEON invariant R1: one owner per fact; reference, never copy).

## Mapping Claude Code Conventions to Antigravity

The bundled T0 skills follow OSTEON's platform-neutral procedures with a few Claude Code conventions. Translate them as follows:

- **Skill invocations (`/osteon:<name>`)**: Invoke or read the matching `<name>` skill from this plugin's `skills/<name>/SKILL.md`.
- **Plugin root (`${CLAUDE_PLUGIN_ROOT}`)**: Resolves to this plugin's directory (the parent directory of `rules/` and `skills/`).
- **Running POSIX shell scripts**: All BONE hooks and `bone-init.sh` are POSIX `sh` scripts.
  - On macOS/Linux, run them with `sh <script>`.
  - On Windows, run them via Git's POSIX shell (for example `"C:/Program Files/Git/bin/sh.exe" <script>` or `git -c alias.run="!sh <script>" run`), never via `cmd.exe` or an unconfigured WSL `bash.exe`.
  - When running `.claude/hooks/tier-lint.sh`, export `BONE_T0_ROOT` pointing to this plugin's `skills/` directory so T0 cross-tier checks run.
- **Per-item curation approval (`AskUserQuestion`)**: In `bone-curator`, present each proposed item for independent human approval using `ask_question` or an explicit numbered list, and apply only approved items.
- **Subagent delegation**: In `osteon-single-session-ossification` and `osteon-ossification-plan-implementor`, delegate work using `invoke_subagent` (or `run_workflow`) while keeping the main session responsible for merging and final verification.
- **Session-start pull/decay check**: Handled automatically by this plugin's `hooks.json` (`SessionStart`). If a BONE's `MANIFEST.yaml` specifies `CLAUDE_PROJECT_DIR` in manual hook commands, set `BONE_ROOT` or `CLAUDE_PROJECT_DIR` to the BONE root.
