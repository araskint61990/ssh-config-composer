#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
BIN="$ROOT/bin/ssh-config-build"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FAILS=0

check() {
  local label=$1 want=$2 got=$3
  if [ "$want" = "$got" ]; then
    printf 'ok   %s\n' "$label"
  else
    printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$label" "$want" "$got"
    FAILS=$((FAILS + 1))
  fi
}

status_of() {
  set +e
  "$@" >/dev/null 2>&1
  local rc=$?
  set -e
  printf '%s' "$rc"
}

mkdir -p "$WORK/fragments"
cat > "$WORK/fragments/10-base.conf" <<'FRAG'
Host gateway
    HostName gw.internal
    User deploy
FRAG
cat > "$WORK/fragments/20-late.conf" <<'FRAG'
Host gateway
    HostName gw.late
Host build
    HostName build.internal
FRAG
cat > "$WORK/order" <<'ORDER'
10-base.conf
# 30-missing.conf stays out of the run
20-late.conf
ORDER

MERGED=$("$BIN" --order "$WORK/order" --fragments "$WORK/fragments" --dry-run)

check "first host block wins" 1 "$(printf '%s\n' "$MERGED" | grep -c 'gw.internal')"
check "later block dropped" 0 "$(printf '%s\n' "$MERGED" | grep -c 'gw.late')"
check "drop is annotated" 1 "$(printf '%s\n' "$MERGED" | grep -c '# dropped duplicate host: gateway')"
check "second fragment rendered" 1 "$(printf '%s\n' "$MERGED" | grep -c 'build.internal')"

GW_LINE=$(printf '%s\n' "$MERGED" | grep -n 'gw.internal' | cut -d: -f1)
BUILD_LINE=$(printf '%s\n' "$MERGED" | grep -n 'build.internal' | cut -d: -f1)
if [ "$GW_LINE" -lt "$BUILD_LINE" ]; then
  check "include order kept" yes yes
else
  check "include order kept" yes no
fi

check "check mode passes" 0 "$(status_of "$BIN" --order "$WORK/order" --fragments "$WORK/fragments" --check)"

cat > "$WORK/fragments/30-broken.conf" <<'FRAG'
Host broken
HostName no-indent
FRAG
printf '30-broken.conf\n' > "$WORK/bad-order"
check "unindented option rejected" 2 "$(status_of "$BIN" --order "$WORK/bad-order" --fragments "$WORK/fragments" --check)"

cat > "$WORK/fragments/40-quotes.conf" <<'FRAG'
Host quoted
    ProxyCommand echo "unbalanced
FRAG
printf '40-quotes.conf\n' > "$WORK/quote-order"
check "odd quotes rejected" 2 "$(status_of "$BIN" --order "$WORK/quote-order" --fragments "$WORK/fragments" --check)"

check "missing fragment dir rejected" 2 "$(status_of "$BIN" --order "$WORK/order" --fragments "$WORK/nope" --check)"

printf '' > "$WORK/empty-order"
check "empty order rejected" 2 "$(status_of "$BIN" --order "$WORK/empty-order" --fragments "$WORK/fragments" --check)"

"$BIN" --order "$WORK/order" --fragments "$WORK/fragments" --out "$WORK/build/config" >/dev/null
check "output written" yes "$([ -s "$WORK/build/config" ] && printf yes || printf no)"

if [ "$FAILS" -ne 0 ]; then
  printf '%d check(s) failed\n' "$FAILS"
  exit 1
fi
printf 'all checks passed\n'
