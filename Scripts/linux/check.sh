#!/bin/bash
# Builds and tests core on Linux, on a host with Podman.
#
#   Scripts/linux/check.sh [--build-only] [--record | --reset] [--host <ssh host> | local] [<core revision>]
#
# Ships core at <core revision> (HEAD by default), and the Mac and iPhone
# checkouts beside it at their HEADs (or LAMP_MAC_REV and LAMP_IOS_REV), as
# `git archive`s: what is committed, never the working tree. Without the
# apps, core's coverage checks would skip their files. Builds with tests in
# the image this checkout's Containerfile describes, runs them unless
# --build-only, and prints what failed. The host is northtail unless --host says otherwise,
# and needs Podman, rsync and flock. `--host local` runs it on this machine,
# as `watch.sh` does on northtail itself.
# Logs land in .build/linux-check/<core sha>/<run>/ in this checkout.
#
# Then the ratchet, against what the revision records, fails the check where:
# - a test Scripts/linux/tests.txt names is no longer listed on Linux;
# - fewer tests ran than its floor (a skip is not a run), as when a test
#   binary crashes or a test is disabled. Swift Testing's are counted from
#   the results file it writes, not its console output, which the
#   container can lose lines of;
# - a test file none of whose tests Linux's Debug build compiles is not
#   in Scripts/linux/apple-only-test-files.txt with a reason;
# - anything it reads could not be had.
# New tests are counted, not failed. --record writes tests.txt in this
# checkout from a run the ratchet held for, so its floor only rises;
# --reset writes it from any run whose tests were listed and counted, for a
# test removed on purpose.
#
# One check runs on a host at a time; a second waits for it. The build tree
# stays on the host between runs and only changed files are replaced, so a
# run rebuilds only what changed.
set -euo pipefail

host=northtail
build_only=0
record=0
rev=HEAD
while [ $# -gt 0 ]; do
  case "$1" in
    --build-only) build_only=1 ;;
    --record) record=1 ;;
    --reset) record=2 ;;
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
# The host's side, run over ssh, or here for `--host local`, from the home
# directory either way.
on_host() {
  if [ "$host" = local ]; then (cd ~ && bash -c "$1"); else ssh "$host" "$1"; fi
}
script_on_host() {
  if [ "$host" = local ]; then (cd ~ && bash -s -- "$@"); else ssh "$host" bash -s -- "$@"; fi
}

mac_sha=$(git -C "$parent/lamp-bible-macos" rev-parse --verify "${LAMP_MAC_REV:-HEAD}^{commit}")
ios_sha=$(git -C "$parent/lamp-bible-ios" rev-parse --verify "${LAMP_IOS_REV:-HEAD}^{commit}")
echo "core $sha"
echo "mac  $mac_sha"
echo "ios  $ios_sha"

# The host needs Podman, rsync and flock; the image brings the rest.
on_host 'command -v podman && command -v rsync && command -v flock' > /dev/null || {
  echo "check.sh: $host needs podman, rsync and flock" >&2
  exit 69
}

# A directory of this run's own on the host, for its upload and its logs,
# so two checks waiting on each other never share either.
run=$(on_host 'mkdir -p lamp-linux-check/runs && cd lamp-linux-check/runs && mktemp -d XXXXXXXX')
[ -n "$run" ] || { echo "check.sh: no run directory on $host" >&2; exit 69; }

# Each archive is written whole before anything is sent, so one that fails
# stops the check instead of leaving a revision out.
staging=$(mktemp -d)
# The lock --record holds over this checkout's tests.txt, from reading it
# to replacing it, so two recordings cannot each keep what the other drops.
recordlock="$core/.build/linux-check/record.lock"
holdslock=0
trap 'rm -rf "$staging"; [ "$holdslock" = 1 ] && rmdir "$recordlock"' EXIT
git -C "$core" archive --prefix=lamp-bible-core/ -o "$staging/core.tar" "$sha"
git -C "$parent/lamp-bible-macos" archive --prefix=lamp-bible-macos/ -o "$staging/mac.tar" "$mac_sha"
git -C "$parent/lamp-bible-ios" archive --prefix=lamp-bible-ios/ -o "$staging/ios.tar" "$ios_sha"
# The image is this script's, so a revision from before it can be checked.
# Apple's tar would add its own metadata, which GNU tar warns about.
apple_tar=()
case "$(tar --version 2>/dev/null)" in *bsdtar*) apple_tar=(--no-xattrs --no-mac-metadata) ;; esac
(cd "$core" && COPYFILE_DISABLE=1 tar ${apple_tar[@]+"${apple_tar[@]}"} -cf "$staging/recipe.tar" Scripts/linux/Containerfile)
cat "$staging/core.tar" "$staging/mac.tar" "$staging/ios.tar" "$staging/recipe.tar" \
  | on_host "mkdir lamp-linux-check/runs/$run/upload && tar -xif - -C lamp-linux-check/runs/$run/upload"

status=0
script_on_host "$run" "$build_only" <<'REMOTE' || status=$?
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

# The results as the test process writes them, which the ratchet counts:
# its console output, through the container's, can lose lines.
rm -f tree/lamp-bible-core/.build/linux-check-results*.xml
in_image "swift test --xunit-output /work/lamp-bible-core/.build/linux-check-results.xml" > "$logs/test.log"
tests=$?
cp tree/lamp-bible-core/.build/linux-check-results*.xml "$logs/" 2>/dev/null
# Every test Linux can run, by name, whether or not it passed, and the
# machine the build was for, which the scan of test files evaluates
# `arch(...)` for.
in_image "swift test list 2>/dev/null" > "$logs/list.txt"
echo $? > "$logs/list.status"
in_image "uname -m" > "$logs/arch.txt"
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
if if [ "$host" = local ]; then cp ~/lamp-linux-check/runs/"$run"/logs/* "$out/"
   else scp -q "$host:lamp-linux-check/runs/$run/logs/*" "$out/"; fi; then
  echo "logs: $out"
else
  echo "check.sh: could not copy the logs; they are in lamp-linux-check/runs/$run/logs on $host" >&2
  [ "$status" = 0 ] && status=1
  exit "$status"
fi
# The ratchet, once tests have run. A grep that finds nothing is an
# answer here, not a failure, and the lists compare in one collation.
[ "$build_only" = 1 ] && exit "$status"
# A build that failed ran no tests, and has said so.
[ -f "$out/test.log" ] || [ "$status" != 0 ] || { echo "check.sh: the run left no test log" >&2; exit 1; }
[ -f "$out/test.log" ] || exit "$status"
set +e +o pipefail
export LC_ALL=C
ratchet=0
fail() { echo "ratchet: $*"; ratchet=1; }

# Tests that ran, passing or failing. Swift Testing's from the results file
# the test process writes, its cases less the skipped: none, as when a
# binary crashed before writing, is none run. XCTest writes no such file
# here, so its cases are counted from the log. The console's Swift Testing
# result lines, but its run totals, are counted too, only to show when the
# container's output lost some: it has, a few lines in some runs and 57 in
# one.
xctest=$(grep -cE "^Test Case '.+' (passed|failed)" "$out/test.log")
counted=0
if [ -f "$out/linux-check-results-swift-testing.xml" ]; then
  swifttesting=$(( $(grep -c '<testcase ' "$out/linux-check-results-swift-testing.xml") \
                 - $(grep -c '<skipped' "$out/linux-check-results-swift-testing.xml") ))
  counted=1
else
  swifttesting=0
fi
ran=$((swifttesting + xctest))
logged=$(( $(grep -E '^(✔|✘) Test .+ (passed|failed) after' "$out/test.log" | grep -vc ' Test run with ') + xctest ))
discovered=0
if [ "$(cat "$out/list.status" 2>/dev/null)" = 0 ] && [ -s "$out/list.txt" ]; then
  grep -E '^[A-Za-z0-9_]+\.[^ ]+/[^ ]+$' "$out/list.txt" | sort -u > "$staging/listed"
  [ -s "$staging/listed" ] && discovered=1
fi
[ "$discovered" = 1 ] || { fail "swift test list failed or listed nothing"; : > "$staging/listed"; }
[ "$counted" = 1 ] || fail "the run left no Swift Testing results file, so what ran can't be counted"
echo
echo "ratchet: $ran tests ran, $(wc -l < "$staging/listed" | tr -d ' ') listed"
[ "$logged" -lt "$ran" ] && echo "ratchet: the log shows $logged of them; its output lost the rest"
# A revision from before the ratchet records neither list, and is held to
# neither; one that records tests.txt must record the other too.
ratcheted=0
if recorded=$(git -C "$core" show "$sha:Scripts/linux/tests.txt" 2>/dev/null); then
  ratcheted=1
  floor=$(echo "$recorded" | sed -n 's/^# floor \([0-9]*\)$/\1/p')
  echo "$recorded" | grep -v '^#' | grep -v '^$' | sort -u > "$staging/recorded"
  [ -n "$floor" ] || fail "tests.txt has no floor"
  gone=$(comm -23 "$staging/recorded" "$staging/listed")
  if [ -n "$gone" ]; then
    fail "tests.txt names $(echo "$gone" | wc -l | tr -d ' ') no longer on Linux:"
    echo "$gone" | sed 's/^/  /' | head -40
  fi
  [ "$ran" -ge "${floor:-0}" ] || fail "$ran tests ran, under the floor of $floor"
  new=$(comm -13 "$staging/recorded" "$staging/listed" | wc -l | tr -d ' ')
  [ "$new" -gt 0 ] && echo "ratchet: $new new tests, not in tests.txt (--record adds them)"
else
  echo "ratchet: $sha predates the ratchet (no Scripts/linux/tests.txt); nothing held"
fi

# Test files run on no other platform, from the revision's sources.
mkdir "$staging/src"
allowed=""
if [ "$ratcheted" = 0 ]; then
  :
elif ! "$core/Scripts/linux/apple-only-test-files-cases.sh"; then
  fail "the scan of test files answers its own cases wrongly"
elif ! allowed=$(git -C "$core" show "$sha:Scripts/linux/apple-only-test-files.txt" 2>/dev/null); then
  fail "$sha records tests.txt but no Scripts/linux/apple-only-test-files.txt"
elif tar -xf "$staging/core.tar" -C "$staging/src" lamp-bible-core/Tests \
   && (cd "$staging/src/lamp-bible-core" && find Tests -name '*.swift' | sort > "$staging/sources") \
   && [ -s "$staging/sources" ] \
   && machine=$(tr -d '[:space:]' < "$out/arch.txt" 2>/dev/null) && [ -n "$machine" ] \
   && (cd "$staging/src/lamp-bible-core" && xargs awk -v arch="$machine" \
         -f "$core/Scripts/linux/apple-only-test-files.awk" < "$staging/sources") > "$staging/apple-only"; then
  :
else
  fail "could not scan the revision's test files"
fi
[ -f "$staging/apple-only" ] || : > "$staging/apple-only"
allowed=$(echo "$allowed" | grep -v '^#' | grep -v '^$')
# Each entry is a file, or a folder ending in /, then " — " and the reason.
while IFS= read -r file; do
  listed=0
  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    path=${entry%% *}
    reason=${entry#"$path — "}
    if [ "$path" = "$file" ] || { [ "${path%/}" != "$path" ] && [ "${file#"$path"}" != "$file" ]; }; then
      if [ "$reason" != "$entry" ] && [ -n "${reason// /}" ]; then
        listed=1
      else
        fail "apple-only-test-files.txt lists $path with no reason"
      fi
    fi
  done <<< "$allowed"
  [ "$listed" = 1 ] || fail "$file runs no test on Linux, and apple-only-test-files.txt does not list it"
done < "$staging/apple-only"

# --record keeps this checkout's list too: it writes nothing that would
# lose a name the checkout records or lower its floor. Neither writes from
# a run whose list could not be had.
baseline="$core/Scripts/linux/tests.txt"
if [ "$record" != 0 ]; then
  mkdir -p "$(dirname "$recordlock")"
  waited=0
  until mkdir "$recordlock" 2>/dev/null; do
    [ "$waited" -ge 600 ] && { fail "another --record has held $recordlock for ten minutes"; record=0; break; }
    sleep 1; waited=$((waited + 1))
  done
  [ "$record" != 0 ] && holdslock=1
fi
if [ "$record" = 1 ] && [ "$ratchet" = 0 ] && [ -f "$baseline" ]; then
  kept=$(sed -n 's/^# floor \([0-9]*\)$/\1/p' "$baseline")
  grep -v '^#' "$baseline" | grep -v '^$' | sort -u > "$staging/kept"
  if [ -n "$(comm -23 "$staging/kept" "$staging/listed")" ] || [ "$ran" -lt "${kept:-0}" ]; then
    echo "ratchet: this checkout's tests.txt holds names or a floor the run does not (--reset writes it anyway)"
    record=0
  fi
fi
if [ "$record" != 0 ] && [ "$discovered" = 0 ]; then
  echo "ratchet: tests.txt left as it was, as the run listed no tests"
elif [ "$record" != 0 ] && [ "$counted" = 0 ]; then
  echo "ratchet: tests.txt left as it was, as what ran couldn't be counted"
elif [ "$record" = 1 ] && [ "$ratchet" = 1 ]; then
  echo "ratchet: tests.txt left as it was, as the ratchet failed (--reset writes it anyway)"
elif [ "$record" != 0 ]; then
  written="$baseline.$$"
  if {
    echo "# The tests core runs on Linux, by name, as check.sh --record last wrote"
    echo "# them. check.sh fails where one is no longer listed, or where fewer"
    echo "# than the floor ran."
    echo "# floor $ran"
    cat "$staging/listed"
  } > "$written" && mv "$written" "$baseline"; then
    echo "ratchet: recorded $(wc -l < "$staging/listed" | tr -d ' ') tests, floor $ran, in Scripts/linux/tests.txt"
  else
    rm -f "$written"
    fail "could not write Scripts/linux/tests.txt"
  fi
fi

[ "$ratchet" = 1 ] && [ "$status" = 0 ] && status=1
[ "$ratchet" = 0 ] && echo "ratchet: holds"
exit "$status"
