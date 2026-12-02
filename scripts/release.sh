#!/bin/zsh
# Cuts a release: bumps the version in Resources/Info.plist, runs the tests,
# builds the DMG, commits "Release X.Y.Z", tags vX.Y.Z, pushes main and the tag,
# and publishes a GitHub release with the DMG (notes generated from commits).
# Quiet: a few summary lines; full output goes to build/release.log.
#
# Usage: scripts/release.sh [patch|minor|major|X.Y.Z] [--dry-run] [--if-changed]
#   default bump is patch from the highest v* tag.
#   --dry-run builds and tests everything, then restores Info.plist; no commit, tag, push or publish.
#   --if-changed exits 0 without releasing when HEAD has no commits since the highest v* tag.
#   VANE_TEST_SKIP=<regex> skips matching tests (CI: network-dependent DoH tests).
set -euo pipefail
cd "$(dirname "$0")/.."
BUMP=patch DRY=0 IF_CHANGED=0
for a in "$@"; do case $a in --dry-run) DRY=1 ;; --if-changed) IF_CHANGED=1 ;; *) BUMP=$a ;; esac; done
PLIST=Resources/Info.plist
LOG=build/release.log
mkdir -p build; : > "$LOG"
die() { echo "release: $*" >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || die "working tree not clean"
BRANCH=$(git branch --show-current)
[ $DRY = 1 ] || [ "$BRANCH" = main ] || [ "${ALLOW_BRANCH:-0}" = 1 ] || die "on $BRANCH; release from main (or ALLOW_BRANCH=1)"
git fetch --tags --quiet origin >>"$LOG" 2>&1 || true

LATEST=$(git tag -l 'v[0-9]*' | sed 's/^v//' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
LATEST=${LATEST:-0.0.0}
if [ $IF_CHANGED = 1 ] && git rev-parse -q --verify "refs/tags/v$LATEST" >/dev/null \
   && [ "$(git rev-list --count "v$LATEST..HEAD")" = 0 ]; then
  echo "No commits since v$LATEST; nothing to release."; exit 0
fi
IFS=. read -r MA MI PA <<< "$LATEST"
case $BUMP in
  patch) VERSION="$MA.$MI.$((PA + 1))" ;;
  minor) VERSION="$MA.$((MI + 1)).0" ;;
  major) VERSION="$((MA + 1)).0.0" ;;
  <->.<->.<->) VERSION=$BUMP ;;
  *) die "version must be patch, minor, major or X.Y.Z" ;;
esac
[ "$(printf '%s\n%s\n' "$LATEST" "$VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$VERSION" ] && [ "$VERSION" != "$LATEST" ] \
  || die "$VERSION is not newer than v$LATEST"
git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null && die "tag v$VERSION exists"

BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST") + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST"
[ $DRY = 1 ] && trap 'git checkout -- "$PLIST"' EXIT

SKIP=(); [ -n "${VANE_TEST_SKIP:-}" ] && SKIP=(--skip "$VANE_TEST_SKIP")
swift test "${SKIP[@]}" >>"$LOG" 2>&1 || { grep -E "error:|✘" "$LOG" | head -20; die "tests failed (log: $LOG)"; }
DMG_LINE=$(scripts/make-dmg.sh | tail -1)
DMG=build/Vane-$VERSION.dmg
[ -f "$DMG" ] || die "no $DMG ($DMG_LINE)"

if [ $DRY = 1 ]; then
  echo "Dry run OK: v$VERSION (build $BUILD), $DMG_LINE. Would commit, tag, push $BRANCH and publish."
  exit 0
fi
{
  git commit -q -m "Release $VERSION" "$PLIST"
  git tag -a "v$VERSION" -m "Vane $VERSION"
  git push -q origin "$BRANCH" "v$VERSION"
  gh release create "v$VERSION" "$DMG" --verify-tag --title "Vane $VERSION" --generate-notes
} >>"$LOG" 2>&1 || die "publish step failed (log: $LOG)"
echo "Released v$VERSION: $(tail -1 "$LOG")"
