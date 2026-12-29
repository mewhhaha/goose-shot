#!/usr/bin/env bash
# Full film iteration, paired with bench/bloodshot/time-cli.sh.
set -euo pipefail

cd "$(dirname "$0")/.."
size=${1:-1920x1080}
jobs=${2:-4}
if [[ $# -gt 2 || ! "$size" =~ ^[1-9][0-9]*x[1-9][0-9]*$ || ! "$jobs" =~ ^[1-9][0-9]*$ ]] || (( jobs > 64 )); then
    echo "usage: bench/time-goose.sh [WIDTHxHEIGHT] [JOBS]" >&2
    exit 2
fi
if [[ ! -s build/bloodshot/pottery.mesh ]]; then
    make -C bench/bloodshot fixture
fi

export LC_ALL=C
TIMEFORMAT='elapsed %3R cpu %3U system %3S'
output=$(mktemp -d build/pottery-timing.XXXXXX)
study="$output/bench/pottery.goose"
exe="$output/pottery"
mkdir "$output/bench"
cp bench/{pottery,fixture}.goose "$output/bench/"
cp -R src "$output/src"

# Supply a private, initially empty compiler cache to scripts/build. Leave
# its optimization flags, Wasm output and wtime AOT invocation unchanged.
export POTTERY_CACHE="$PWD/$output/cache"
export POTTERY_COMPILER=${GOOSEW:-goosew}
export GOOSEW="$PWD/$output/compile"
mkdir "$POTTERY_CACHE"
trap 'rm -rf -- "$POTTERY_CACHE"' EXIT
cat > "$GOOSEW" <<'SH'
#!/usr/bin/env bash
exec "$POTTERY_COMPILER" "$@" --cache-dir "$POTTERY_CACHE" --no-daemon
SH
chmod +x "$GOOSEW"

echo "output $output"
echo "size $size, jobs $jobs"
echo "cold build"
time ./scripts/build "$study" "$exe"
echo "unchanged builds"
for run in 1 2 3; do
    time ./scripts/build "$study" "$exe"
done

echo "material edits"
original=$(sha256sum "$exe.wasm")
for roughness in 0.54 0.56 0.55; do
    echo "roughness $roughness"
    sed "s/roughness = 0\.55/roughness = $roughness/" bench/pottery.goose > "$study"
    time ./scripts/build "$study" "$exe"
    if [[ $roughness != 0.55 && $(sha256sum "$exe.wasm") == "$original" ]]; then
        echo "Roughness change did not reach the compiled film." >&2
        exit 1
    fi
done
cmp bench/pottery.goose "$study"

film=("$exe" --allow-fork --allow-files . --)
echo "lint"
for run in 1 2 3; do
    time "${film[@]}" --lint
done
for spp in 1 4; do
    echo "still spp=$spp"
    for run in 1 2 3; do
        still="$output/pottery-$spp-$run.png"
        time "${film[@]}" --still "$still" --at f0 --size "$size" --spp "$spp" --jobs "$jobs"
        cmp "$output/pottery-$spp-1.png" "$still"
    done
    sha256sum "$output/pottery-$spp-1.png"
done
