#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
umask 077
mysql_table() { local node=$1; shift; mysql_cmd "$node" mysql --protocol=socket -uroot -vvv --table "$@"; }
mysql_value() { local node=$1; shift; mysql_cmd "$node" mysql --protocol=socket -uroot -NBr "$@"; }
rows='SELECT id, label, balance FROM accounts ORDER BY id;'
snapshot() { mysql_value "$1" backup_demo -e "$rows"; }
schema() { mysql_value "$1" backup_demo -e 'SHOW CREATE TABLE accounts;'; }
resources() {
    docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.CPUPerc}}' "netology-12-08-mysql-$1"
    compose mysql exec -T "$1" du -sk /var/lib/mysql
}

bash "$root/scripts/deploy.sh" mysql source
shot 08-mysql-container
printf '%s\n' '$ docker compose ps (name, state, ports)'
compose mysql ps --format 'table {{.Name}}\t{{.Status}}\t{{.Ports}}'
mysql_cmd source mysqldump --version
bash "$root/mysql/scripts/prepare-client.sh"
mysql_table source -e 'SELECT VERSION(), @@server_id, @@log_bin, @@binlog_format, @@gtid_mode, @@binlog_expire_logs_seconds;'
assert_equal "$(mysql_value source -e 'SELECT @@server_id, @@log_bin, @@binlog_format, @@gtid_mode;')" \
    $'401\t1\tROW\tON' 'source binlog settings'

shot 09-mysql-original-data
mysql_table source backup_demo -e "$rows"

shot 10-mysql-full-backup
out=$(bash "$root/mysql/scripts/full-backup.sh")
snapshot source > "$out/base.tsv"
schema source > "$out/base-schema.tsv"
cat "$out/full.sha256"

shot 11-mysql-binlog-status
mysql_table source -e 'SHOW MASTER STATUS; SHOW BINARY LOGS;'
read -r first first_pos _ < <(mysql_value source -e 'SHOW MASTER STATUS;')
grep -F "LOG_FILE='$first'" "$out/full_backup.sql" | grep -F "LOG_POS=$first_pos;" >/dev/null

shot 12-mysql-incremental-changes
mysql_table source backup_demo -e "INSERT INTO accounts VALUES (4, 'demo-delta', 400.00);"
mysql_table source -e 'FLUSH BINARY LOGS;'
mysql_table source backup_demo -e "UPDATE accounts SET balance=115.00 WHERE id=1; DELETE FROM accounts WHERE id=2; $rows"
snapshot source > "$out/good.tsv"
assert_equal "$(cut -f1 "$out/good.tsv" | paste -sd, -)" 1,3,4 'IDs after normal DML'
read -r last stop _ < <(mysql_value source -e 'SHOW MASTER STATUS;')
[[ $last != "$first" && $stop =~ ^[0-9]+$ ]]
printf 'PITR cutoff before erroneous DELETE: %s:%s\n' "$last" "$stop"
mysql_table source backup_demo -e "DELETE FROM accounts WHERE id=3; $rows"
snapshot source > "$out/latest.tsv"
assert_equal "$(cut -f1 "$out/latest.tsv" | paste -sd, -)" 1,4 'IDs after erroneous DELETE'
mysql_value source -e 'FLUSH BINARY LOGS;'
printf '%s\t%s\t%s\t%s\n' "$first" "$first_pos" "$last" "$stop" > "$out/coordinates.tsv"

shot 13-mysql-binlog-backup
bash "$root/mysql/scripts/incremental-backup.sh" "$out" "$first" "$last"
work="/artifacts/$(basename -- "$out")/binlogs"
printf '%s\n' '$ mysqlbinlog --base64-output=DECODE-ROWS --verbose (event index)'
compose mysql exec -T source /artifacts/client/mysqlbinlog --verify-binlog-checksum --base64-output=DECODE-ROWS \
    --verbose "--start-position=$first_pos" "$work/$first" "$work/$last" > "$out/events.txt"
grep -E 'Write_rows:|Update_rows:|Delete_rows:|^### (INSERT|UPDATE|DELETE)' "$out/events.txt"
for event in Write_rows Update_rows Delete_rows; do grep -q "$event:" "$out/events.txt"; done
shot mysql-source-resources
resources source
bash "$root/scripts/deploy.sh" mysql source stop

bash "$root/scripts/deploy.sh" mysql restore
shot 14-mysql-full-restore
bash "$root/mysql/scripts/restore.sh" restore "$out" full
mysql_table restore backup_demo -e "$rows"
snapshot restore > "$out/restored-base.tsv"
schema restore > "$out/restored-schema.tsv"
diff -u "$out/base.tsv" "$out/restored-base.tsv"
diff -u "$out/base-schema.tsv" "$out/restored-schema.tsv"
printf 'Full restore: exact rows and table DDL match the base backup.\n'

shot 15-mysql-incremental-restore
bash "$root/mysql/scripts/restore.sh" restore "$out" binlogs
mysql_table restore backup_demo -e "$rows"

shot 16-mysql-validation
snapshot restore > "$out/restored-latest.tsv"
diff -u "$out/latest.tsv" "$out/restored-latest.tsv"
assert_equal "$(mysql_value restore backup_demo -e 'SELECT balance FROM accounts WHERE id=1;')" 115.00 'UPDATE replay'
assert_equal "$(mysql_value restore backup_demo -e 'SELECT COUNT(*) FROM accounts WHERE id=2;')" 0 'DELETE replay'
assert_equal "$(mysql_value restore backup_demo -e 'SELECT COUNT(*) FROM accounts WHERE id=4;')" 1 'INSERT replay'
printf 'End-of-log table equals source: INSERT id 4, UPDATE id 1, DELETE id 2 and later DELETE id 3.\n'
mysql_table restore backup_demo -e "$rows"
shot mysql-restore-resources
resources restore
bash "$root/scripts/deploy.sh" mysql restore stop

bash "$root/scripts/deploy.sh" mysql pitr
shot 17-mysql-pitr
bash "$root/mysql/scripts/restore.sh" pitr "$out" full
bash "$root/mysql/scripts/restore.sh" pitr "$out" binlogs "$stop"
mysql_table pitr backup_demo -e "$rows"
snapshot pitr > "$out/restored-good.tsv"
diff -u "$out/good.tsv" "$out/restored-good.tsv"
printf 'PITR equals the pre-error source: id 3 survived, id 4 and the updated balance remain.\n'
shot mysql-pitr-resources
resources pitr
du -sk "$root/mysql/artifacts" | awk '{print $1 " KiB in MySQL artifacts"}'
bash "$root/scripts/deploy.sh" mysql pitr stop
printf '\nLab mysql: all checks passed.\n'
