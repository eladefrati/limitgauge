#!/bin/sh
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
commit=$(git rev-parse --short HEAD) || exit 1
if [ -n "$(git status --porcelain --untracked-files=normal)" ]; then
	commit="$commit-dirty"
fi
echo "$commit"
