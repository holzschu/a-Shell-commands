#!/usr/bin/env bash
# Stage the opt-in Zsh kit for the existing pkg data-tree installer.
set -euo pipefail
catalog=${1:?Usage: zsh-kit.sh CATALOG WORK}
work=${2:?Usage: zsh-kit.sh CATALOG WORK}
recipe=$(cd "$(dirname "$0")" && pwd)
[[ $catalog = /* && $work = /* ]] || { echo 'Use absolute catalog and work paths' >&2; exit 2; }
mkdir -p "$work"
work=$(mktemp -d "$work/zsh-kit.XXXXXXXX")
trap 'rm -rf -- "${work:?}"' EXIT
export LC_ALL=C

fetch_release() {
  local name=$1 tag=$2 sha=$3 url archive
  url="https://codeload.github.com/zsh-users/$name/tar.gz/refs/tags/$tag"
  archive="$work/$name.tar.gz"
  curl --fail --silent --show-error --location --retry 3 "$url" -o "$archive"
  printf '%s  %s\n' "$sha" "$archive" | shasum -a 256 -c - >&2
  mkdir "$work/$name"
  tar -xzf "$archive" --strip-components=1 -C "$work/$name"
  jq -n --arg name "$name" --arg tag "$tag" --arg url "$url" --arg sha "$sha" \
    '{name:$name,tag:$tag,source_url:$url,archive_sha256:$sha}' >> "$work/upstream.jsonl"
}

fetch_release zsh-autosuggestions v0.7.1 0df7affff21cd87ed298e6a3970ed08a1dd66a6efa676454ee5b091ad503badf
fetch_release zsh-syntax-highlighting 0.8.0 5981c19ebaab027e356fe1ee5284f7a021b89d4405cc53dc84b476c3aee9cc32
fetch_release zsh-history-substring-search v1.1.0 9b52eca6c894dd98caa5f07160199f3f3179ff017575d5acc9fdc467b1ac70f8

# WebView cannot afford a subshell for each unfinished command name.
highlight_patch="$recipe/zsh-kit-highlight-lookup.patch"
patch -f -F 0 -p1 -d "$work/zsh-syntax-highlighting" < "$highlight_patch" >&2
data="$work/data"
mkdir -p "$data"/{autosuggestions,syntax-highlighting/highlighters,history-substring-search}
cp "$work/zsh-autosuggestions/"{zsh-autosuggestions.zsh,LICENSE} "$data/autosuggestions/"
cp "$work/zsh-syntax-highlighting/"{zsh-syntax-highlighting.zsh,COPYING.md,.version,.revision-hash} "$data/syntax-highlighting/"
for highlighter in "$work/zsh-syntax-highlighting/highlighters/"*/*-highlighter.zsh; do
  relative=${highlighter#"$work/zsh-syntax-highlighting/"}
  mkdir -p "$data/syntax-highlighting/${relative%/*}"
  cp "$highlighter" "$data/syntax-highlighting/$relative"
done
# This release carries its BSD terms in the sourced file, not a separate LICENSE.
cp "$work/zsh-history-substring-search/zsh-history-substring-search.zsh" "$data/history-substring-search/"

patch_sha=$(shasum -a 256 "$highlight_patch" | awk '{print $1}')
jq -s --arg sha "$patch_sha" '{upstream:., patches:[{name:"zsh-kit-highlight-lookup.patch",sha256:$sha}]}' "$work/upstream.jsonl" > "$work/provenance.json"
uv run "$recipe/build.py" pack-data "$data" --name zsh-kit --source "$catalog" --provenance "$work/provenance.json"
