#!/usr/bin/env bash
# Tests for the rex kit: the pins in the dockerfile (the .deb per arch and the apt
# keyring), the descriptor's hooks, and
# files/usr/local/bin/sbx-rex-start (rex and sudo are faked). The pins are also
# checked against Rex's apt index when it can be reached (SKIP_NETWORK=1 to skip).
#   bash kits/rex/tests/rex.test.sh
set -u

here=$(cd "$(dirname "$0")" && pwd)
kit="$here/.."
DF="$kit/sbx-rex.dockerfile"
YAML="$kit/sbx-rex.yaml"
START="$kit/files/usr/local/bin/sbx-rex-start"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; shift; [ $# -gt 0 ] && printf '     %s\n' "$@"; }
check() { # name command...
  local name=$1
  shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

# --- the dockerfile's pins ---------------------------------------------------
version=$(sed -n 's/^ARG REX_VERSION=\(.*\)$/\1/p' "$DF")
[ -n "$version" ] && ok "REX_VERSION is set ($version)" || bad "REX_VERSION is set"
for arch in arm64 amd64; do
  sha=$(grep -A1 "^FROM scratch AS deb-$arch" "$DF" >/dev/null &&
    sed -n "/^FROM scratch AS deb-$arch/,/rex.deb/p" "$DF" | sed -n 's/.*--checksum=sha256:\([0-9a-f]*\).*/\1/p')
  if [[ $sha =~ ^[0-9a-f]{64}$ ]]; then ok "$arch has a sha256 pin"; else bad "$arch has a sha256 pin" "got: '$sha'"; fi
  eval "sha_$arch=$sha"
  grep -q "rex_\${REX_VERSION}_${arch}.deb" "$DF" && ok "$arch downloads the pinned version" ||
    bad "$arch downloads the pinned version"
done

grep -q 'keys/rex-archive-keyring.gpg' "$DF" && [[ $(grep -B1 'keys/rex-archive-keyring.gpg' "$DF" | sed -n 's/.*--checksum=sha256:\([0-9a-f]\{64\}\).*/\1/p') =~ ^[0-9a-f]{64}$ ]] &&
  ok "the apt keyring has a sha256 pin" || bad "the apt keyring has a sha256 pin"
key=$(grep -B1 'keys/rex-archive-keyring.gpg' "$DF" | sed -n 's/.*--checksum=sha256:\([0-9a-f]\{64\}\).*/\1/p')

# the descriptor's version is what the workflow tags the kit with
grep -Eq '^version: "?[0-9][0-9A-Za-z.-]*"? *$' "$YAML" && ok "descriptor has a version" || bad "descriptor has a version"

if [ "${SKIP_NETWORK:-}" != 1 ] &&
  curl -fsSL -m 20 -o "$tmp/Packages.arm64" "https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-arm64/Packages" 2>/dev/null &&
  curl -fsSL -m 20 -o "$tmp/Packages.amd64" "https://pkgs.superlogical.com/rex/apt/dists/stable/main/binary-amd64/Packages" 2>/dev/null; then
  for arch in arm64 amd64; do
    want=$(eval "echo \$sha_$arch")
    # the index lists the newest builds; our pin has to be one of them
    got=$(awk -v v="$version" -v a="$arch" '
      /^Package:/ { p = $2 } /^Architecture:/ { ar = $2 } /^Version:/ { ve = $2 }
      /^SHA256:/ { if (p == "rex" && ar == a && ve == v) print $2 }' "$tmp/Packages.$arch")
    if [ -z "$got" ]; then
      bad "$arch: $version is still in Rex's apt index" "bump REX_VERSION and the pins (see the dockerfile)"
    elif [ "$got" = "$want" ]; then
      ok "$arch: sha256 matches Rex's apt index"
    else
      bad "$arch: sha256 matches Rex's apt index" "pinned $want" "index  $got"
    fi
  done
  if curl -fsSL -m 20 -o "$tmp/keyring.gpg" "https://pkgs.superlogical.com/rex/keys/rex-archive-keyring.gpg" 2>/dev/null; then
    got=$(sha256sum "$tmp/keyring.gpg" | cut -d' ' -f1)
    [ "$got" = "$key" ] && ok "keyring: sha256 matches the published key" ||
      bad "keyring: sha256 matches the published key" "pinned $key" "served $got"
  else
    bad "keyring: could be fetched"
  fi
else
  echo "skip the check against Rex's apt index (SKIP_NETWORK or unreachable)"
fi

# --- the hooks ---------------------------------------------------------------
grep -q 'sbx-rex-start' "$YAML" && ok "startup hook runs sbx-rex-start" || bad "startup hook runs sbx-rex-start"
grep -q 'dpkg -i /usr/share/sbx-rex/rex_\*.deb' "$YAML" && ok "install hook dpkg -i's the shipped .deb" || bad "install hook dpkg -i's the shipped .deb"
grep -q 'rex skill setup' "$YAML" && ok "install hook runs rex skill setup" || bad "install hook runs rex skill setup"
# dpkg -i has to come first: the skill setup runs the rex it installs
[ "$(grep -n 'dpkg -i' "$YAML" | head -1 | cut -d: -f1)" -lt "$(grep -n '^            rex skill setup' "$YAML" | head -1 | cut -d: -f1)" ] &&
  ok "dpkg -i comes before rex skill setup" || bad "dpkg -i comes before rex skill setup"
grep -q '^Pin: release \*' "$kit/files/etc/apt/preferences.d/rex" && grep -q '^Pin-Priority: -1' "$kit/files/etc/apt/preferences.d/rex" &&
  ok "apt pin keeps Debian's own rex out" || bad "apt pin keeps Debian's own rex out"
[ -x "$START" ] && ok "sbx-rex-start is executable (the overlay keeps the mode)" || bad "sbx-rex-start is executable"

# network policy: runtime only (the install hooks are offline), the two hosts apt needs
grep -q 'com.docker.sandbox/network-policy@1' "$YAML" && ok "declares a network policy" || bad "declares a network policy"
awk '/network-policy@1/{f=1} f&&/lifecycle@1/{f=0} f' "$YAML" > "$tmp/net"
grep -q '^      runtime:' "$tmp/net" && ! grep -q '^      install:' "$tmp/net" && ok "  runtime phase only" || bad "  runtime phase only"
for h in pkgs.superlogical.com dl.superlogical.com; do
  grep -q "allow: \[.*$h" "$tmp/net" && ok "  allows $h" || bad "  allows $h"
done
grep -qE 'allow:.*:[0-9]' "$tmp/net" && bad "  hosts are portless" || ok "  hosts are portless"
# the Rex server's panes inherit the server's environment, and a hook's is deny-by-default
for v in HTTPS_PROXY https_proxy NO_PROXY SSL_CERT_FILE; do
  grep -q "^            - $v\$" "$YAML" && ok "startup hook passes $v through to the panes" || bad "startup hook passes $v through to the panes"
done

# --- sbx-rex-start -----------------------------------------------------------
export FAKE="$tmp/fake"
mkdir -p "$FAKE/bin"
cat >"$FAKE/bin/rex" <<'EOF2'
#!/usr/bin/env bash
echo "rex $* XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-}" >>"$FAKE/calls"
exit "${FAKE_REX_RC:-0}"
EOF2
# a sudo that does what it is asked, as the current user, and says so
cat >"$FAKE/bin/sudo" <<'EOF2'
#!/usr/bin/env bash
echo "sudo $*" >>"$FAKE/calls"
shift # install
d=${@: -1}
mkdir -p "$d"
EOF2
chmod +x "$FAKE/bin/rex" "$FAKE/bin/sudo"
export PATH="$FAKE/bin:$PATH"

run() { : >"$FAKE/calls"; "$START" >"$FAKE/out" 2>&1; echo $?; }

export SBX_REX_RUNTIME_DIR="$tmp/run/user/1000"
rc=$(run)
[ "$rc" = 0 ] && ok "creates a missing runtime dir and starts the server" || bad "creates a missing runtime dir and starts the server" "rc=$rc"
grep -q "^sudo install -d -m 0700 -o $(id -u) -g $(id -g) $SBX_REX_RUNTIME_DIR\$" "$FAKE/calls" && ok "  as agent, mode 0700" || bad "  as agent, mode 0700" "$(cat "$FAKE/calls")"
grep -q "^rex server start XDG_RUNTIME_DIR=$SBX_REX_RUNTIME_DIR\$" "$FAKE/calls" && ok "  rex server start, with XDG_RUNTIME_DIR pinned" || bad "  rex server start, with XDG_RUNTIME_DIR pinned" "$(cat "$FAKE/calls")"

rc=$(run)
[ "$rc" = 0 ] && ! grep -q '^sudo' "$FAKE/calls" && grep -q '^rex server start' "$FAKE/calls" &&
  ok "an existing runtime dir is left alone (no sudo)" || bad "an existing runtime dir is left alone (no sudo)" "$(cat "$FAKE/calls")"

rc=$(XDG_RUNTIME_DIR=/somewhere/else run)
grep -q "XDG_RUNTIME_DIR=$SBX_REX_RUNTIME_DIR\$" "$FAKE/calls" && ok "a different inherited XDG_RUNTIME_DIR is overridden" || bad "a different inherited XDG_RUNTIME_DIR is overridden" "$(cat "$FAKE/calls")"

rc=$(FAKE_REX_RC=3 run)
[ "$rc" = 3 ] && ok "a failing rex server start fails the hook" || bad "a failing rex server start fails the hook" "rc=$rc"

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
