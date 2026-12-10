#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
umask 077
out="$root/mysql/artifacts"
mkdir -p "$out"
work=$(mktemp -d "$out/.run.XXXXXXXX")
trap 'rm -f -- "$work/full_backup.sql.partial"; rmdir -- "$work" 2>/dev/null || true' EXIT

printf '%s\n' '$ mysqldump --single-transaction --source-data=2 --set-gtid-purged=OFF --no-tablespaces backup_demo > full_backup.sql' >&2
started=$(date +%s%N)
mysql_cmd source mysqldump --protocol=socket -uroot --single-transaction --source-data=2 \
    --set-gtid-purged=OFF --no-tablespaces backup_demo > "$work/full_backup.sql.partial"
ms_since "$started" mysqldump >&2
test -s "$work/full_backup.sql.partial"
grep -E "^-- CHANGE (REPLICATION SOURCE|MASTER) TO .*(SOURCE|MASTER)_LOG_POS=[0-9]+;" \
    "$work/full_backup.sql.partial" >&2
mv -- "$work/full_backup.sql.partial" "$work/full_backup.sql"
(cd "$work"; sha256sum full_backup.sql > full.sha256; sha256sum -c full.sha256 >&2)
printf '%s bytes\n' "$(stat -c %s "$work/full_backup.sql")" >&2
name=$(date -u +%Y%m%dT%H%M%S.%NZ)
mv -T -- "$work" "$out/$name"
trap - EXIT
printf '%s\n' "$out/$name"
