#!/bin/sh
# Measures what unpacking a module costs (LampStreamingMeasurementTests):
# each case run several times, in Release, one process per run, with the
# median of each figure printed at the end.
#
#     Scripts/measure-streaming.sh <lamp-bible-modules/modules_db> [runs]
#
# Run it alone on a quiet machine, under the build lock with --here:
#
#     ~/.claude/bin/anybuild --here --name <name> --root <dir> \
#       --repo lamp-bible-core -- Scripts/measure-streaming.sh <modules_db>
set -eu

modules=${1:?usage: $0 <lamp-bible-modules/modules_db> [runs]}
runs=${2:-5}
case $runs in
    *[!0-9]* | '' | *[02468]) echo "runs must be a positive odd number" >&2; exit 64 ;;
esac
inputs=${TMPDIR:-/tmp}/lamp-stream-inputs
mkdir -p "$inputs"

export LAMP_STREAM=1
export LAMP_STREAM_BUNDLE="$modules/bundled_modules.db.zlib"
export LAMP_STREAM_NIC="$modules/commentaries/NIC.lamp"
export LAMP_STREAM_ESVSB="$modules/commentaries/ESVSB.lamp"
export LAMP_STREAM_BOOK="$modules/books/let-her-be-covered.lamp"
# Versioned: a change to what the synthetic holds takes a new name.
export LAMP_STREAM_MEDIA="$inputs/media-heavy-v2.lamp"

# swift test builds with testable imports, which swift build --build-tests
# does not, so the first run builds and the rest skip it.
swift test -c release --filter 'LampStreamingMeasurementTests/mediaHeavy\(\)' >/dev/null

raw=$(mktemp)
run=$(mktemp)
trap 'rm -f "$raw" "$run"' EXIT
for name in bundle installNIC installESVSB installMediaHeavy compileNIC; do
    i=0
    while [ "$i" -lt "$runs" ]; do
        # Each run must pass and give exactly one sample, or the medians
        # would be taken over fewer runs than they say.
        if ! swift test -c release --skip-build --filter "LampStreamingMeasurementTests/$name\(\)" >"$run" 2>&1; then
            cat "$run" >&2
            echo "$name failed" >&2
            exit 1
        fi
        if [ "$(grep -c '^STREAM ' "$run")" -ne 1 ]; then
            cat "$run" >&2
            echo "$name gave no single sample" >&2
            exit 1
        fi
        grep '^STREAM ' "$run" | tee -a "$raw"
        i=$((i + 1))
    done
done

# STREAM <label>: <ms> ms, <n> M instructions, peak <mib> MiB, start <mib> MiB
middle=$((runs / 2 + 1))
median() { sort -n | sed -n "${middle}p"; }
echo "Medians of $runs runs:"
sed -n 's/^STREAM \([^:]*\):.*/\1/p' "$raw" | awk '!seen[$0]++' | while IFS= read -r label; do
    lines=$(grep "^STREAM $label: " "$raw")
    ms=$(echo "$lines" | sed 's/.*: \([0-9.]*\) ms.*/\1/' | median)
    instructions=$(echo "$lines" | sed 's/.* ms, \([0-9]*\) M.*/\1/' | median)
    peak=$(echo "$lines" | sed 's/.*peak \([0-9.]*\) MiB.*/\1/' | median)
    start=$(echo "$lines" | sed 's/.*start \([0-9.]*\) MiB.*/\1/' | median)
    echo "  $label: $ms ms, $instructions M instructions, peak $peak MiB (start $start MiB)"
done
