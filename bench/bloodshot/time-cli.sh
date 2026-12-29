#!/usr/bin/env bash
# Run only in the dedicated reference checkout described in README.md.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "${1:?usage: time-cli.sh /path/to/bloodshot}" && pwd)
cd "$checkout"
study=src/examples/studies/pottery.blood
if ! cmp -s "$here/pottery.blood" "$study" || [[ ! -s target/pottery.mesh ]]; then
    echo "Install the unchanged pottery study and fixture as described in README.md." >&2
    exit 1
fi

export LC_ALL=C BLOODSHOT_TRACE=cpu
TIMEFORMAT='elapsed %3R cpu %3U system %3S'
output=$(mktemp -d target/pottery-timing.XXXXXX)
cache=$(mktemp -d "$(dirname "$checkout")/pottery-cache.XXXXXX")
export BLOOD_CACHE_DIR="$cache"
cleanup() {
    # Restore only our own edits if interrupted.
    if [[ -f "$output/edited.blood" ]] && cmp -s "$output/edited.blood" "$study"; then
        cp "$here/pottery.blood" "$study"
    fi
    rm -rf -- "$cache"
}
trap cleanup EXIT

echo "output $output"
echo "cold build"
time ./scripts/bloodshot build pottery
echo "unchanged builds"
for run in 1 2 3; do
    time ./scripts/bloodshot build pottery
done

echo "material edits"
for roughness in 0.54 0.56 0.55; do
    echo "roughness $roughness"
    sed "s/roughness: 0.55/roughness: $roughness/" "$here/pottery.blood" > "$output/edited.blood"
    cp "$output/edited.blood" "$study"
    time ./scripts/bloodshot build pottery
done
cmp "$here/pottery.blood" "$study"

echo "lint"
for run in 1 2 3; do
    time ./target/pottery --lint --json
done
for spp in 1 4; do
    export BLOODSHOT_SPP="$spp"
    echo "still spp=$spp"
    for run in 1 2 3; do
        still="$output/pottery-$spp-$run.png"
        time ./target/pottery --still "$still" --at f0 --size 1920x1080 --scale 1
        cmp "$output/pottery-$spp-1.png" "$still"
    done
    sha256sum "$output/pottery-$spp-1.png"
done
