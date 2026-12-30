#!/usr/bin/env bash
# check-uninstall.sh: prove that DROP EXTENSION and the script pair leave no extension objects.
#
# It creates one uniquely named scratch database, installs the extension, records its schema and
# member count, drops it, then checks that the extension, every upgrade_ready_* function and
# relation are gone. It repeats the same checks after scripts/sql/install.sql and
# scripts/sql/uninstall.sql. It removes exactly that one database by name on exit; it never drops a
# database by pattern and never prunes. Needs a role that can CREATE DATABASE.
#
# Usage: ./scripts/check-uninstall.sh
#        PSQL=/path/to/psql ./scripts/check-uninstall.sh
set -euo pipefail
cd "$(dirname "$0")/.."

EXT=pg_upgrade_ready
PSQL=${PSQL:-psql}
PSQL_BASE=("$PSQL" -X -q -v ON_ERROR_STOP=1 -At)
db="upgrade_ready_uninstall_$$"
cleanup() {
    dropdb --if-exists "$db" >/dev/null 2>&1 || true
}
trap cleanup EXIT

count() {
    "${PSQL_BASE[@]}" -d "$db" -c "$1"
}

createdb "$db"
"${PSQL_BASE[@]}" -d "$db" -c "CREATE EXTENSION $EXT"
schema=$(count "SELECT n.nspname FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='$EXT'")
version=$(count "SELECT extversion FROM pg_extension WHERE extname='$EXT'")
members=$(count "SELECT count(*) FROM pg_depend WHERE refclassid='pg_extension'::regclass AND refobjid=(SELECT oid FROM pg_extension WHERE extname='$EXT') AND deptype='e'")
[ -n "$schema" ] || { echo "check-uninstall: cannot read the extension schema" >&2; exit 2; }
[ "$members" -gt 0 ] || { echo "check-uninstall: the installed extension has no members" >&2; exit 1; }
echo "installed $EXT $version in $schema with $members extension members"

"${PSQL_BASE[@]}" -d "$db" -c "DROP EXTENSION $EXT"
check_absent() {
    local label=$1
    local ext funcs rels
    ext=$(count "SELECT count(*) FROM pg_extension WHERE extname='$EXT'")
    funcs=$(count "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
                    WHERE n.nspname='$schema' AND p.proname LIKE 'upgrade\_ready%'")
    rels=$(count "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
                   WHERE n.nspname='$schema' AND c.relname LIKE 'upgrade\_ready%'")
    [ "$ext" = 0 ] || { echo "check-uninstall: $label left an extension row" >&2; exit 1; }
    [ "$funcs" = 0 ] || { echo "check-uninstall: $label left upgrade_ready functions" >&2; exit 1; }
    [ "$rels" = 0 ] || { echo "check-uninstall: $label left upgrade_ready relations" >&2; exit 1; }
    echo "ok    $label left no extension, functions or relations"
}
check_absent "DROP EXTENSION"

"$PSQL" -X -q -v ON_ERROR_STOP=1 -d "$db" -f scripts/sql/install.sql
script_version=$(count "SELECT extversion FROM pg_extension WHERE extname='$EXT'")
default=$(sed -n "s/^default_version = '\(.*\)'$/\1/p" pg_upgrade_ready.control)
[ "$script_version" = "$default" ] || { echo "check-uninstall: install.sql created $script_version" >&2; exit 1; }
echo "install.sql created $script_version"
"$PSQL" -X -q -v ON_ERROR_STOP=1 -d "$db" -f scripts/sql/uninstall.sql
check_absent "the install/uninstall script pair"
