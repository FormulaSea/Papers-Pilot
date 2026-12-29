#!/usr/bin/env bash
# Terminal-only check -> push -> PR -> CI watch (Android + iOS) -> merge workflow for Papers-Pilot.
# Works on Linux and macOS. Never force-pushes and never pushes directly to main.
#
# Usage:
#   ./scripts/ship.sh              # flutter analyze + test -> push -> PR -> watch Android/iOS CI -> merge
#   ./scripts/ship.sh --no-merge   # stop after CI passes (leave PR open)
#   ./scripts/ship.sh --dry-run    # run local checks and print what would be pushed/merged
set -euo pipefail

NO_MERGE=0
DRY_RUN=0
PR_TITLE=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-merge) NO_MERGE=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --title) shift; PR_TITLE="${1:-}" ;;
    -h|--help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
  shift
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel)"
cd "$ROOT"

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "$BRANCH" = "main" ] || [ "$BRANCH" = "HEAD" ]; then
  echo "Refusing to ship from '$BRANCH'. Switch to a feature branch first (e.g. git checkout -b claude/my-fix)." >&2
  exit 1
fi

ANALYSIS_CLEAN=0
if git diff --quiet -- analysis_options.yaml; then
  ANALYSIS_CLEAN=1
fi

if ! git diff --quiet -- ':!analysis_options.yaml' || ! git diff --cached --quiet; then
  echo "Tracked files have uncommitted changes. Commit or stash them before shipping." >&2
  git status -sb
  exit 1
fi

if [ "$DRY_RUN" -eq 0 ]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "GitHub CLI (gh) is required. Install it from https://cli.github.com/." >&2
    exit 1
  fi
  if ! gh auth status >/dev/null 2>&1; then
    echo "GitHub CLI is not authenticated. Run 'gh auth login' once, then retry." >&2
    exit 1
  fi
  # Unlock SSH key at most once per run via a scoped in-memory ssh-agent (auto-killed on EXIT).
  _TEMP_SSH_AGENT=0
  _cleanup_ssh_agent() {
    if [ "$_TEMP_SSH_AGENT" -eq 1 ]; then
      ssh-agent -k >/dev/null 2>&1 || true
    fi
  }
  trap _cleanup_ssh_agent EXIT
  if git remote get-url origin 2>/dev/null | grep -qE '^git@|^ssh://'; then
    if command -v ssh-add >/dev/null 2>&1 && ! ssh-add -l >/dev/null 2>&1; then
      eval "$(ssh-agent -s)" >/dev/null
      _TEMP_SSH_AGENT=1
      if [ -f "$HOME/.ssh/id_ed25519" ]; then
        ssh-add -t 900 "$HOME/.ssh/id_ed25519"
      else
        ssh-add -t 900
      fi
    fi
  fi
  echo "[0/5] Checking branch '$BRANCH' is up to date with origin/main ..."
  git fetch origin main
  BEHIND="$(git rev-list --count HEAD..origin/main)"
  if [ "$BEHIND" -gt 0 ]; then
    echo "Branch '$BRANCH' is $BEHIND commit(s) behind origin/main. Merge origin/main first so you don't push a stale/conflicting PR." >&2
    exit 1
  fi
fi

echo "[1/5] Local Flutter verification on branch '$BRANCH' ..."
if command -v flutter >/dev/null 2>&1; then
  flutter analyze --no-pub --no-fatal-infos
  flutter test
  # Flutter CLI occasionally rewrites analysis_options.yaml; restore it if it was clean before.
  if [ "$ANALYSIS_CLEAN" -eq 1 ] && ! git diff --quiet -- analysis_options.yaml; then
    git checkout -- analysis_options.yaml
  fi
else
  echo "flutter not found on PATH; skipping local Flutter checks (GitHub Actions Check build will run them)."
fi

IOS_CHANGED=0
if git diff --name-only origin/main..HEAD -- PaperPilot-iOS/ .github/workflows/ios.yml .github/scripts/check_ios_crypto.sh | grep -q .; then
  IOS_CHANGED=1
fi

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] Local checks passed (iOS files changed: $IOS_CHANGED)."
  echo "[dry-run] Would push: git push -u origin $BRANCH"
  echo "[dry-run] Would open/reuse PR against main, watch Android$([ "$IOS_CHANGED" -eq 1 ] && echo " + iOS Xcode") CI, and $([ "$NO_MERGE" -eq 1 ] && echo "leave PR open" || echo "merge + sync local main")."
  exit 0
fi

ORIGIN_URL="$(git remote get-url origin)"
GH_REPO="$(printf '%s\n' "$ORIGIN_URL" | sed -E 's#^.*github\.com[:/]##; s#\.git$##')"
if [ -z "$GH_REPO" ] || [ "$GH_REPO" = "$ORIGIN_URL" ]; then
  echo "Could not determine GitHub owner/repo from origin URL: $ORIGIN_URL" >&2
  exit 1
fi

echo "[2/5] Pushing '$BRANCH' to origin ($GH_REPO) ..."
git push -u origin "$BRANCH"

echo "[3/5] Opening or reusing Pull Request against main ..."
PR_NUM="$(gh pr view "$BRANCH" -R "$GH_REPO" --json number -q .number 2>/dev/null || true)"
if [ -z "$PR_NUM" ]; then
  if [ -n "$PR_TITLE" ]; then
    gh pr create -R "$GH_REPO" --base main --head "$BRANCH" --title "$PR_TITLE" --body "Automated terminal ship after passing local Flutter checks."
  else
    gh pr create -R "$GH_REPO" --base main --head "$BRANCH" --fill
  fi
  PR_NUM="$(gh pr view "$BRANCH" -R "$GH_REPO" --json number -q .number)"
fi
PR_URL="$(gh pr view "$PR_NUM" -R "$GH_REPO" --json url -q .url)"
echo "PR #$PR_NUM: $PR_URL"

echo "[4/5] Waiting for GitHub Actions CI checks ..."
for _ in 1 2 3 4 5 6; do
  if gh pr checks "$PR_NUM" -R "$GH_REPO" >/dev/null 2>&1; then
    break
  fi
  sleep 5
done

if ! gh pr checks "$PR_NUM" -R "$GH_REPO" --watch; then
  echo "CI failed for PR #$PR_NUM. Leaving main untouched." >&2
  FAILED_ID="$(gh run list -R "$GH_REPO" --branch "$BRANCH" --limit 5 --json databaseId,conclusion -q '[.[] | select(.conclusion=="failure")][0].databaseId' 2>/dev/null || true)"
  if [ -n "$FAILED_ID" ] && [ "$FAILED_ID" != "null" ]; then
    echo "--- Failed job log (run $FAILED_ID) ---" >&2
    gh run view "$FAILED_ID" -R "$GH_REPO" --log-failed | tail -n 80 >&2 || true
  fi
  exit 1
fi

# Safety net: if PaperPilot-iOS changed and no iOS check ran on the PR (e.g. if PR workflow wasn't registered yet),
# run ios.yml explicitly via workflow_dispatch and require it to pass before merging.
if [ "$IOS_CHANGED" -eq 1 ]; then
  if ! gh pr checks "$PR_NUM" -R "$GH_REPO" --json workflow -q '.[].workflow' 2>/dev/null | grep -Fxq "iOS build"; then
    echo "iOS files changed and no iOS PR check was detected; dispatching ios.yml on '$BRANCH' ..."
    gh workflow run ios.yml -R "$GH_REPO" --ref "$BRANCH"
    sleep 5
    RUN_ID="$(gh run list -R "$GH_REPO" --workflow ios.yml --branch "$BRANCH" --limit 1 --json databaseId -q '.[0].databaseId')"
    if ! gh run watch "$RUN_ID" -R "$GH_REPO" --exit-status; then
      echo "iOS build failed (run $RUN_ID). Leaving main untouched." >&2
      gh run view "$RUN_ID" -R "$GH_REPO" --log-failed | tail -n 80 >&2 || true
      exit 1
    fi
  fi
fi

if [ "$NO_MERGE" -eq 1 ]; then
  echo "[5/5] All CI checks passed. PR #$PR_NUM left open (--no-merge): $PR_URL"
  exit 0
fi

echo "[5/5] All CI checks passed. Merging PR #$PR_NUM into main ..."
if [ "$(git rev-parse --git-dir)" = "$(git rev-parse --git-common-dir)" ]; then
  gh pr merge "$PR_NUM" -R "$GH_REPO" --merge --delete-branch
  git checkout main
  git pull --ff-only origin main
  echo "Shipped and synced local main."
else
  gh pr merge "$PR_NUM" -R "$GH_REPO" --merge --delete-branch || gh pr merge "$PR_NUM" -R "$GH_REPO" --merge
  echo "Shipped PR #$PR_NUM (running in a worktree; skipped local checkout main)."
fi
