#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
archive=$(realpath -- "${1:?Provide the verified archive path}")
[[ $archive == "$root/postgres/artifacts/"*/backup_demo-*.dump ]]
(cd -- "$(dirname -- "$archive")"; sha256sum -c SHA256SUMS)

printf '%s\n' '$ createdb -U postgres -T template0 backup_demo_restore' \
    '$ pg_restore -U postgres --exit-on-error --single-transaction --no-owner --no-acl -d backup_demo_restore'
pg createdb -U postgres -T template0 backup_demo_restore
started=$(date +%s%N)
pg pg_restore -U postgres --exit-on-error --single-transaction --no-owner --no-acl \
    --dbname=backup_demo_restore < "$archive"
ms_since "$started" pg_restore
