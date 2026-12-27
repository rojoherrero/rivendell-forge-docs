#!/usr/bin/env bash
# Manage ticket git worktrees across the Rivendell Forge polyrepo workspace.
# Worktrees live under <workspace>/.worktrees/<short-repo>-<issue> alongside a
# .worktrees/rivendell-forge-docs symlink so sibling ../rivendell-forge-docs
# Makefile paths keep working unmodified.
#
# Usage:
#   worktree.sh add <repo> <issue> <branch> [base]
#   worktree.sh remove <repo> <issue> [--delete-branch]
#   worktree.sh list
#
# Examples:
#   worktree.sh add commissions 17 chore/17-gremlins-mutants
#   worktree.sh remove commissions 17 --delete-branch
#   worktree.sh list
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORKSPACE_ROOT="$(cd "${DOCS_DIR}/.." && pwd)"
WT_ROOT="${WORKSPACE_ROOT}/.worktrees"

usage() {
  sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 1
}

ensure_wt_root() {
  mkdir -p "${WT_ROOT}"
  ln -sfn "../rivendell-forge-docs" "${WT_ROOT}/rivendell-forge-docs"
}

resolve_repo() {
  local raw="$1"
  local short="${raw#rivendell-forge-}"
  local full="rivendell-forge-${short}"
  local dir="${WORKSPACE_ROOT}/${full}"
  if [ ! -d "${dir}/.git" ]; then
    echo "Error: repository not found at ${dir}" >&2
    exit 1
  fi
  SHORT_REPO="${short}"
  REPO_DIR="${dir}"
}

cmd_add() {
  if [ "$#" -lt 3 ] || [ "$#" -gt 4 ]; then
    usage
  fi
  local repo_arg="$1"
  local issue="$2"
  local branch="$3"
  local base="${4:-main}"

  if [[ ! "${branch}" =~ ^(feat|fix|chore|refactor|docs|test|ci|perf|build)/[0-9]+-[a-z0-9._-]+$ ]]; then
    echo "Error: branch '${branch}' must follow <type>/<issue>-<slug> (e.g., chore/17-gremlins-mutants)" >&2
    exit 1
  fi

  resolve_repo "${repo_arg}"
  ensure_wt_root

  local wt_dir="${WT_ROOT}/${SHORT_REPO}-${issue}"
  if [ -e "${wt_dir}" ]; then
    echo "Error: worktree path already exists: ${wt_dir}" >&2
    exit 1
  fi

  if git -C "${REPO_DIR}" show-ref --verify --quiet "refs/heads/${branch}"; then
    git -C "${REPO_DIR}" worktree add "${wt_dir}" "${branch}"
  else
    git -C "${REPO_DIR}" worktree add -b "${branch}" "${wt_dir}" "${base}"
  fi

  echo "Worktree ready: ${wt_dir} (branch: ${branch})"
}

cmd_remove() {
  if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    usage
  fi
  local repo_arg="$1"
  local issue="$2"
  local delete_branch="${3:-}"

  if [ -n "${delete_branch}" ] && [ "${delete_branch}" != "--delete-branch" ]; then
    usage
  fi

  resolve_repo "${repo_arg}"
  local wt_dir="${WT_ROOT}/${SHORT_REPO}-${issue}"
  if [ ! -d "${wt_dir}" ]; then
    echo "Error: worktree not found at ${wt_dir}" >&2
    exit 1
  fi

  local branch=""
  branch="$(git -C "${wt_dir}" branch --show-current || true)"

  git -C "${REPO_DIR}" worktree remove "${wt_dir}"
  echo "Removed worktree: ${wt_dir}"

  if [ "${delete_branch}" = "--delete-branch" ] && [ -n "${branch}" ] && [ "${branch}" != "main" ]; then
    git -C "${REPO_DIR}" branch -d "${branch}"
  fi
}

cmd_list() {
  local found=0
  for dir in "${WORKSPACE_ROOT}"/rivendell-forge-*; do
    [ -d "${dir}/.git" ] || continue
    local lines
    lines="$(git -C "${dir}" worktree list --porcelain | awk '/^worktree / { wt=$2 } /^branch / { br=$2; sub("^refs/heads/", "", br); if (wt != "'"${dir}"'") print wt " [" br "]" }')"
    if [ -n "${lines}" ]; then
      found=1
      echo "=== $(basename "${dir}") ==="
      echo "${lines}"
    fi
  done
  if [ "${found}" -eq 0 ]; then
    echo "No active ticket worktrees."
  fi
}

[ "$#" -ge 1 ] || usage
SUBCMD="$1"
shift

case "${SUBCMD}" in
  add)    cmd_add "$@" ;;
  remove) cmd_remove "$@" ;;
  list)   cmd_list "$@" ;;
  *)      usage ;;
esac
