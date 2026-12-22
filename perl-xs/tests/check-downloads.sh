#!/bin/bash
# Exercise the pinned WASI build's download checks without compiling Perl.
set -euo pipefail
unset CDPATH
here=$(cd "$(dirname "$0")/.." && pwd)
source_archive=${1:?pass the cached wasi-perl source.tgz}
work=${2:?pass a new absolute scratch directory}
sha256sum=${3:?pass an absolute path to BSD or GNU sha256sum}
[[ $work = /* && $work != *[!a-zA-Z0-9_./-]* && $sha256sum = /* && -x $sha256sum ]] || exit 2
mkdir "$work"
mkdir "$work/bin"
ln -s "$sha256sum" "$work/bin/sha256sum"
export PATH="$work/bin:/usr/bin:/bin:/usr/sbin:/sbin" WASI_PERL_JOBS=2

printf '%s  %s\n' 47e4e943f55ea12e75bf46fec773e5bcf50fac2837850a99cc5d0666b2f65556 "$source_archive" |
    shasum -a 256 -c -
tar -xzf "$source_archive" -C "$work"
root=$work/wasi-perl-0.1.0
patch -d "$root" -p1 < "$here/process.patch"

build=$root/build
sdk=$build/tools/wasi-sdk-34.0-x86_64-linux
mkdir -p "$sdk/bin" "$build/native" "$work/fixtures"
ln -s /usr/bin/true "$sdk/bin/clang"
ln -s /usr/bin/true "$sdk/bin/llvm-ar"
ln -s /usr/bin/true "$build/native/miniperl"
ln -s /usr/bin/true "$build/native/generate_uudmap"
touch "$build/.native.stamp"
perl='perl-5.42.3.tar.xz'
json='Cpanel-JSON-XS-4.83.tar.gz'
csv='Text-CSV_XS-1.65.tgz'
mkdir "$work/fixtures/perl-5.42.3" "$work/fixtures/JSON" "$work/fixtures/CSV"
cat > "$work/fixtures/perl-5.42.3/Configure" <<'CONFIGURE'
#!/bin/sh
echo 'Reached Configure after verifying the downloads'
exit 42
CONFIGURE
tar -cJf "$work/$perl" -C "$work/fixtures" perl-5.42.3
tar -czf "$work/$json" -C "$work/fixtures" JSON
tar -czf "$work/$csv" -C "$work/fixtures" CSV
for file in "$perl" "$json" "$csv"; do
    cp "$work/$file" "$root/downloads/"
    digest=$(shasum -a 256 "$work/$file" | cut -d' ' -f1)
    printf '%s %s fixture\n' "$digest" "$file"
done > "$root/downloads/SHA256SUMS"

run_target() {
    local status=0
    bash "$root/scripts/20_target.sh" > "$work/target.log" 2>&1 || status=$?
    if [[ $status != 1 ]] || ! grep -F "$1" "$work/target.log"; then
        cat "$work/target.log" >&2
        exit 1
    fi
}

# Configure is the intentional stop after all archive checks and extraction.
run_target 'FAILED: sh ./Configure -S'
grep -Fx 'Reached Configure after verifying the downloads' "$build/logs/20_target.log"

for file in "$perl" "$json" "$csv"; do
    printf 'tampered\n' >> "$root/downloads/$file"
    if [[ $file == "$perl" ]]; then
        run_target "$file does not match downloads/SHA256SUMS"
    else
        run_target "$file does not match its SHA-256 in downloads/SHA256SUMS"
    fi
    cp "$work/$file" "$root/downloads/$file"
done
echo 'WASI download checks accept valid archives and reject tampered archives'
