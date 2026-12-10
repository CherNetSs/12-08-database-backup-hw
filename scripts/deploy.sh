#!/usr/bin/env bash
set -euo pipefail
source "$(dirname -- "$0")/common.sh"
case "${1:-}:${2:-}" in
    postgres:postgres|mysql:source|mysql:restore|mysql:pitr) ;;
    *) echo 'Usage: deploy.sh postgres postgres|mysql source|mysql restore|mysql pitr [stop]' >&2; exit 2 ;;
esac
project=$1 service=$2
if [[ ${3:-} == stop ]]; then
    compose "$project" stop -t 25 "$service"
    exit
fi
umask 077
mkdir -p "$root/$project/.secrets" "$root/$project/artifacts"
secret="$root/$project/.secrets/db_password"
if [[ ! -s $secret ]]; then
    (set -o noclobber; openssl rand -hex 24 > "$secret")
fi
compose "$project" config --quiet
compose "$project" up -d --pull missing "$service"
for _ in {1..60}; do
    if [[ $project == postgres ]]; then
        if [[ $(pg psql -X -At -U postgres -d backup_demo -c "SELECT current_setting('listen_addresses') <> ''" 2>/dev/null) == t ]]; then
            exit
        fi
    elif [[ $(mysql_cmd "$service" mysql --protocol=socket -uroot -NBe 'SELECT @@skip_networking' 2>/dev/null) == 0 ]]; then
        exit
    fi
    sleep 1
done
printf 'MySQL/PostgreSQL readiness timeout on %s\n' "$service" >&2
exit 1
