#!/usr/bin/env bash
# bench-overhead.sh: what one call to the report, the text report and the command function costs on
# a stated catalog.
#
# The fixture is built in one uniquely named scratch database, which is dropped by name on exit (never
# by pattern, never a prune): a schema of 300 tables, each with an integer key, a text column, an
# index on the text column and an inheritance child, plus one regprocedure column and one invalid
# index. The report reads catalogs only, so table rows do not matter and none are inserted.
#
# The target is the next major after this server, up to 19. On a 19 server no later target exists,
# so the run times the not-established path and says so.
#
# The self-check runs before any timing: with a valid target, the regprocedure column must be a
# blocking row and the invalid index a review row; upgrade_ready_text() must return at least one line
# per row; upgrade_ready_command() must return one row per blocking or review finding. If any is
# false, the script raises and exits non-zero instead of printing a median for a broken fixture.
#
# Measurement: server-side clock_timestamp() around each call, a fixed number of samples; the table
# prints samples, median, minimum and maximum in milliseconds.
#
# Usage:
#   ./scripts/bench-overhead.sh
#   ./scripts/bench-overhead.sh --repeat=10
#
# Needs a role that can CREATE DATABASE and CREATE EXTENSION pg_upgrade_ready (the extension needs a
# superuser to install).
set -euo pipefail
cd "$(dirname "$0")/.."

PSQL=${PSQL:-psql}
repeat=30
while [ "$#" -gt 0 ]; do
    case "$1" in
        --repeat=*) repeat="${1#*=}" ;;
        -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
    shift
done
case "$repeat" in
    ''|*[!0-9]*|0) printf 'repeat must be a positive integer\n' >&2; exit 2 ;;
esac

db="upgrade_ready_bench_$$"
sql=$(mktemp)
cleanup() {
    dropdb --if-exists "$db" >/dev/null 2>&1 || true
    rm -f "$sql" "$sql.run"
}
trap cleanup EXIT

createdb "$db"
cat > "$sql" <<'SQL'
\set ON_ERROR_STOP on
CREATE EXTENSION pg_upgrade_ready;
CREATE SCHEMA ur_bench;
DO $fn$
BEGIN
    FOR i IN 1..300 LOOP
        EXECUTE format('CREATE TABLE ur_bench.t%s (id int PRIMARY KEY, label text)', i);
        EXECUTE format('CREATE INDEX t%s_label ON ur_bench.t%s (label)', i, i);
        EXECUTE format('CREATE TABLE ur_bench.t%s_child () INHERITS (ur_bench.t%s)', i, i);
    END LOOP;
END
$fn$;
CREATE TABLE ur_bench.reg_probe (r regprocedure);
CREATE TABLE ur_bench.idx_probe (id int);
CREATE INDEX idx_probe_i ON ur_bench.idx_probe (id);
UPDATE pg_catalog.pg_index SET indisvalid = false WHERE indexrelid = 'ur_bench.idx_probe_i'::regclass;

CREATE TEMP TABLE ur_bench_target AS
SELECT least(current_setting('server_version_num')::int / 10000 + 1, 19) AS t,
       current_setting('server_version_num')::int / 10000 < 19 AS valid;

DO $fn$
DECLARE
    tgt int := (SELECT t FROM ur_bench_target);
    valid boolean := (SELECT valid FROM ur_bench_target);
    n_rows int; n_text int; n_cmd int; n_find int;
BEGIN
    IF valid THEN
        IF NOT EXISTS (SELECT 1 FROM upgrade_ready(tgt)
                        WHERE check_name = 'unsupported reg* columns' AND state = 'blocking'
                          AND object = 'ur_bench.reg_probe.r') THEN
            RAISE EXCEPTION 'self-check failed: the regprocedure column is not blocking';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM upgrade_ready(tgt)
                        WHERE check_name = 'invalid indexes' AND state = 'review'
                          AND object = 'ur_bench.idx_probe_i') THEN
            RAISE EXCEPTION 'self-check failed: the invalid index is not a review row';
        END IF;
    END IF;
    SELECT count(*) INTO n_rows FROM upgrade_ready(tgt);
    SELECT count(*) INTO n_text FROM upgrade_ready_text(tgt);
    SELECT count(*) INTO n_cmd FROM upgrade_ready_command(tgt);
    SELECT count(*) INTO n_find FROM upgrade_ready(tgt) WHERE state IN ('blocking', 'review');
    IF n_text < n_rows THEN
        RAISE EXCEPTION 'self-check failed: % report rows but % text lines', n_rows, n_text;
    END IF;
    IF n_cmd <> n_find THEN
        RAISE EXCEPTION 'self-check failed: % findings but % command rows', n_find, n_cmd;
    END IF;
END
$fn$;

CREATE TEMP TABLE ur_bench_timings (func text, ms numeric);
DO $fn$
DECLARE
    tgt int := (SELECT t FROM ur_bench_target);
    t0 timestamptz;
BEGIN
    FOR i IN 1..@REPEAT@ LOOP
        t0 := clock_timestamp();
        PERFORM count(*) FROM upgrade_ready(tgt);
        INSERT INTO ur_bench_timings VALUES ('upgrade_ready', extract(epoch FROM clock_timestamp() - t0) * 1000);
        t0 := clock_timestamp();
        PERFORM count(*) FROM upgrade_ready_text(tgt);
        INSERT INTO ur_bench_timings VALUES ('upgrade_ready_text', extract(epoch FROM clock_timestamp() - t0) * 1000);
        t0 := clock_timestamp();
        PERFORM count(*) FROM upgrade_ready_command(tgt);
        INSERT INTO ur_bench_timings VALUES ('upgrade_ready_command', extract(epoch FROM clock_timestamp() - t0) * 1000);
    END LOOP;
END
$fn$;

\echo 'fixture: 300 tables with an index and an inheritance child each, one reg* column, one invalid index; server-side milliseconds'
SELECT current_setting('server_version') AS server_version,
       t AS target_major,
       CASE WHEN valid THEN 'checks ran' ELSE 'no later target on this server: not-established path' END AS path,
       (SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'ur_bench') AS fixture_relations,
       @REPEAT@ AS repeat
  FROM ur_bench_target;
SELECT func, count(*) AS samples,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY ms)::numeric, 2) AS median_ms,
       round(min(ms)::numeric, 2) AS min_ms,
       round(max(ms)::numeric, 2) AS max_ms
  FROM ur_bench_timings
 GROUP BY func
 ORDER BY func;
SQL
sed "s/@REPEAT@/$repeat/g" "$sql" > "$sql.run"
"$PSQL" -X -v ON_ERROR_STOP=1 -d "$db" -f "$sql.run"
