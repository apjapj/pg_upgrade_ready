#!/usr/bin/env bash
# check-upgrade.sh: prove the upgrade path of pg_upgrade_ready.
#
# Every released version has an update script to the default version. For each source version
# that pg_extension_update_paths() offers, this script proves that CREATE EXTENSION VERSION
# '<source>' plus ALTER EXTENSION UPDATE leaves the same extension version and the same member-object
# fingerprint (members, routine definitions, ACLs and comments) as a fresh CREATE EXTENSION. It
# also proves that CREATE EXTENSION VERSION '<default>' plus ALTER EXTENSION UPDATE is a no-op.
#
# It uses uniquely named scratch databases and removes exactly those, by name, on exit. It never
# drops a database by pattern and never prunes. Needs a role that can CREATE DATABASE.
#
# Usage: ./scripts/check-upgrade.sh
#        PSQL=/path/to/psql ./scripts/check-upgrade.sh
set -euo pipefail
cd "$(dirname "$0")/.."

EXT=pg_upgrade_ready
PSQL=${PSQL:-psql}
PSQL_BASE=("$PSQL" -X -q -v ON_ERROR_STOP=1 -At)
fresh="upgrade_ready_upgrade_fresh_$$"
updates=()
work=$(mktemp -d)
cleanup() {
    dropdb --if-exists "$fresh" >/dev/null 2>&1 || true
    for d in "${updates[@]}"; do dropdb --if-exists "$d" >/dev/null 2>&1 || true; done
    rm -rf "$work"
}
trap cleanup EXIT

default=$("${PSQL_BASE[@]}" -d postgres -c \
    "SELECT default_version FROM pg_available_extensions WHERE name = '$EXT'")
[ -n "$default" ] || { echo "check-upgrade: $EXT is not installed on this server" >&2; exit 2; }

sources=$("${PSQL_BASE[@]}" -d postgres -c \
    "SELECT source FROM pg_extension_update_paths('$EXT') WHERE target = '$default' AND source <> target AND path IS NOT NULL ORDER BY source")
echo "available $EXT $default; update paths to it from: ${sources:-none}"
# 0.1.0 is the first public release; every later default version must be reachable from it.
if [ "$default" != "0.1.0" ] && ! printf '%s\n' $sources | grep -qx '0.1.0'; then
    echo "check-upgrade: no update path from the released 0.1.0 to $default" >&2
    exit 1
fi

fingerprint_sql='
WITH ext AS (SELECT oid FROM pg_extension WHERE extname = $$pg_upgrade_ready$$),
mem AS (
  SELECT classid, objid FROM pg_depend, ext
   WHERE refclassid = '"'"'pg_extension'"'"'::regclass
     AND refobjid = ext.oid AND deptype = '"'"'e'"'"'
), lines AS (
  SELECT '"'"'member '"'"' || pg_describe_object(classid, objid, 0) AS line FROM mem
  UNION ALL
  SELECT '"'"'routine '"'"' || p.oid::regprocedure || E'"'"'\n'"'"' || pg_get_functiondef(p.oid)
         || E'"'"'\nacl='"'"' || coalesce(p.proacl::text, '"'"'default'"'"')
         || E'"'"'\ncomment='"'"' || coalesce(obj_description(p.oid, '"'"'pg_proc'"'"'), '"'"''"'"')
    FROM mem m
    JOIN pg_proc p ON m.classid = '"'"'pg_proc'"'"'::regclass AND m.objid = p.oid
)
SELECT string_agg(line, E'"'"'\n'"'"' ORDER BY line) FROM lines;'

fingerprint() {
    "${PSQL_BASE[@]}" -d "$1" -c "$fingerprint_sql"
}

createdb "$fresh"
"${PSQL_BASE[@]}" -d "$fresh" -c "CREATE EXTENSION $EXT"
fresh_version=$("${PSQL_BASE[@]}" -d "$fresh" -c \
    "SELECT extversion FROM pg_extension WHERE extname = '$EXT'")
[ "$fresh_version" = "$default" ] || { echo "check-upgrade: fresh version $fresh_version != $default" >&2; exit 1; }
fingerprint "$fresh" > "$work/fresh.fingerprint"

n=0
for source in "$default" $sources; do
    n=$((n + 1))
    db="upgrade_ready_upgrade_update_$$_$n"
    updates+=("$db")
    createdb "$db"
    "${PSQL_BASE[@]}" -d "$db" -c "CREATE EXTENSION $EXT VERSION '$source'" \
        -c "ALTER EXTENSION $EXT UPDATE"
    got=$("${PSQL_BASE[@]}" -d "$db" -c \
        "SELECT extversion FROM pg_extension WHERE extname = '$EXT'")
    [ "$got" = "$default" ] || { echo "check-upgrade: $source updated to $got, not $default" >&2; exit 1; }
    fingerprint "$db" > "$work/update-$n.fingerprint"
    if diff -u --label "fresh $default" --label "$source + ALTER EXTENSION UPDATE" \
            "$work/fresh.fingerprint" "$work/update-$n.fingerprint"; then
        echo "ok    fresh $default and $source + ALTER EXTENSION UPDATE have identical members"
    else
        echo "FAIL  $source + ALTER EXTENSION UPDATE differs from a fresh $default" >&2
        exit 1
    fi
done
