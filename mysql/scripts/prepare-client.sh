#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/../../scripts/common.sh"
umask 077
client="$root/mysql/artifacts/client"
rpm=mysql-community-client-8.0.46-1.el9.x86_64.rpm
digest=2b52a005d1b31e2da5410126be214f9c826e299f4f650ff1744b11f1d2f3a7f0
url="https://yum.oracle.com/repo/OracleLinux/OL9/MySQL80/community/x86_64/getPackage/$rpm"
mkdir -p "$client"
if [[ ! -s $client/$rpm ]]; then
    curl --proto '=https' -fLsS --max-time 60 -o "$client/$rpm.partial" "$url"
    printf '%s  %s\n' "$digest" "$client/$rpm.partial" | sha256sum -c
    mv -- "$client/$rpm.partial" "$client/$rpm"
fi
(cd "$client"; printf '%s  %s\n' "$digest" "$rpm" | sha256sum -c)
compose mysql exec -T source rpm -K "/artifacts/client/$rpm" </dev/null
tmp=$(mktemp "$client/.mysqlbinlog.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
compose mysql exec -T source bash -o pipefail -ec \
    'rpm2archive - < "$1" | tar -xzOf - ./usr/bin/mysqlbinlog' bash "/artifacts/client/$rpm" </dev/null > "$tmp"
chmod 700 "$tmp"
mv -- "$tmp" "$client/mysqlbinlog"
trap - EXIT
compose mysql exec -T source /artifacts/client/mysqlbinlog --version </dev/null
