#!/bin/sh
# For a server that signs for itself (tls internal): copies its certificate
# authority's PUBLIC certificate to the box's SD card as server_ca.pem.
#
#   sh export_root.sh [--from ROOT.crt] WHERE
#       WHERE    the card's top folder (server_ca.pem is made in it), or a file name
#       --from   Caddy's root.crt, when it is not found by itself
#
# Only the certificate is copied. The key beside it (root.key) stays where it is
# and must never leave the server. docs/server.md.
set -eu
die() { printf '%s\n' "$*" >&2; exit 1; }
FROM='' TO=''
while [ $# -gt 0 ]; do
  case $1 in
    --from) [ $# -ge 2 ] || die "--from needs a file"; FROM=$2; shift 2 ;;
    -*) die "usage: sh export_root.sh [--from ROOT.crt] WHERE" ;;
    *) [ -z "$TO" ] || die "one destination only"; TO=$1; shift ;;
  esac
done
[ -n "$TO" ] || die "usage: sh export_root.sh [--from ROOT.crt] WHERE"

if [ -z "$FROM" ]; then
  REL=caddy/pki/authorities/local/root.crt
  # the running service's own comes first: "caddy validate" run by another user
  # makes an authority of that user's, which the server does not sign with
  for f in "${XDG_DATA_HOME:-/nonexistent}/$REL" \
           "/var/lib/caddy/.local/share/$REL" \
           "/data/$REL"; do
    if [ -f "$f" ]; then FROM=$f; break; fi
  done
  if [ -z "$FROM" ]; then
    found=0
    for f in "${HOME:-/nonexistent}/.local/share/$REL" \
             "${HOME:-/nonexistent}/Library/Application Support/Caddy/pki/authorities/local/root.crt"; do
      [ -f "$f" ] || continue
      found=$((found + 1)); FROM=$f
    done
    [ "$found" -ge 1 ] || die "no root.crt found (it may need sudo to be seen): give it with --from"
    [ "$found" -eq 1 ] || die "more than one under $HOME: choose with --from"
  fi
  printf 'taking: %s\n' "$FROM" >&2
fi
[ -f "$FROM" ] || die "no such file: $FROM"
[ -r "$FROM" ] || die "cannot read $FROM (run with sudo?)"

if grep -q 'PRIVATE KEY' "$FROM"; then die "REFUSED: $FROM holds a private key"; fi
[ "$(grep -c -- '-----BEGIN CERTIFICATE-----' "$FROM")" = 1 ] ||
  die "$FROM is not a single PEM certificate"
bytes=$(wc -c < "$FROM" | tr -d ' ')
[ "$bytes" -lt 4096 ] || die "too big for the box ($bytes bytes, under 4096)"

[ -d "$TO" ] && TO=${TO%/}/server_ca.pem
# written as plain contents: no permissions or Mac extras carried to the card
cat -- "$FROM" > "$TO"
cmp -s -- "$FROM" "$TO" || die "the copy differs: $TO"
printf 'written: %s (%s bytes)\n' "$TO" "$bytes" >&2
if command -v openssl >/dev/null 2>&1; then
  openssl x509 -in "$TO" -noout -subject -enddate -fingerprint -sha256 >&2 || die "openssl cannot read it"
fi
[ "$(basename -- "$TO")" = server_ca.pem ] ||
  printf 'note: the box reads it only as server_ca.pem in the top folder of its card\n' >&2
