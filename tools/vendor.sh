#!/bin/sh
# Fetch the C sources of tree-sitter and of the grammars patedit
# highlights with (crates.io's packages, at the versions pinned here and
# checked against their SHA-256), into native/vendor/ (gitignored), and
# write native/vendor/queries.c, the grammars' highlight queries as C
# strings. pat.toml's [native] compiles them with native/hl.c.
#
#     tools/vendor.sh          # once, before the first build (needs the network)
#     tools/vendor.sh --force  # fetch again
set -eu
cd "$(dirname "$0")/.."
dest=native/vendor
if [ -f "$dest/queries.c" ] && [ "${1:-}" != --force ]; then
  echo "native/vendor is there (--force fetches again)"
  exit 0
fi
rm -rf "$dest"
mkdir -p "$dest"
# name version sha256 (crates.io's checksums)
while read -r name version sum; do
  [ -n "$name" ] || continue
  url="https://static.crates.io/crates/$name/$name-$version.crate"
  tmp="$dest/$name.crate"
  curl -sSfL -o "$tmp" "$url"
  got=$( (shasum -a 256 "$tmp" 2>/dev/null || sha256sum "$tmp") | cut -d' ' -f1)
  if [ "$got" != "$sum" ]; then
    echo "vendor.sh: $name $version: checksum $got, expected $sum" >&2
    exit 1
  fi
  tar -xzf "$tmp" -C "$dest"
  rm "$tmp"
  echo "$name $version"
done <<EOF
tree-sitter 0.25.10 78f873475d258561b06f1c595d93308a7ed124d9977cb26b148c2084a4a3cc87
tree-sitter-rust 0.24.2 439e577dbe07423ec2582ac62c7531120dbfccfa6e5f92406f93dd271a120e45
tree-sitter-python 0.25.0 6bf85fd39652e740bf60f46f4cda9492c3a9ad75880575bf14960f775cb74a1c
tree-sitter-md 0.5.4 8ed661bfe3c264961425f77cd89ad2998bf5d629e71ce8bab1e5d7e940d6246e
tree-sitter-toml-ng 0.7.0 e9adc2c898ae49730e857d75be403da3f92bb81d8e37a2f918a08dd10de5ebb1
tree-sitter-yaml 0.7.2 53c223db85f05e34794f065454843b0668ebc15d240ada63e2b5939f43ce7c97
EOF
# the directories under stable names (pat.toml names them)
for d in "$dest"/*-[0-9]*; do
  mv "$d" "$(echo "$d" | sed 's/-[0-9][0-9.]*$//')"
done
# the highlight queries as C strings
python3 - "$dest" <<'PY'
import sys
dest = sys.argv[1]
queries = [
    ("PE_QUERY_RUST", "tree-sitter-rust/queries/highlights.scm"),
    ("PE_QUERY_PYTHON", "tree-sitter-python/queries/highlights.scm"),
    ("PE_QUERY_MD", "tree-sitter-md/tree-sitter-markdown/queries/highlights.scm"),
    ("PE_QUERY_MD_INLINE", "tree-sitter-md/tree-sitter-markdown-inline/queries/highlights.scm"),
    ("PE_QUERY_TOML", "tree-sitter-toml-ng/queries/highlights.scm"),
    ("PE_QUERY_YAML", "tree-sitter-yaml/queries/highlights.scm"),
]
out = ["/* the grammars' highlight queries (made by tools/vendor.sh) */"]
for name, path in queries:
    text = open(f"{dest}/{path}", "rb").read()
    body = "".join("\\x%02x" % b for b in text)
    out.append(f'const char {name}[] = "{body}";')
open(f"{dest}/queries.c", "w").write("\n".join(out) + "\n")
PY
echo "native/vendor ready"
