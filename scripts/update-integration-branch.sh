#!/usr/bin/env bash
# update-integration-branch.sh
#
# Refresh integration/all-my-prs to track upstream origin/main (canonical).
# Then optionally layer fork-side PR commits that haven't been merged upstream.
#
# Architecture policy: upstream is canonical. Fork is only used as a source of
# PR commits not yet merged upstream. Once a PR lands upstream, it's removed
# from the layer below.
#
# Strategy:
#   1. Fetch origin/main (upstream canonical)
#   2. Fast-forward integration/all-my-prs to origin/main
#   3. (Optional) Layer custom PR commits from fork/* branches on top
#   4. (Optional) Build + restart freellmapi
#
# Usage:
#   ./scripts/update-integration-branch.sh                 # update only
#   ./scripts/update-integration-branch.sh --build         # update + build + restart
#   ./scripts/update-integration-branch.sh --dry-run       # preview only
#
# Custom fork PRs to layer (edit CUSTOM_PR_COMMITS to add/remove):
CUSTOM_PR_COMMITS=(
  # PR #394: chore(health): include platform and base_url in transport-error log
  # (re-applied until upstream merges it)
  "47de027"
  # PR #409: fix(proxy): tag AbortError with <platform>, <type>, <timeout>s
  # (re-applied until upstream merges it). Cherry-picked onto origin/main as
  # 9cffe09; the SHA below is the cleaned-up integration-branch copy (6e2cc64),
  # which is identical by content.
  "6e2cc64"
)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INTEGRATION_BRANCH="integration/all-my-prs"
UPSTREAM_REMOTE="origin"
UPSTREAM_BRANCH="main"
BUILD=0
DRY_RUN=0

for arg in "$@"; do
  case "$arg" in
    --build) BUILD=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help)
      sed -n '2,30p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *) echo "Unknown arg: $arg" >&2; exit 2 ;;
  esac
done

cd "$REPO_ROOT"

if ! git remote get-url "$UPSTREAM_REMOTE" >/dev/null 2>&1; then
  echo "ERROR: '$UPSTREAM_REMOTE' remote not configured. Expected: https://github.com/tashfeenahmed/freellmapi.git" >&2
  exit 1
fi

echo ">>> Fetching $UPSTREAM_REMOTE..."
git fetch "$UPSTREAM_REMOTE" 2>&1 | tail -2

echo
echo ">>> Current state:"
git rev-parse --abbrev-ref HEAD
git log -1 --format='  HEAD:                   %H %ci %s'
git log -1 --format="  $UPSTREAM_REMOTE/$UPSTREAM_BRANCH: %H %ci %s" "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH"

echo
NEW_FROM_UPSTREAM=$(git log --oneline "$INTEGRATION_BRANCH".."$UPSTREAM_REMOTE/$UPSTREAM_BRANCH" 2>/dev/null | wc -l)
echo ">>> Commits $INTEGRATION_BRANCH would gain from $UPSTREAM_REMOTE/$UPSTREAM_BRANCH:"
echo "  $NEW_FROM_UPSTREAM commit(s)"

# Check each custom PR commit
LAYER_COUNT=0
for commit in "${CUSTOM_PR_COMMITS[@]}"; do
  if git cat-file -t "$commit" >/dev/null 2>&1; then
    # Check if commit's changes are already in origin/main (via equivalent merge)
    SUBJECT=$(git log -1 --format='%s' "$commit")
    IN_ORIGIN=$(git log --oneline "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH" | grep -F "$SUBJECT" | head -1 || true)
    # Also check if this exact commit (or any descendant) is already on the
    # integration branch — otherwise the cherry-pick after the ff would be
    # empty or noisy.
    IN_INTEGRATION=$(git merge-base --is-ancestor "$commit" "$INTEGRATION_BRANCH" 2>/dev/null && echo yes || echo no)
    if [ -n "$IN_ORIGIN" ]; then
      echo "  SKIP  $commit ($SUBJECT) — already in $UPSTREAM_REMOTE/$UPSTREAM_BRANCH"
    elif [ "$IN_INTEGRATION" = "yes" ]; then
      echo "  KEEP  $commit ($SUBJECT) — already on $INTEGRATION_BRANCH (no-op)"
    else
      echo "  LAYER $commit ($SUBJECT) — not yet in upstream or integration"
      LAYER_COUNT=$((LAYER_COUNT + 1))
    fi
  else
    echo "  WARN  $commit not found locally — fetch fork first or remove from CUSTOM_PR_COMMITS"
  fi
done

if [ "$DRY_RUN" -eq 1 ]; then
  echo
  echo "DRY RUN — not modifying anything."
  exit 0
fi

if [ "$NEW_FROM_UPSTREAM" -eq 0 ] && [ "$LAYER_COUNT" -eq 0 ]; then
  echo
  echo "Already up to date. Nothing to do."
  exit 0
fi

echo
echo ">>> Checking out $INTEGRATION_BRANCH..."
git checkout "$INTEGRATION_BRANCH" 2>&1 | tail -2

if [ "$NEW_FROM_UPSTREAM" -gt 0 ]; then
  echo ">>> Fast-forwarding to $UPSTREAM_REMOTE/$UPSTREAM_BRANCH..."
  git merge --ff-only "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH" 2>&1 | tail -3
fi

if [ "$LAYER_COUNT" -gt 0 ]; then
  echo ">>> Layering custom fork PR commits..."
  for commit in "${CUSTOM_PR_COMMITS[@]}"; do
    if git cat-file -t "$commit" >/dev/null 2>&1; then
      SUBJECT=$(git log -1 --format='%s' "$commit")
      IN_ORIGIN=$(git log --oneline "$UPSTREAM_REMOTE/$UPSTREAM_BRANCH" | grep -F "$SUBJECT" | head -1 || true)
      if [ -z "$IN_ORIGIN" ]; then
        echo "  Cherry-picking $commit: $SUBJECT"
        if ! git cherry-pick -x "$commit" 2>&1 | tail -5; then
          echo
          echo "CONFLICT cherry-picking $commit. Resolve, then 'git cherry-pick --continue', then re-run."
          exit 4
        fi
      fi
    fi
  done
fi

echo
echo ">>> New HEAD:"
git log -1 --format='  %H %ci %s'

if [ "$BUILD" -eq 1 ]; then
  echo
  echo ">>> Building server..."
  npm run build:server 2>&1 | tail -5
  echo
  echo ">>> Restarting freellmapi service..."
  sudo systemctl restart freellmapi
  sleep 2
  systemctl is-active freellmapi
  echo
  echo ">>> Service status:"
  systemctl show freellmapi -p MainPID,ExecMainStartTimestamp --value
else
  echo
  echo "Build skipped. To deploy: ./scripts/update-integration-branch.sh --build"
fi

echo
echo "Done."