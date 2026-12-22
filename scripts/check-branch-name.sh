#!/usr/bin/env bash
# Checks that a branch is named <type>/<short-description> (see CONTRIBUTING.md).
# CI runs this on every pull request.
#
# usage: scripts/check-branch-name.sh [branch]   (default: the current branch)
set -euo pipefail

types='feat|feature|fix|docs|refactor|perf|test|build|ci|chore'
branch="${1:-$(git branch --show-current)}"

# GitHub's Revert button names its branches revert-<PR number>-<branch>.
if [[ "$branch" =~ ^($types)/[a-z0-9]+([.-][a-z0-9]+)*$ || "$branch" =~ ^revert-[0-9]+- ]]; then
  echo "Branch name OK: $branch"
  exit 0
fi

cat >&2 <<MSG
Branch name '$branch' doesn't match <type>/<short-description>.
  type:              ${types//|/, }
  short-description: lowercase words joined by hyphens, e.g. feat/desktop-pet
Rename it with: git branch -m <type>/<short-description>
MSG
exit 1
