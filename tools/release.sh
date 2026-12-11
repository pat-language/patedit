#!/bin/bash
# Make a patedit release with its binaries for macOS (ARM64, built here)
# and Linux (x86-64, cross-compiled here: pat build --target x86_64-linux;
# aarch64 too when its sysroot is there):
#
#     tools/release.sh 0.2.0            # tag v0.2.0, GitHub release, the archives
#     tools/release.sh 0.2.0 --dry-run  # build and package only (dist/)
#
# Each archive carries, beside the client, the server binaries of the same
# version that `patedit host:dir` copies to a host: servers/patedit-<system>
# (arm64-darwin, x86_64-linux, aarch64-linux when built) and
# servers/SHA256SUMS, the checksums the client checks the copy against.
#
# Needs: a clean main in step with origin, src/proto.pat's VERSION equal to
# the release's, a pat with cross compilation (and its Linux sysroots:
# pat's tools/sysroot.sh), gh logged in.
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?usage: tools/release.sh <version> [--dry-run]}
version=${version#v}
dry=${2:-}
tag="v$version"
PAT=${PAT:-pat}

if [ "$dry" != --dry-run ]; then
  [ -z "$(git status --porcelain)" ] || { echo "the tree is not clean"; exit 1; }
  [ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "not on main"; exit 1; }
  git fetch -q origin
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] || { echo "main is not origin/main"; exit 1; }
  ! git rev-parse -q --verify "refs/tags/$tag" > /dev/null || { echo "$tag exists"; exit 1; }
fi

code_version=$(sed -n 's/^VERSION = "\(.*\)"$/\1/p' src/proto.pat)
if [ "$code_version" != "$version" ]; then
  echo "src/proto.pat's VERSION is $code_version, not $version"
  [ "$dry" = --dry-run ] || exit 1
fi

echo "== C sources"
tools/vendor.sh

echo "== tests"
# in tests/, as README's Testing says (at the root, pat test also takes
# src/'s helpers named test_* for tests)
(cd tests && $PAT test) 2>&1 | tail -1 | tee /dev/stderr | grep -q " 0 failed"

echo "== builds"
$PAT build --release 2>&1 | grep -v '^warning' | tail -1
$PAT build --release --target x86_64-linux 2>&1 | grep -v '^warning' | tail -1
arm=""
if $PAT build --release --target aarch64-linux > /tmp/patedit-aarch64.log 2>&1; then
  arm=target/aarch64-unknown-linux-gnu/release/patedit
else
  echo "no Linux aarch64 build: $(grep -m1 error /tmp/patedit-aarch64.log)"
fi

host="$(uname -m | sed 's/arm64/aarch64/')-apple-darwin"
rm -rf dist && mkdir -p dist/servers
# the server binaries every client carries
cp target/release/patedit dist/servers/patedit-arm64-darwin
cp target/x86_64-unknown-linux-gnu/release/patedit dist/servers/patedit-x86_64-linux
[ -z "$arm" ] || cp "$arm" dist/servers/patedit-aarch64-linux
(cd dist/servers && shasum -a 256 patedit-* > SHA256SUMS)
pack() { # binary triple
  local d="patedit-$version-$2"
  mkdir -p "dist/$d"
  cp "$1" "dist/$d/patedit"
  cp -R dist/servers "dist/$d/servers"
  cp README.md "dist/$d/"
  COPYFILE_DISABLE=1 tar --no-xattrs -C dist -czf "dist/$d.tar.gz" "$d"
  rm -rf "dist/$d"
}
pack target/release/patedit "$host"
pack target/x86_64-unknown-linux-gnu/release/patedit x86_64-unknown-linux-gnu
[ -z "$arm" ] || pack "$arm" aarch64-unknown-linux-gnu
rm -rf dist/servers
(cd dist && shasum -a 256 ./*.tar.gz | sed 's| \./| |' > SHA256SUMS)
file target/release/patedit target/x86_64-unknown-linux-gnu/release/patedit $arm | sed 's/,.*//'
ls -la dist

if [ "$dry" = --dry-run ]; then
  echo "dry run: dist/ ready, nothing tagged or published"
  exit 0
fi

echo "== release $tag"
prev=$(git describe --tags --abbrev=0 2>/dev/null || true)
notes="patedit $version, built with pat $(grep '^commit' pat.toml | cut -d'"' -f2).

Binaries: macOS ARM64 ($host) and Linux x86-64 (glibc 2.31 or later). Unpack one, keep the directory (its \`servers/\` go to the hosts \`patedit host:dir\` opens) and put a link to its \`patedit\` on your PATH:

\`\`\`
tar xzvf patedit-$version-$host.tar.gz -C ~/opt
ln -sf ~/opt/patedit-$version-$host/patedit /usr/local/bin/patedit
\`\`\`

On macOS, a binary downloaded with a browser is quarantined and patedit is not signed: if macOS refuses to run it, clear the flag once with \`xattr -dr com.apple.quarantine ~/opt/patedit-$version-$host\`.

Changes:
$(git log --format='- %s' ${prev:+$prev..}HEAD | cut -c1-200)"
git tag -a "$tag" -m "patedit $version"
git push -q origin "$tag"
gh release create "$tag" dist/*.tar.gz dist/SHA256SUMS --title "patedit $version" --notes "$notes"
