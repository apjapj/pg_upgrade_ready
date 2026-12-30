-- 14_column_options.sql: column options the new server must accept. The PostgreSQL releases of
-- 2026-11-12 (14.25, 15.20, 16.16, 17.12, 18.7, 19.0) store the internal column option pg_attver; a
-- new server from before them rejects it while pg_upgrade restores the schema. A server older than
-- those releases never writes it, so the fixture sets and clears attoptions directly in pg_attribute
-- (superuser) to give the same catalog state on every minor release. Everything is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(16);

SET LOCAL client_min_messages = warning;
CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

CREATE SCHEMA ur_opt;
CREATE TABLE ur_opt.plain (a int, b text);
CREATE TABLE ur_opt.part (a int) PARTITION BY RANGE (a);
CREATE MATERIALIZED VIEW ur_opt.mv AS SELECT 1 AS a;
CREATE VIEW ur_opt.v AS SELECT 1 AS a;
CREATE TYPE ur_opt.comp AS (a int, b text);

-- Start from no pg_attver anywhere in this database: the state of a server before 2026-11-12.
UPDATE pg_catalog.pg_attribute a
   SET attoptions = NULLIF(ARRAY(SELECT o FROM unnest(a.attoptions) o WHERE o NOT LIKE 'pg\_attver=%'), '{}')
 WHERE a.attoptions IS NOT NULL
   AND EXISTS (SELECT 1 FROM unnest(a.attoptions) o WHERE o LIKE 'pg\_attver=%')
   AND a.attrelid IN (SELECT c.oid FROM pg_catalog.pg_class c
                        JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                       WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
                         AND n.nspname NOT LIKE 'pg_toast%');

-- No other connectable database, so the database-scoped clear row can appear.
CREATE TEMP TABLE ur_db_save AS
SELECT oid, datallowconn FROM pg_catalog.pg_database;
UPDATE pg_catalog.pg_database SET datallowconn = false WHERE datname <> current_database();

SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'clear' ELSE 'not established' END,
    'with no pg_attver and no unknown column option, the check is clear'
);

-- pg_attver on the views and composite types only: pg_dump never writes those back, measured.
UPDATE pg_catalog.pg_attribute SET attoptions = '{pg_attver=12345}'
 WHERE attrelid IN ('ur_opt.v'::regclass, (SELECT typrelid FROM pg_type WHERE oid = 'ur_opt.comp'::regtype))
   AND attnum > 0;
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'clear' ELSE 'not established' END,
    'pg_attver on a view or composite type does not count: pg_upgrade does not restore it there'
);

-- pg_attver on a table, a partitioned table and a materialized view (with another option kept).
UPDATE pg_catalog.pg_attribute SET attoptions = '{n_distinct=5,pg_attver=22127224}'
 WHERE attrelid = 'ur_opt.plain'::regclass AND attname = 'a';
UPDATE pg_catalog.pg_attribute SET attoptions = '{pg_attver=22127224}'
 WHERE attrelid IN ('ur_opt.part'::regclass, 'ur_opt.mv'::regclass) AND attnum > 0;

SELECT is(
    (SELECT object FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN '3 columns in 3 relations' ELSE '*' END,
    'one summary row counts the columns and relations that carry pg_attver'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'review' ELSE 'not established' END,
    'pg_attver on a table is review: the target minor release is not visible here'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release' AND state = 'clear'),
    0::bigint,
    'no clear row while a column carries pg_attver'
);

-- The oldest target release that accepts pg_attver, per target major.
SELECT is(
    (SELECT string_agg(t || '=' || (SELECT substring(evidence FROM 'oldest_target_release=([0-9.]+)')
                                      FROM upgrade_ready(t) WHERE check_name = 'column options and target minor release'), ' ' ORDER BY t)
       FROM generate_series((SELECT m FROM ur_major) + 1, 19) t),
    (SELECT string_agg(v, ' ' ORDER BY k)
       FROM (VALUES (15, '15=15.20'), (16, '16=16.16'), (17, '17=17.12'), (18, '18=18.7'), (19, '19=19.0')) x(k, v)
      WHERE k > (SELECT m FROM ur_major)),
    'each target major names its first release of 2026-11-12: 15.20, 16.16, 17.12, 18.7, 19.0'
);
SELECT ok(
    (SELECT bool_and(detail LIKE '%unrecognized parameter "pg_attver"%' AND detail LIKE '%after pg_upgrade --check has passed%')
       FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release')
    OR (SELECT m FROM ur_major) = 19,
    'the detail names the restore error and that pg_upgrade --check does not catch it'
);
SELECT ok(
    (SELECT bool_and(detail LIKE '%ur_opt.mv%' AND detail LIKE '%ur_opt.part%' AND detail LIKE '%ur_opt.plain%')
       FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release')
    OR (SELECT m FROM ur_major) = 19,
    'the detail names example relations'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'
                 AND (detail LIKE '%22127224%' OR evidence LIKE '%22127224%')),
    'the stored version value is never printed'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'
                 AND object LIKE '%n_distinct%'),
    'n_distinct is a released column option and is not reported'
);
SELECT is(
    (SELECT cannot_fix LIKE 'no single statement fixes this%' FROM upgrade_ready_command(19)
      WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN true END,
    'the command report prints no statement for the target release: it is a package choice'
);

-- A dropped column keeps its attoptions but is not restored with them.
UPDATE pg_catalog.pg_attribute SET attoptions = NULL
 WHERE attrelid IN ('ur_opt.part'::regclass, 'ur_opt.mv'::regclass, 'ur_opt.plain'::regclass) AND attnum > 0;
ALTER TABLE ur_opt.plain DROP COLUMN b;
UPDATE pg_catalog.pg_attribute SET attoptions = '{pg_attver=1}'
 WHERE attrelid = 'ur_opt.plain'::regclass AND attisdropped;
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'clear' ELSE 'not established' END,
    'a dropped column with pg_attver does not count'
);

-- A column option no released server knows: written by another build.
UPDATE pg_catalog.pg_attribute SET attoptions = '{vendor_compress=on}'
 WHERE attrelid = 'ur_opt.plain'::regclass AND attname = 'a';
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'
        AND object = 'ur_opt.plain.a'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'review' END,
    'an unknown column option is a review row for its column'
);
SELECT ok(
    (SELECT bool_and(evidence LIKE '%option=vendor_compress%' AND act LIKE '%RESET (vendor_compress)%')
       FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release' AND object = 'ur_opt.plain.a')
    OR (SELECT m FROM ur_major) = 19,
    'the unknown-option row names the option and how to remove it'
);

-- Other connectable databases: not established, never clear.
UPDATE pg_catalog.pg_attribute SET attoptions = NULL
 WHERE attrelid = 'ur_opt.plain'::regclass AND attname = 'a';
UPDATE pg_catalog.pg_database d SET datallowconn = s.datallowconn FROM ur_db_save s WHERE d.oid = s.oid;
UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT is(
    (SELECT string_agg(state, ',' ORDER BY state) FROM upgrade_ready(19) WHERE check_name = 'column options and target minor release'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'not established' ELSE 'not established' END,
    'with another connectable database the clean check is not established, not clear'
);

-- An invalid target gives the one not-established row of every check.
SELECT is(
    (SELECT state FROM upgrade_ready(13) WHERE check_name = 'column options and target minor release'),
    'not established',
    'an invalid target is not established'
);

SELECT * FROM finish();
ROLLBACK;
