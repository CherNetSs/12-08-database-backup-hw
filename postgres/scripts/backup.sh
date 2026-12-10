#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
umask 077
out="$root/postgres/artifacts"
mkdir -p "$out"
exec 9>"$out/.backup.lock"
flock -n 9 || { echo 'PostgreSQL backup already running.' >&2; exit 1; }

stamp=$(date -u +%Y%m%dT%H%M%S.%NZ)
name="backup_demo-$stamp.dump"
scratch=$(mktemp -d "$out/.partial.XXXXXXXX")
trap 'rm -f -- "$scratch/$name.partial" "$scratch/$name" "$scratch/archive.list" "$scratch/SHA256SUMS"; rmdir -- "$scratch" 2>/dev/null || true' EXIT
trap 'printf "%s PostgreSQL backup failed (exit %s)\n" "$(date -u +%FT%TZ)" "$?" >&2' ERR

printf '%s Starting PostgreSQL backup\n' "$(date -u +%FT%TZ)" >&2
printf '%s\n' '$ pg_dump -U postgres -Fc --no-owner --no-acl backup_demo (Docker exec)' >&2
started=$(date +%s%N)
pg pg_dump -U postgres -Fc --no-owner --no-acl backup_demo > "$scratch/$name.partial"
ms_since "$started" pg_dump >&2
test -s "$scratch/$name.partial"
pg pg_restore --list < "$scratch/$name.partial" > "$scratch/archive.list"
grep -q 'TABLE DATA public accounts ' "$scratch/archive.list"
grep -q 'TABLE DATA public receipts ' "$scratch/archive.list"
mv -- "$scratch/$name.partial" "$scratch/$name"
(cd "$scratch"; sha256sum "$name" > SHA256SUMS; sha256sum -c SHA256SUMS >&2)
printf '%s bytes\n' "$(stat -c %s "$scratch/$name")" >&2
mv -T -- "$scratch" "$out/$stamp"
trap - EXIT
printf '%s Backup verified and published locally: %s\n' "$(date -u +%FT%TZ)" "$name" >&2
printf '%s\n' "$out/$stamp/$name"
