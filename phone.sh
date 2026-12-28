#!/bin/bash
# Run a command on the phone. Use --root for root. Reads SSH_PASS from .env or the environment and never prints it.
set -euo pipefail
cd "$(dirname "$0")"
if [ -z "${SSH_PASS:-}" ] && [ -f .env ]; then SSH_PASS=$(sed -n 's/^\(export \)\{0,1\}SSH_PASS=//p' .env | tail -1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'\$/\1/"); fi
go() { ssh -p "${PHONE_PORT:-2222}" -o BatchMode=yes -o ConnectTimeout=8 "mobile@${PHONE_HOST:-localhost}" "$@"; }
P='export PATH=/var/jb/usr/bin:/var/jb/bin:/var/jb/usr/sbin:/var/jb/sbin:$PATH; '
if [ "${1:-}" = --root ]; then
  shift; [ -n "${SSH_PASS:-}" ] || { echo "SSH_PASS is not set" >&2; exit 1; }
  printf '%s\n' "$SSH_PASS" | go "${P}sudo -S -p '' /var/jb/bin/sh -c $(printf %q "${P}$*")"
else go "${P}$*"; fi
