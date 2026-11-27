#!/usr/bin/env bash
# scan-secrets.sh -- run before every commit/push. Exits non-zero on any hit.
# Checks for private keys, real-looking tokens, and common personal data
# (public IPs that are not documentation examples, local paths, screenshots).
set -uo pipefail
ROOT="${1:-.}"
FAIL=0

check() { # name, pattern
  local name="$1" pattern="$2"
  local hits
  hits=$(grep -RInE --exclude-dir=.git --exclude='scan-secrets.sh' "$pattern" "$ROOT" 2>/dev/null || true)
  if [ -n "$hits" ]; then
    echo "HIT [$name]"
    echo "$hits" | head -20
    FAIL=1
  fi
}

check "private key" 'BEGIN (OPENSSH|RSA|EC|DSA) PRIVATE KEY'
check "bearer token value" 'Bearer [A-Za-z0-9_-]{20,}'
# IPv4: loopback / unspecified are fine (they are the design); anything else is a hit.
IP_HITS=$(grep -RInE --exclude-dir=.git '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' "$ROOT" 2>/dev/null \
  | grep -vE '127\.0\.0\.1|0\.0\.0\.0' || true)
if [ -n "$IP_HITS" ]; then echo "HIT [non-loopback IPv4]"; echo "$IP_HITS" | head -20; FAIL=1; fi
check "home path" '/home/[a-z][a-z0-9_-]+/'
check "windows user path" 'C:\\Users\\[^<][^\\]*\\'
# Note: mentioning a filename like token.txt in code/docs is fine.
# What must never appear is an actual secret FILE -- the find check below covers that.

if find "$ROOT" -path "$ROOT/.git" -prune -o -type f \( -name 'id_*' ! -name '*.pub' ! -name '*.example' -o -name '*.zip' -o -name '*.png' -o -name 'token.txt' -o -name '.secrets' \) -print | grep -q .; then
  echo "HIT [forbidden files]"
  find "$ROOT" -path "$ROOT/.git" -prune -o -type f \( -name 'id_*' ! -name '*.pub' ! -name '*.example' -o -name '*.zip' -o -name '*.png' -o -name 'token.txt' \) -print
  FAIL=1
fi

if [ "$FAIL" -eq 0 ]; then
  echo "scan clean (still eyeball IPv4 hits policy: this script fails on any secret pattern above)"
else
  echo "scan FAILED -- do not commit until every hit is explained or removed"
fi
exit "$FAIL"
