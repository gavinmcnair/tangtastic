#!/bin/sh
# Asks for the server's user name and password and writes ONLY the password's
# hash to the file the Caddyfile reads. The password is never an argument, never
# stored and never shown. docs/server.md.
#
#   sh set_password.sh [options] FILE
#       FILE        e.g. /etc/caddy/tang-auth/tang.users (the name must end .users)
#       --caddy CMD how to run Caddy (default: caddy). For one in a container:
#                   --caddy "sudo docker exec -i NAME caddy"
#       --group G   give the file to group G, so that Caddy may read it
#       --mode M    the file's permissions (default 640)
#       --cost N    bcrypt's cost (default 12; each step doubles the work)
#
# One user to a file; writing a file again replaces that user's password. Caddy
# reads the file when it loads its configuration: reload or restart it after.
set -eu
LC_ALL=C
export LC_ALL

die() { printf '%s\n' "$*" >&2; exit 1; }
usage() { die "usage: sh set_password.sh [--caddy CMD] [--group G] [--mode M] [--cost N] FILE.users"; }

CADDY=caddy GROUP='' MODE=640 COST=12 OUT=''
while [ $# -gt 0 ]; do
  case $1 in
    --caddy) [ $# -ge 2 ] || usage; CADDY=$2; shift 2 ;;
    --group) [ $# -ge 2 ] || usage; GROUP=$2; shift 2 ;;
    --mode)  [ $# -ge 2 ] || usage; MODE=$2; shift 2 ;;
    --cost)  [ $# -ge 2 ] || usage; COST=$2; shift 2 ;;
    -*) usage ;;
    *) [ -z "$OUT" ] || usage; OUT=$1; shift ;;
  esac
done
[ -n "$OUT" ] || usage
case $COST in ''|*[!0-9]*) die "--cost must be a number" ;; esac
case $MODE in 600|640|644|400|440|444) ;; *) die "--mode must be 400, 440, 444, 600, 640 or 644" ;; esac

DIR=$(dirname -- "$OUT")
NAME=$(basename -- "$OUT")
case $NAME in
  .*) die "the file name must not start with a dot: Caddy would not read it" ;;
  ?*.users) ;;
  *) die "the file name must end .users (the Caddyfile reads *.users)" ;;
esac

# only from a terminal: a password piped in would sit in a script or a history
[ -t 0 ] || die "run this in a terminal and type the password when asked"

# is Caddy there? asked before anything is typed (a sudo prompt comes here too)
# shellcheck disable=SC2086
HELP=$($CADDY hash-password --help </dev/null) || die "cannot run: $CADDY hash-password"

if [ ! -d "$DIR" ]; then
  # Caddy must be able to look into it, whatever this shell's umask is
  { mkdir -p -- "$DIR" && chmod -- 755 "$DIR"; } || die "cannot make the folder $DIR"
fi
[ -w "$DIR" ] || die "no permission to write in $DIR (run with sudo?)"

SAVED=$(stty -g)
TMP=
cleanup() {
  stty "$SAVED" 2>/dev/null || true
  if [ -n "$TMP" ]; then rm -f -- "$TMP"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

printf 'User name for the box: ' >&2
IFS= read -r NEWUSER || die "nothing typed"
case $NEWUSER in
  '') die "the user name is empty" ;;
  *[!A-Za-z0-9._-]*) die "a user name may hold letters, digits, dot, dash and underline only" ;;
esac
[ ${#NEWUSER} -le 47 ] || die "the user name is longer than the box can hold (47)"

for other in "$DIR"/*.users; do
  [ -f "$other" ] || continue
  [ "$(basename -- "$other")" = "$NAME" ] && continue
  while read -r who rest || [ -n "$who" ]; do
    [ "$who" != "$NEWUSER" ] || die "$NEWUSER is already in $other: Caddy refuses a name twice"
  done < "$other"
done

stty -echo
printf 'Password (12 to 63 characters, not shown): ' >&2
IFS= read -r P1 || die "nothing typed"
printf '\nThe same again: ' >&2
IFS= read -r P2 || die "nothing typed"
printf '\n' >&2
stty "$SAVED"

[ "$P1" = "$P2" ] || die "the two are not the same; nothing was changed"
case $P1 in *[![:print:]]*) die "use plain keyboard characters only (the box can type no others)" ;; esac
[ ${#P1} -ge 12 ] || die "too short: at least 12 characters; nothing was changed"
[ ${#P1} -le 63 ] || die "too long for the box: at most 63 characters; nothing was changed"

COSTARG=
case $HELP in *--bcrypt-cost*) COSTARG="--bcrypt-cost $COST" ;; esac

# printf is part of the shell: the password reaches Caddy through a pipe and
# never appears in the list of processes
# shellcheck disable=SC2086
HASH=$(printf '%s\n' "$P1" | $CADDY hash-password --algorithm bcrypt $COSTARG) ||
  die "Caddy could not hash the password; nothing was changed"
P1='' P2=''
HASH=$(printf '%s' "$HASH" | tr -d '\r\n')
# the dollars are meant literally
# shellcheck disable=SC2016
case $HASH in
  '$2a$'??'$'*|'$2b$'??'$'*|'$2y$'??'$'*) [ ${#HASH} -eq 60 ] || die "Caddy gave something that is not a hash" ;;
  JDJ*) ;;      # older Caddy writes the same hash in base64
  *) die "Caddy gave something that is not a hash; nothing was changed" ;;
esac
case $HASH in *[!A-Za-z0-9./\$+=]*) die "Caddy gave something that is not a hash" ;; esac

umask 077
TMP=$(mktemp "$DIR/.new.XXXXXX") || die "cannot write in $DIR"
printf '%s %s\n' "$NEWUSER" "$HASH" > "$TMP"
if [ -n "$GROUP" ]; then chgrp "$GROUP" "$TMP" || die "cannot give the file to group $GROUP"; fi
chmod "$MODE" "$TMP"
mv -f -- "$TMP" "$OUT"
TMP=
printf 'Written: %s (user %s, the hash only).\n' "$OUT" "$NEWUSER" >&2
printf 'Caddy reads it when it next loads its configuration: reload or restart it.\n' >&2
