#!/usr/bin/env bash
# ci/repo-hooks.sh: pg_upgrade_ready's repository-owned CI steps, called by ci/job.sh,
# ci/in-container.sh and the workflow. The template never writes this file.
set -uo pipefail
phase=${1:?usage: repo-hooks.sh setup|checks}
mode=${PGREG_MODE:-runner}
cc=${PGREG_CONTAINER:-}
case "$phase" in
setup)
    # The container jobs start a private cluster with `initdb --no-locale`, whose databases are
    # SQL_ASCII. The Unicode-sensitive-object check (and pg_upgrade's) applies only to UTF8
    # databases, so its tests and recorded defects need one. In that throwaway cluster only,
    # recreate the empty template1 and postgres databases as UTF8 with the C locale before the
    # extension is installed (the defect runner creates its scratch databases from template1).
    # Host-mode and runner servers are already UTF8 and are never touched.
    if [ "$mode" = container ]; then
        enc=$(psql -X -tA -d postgres -c "SHOW server_encoding") || exit 1
        if [ "$enc" != UTF8 ]; then
            psql -X -q -v ON_ERROR_STOP=1 -d postgres \
                -c "UPDATE pg_catalog.pg_database SET datistemplate = false WHERE datname = 'template1'" \
                -c "DROP DATABASE template1" \
                -c "CREATE DATABASE template1 TEMPLATE template0 ENCODING 'UTF8' LC_COLLATE 'C' LC_CTYPE 'C' IS_TEMPLATE true" || exit 1
            psql -X -q -v ON_ERROR_STOP=1 -d template1 \
                -c "DROP DATABASE postgres" \
                -c "CREATE DATABASE postgres TEMPLATE template1" || exit 1
            psql -X -q -v ON_ERROR_STOP=1 -d postgres -c "CREATE EXTENSION IF NOT EXISTS pg_stat_statements" >/dev/null 2>&1 || true
            echo "repo-hooks: recreated the container's template1 and postgres databases as UTF8 (was $enc)"
        fi
    fi
    # The test-only stand-ins for pg_migration_guard and pg_index_waste (test/fixtures) exercise the
    # optional family link. They go only into throwaway servers (host-mode containers and the
    # container jobs), never into a shared runner's extension directory, where they could shadow the
    # real extensions; there test/10_family_md5.sql finds no stand-in and skips those assertions.
    # A real sibling already present is never overwritten.
    case "$mode" in
    host)
        sharedir=$(docker exec "$cc" pg_config --sharedir)
        for f in test/fixtures/*.control test/fixtures/*.sql; do
            [ -f "$f" ] || continue
            docker cp "$f" "$cc:$sharedir/extension/$(basename "$f")" >/dev/null || exit 1
        done
        ;;
    container)
        sharedir=$(pg_config --sharedir)
        for f in test/fixtures/*.control test/fixtures/*.sql; do
            [ -f "$f" ] || continue
            dest="$sharedir/extension/$(basename "$f")"
            [ -e "$dest" ] && continue
            install -m 0644 "$f" "$dest" || exit 1
        done
        ;;
    esac
    ;;
checks)
    if [ "$mode" = host ]; then
        docker exec "$cc" mkdir -p /tmp/pg_upgrade_ready-stage >/dev/null
        docker cp scripts "$cc:/tmp/pg_upgrade_ready-stage/scripts" >/dev/null
        for s in check-upgrade check-uninstall bench-overhead; do
            docker exec -u postgres -e PGUSER=postgres -e PGDATABASE=postgres "$cc" sh -c "cd /tmp/pg_upgrade_ready-stage && ./scripts/$s.sh $( [ "$s" = bench-overhead ] && echo --repeat=5 )" || exit 1
        done
    else
        ./scripts/check-upgrade.sh || exit 1
        ./scripts/check-uninstall.sh || exit 1
        ./scripts/bench-overhead.sh --repeat=5 || exit 1
    fi
    ;;
*) echo "repo-hooks: unknown phase $phase" >&2; exit 2 ;;
esac
