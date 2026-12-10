#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
umask 077
out=$(realpath -- "${1:?Provide the full backup directory}")
first=${2:?Provide the initial binlog file}
last=${3:?Provide the final closed binlog file}
[[ $out == "$root/mysql/artifacts/"* && -f $out/full.sha256 ]]
[[ $first =~ ^mysql-bin\.[0-9]{6}$ && $last =~ ^mysql-bin\.[0-9]{6}$ ]]
available=$(mysql_cmd source mysql --protocol=socket -uroot -NBe 'SHOW BINARY LOGS;')
mapfile -t all < <(cut -f1 <<<"$available")
[[ ${all[-1]} > $last ]]
files=()
for file in "${all[@]}"; do
    [[ $file =~ ^mysql-bin\.[0-9]{6}$ ]]
    if [[ ! $file < $first && ! $file > $last ]]; then files+=("$file"); fi
done
[[ ${files[0]} == "$first" && ${files[-1]} == "$last" ]]
[[ ! -e $out/binlogs ]]

staging=$(mktemp -d "$out/.binlogs.XXXXXXXX")
trap 'for file in "${files[@]}" SHA256SUMS binlogs.list; do rm -f -- "$staging/$file"; done; rmdir -- "$staging" 2>/dev/null || true' EXIT
printf '$ mysqlbinlog --read-from-remote-server --raw --protocol=socket %s\n' "${files[*]}"
started=$(date +%s%N)
mysql_cmd source sh -ec '
    set -eu
    umask 077
    tmp=$(mktemp -d)
    trap '\''for file; do rm -f -- "$tmp/$file"; done; rmdir -- "$tmp"'\'' EXIT
    /artifacts/client/mysqlbinlog --protocol=socket -uroot --read-from-remote-server --raw --result-file="$tmp/" "$@"
    tar -C "$tmp" -cf - -- "$@"
' sh "${files[@]}" | tar -xf - -C "$staging" -- "${files[@]}"
ms_since "$started" 'Binlog archival'
for file in "${files[@]}"; do
    [[ -s $staging/$file ]]
    stat -c '%n %s bytes' "$staging/$file" | sed 's@.*/@@'
done
(cd "$staging"; sha256sum "${files[@]}" > SHA256SUMS; sha256sum -c SHA256SUMS)
printf '%s\n' "${files[@]}" > "$staging/binlogs.list"
mv -T -- "$staging" "$out/binlogs"
trap - EXIT
