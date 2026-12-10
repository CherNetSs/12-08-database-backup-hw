#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
target=${1:?Provide restore or pitr}
out=$(realpath -- "${2:?Provide the full backup directory}")
stage=${3:?Provide full or binlogs}
[[ $target == restore || $target == pitr ]]
[[ $out == "$root/mysql/artifacts/"* && -f $out/full.sha256 ]]
if [[ $stage == full ]]; then
    (cd "$out"; sha256sum -c full.sha256)
    printf '%s\n' '$ mysql -e "CREATE DATABASE backup_demo;"' '$ mysql backup_demo < full_backup.sql'
    mysql_cmd "$target" mysql --protocol=socket -uroot -e 'CREATE DATABASE backup_demo;'
    started=$(date +%s%N)
    mysql_cmd "$target" mysql --protocol=socket -uroot backup_demo < "$out/full_backup.sql"
    ms_since "$started" "Full restore ($target)"
    exit
fi
[[ $stage == binlogs ]]
coordinate=$(grep -m1 -E "^-- CHANGE (REPLICATION SOURCE|MASTER) TO" "$out/full_backup.sql")
[[ $coordinate =~ LOG_FILE=\'(mysql-bin\.[0-9]{6})\'[,[:space:]] ]]
first=${BASH_REMATCH[1]}
[[ $coordinate =~ LOG_POS=([0-9]+) ]]
start=${BASH_REMATCH[1]}
stop=${4:-}
if [[ $target == pitr ]]; then [[ $stop =~ ^[0-9]+$ ]]; else [[ -z $stop ]]; fi

mapfile -t logs < "$out/binlogs/binlogs.list"
[[ ${logs[0]} == "$first" ]]
(cd "$out/binlogs"; sha256sum -c SHA256SUMS)
args=(--verify-binlog-checksum --skip-gtids "--start-position=$start")
if [[ -n $stop ]]; then args+=("--stop-position=$stop"); fi
printf '$ mysqlbinlog %s %s | mysql backup_demo\n' "${args[*]}" "${logs[*]}"
mounted="/artifacts/$(basename -- "$out")/binlogs"
for i in "${!logs[@]}"; do
    [[ ${logs[i]} =~ ^mysql-bin\.[0-9]{6}$ ]]
    logs[i]="$mounted/${logs[i]}"
done
started=$(date +%s%N)
compose mysql exec -T "$target" /artifacts/client/mysqlbinlog "${args[@]}" "${logs[@]}" |
    mysql_cmd "$target" mysql --protocol=socket -uroot backup_demo
ms_since "$started" "Binary log replay ($target)"
