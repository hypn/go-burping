#!/usr/bin/env bash
# Build a vanilla + TLS-patched Go toolchain for ONE version, then compile test-app with each.
#
# No bootstrap chain: the bootstrap compiler is the latest *released* Go (always available as an
# official binary), which satisfies the minimum-bootstrap requirement of any newer version --
# including unreleased ones like a release-branch or rc that have no official binary yet.
# Both vanilla and patched are built from the same source tree, so the only difference magic.sh
# sees is the patch itself.
#
#   usage: find.sh <go-version> [test-app-dir] [out-dir]   (both dirs default to ./test-app)
#   e.g.:  find.sh 1.28            (builds tag go1.28, else branch release-branch.go1.28)
#          find.sh 1.27.1          (builds tag go1.27.1)
#          find.sh 1.28rc1
#   env:   BOOTSTRAP_VERSION=1.27.1 to pin the bootstrap toolchain
#          (default: the target version's own binary if released, else latest stable)
#
# Produces: <out>/test-app-<version> and <out>/test-app-<version>-patched, and prints the
#           goburping.py supported_versions_to_bytes line for this version.
set -euo pipefail

VERSION="${1:-}"
TESTAPP="${2:-./test-app}"
OUT="${3:-./test-app}"
ARCH="linux-amd64"
REPO="https://github.com/golang/go.git"

if [[ -z "$VERSION" ]]; then
  echo "usage: $0 <go-version> [test-app-dir] [out-dir]   e.g. $0 1.28" >&2
  exit 2
fi

BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"; echo' EXIT   # always end with a blank line, success or error
mkdir -p "$OUT"
OUTABS="$(cd "$OUT" && pwd)"

echo "[*] Go $VERSION  (build dir: $BUILD)"

# 1. Resolve what to build: exact tag, then the .0 release tag, then the release branch.
REF=""
for cand in "go${VERSION}" "go${VERSION}.0" "release-branch.go${VERSION}"; do
  if git ls-remote --exit-code "$REPO" "refs/tags/$cand" "refs/heads/$cand" >/dev/null 2>&1; then
    REF="$cand"; break
  fi
done
if [[ -z "$REF" ]]; then
  echo "[!] no tag go$VERSION or branch release-branch.go$VERSION on $REPO" >&2
  exit 1
fi

# 2. Bootstrap toolchain. Prefer the target version's own binary (a released tag self-bootstraps);
#    fall back to latest stable only for an unreleased branch, or if that binary isn't published.
if [[ -n "${BOOTSTRAP_VERSION:-}" ]]; then
  BOOT="go${BOOTSTRAP_VERSION}"
  curl -fsSL "https://go.dev/dl/${BOOT}.${ARCH}.tar.gz" -o "$BUILD/boot.tar.gz"
elif [[ "$REF" == go* ]] && curl -fsSL "https://go.dev/dl/${REF}.${ARCH}.tar.gz" -o "$BUILD/boot.tar.gz"; then
  BOOT="$REF"
else
  BOOT="$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -n1)"
  curl -fsSL "https://go.dev/dl/${BOOT}.${ARCH}.tar.gz" -o "$BUILD/boot.tar.gz"
fi
echo "[*] Bootstrap toolchain: $BOOT ; building source ref: $REF"
mkdir -p "$BUILD/go-boot"
tar -C "$BUILD/go-boot" --strip-components=1 -xzf "$BUILD/boot.tar.gz"

# 3. Clone the source at that ref.
echo "[*] Cloning Go source for $VERSION (ref $REF) from $REPO ..."
git clone -q -c advice.detachedHead=false --depth 1 --branch "$REF" "$REPO" "$BUILD/go-src"

build_toolchain() { ( cd "$BUILD/go-src/src" && GOROOT_BOOTSTRAP="$BUILD/go-boot" GOTOOLCHAIN=local bash make.bash >/dev/null ); }
build_testapp()   { ( cd "$TESTAPP" && GOTOOLCHAIN=local "$BUILD/go-src/bin/go" build -o "$1" . ); }

# 4. Build the toolchain ONCE from clean source, then compile the vanilla test-app with it.
echo "[*] Building Go $VERSION toolchain (bootstrapped with $BOOT) and compiling vanilla test-app..."
build_toolchain
build_testapp "$OUTABS/test-app-${VERSION}"

# 5. Patch crypto/tls: drop the leading ! on the InsecureSkipVerify gate, but ONLY inside
#    verifyServerCertificate (the cert-auth check goburping.py targets), so the compiled branch
#    flips (jne->je) at exactly that one site -- not the makeClientHello/loadSession gates.
#    The range runs from the func definition line to its closing brace at column 0 (gofmt).
#    shortcut: if a future Go renames verifyServerCertificate or moves the gate out of it, the
#    cmp self-check below fails loudly -- update the range/pattern then.
echo "[*] Patching crypto/tls verifyServerCertificate and recompiling patched test-app..."
HS="$BUILD/go-src/src/crypto/tls/handshake_client.go"
before="$(sha256sum "$HS")"
sed -i -E '/^func.*verifyServerCertificate/,/^}/ s/!([A-Za-z0-9_.]*InsecureSkipVerify)/\1/g' "$HS"
if [[ "$before" == "$(sha256sum "$HS")" ]]; then
  echo "[!] patch matched nothing in verifyServerCertificate for Go $VERSION -- source layout changed, update the sed" >&2
  exit 1
fi

# 6. Rebuild ONLY test-app -- no second toolchain build. The same `go` recompiles the changed
#    crypto/tls (and its importers) from the build cache and relinks; the compiler itself does
#    not import crypto/tls, so make.bash doesn't need to run again. (Go >=1.20 keeps no prebuilt
#    std in GOROOT/pkg, so editing the std source and rebuilding recompiles it.)
build_testapp "$OUTABS/test-app-${VERSION}-patched"

# 7. Diff the two disassemblies (like magic.sh) and emit the goburping.py byte signature.
#    This is also the real self-check: the scoped patch must flip exactly one jump in
#    verifyServerCertificate (cmp alone can't prove it -- the Go BuildID differs regardless).
echo "[*] Comparing disassembly of vanilla vs patched Go $VERSION test-app..."
objdump -d "$OUTABS/test-app-${VERSION}"         > "$BUILD/old.txt"
objdump -d "$OUTABS/test-app-${VERSION}-patched" > "$BUILD/new.txt"

changed="$(diff "$BUILD/old.txt" "$BUILD/new.txt" | grep '^<' | grep verifyServerCertificate || true)"
addr="$(echo "$changed" | head -n1 | awk -F: '{print $1}' | tr -d ' <')"
if [[ -z "$addr" ]]; then
  echo "[!] no flipped jump found in verifyServerCertificate -- patch had no effect, inspect manually" >&2
  exit 1
fi
echo "    ${changed}"

# Build the match/patch bytes: 2 before + the 6-byte jump + enough following instructions to be
# UNIQUE in the binary (goburping flips every match, so an ambiguous pattern corrupts the binary).
echo
echo "[*] Done. Add to supported_versions_to_bytes in goburping.py:"
python3 "$(dirname "$0")/gen_signature.py" "$OUTABS/test-app-${VERSION}" "$BUILD/old.txt" "$addr" "$VERSION"
