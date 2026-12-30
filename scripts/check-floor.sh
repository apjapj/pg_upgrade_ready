#!/usr/bin/env bash
# check-floor.sh: the release SQL must refuse PostgreSQL 13 and older with the documented floor.
set -euo pipefail
cd "$(dirname "$0")/.."
default=$(sed -n "s/^default_version = '\(.*\)'$/\1/p" pg_upgrade_ready.control)
sql=pg_upgrade_ready--$default.sql
fail=0
if grep -q "current_setting('server_version_num')::int < 140000" "$sql" \
   && grep -q "needs PostgreSQL 14 or later" "$sql"; then
    echo "floor check passed: PostgreSQL 14 floor guard present"
else
    echo "floor check failed: no PostgreSQL 14 floor guard in $sql" >&2
    fail=1
fi
exit "$fail"
