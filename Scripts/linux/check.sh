#!/bin/bash
# Builds and tests core on Linux, on a host with Podman.
#
#   Scripts/linux/check.sh [--build-only] [--host <ssh host>] [<core revision>]
#
# Ships core at <core revision> (HEAD by default), and the Mac and iPhone
# checkouts beside it at their HEADs (or LAMP_MAC_REV and LAMP_IOS_REV), as
# `git archive`s: what is committed, never the working tree. Without the
# apps, core's coverage checks would skip their files. Builds with tests in
# the image this checkout's Containerfile describes, runs them unless
# --build-only, and prints what failed. The host is northtail unless --host says otherwise,
# and needs Podman, rsync and flock.
# Logs land in .build/linux-check/<core sha>/<run>/ in this checkout.
#
# One check runs on a host at a time; a second waits for it. The build tree
# stays on the host between runs and only changed files are replaced, so a
# run rebuilds only what changed.
set -euo pipefail

host=northtail
build_only=0
rev=HEAD
while [ $# -gt 0 ]; do
  case "$1" in
    --build-only) build_only=1 ;;
    --host) host="$2"; shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "check.sh: unknown option $1" >&2; exit 64 ;;
    *) rev="$1" ;;
  esac
  shift
done

core=$(cd "$(dirname "$0")/../.." && pwd)
parent=$(dirname "$core")
sha=$(git -C "$core" rev-parse --verify "$rev^{commit}")
for app in lamp-bible-macos lamp-bible-ios; do
  [ -d "$parent/$app/.git" ] || [ -f "$parent/$app/.git" ] || {
    echo "check.sh: $parent/$app is missing; core's coverage checks need it beside core" >&2
    exit 66
  }
done
mac_sha=$(git -C "$parent/lamp-bible-macos" rev-parse --verify "${LAMP_MAC_REV:-HEAD}^{commit}")
ios_sha=$(git -C "$parent/lamp-bible-ios" rev-parse --verify "${LAMP_IOS_REV:-HEAD}^{commit}")
echo "core $sha"
echo "mac  $mac_sha"
echo "ios  $ios_sha"

# The host needs Podman, rsync and flock; the image brings the rest.
ssh "$host" 'command -v podman && command -v rsync && command -v flock' > /dev/null || {
  echo "check.sh: $host needs podman, rsync and flock" >&2
  exit 69
}

# A directory of this run's own on the host, for its upload and its logs,
# so two checks waiting on each other never share either.
run=$(ssh "$host" 'mkdir -p lamp-linux-check/runs && cd lamp-linux-check/runs && mktemp -d XXXXXXXX')
[ -n "$run" ] || { echo "check.sh: no run directory on $host" >&2; exit 69; }

# Each archive is written whole before anything is sent, so one that fails
# stops the check instead of leaving a revision out.
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
git -C "$core" archive --prefix=lamp-bible-core/ -o "$staging/core.tar" "$sha"
git -C "$parent/lamp-bible-macos" archive --prefix=lamp-bible-macos/ -o "$staging/mac.tar" "$mac_sha"
git -C "$parent/lamp-bible-ios" archive --prefix=lamp-bible-ios/ -o "$staging/ios.tar" "$ios_sha"
# The image is this script's, so a revision from before it can be checked.
# Apple's tar would add its own metadata, which GNU tar warns about.
apple_tar=()
case "$(tar --version 2>/dev/null)" in *bsdtar*) apple_tar=(--no-xattrs --no-mac-metadata) ;; esac
(cd "$core" && COPYFILE_DISABLE=1 tar ${apple_tar[@]+"${apple_tar[@]}"} -cf "$staging/recipe.tar" Scripts/linux/Containerfile)
cat "$staging/core.tar" "$staging/mac.tar" "$staging/ios.tar" "$staging/recipe.tar" \
  | ssh "$host" "mkdir lamp-linux-check/runs/$run/upload && tar -xif - -C lamp-linux-check/runs/$run/upload"

status=0
ssh "$host" bash -s -- "$run" "$build_only" <<'REMOTE' || status=$?
# Until the build starts, any failure ends the check: a tree that was not
# fully replaced would be built and reported as the revisions asked for.
set -euo pipefail
run=$1
build_only=$2
base=~/lamp-linux-check
cd "$base"
mkdir -p home tree
logs="$base/runs/$run/logs"
mkdir "$logs"
find runs -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} +

exec 9>lock
if ! flock -n 9; then
  echo "waiting for another check on this host"
  flock 9
fi

# Only what changed is replaced, and its date is now, so the build that
# follows recompiles only that; a file's executable bit follows the
# revision too. Build products and Lean's are kept.
upload="runs/$run/upload"
rsync -rlcE --delete \
  --exclude=/lamp-bible-core/.build --exclude=/lamp-bible-core/Verification/.lake --exclude=/Scripts \
  "$upload/" tree/
recipe="runs/$run/recipe"
mv "$upload/Scripts/linux" "$recipe"
rm -rf "$upload"

image="lamp-linux-check:$(cat "$recipe/Containerfile" tree/lamp-bible-core/lean-toolchain | sha256sum | cut -c1-12)"
if ! podman image exists "$image"; then
  echo "building $image"
  podman build -q --build-arg "LEAN_TOOLCHAIN=$(cat tree/lamp-bible-core/lean-toolchain)" \
    -t "$image" -f "$recipe/Containerfile" "$recipe" > "$logs/image.log" 2>&1 \
    || { echo "image build failed:"; tail -20 "$logs/image.log"; exit 70; }
fi

# From here a failure is the result, reported below.
set +e +o pipefail

# As the host's user, not root: root reads a folder that denies access, and
# core's tests of such folders would pass or skip for the wrong reason.
in_image() {
  podman run --rm --cpus 16 --userns=keep-id \
    -v "$base/tree:/work:Z" -v "$base/home:/home/check:Z" -e HOME=/home/check \
    -w /work/lamp-bible-core "$image" bash -c "$1" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
  return "${PIPESTATUS[0]}"
}

in_image "swift build --build-tests" > "$logs/build.log"
build=$?
echo
echo "build: exit $build, $(grep -m1 -oE 'Build complete!.*' "$logs/build.log" || echo 'not complete')"
grep -E '^/work/.*: error: ' "$logs/build.log" | sed -E 's|^/work/lamp-bible-core/||' | sort -u > "$logs/errors.txt"
echo "source errors: $(wc -l < "$logs/errors.txt") in $(cut -d: -f1 "$logs/errors.txt" | sort -u | wc -l) files"
missing=$(grep -oE "no such module '[^']+'" "$logs/errors.txt" | sort | uniq -c | sort -rn)
echo "missing modules: ${missing:-none}"
if [ -s "$logs/errors.txt" ]; then
  echo "files with errors:"
  cut -d: -f1 "$logs/errors.txt" | sort | uniq -c | sort -rn | sed 's/^/  /'
fi
other=$(grep -E '^error: ' "$logs/build.log" | grep -v 'Command line' | sort -u | head -5)
if [ -n "$other" ]; then
  echo "other errors:"
  echo "$other" | sed 's/^/  /'
fi
if [ "$build" -ne 0 ]; then exit "$build"; fi
if [ "$build_only" = 1 ]; then exit 0; fi

in_image "swift test" > "$logs/test.log"
tests=$?
echo
echo "test: exit $tests"
grep -E 'Test run with [0-9]+ tests|Executed [0-9]+ tests' "$logs/test.log" | sed 's/^/  /' | tail -4
failed=$(grep -E '^✘ Test .* failed after|: error: [A-Za-z0-9_]+\.[A-Za-z0-9_]+ : ' "$logs/test.log" | sort -u)
if [ -n "$failed" ]; then
  echo "failed:"
  echo "$failed" | sed 's/^/  /' | head -60
fi
exit "$tests"
REMOTE

out="$core/.build/linux-check/$sha/$run"
mkdir -p "$out"
if scp -q "$host:lamp-linux-check/runs/$run/logs/*" "$out/"; then
  echo "logs: $out"
else
  echo "check.sh: could not copy the logs; they are in lamp-linux-check/runs/$run/logs on $host" >&2
fi
exit "$status"
