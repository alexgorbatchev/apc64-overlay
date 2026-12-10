#!/usr/bin/env bash
# Build, notarize and publish a PadCoach release from this Mac.
#
#   scripts/release.sh <version>      e.g. scripts/release.sh 0.1.0
#
# Releases run locally because notarization needs the Developer ID key in this Mac's
# keychain. The tag must not exist yet; it is created at the current, published main.
set -euo pipefail

version="${1:?usage: scripts/release.sh <version>}"
version="${version#v}"
tag="v$version"
repo="alexgorbatchev/padcoach"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || { echo "error: $version is not semver" >&2; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = "main" ] || { echo "error: release from main" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "error: working tree is not clean" >&2; exit 1; }
git fetch -q origin main --tags
[ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "error: main differs from origin/main" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git ls-remote --exit-code --tags origin "$tag" >/dev/null; then
  echo "error: $tag already exists" >&2
  exit 1
fi

just check
PADCOACH_SIGNING_IDENTITY="${PADCOACH_DEVELOPER_ID:-Developer ID Application: Alex Gorb (4XCZD8P4CJ)}" just bundle "$version"
scripts/notarize.sh .build/PadCoach.app
just package "$version"

# Check the archive users download, not just the build folder.
check="$(mktemp -d)"
trap 'rm -rf "$check"' EXIT
tar -xzf dist/PadCoach_darwin_arm64.tar.gz -C "$check"
xcrun stapler validate "$check/PadCoach.app"
codesign --verify --deep --strict --verbose=2 "$check/PadCoach.app"
assessment="$(spctl --assess --type execute --verbose=4 "$check/PadCoach.app" 2>&1)"
grep -q "source=Notarized Developer ID" <<<"$assessment"
[ "$("$check/PadCoach.app/Contents/MacOS/padcoach" --version)" = "padcoach $version" ]

git tag -a "$tag" -m "PadCoach $tag"
git push origin "$tag"
gh release create "$tag" dist/PadCoach_darwin_arm64.tar.gz dist/checksums.txt \
  --repo "$repo" --verify-tag --title "$tag" --generate-notes
gh release view "$tag" --repo "$repo" --json url,assets -q '.url, (.assets[] | "\(.name) \(.size)")'
