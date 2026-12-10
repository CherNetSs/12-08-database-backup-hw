#!/usr/bin/env bash
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

compose() {
    local project=$1
    shift
    (cd -- "$root/$project" && docker compose "$@")
}

pg() { compose postgres exec -T -u postgres postgres "$@"; }

mysql_cmd() {
    local server=$1
    shift
    compose mysql exec -T "$server" sh -ec \
        'MYSQL_PWD=$(cat /run/secrets/db_password); export MYSQL_PWD; exec "$@"' sh "$@"
}

ms_since() {
    local elapsed=$(( ($(date +%s%N) - $1) / 1000000 ))
    printf '%s: %s ms\n' "$2" "$elapsed"
}

shot() { printf '\n@@SHOT %s\n' "$1"; }

assert_equal() {
    if [[ $1 != "$2" ]]; then
        printf 'FAIL: %s\n' "$3" >&2
        exit 1
    fi
}
