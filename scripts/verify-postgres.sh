#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
umask 077
bash "$root/scripts/deploy.sh" postgres postgres
shot 01-postgres-container
printf '%s\n' '$ docker compose ps (name, state, ports)'
compose postgres ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'
pg psql -X -U postgres -d backup_demo -Atc 'SHOW server_version;'
pg pg_dump --version
pg pg_restore --version

work=$(mktemp -d "$root/postgres/artifacts/validation.XXXXXXXX")
snapshot() {
    pg psql -X -v ON_ERROR_STOP=1 -At -U postgres -d "$1" \
        -c 'COPY (SELECT * FROM accounts ORDER BY id) TO STDOUT WITH CSV HEADER;' \
        -c 'COPY (SELECT * FROM receipts ORDER BY id) TO STDOUT WITH CSV HEADER;'
}
schema() {
    pg pg_dump -U postgres --schema-only --no-owner --no-acl "$1" | sed -E '/^\\(un)?restrict[[:space:]]/d'
}
shot 02-postgres-original-data
printf '%s\n' '$ psql -d backup_demo -c "TABLE accounts;" -c "TABLE receipts;"'
pg psql -X -U postgres -d backup_demo -c 'TABLE accounts;' -c 'TABLE receipts;'
snapshot backup_demo > "$work/source.csv"
schema backup_demo > "$work/source-schema.sql"

shot 03-postgres-backup
archive=$(bash "$root/postgres/scripts/backup.sh")
printf 'Archive: %s\n' "$(basename -- "$archive")"
printf '$ sha256sum %s\n' "$(basename -- "$archive")"
cat "$(dirname -- "$archive")/SHA256SUMS"

shot 04-postgres-archive-list
printf '$ pg_restore --list < %s\n' "$(basename -- "$archive")"
sed -n '1,30p' "$(dirname -- "$archive")/archive.list"

shot pg-source-change
printf '%s\n' '$ psql -d backup_demo -c "UPDATE accounts SET balance=999.00 WHERE id=1;"'
pg psql -X -v ON_ERROR_STOP=1 -U postgres -d backup_demo \
    -c 'UPDATE accounts SET balance=999.00 WHERE id=1;' \
    -c 'SELECT * FROM accounts WHERE id=1;'

shot 05-postgres-restore
bash "$root/postgres/scripts/restore.sh" "$archive"

shot 06-postgres-validation
snapshot backup_demo_restore > "$work/restored.csv"
schema backup_demo_restore > "$work/restored-schema.sql"
diff -u "$work/source.csv" "$work/restored.csv"
diff -u "$work/source-schema.sql" "$work/restored-schema.sql"
printf 'Both ordered table exports and schema DDL match the pre-change baseline.\n'
pg psql -X -U postgres -d backup_demo_restore \
    -c 'SELECT (SELECT COUNT(*) FROM accounts) AS accounts_rows, (SELECT COUNT(*) FROM receipts) AS receipts_rows;' \
    -c 'SELECT id, label, balance FROM accounts WHERE id=1;'
pg psql -X -U postgres -d backup_demo -c 'SELECT id, label, balance FROM accounts WHERE id=1;'
assert_equal "$(pg psql -X -At -U postgres -d backup_demo_restore -c 'SELECT balance FROM accounts WHERE id=1;')" \
    100.00 'restored pre-change balance'
assert_equal "$(pg psql -X -At -U postgres -d backup_demo -c 'SELECT balance FROM accounts WHERE id=1;')" \
    999.00 'source post-change balance'

shot 07-postgres-automation
printf '%s\n' '$ bash postgres/scripts/backup.sh  # manual invocation of the cron command'
second=$(bash "$root/postgres/scripts/backup.sh")
[[ $second != "$archive" ]]
printf 'Second archive: %s\n' "$(basename -- "$second")"
printf 'Archive access mode: %s\n' "$(stat -c %a "$second")"
if locked=$(flock -x "$root/postgres/artifacts/.backup.lock" bash "$root/postgres/scripts/backup.sh" 2>&1); then
    echo 'Concurrent backup was unexpectedly admitted.' >&2
    exit 1
fi
assert_equal "$locked" 'PostgreSQL backup already running.' 'concurrency guard'
printf '%s\n' '$ flock -x .backup.lock bash postgres/scripts/backup.sh' "$locked"

shot pg-resources
docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}' netology-12-08-postgres
pg du -sk /var/lib/postgresql/data
du -sk "$root/postgres/artifacts" | awk '{print $1 " KiB in PostgreSQL artifacts"}'
bash "$root/scripts/deploy.sh" postgres postgres stop
printf '\nLab postgres: all checks passed.\n'
