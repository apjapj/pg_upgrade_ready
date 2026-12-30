-- 13_planner_statistics.sql: planner statistics the upgrade does not carry. Before the upgrade:
-- target 17 or earlier carries none, 18 carries all but the data of CREATE STATISTICS objects,
-- 19 carries both (measured with real pg_upgrade runs). After the upgrade: relations with no
-- statistics and statistics objects with no data, each with its ANALYZE. The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(16);

SET LOCAL client_min_messages = warning;
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database() AND datname <> 'template0';

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

-- Start from a database where everything has statistics, so the rows below are the fixture's.
ANALYZE;

-- ---------------------------------------------------------------- after: clean database
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'planner statistics'),
    'clear',
    'with every relation analysed and no other connectable database the after check is clear'
);

-- ---------------------------------------------------------------- fixture
CREATE TABLE ur_stats_none (a integer, b integer);
INSERT INTO ur_stats_none SELECT i, i % 10 FROM generate_series(1, 2000) i;
CREATE TABLE ur_stats_empty (a integer);
ANALYZE ur_stats_empty;
CREATE TABLE ur_stats_part (a integer) PARTITION BY RANGE (a);
CREATE TABLE ur_stats_part_1 PARTITION OF ur_stats_part FOR VALUES FROM (0) TO (100000);
INSERT INTO ur_stats_part SELECT generate_series(1, 500);
ANALYZE ur_stats_part_1;
CREATE TABLE ur_stats_ext (a integer, b integer);
INSERT INTO ur_stats_ext SELECT i, i % 10 FROM generate_series(1, 2000) i;
ANALYZE ur_stats_ext;
-- Created after the ANALYZE: the object has a definition and no data, as after a target-18 upgrade.
CREATE STATISTICS ur_stats_ext_ab (dependencies) ON a, b FROM ur_stats_ext;

-- ---------------------------------------------------------------- after: findings
SELECT is(
    (SELECT act FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_none'),
    'ANALYZE public.ur_stats_none;',
    'a table with rows and no statistics is review with its ANALYZE'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_empty'),
    'a table analysed and known to be empty is not listed'
);
SELECT ok(
    (SELECT detail LIKE 'partitioned table public.ur_stats_part has no planner statistics%autovacuum never analyses a partitioned table%'
       FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_part'),
    'a partitioned table whose partition is analysed but itself is not is listed, and says autovacuum never analyses it'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_part_1'),
    'the analysed partition is not listed'
);
SELECT is(
    (SELECT act FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_ext_ab'),
    'ANALYZE public.ur_stats_ext;',
    'an extended statistics object with no data is review with the ANALYZE of its table'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_ext'),
    'the table of that object has column statistics, so it is not listed itself'
);
SELECT is(
    (SELECT act FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND object = 'whole cluster'),
    CASE WHEN (SELECT m FROM ur_major) >= 18 THEN 'vacuumdb --all --analyze-in-stages --missing-stats-only'
         ELSE 'vacuumdb --all --analyze-in-stages' END,
    'one row gives the vacuumdb command for the whole cluster, with --missing-stats-only from 18'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'planner statistics' AND state = 'clear'),
    'with a finding the check is not clear'
);

-- ---------------------------------------------------------------- after: a reader without rights
CREATE ROLE ur_stats_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_after(integer), upgrade_ready_collation_versions(),
      upgrade_ready_md5_roles(), upgrade_ready_unicode_objects(), upgrade_ready_missing_statistics() TO ur_stats_reader;
SET LOCAL ROLE ur_stats_reader;
CREATE TEMP TABLE ur_stats_as_reader AS
SELECT object, state, detail FROM upgrade_ready_after() WHERE check_name = 'planner statistics';
RESET ROLE;
SELECT is(
    (SELECT state FROM ur_stats_as_reader WHERE object = 'unreadable tables'),
    'not established',
    'tables the reader cannot SELECT are counted as not established, not as clear'
);
SELECT is(
    (SELECT state FROM ur_stats_as_reader WHERE object = 'extended statistics data'),
    'not established',
    'extended statistics data, readable only by a superuser, is not established for the reader'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM ur_stats_as_reader WHERE state = 'clear')
    AND NOT EXISTS (SELECT 1 FROM ur_stats_as_reader WHERE object = 'public.ur_stats_none'),
    'the reader gets no clear row and no name of a table it cannot read'
);

-- ---------------------------------------------------------------- before: by target
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) > 16 THEN true ELSE
        (SELECT state = 'review' AND object = 'all tables' AND act LIKE '%vacuumdb --all --analyze-in-stages%'
           FROM upgrade_ready(17) WHERE check_name = 'planner statistics')
    END,
    'to 17 or earlier: one review row, nothing is carried, with the vacuumdb step'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) > 17 THEN true ELSE
        (SELECT state = 'review' AND act = 'ANALYZE public.ur_stats_ext;'
           FROM upgrade_ready(18) WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_ext_ab')
    END,
    'to 18: each extended statistics object is review, because its data is not carried'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) > 17 THEN true ELSE
        (SELECT statement = 'ANALYZE public.ur_stats_ext;' AND run_when = 'after the upgrade, on the new cluster'
                AND lock_level LIKE 'SHARE UPDATE EXCLUSIVE%'
           FROM upgrade_ready_command(18) WHERE check_name = 'planner statistics' AND object = 'public.ur_stats_ext_ab')
    END,
    'to 18: the command report prints the ANALYZE to run after the upgrade, with its lock'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) > 18 THEN true ELSE
        (SELECT state = 'clear' AND detail LIKE '%carries table, column and extended statistics%'
           FROM upgrade_ready(19) WHERE check_name = 'planner statistics')
    END,
    'to 19: clear, everything is carried'
);

SELECT * FROM finish();
ROLLBACK;
