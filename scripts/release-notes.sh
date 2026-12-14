#!/usr/bin/env bash
# Prints Markdown release notes: the commit titles since the previous version tag.
# Usage: scripts/release-notes.sh [ref]   (default: HEAD; in CI the tag being released)
# Needs full history and tags (actions/checkout with fetch-depth: 0).
set -euo pipefail

REF="${1:-HEAD}"
REPO_URL="${REPO_URL:-https://github.com/aisamxu/reqlet}"
PREVIOUS="$(git describe --tags --abbrev=0 --match 'v*' "$REF^" 2>/dev/null || true)"
RANGE="${PREVIOUS:+$PREVIOUS..}$REF"
# 正式发布时 REF 是版本 tag；手动预览 HEAD 时保留占位符，避免展示错误版本号。
VERSION="${REF#v}"
if [[ "$REF" != v* ]]; then VERSION="<version>"; fi

echo "## What's new"
echo
CHANGES="$(git log --no-merges --pretty='- %s' "$RANGE")"
echo "${CHANGES:-- Maintenance release}"
echo
if [[ -n "$PREVIOUS" ]]; then
  echo "**Full changelog:** $REPO_URL/compare/$PREVIOUS...$REF"
else
  echo "**Full changelog:** $REPO_URL/commits/$REF"
fi
echo
echo "## Install"
echo
echo "Download \`Reqlet-$VERSION.dmg\` for Apple silicon, open it and drag **Reqlet** to Applications."
echo
echo 'Official builds are signed with a Developer ID certificate and notarized by Apple.'
echo "\`SHA256SUMS.txt\` is attached for verification."
