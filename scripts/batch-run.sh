#!/usr/bin/env bash
# Run one SDLC pipeline per task in an isolated git worktree.
#
# Replaces the Agent tool's isolation:"worktree" parameter, which Codex has no
# equivalent for. Because we create the worktree ourselves, we also choose the
# branch name — so unlike the Claude Code implementation, batch runs DO follow
# the project's branch-naming convention.
#
# Usage: scripts/batch-run.sh <base-branch> <task-file>
#   <task-file>: one task description per line; blank lines and #comments ignored.
# Env:
#   MAX_PARALLEL   concurrent tasks (default 3)
#   BRANCH_PREFIX  branch namespace (default "feature")
#   WORKTREE_ROOT  where worktrees are created (default <repo>/../.sdlc-batch)
set -euo pipefail

BASE="${1:?usage: batch-run.sh <base-branch> <task-file>}"
TASKS_FILE="${2:?usage: batch-run.sh <base-branch> <task-file>}"
[ -f "$TASKS_FILE" ] || { echo "no such task file: $TASKS_FILE" >&2; exit 1; }

REPO="$(git rev-parse --show-toplevel)"
git rev-parse --verify "$BASE" >/dev/null 2>&1 || {
    echo "base branch '$BASE' does not resolve" >&2; exit 1; }

WORKTREE_ROOT="${WORKTREE_ROOT:-$(dirname "$REPO")/.sdlc-batch}"
MAX_PARALLEL="${MAX_PARALLEL:-3}"
BRANCH_PREFIX="${BRANCH_PREFIX:-feature}"
mkdir -p "$WORKTREE_ROOT"
slugs=()

slugify() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
        | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-//' -e 's/-$//' | cut -c1-40
}

run_one() {
    local task="$1" slug="$2"
    local wt="$WORKTREE_ROOT/$slug"
    local branch="$BRANCH_PREFIX/$slug"
    local status=0 prompt

    if ! git -C "$REPO" worktree add -b "$branch" "$wt" "$BASE" >/dev/null 2>&1; then
        printf 'SKIP %s: worktree or branch already exists\n' "$slug"
        return 0
    fi
    prompt="Use the sdlc-start skill for this task: ${task}

BATCH MODE OVERRIDE: this process is unattended and already runs in a dedicated
worktree and branch. Run git-flow detection for PR targeting, but continue on the
current branch. Self-review the development plan against the BA artifact and
record dev_plan_self_approved=true before implementation; do not wait for an
interactive approval message. Run the complete resolved workflow and leave all
artifacts and telemetry in this worktree."
    (
        cd "$wt"
        SDLC_NONINTERACTIVE=true codex exec --json --sandbox workspace-write \
            "$prompt" \
            > "$WORKTREE_ROOT/$slug.jsonl" 2>"$WORKTREE_ROOT/$slug.err"
    ) || status=$?
    printf 'DONE %s (exit %d) worktree=%s branch=%s\n' "$slug" "$status" "$wt" "$branch"
    return 0
}

while IFS= read -r task || [ -n "$task" ]; do
    case "$task" in ''|'#'*) continue ;; esac
    slug="$(slugify "$task")"
    slugs+=("$slug")
    run_one "$task" "$slug" &
    while [ "$(jobs -rp | wc -l)" -ge "$MAX_PARALLEL" ]; do wait -n 2>/dev/null || break; done
done < "$TASKS_FILE"

wait

printf '\n=== batch summary (base %s) ===\n' "$BASE"
for slug in "${slugs[@]}"; do
    f="$WORKTREE_ROOT/$slug.jsonl"
    if [ -s "$f" ]; then
        tokens=$(jq -s '[.[] | select(.type=="turn.completed") | .usage.output_tokens] | add // 0' "$f" 2>/dev/null)
        printf '  %-42s output_tokens=%s\n' "$slug" "${tokens:-?}"
    else
        printf '  %-42s NO OUTPUT (see %s/%s.err)\n' "$slug" "$WORKTREE_ROOT" "$slug"
    fi
done
printf '\nWorktrees kept at %s\nRemove with: git worktree remove <path>\n' "$WORKTREE_ROOT"
