#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 X.Y.Z" >&2
  exit 2
fi

VERSION="$1"
TAG="v${VERSION}"

# Refuse on a dirty working tree.
if [ -n "$(git status --porcelain)" ]; then
  echo "Working tree is not clean. Commit or stash changes first." >&2
  exit 1
fi

# Refuse if the tag already exists locally or on the remote.
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  echo "Tag ${TAG} already exists locally." >&2
  exit 1
fi
if git ls-remote --tags origin "refs/tags/${TAG}" | grep -q "${TAG}"; then
  echo "Tag ${TAG} already exists on origin." >&2
  exit 1
fi

# Update pubspec.yaml version line.
python3 - "$VERSION" <<'PY'
import re, sys
v = sys.argv[1]
p = "pubspec.yaml"
s = open(p).read()
s2 = re.sub(r"^version:.*$", f"version: {v}+1", s, count=1, flags=re.M)
# keep build number numeric; fall back to 1 if parse fails
open(p, "w").write(s2)
PY

git add pubspec.yaml
git commit -m "Bump version to ${VERSION}"
git push origin HEAD
git tag "${TAG}"
git push origin "${TAG}"
echo "Released ${TAG}"