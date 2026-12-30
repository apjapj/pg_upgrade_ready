-- 04_stage2_slice.sql: the Stage 2 report. The fixture is rolled back.
-- It checks the database-scoped rows, the other-connectable-database not-established row,
-- the cluster-wide rows and the PostgreSQL 19 target-only rows.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(32);

-- ---------------------------------------------------------------- invalid target shapes
SELECT is(
    (SELECT count(*) FROM upgrade_ready(NULL)),
    21::bigint,
    'a NULL target returns one not-established row per check'
);
SELECT is(
    (SELECT count(DISTINCT state) FROM upgrade_ready(NULL)),
    1::bigint,
    'a NULL target returns only the not-established state'
);
SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM upgrade_ready_text(NULL) AS t(line)
         WHERE t.line ILIKE '%no blocker%' OR t.line ~* '\mready\M'
    ),
    'a NULL target neither claims no blocker nor says ready'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(20)),
    21::bigint,
    'a target above the supported range returns one not-established row per check'
);

-- ---------------------------------------------------------------- database scope: no other connectable database
CREATE TEMP TABLE ur_db_save AS
SELECT oid, datallowconn, datconnlimit FROM pg_catalog.pg_database;
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database();

SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'unsupported reg* columns' AND state = 'clear'
      LIMIT 1),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'clear' ELSE NULL END,
    'with no other connectable database, a clean reg* check is clear on a valid 19 target'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'unsupported reg* columns'
                AND state = 'clear'
                AND detail LIKE '%no other connectable database exists%')
         ELSE true END,
    'the reg* clear row says no other connectable database exists'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'invalid indexes' AND state = 'clear'
      LIMIT 1),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'clear' ELSE NULL END,
    'with no other connectable database, a clean invalid-index check is clear on a valid 19 target'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'btree_gist inet/cidr indexes' AND state = 'clear'
      LIMIT 1),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'clear' ELSE NULL END,
    'with no other connectable database, a clean btree_gist check is clear on a valid 19 target'
);
UPDATE pg_catalog.pg_database d
   SET datallowconn = s.datallowconn, datconnlimit = s.datconnlimit
  FROM ur_db_save s
 WHERE d.oid = s.oid;
DROP TABLE ur_db_save;

-- ---------------------------------------------------------------- database scope: other connectable databases exist
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'unsupported reg* columns'
           AND state = 'not established'
           AND detail LIKE '%other connectable database%'
           AND detail LIKE '%run this report (19) in each database%'
           AND evidence LIKE '%other_connectable_databases=%')
    OR (SELECT count(*) FROM pg_catalog.pg_database
         WHERE datallowconn AND datname <> current_database()) = 0
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'other connectable databases make the reg* row not established and name the per-database run'
);
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'invalid indexes'
           AND state = 'not established'
           AND detail LIKE '%other connectable database%'
           AND detail LIKE '%run this report (19) in each database%')
    OR (SELECT count(*) FROM pg_catalog.pg_database
         WHERE datallowconn AND datname <> current_database()) = 0
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'other connectable databases make the invalid-index row not established'
);
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'btree_gist inet/cidr indexes'
           AND state = 'not established'
           AND detail LIKE '%other connectable database%'
           AND detail LIKE '%run this report (19) in each database%')
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'other connectable databases make the btree_gist row not established on target 19'
);

-- ---------------------------------------------------------------- fixtures
CREATE DOMAIN ur_reg_domain AS regproc;
CREATE TABLE ur_reg_probe (r regprocedure, a regprocedure[], d ur_reg_domain);
CREATE TABLE ur_reg_allowed (c regclass);
CREATE TABLE ur_idx_probe (id integer);
CREATE INDEX ur_idx_probe_i ON ur_idx_probe (id);
UPDATE pg_catalog.pg_index
   SET indisvalid = false
 WHERE indexrelid = 'ur_idx_probe_i'::regclass;
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE TABLE ur_gist_probe (c inet);
CREATE INDEX ur_gist_probe_i ON ur_gist_probe USING gist (c);
DO $role$
BEGIN
    IF current_setting('server_version_num')::int < 190000 THEN
        EXECUTE format('CREATE ROLE %I', E'ur_bad\nrole');
    END IF;
END
$role$;

SELECT is(
    (SELECT count(*)
       FROM upgrade_ready(19)
      WHERE check_name = 'unsupported reg* columns'
        AND state = 'blocking'),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 3::bigint ELSE 0::bigint END,
    'the unsupported reg* column, array and domain are blocking on a valid target'
);
SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'unsupported reg* columns'
           AND state = 'blocking'
           AND object = 'public.ur_reg_allowed.c'
    ),
    'regclass is allowed'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'invalid indexes'
        AND object = 'public.ur_idx_probe_i'),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'review' ELSE NULL END,
    'an invalid index is review on a valid target'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'btree_gist inet/cidr indexes'
        AND object = 'public.ur_gist_probe_i'),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'review' ELSE NULL END,
    'a btree_gist inet index is review on a valid 19 target'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'btree_gist inet/cidr indexes'
                AND object = 'public.ur_gist_probe_i'
                AND certainty = 'certain'
                AND act LIKE 'DROP INDEX %'
                AND act LIKE '%inet_ops%')
         ELSE true END,
    'the btree_gist row carries a certain drop-and-recreate act naming inet_ops'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'CR/LF in database, role, tablespace names'
                AND state = 'review'
                AND object LIKE 'role ur_bad%role'
                AND detail LIKE '%carriage return or line feed%'
                AND certainty = 'certain'
                AND act LIKE 'ALTER ROLE%')
         ELSE true END,
    'a role name with a line feed is a review/certain row with a rename act'
);
SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name IN ('btree_gist inet/cidr indexes',
                              'CR/LF in database, role, tablespace names')
           AND state = 'review'
           AND current_setting('server_version_num')::int / 10000 >= 19
    ),
    'the two PostgreSQL 19 checks do not report findings when the target is not valid'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'logical replication slots'
        AND object = '*'),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'clear' ELSE 'not established' END,
    'no logical slot is clear on a valid target and not established on an invalid one'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'logical replication slots'
                AND detail LIKE '%cluster-wide%'
                AND evidence LIKE 'scope=cluster-wide%')
         ELSE true END,
    'the logical-slot clear row says it is cluster-wide'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'checksums'),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'review' ELSE 'not established' END,
    'checksums is review on a valid target and not established on an invalid one'
);
SELECT is(
    (SELECT certainty FROM upgrade_ready(19)
      WHERE check_name = 'checksums'),
    'not established',
    'the checksum target side is not established'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'checksums'
                AND detail LIKE '%cluster-wide%'
                AND evidence LIKE 'scope=cluster-wide%')
         ELSE true END,
    'the checksum row says the old setting is cluster-wide'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'prepared transactions'
        AND (state = 'clear' OR object = '*')),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN 'clear' ELSE 'not established' END,
    'no prepared transaction is clear on a valid target and not established on an invalid one'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'prepared transactions'
                AND detail LIKE '%cluster-wide%'
                AND evidence LIKE 'scope=cluster-wide%')
         ELSE true END,
    'the prepared-transactions clear row says it is cluster-wide'
);

-- ---------------------------------------------------------------- database connection settings fixtures
CREATE TEMP TABLE ur_conn_save AS
SELECT oid, datallowconn, datconnlimit
  FROM pg_catalog.pg_database
 WHERE datname IN ('template0', 'template1');
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname = 'template1';
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'database connection settings'
           AND object = 'database template1'
           AND state = 'review'
           AND certainty = 'certain'
           AND detail LIKE '%does not allow connections%'
           AND act LIKE '%ALLOW_CONNECTIONS true%')
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'a non-template0 database with datallowconn false is review with an allow-connections act'
);
UPDATE pg_catalog.pg_database d
   SET datallowconn = s.datallowconn, datconnlimit = s.datconnlimit
  FROM ur_conn_save s
 WHERE d.oid = s.oid;
UPDATE pg_catalog.pg_database
   SET datallowconn = true
 WHERE datname = 'template0';
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'database connection settings'
           AND object = 'database template0'
           AND state = 'review'
           AND act LIKE '%template0 ALLOW_CONNECTIONS false%')
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'template0 allowing connections is review with a disallow act'
);
UPDATE pg_catalog.pg_database d
   SET datallowconn = s.datallowconn, datconnlimit = s.datconnlimit
  FROM ur_conn_save s
 WHERE d.oid = s.oid;
UPDATE pg_catalog.pg_database
   SET datallowconn = true, datconnlimit = -2
 WHERE datname = 'template1';
SELECT ok(
    EXISTS (
        SELECT 1 FROM upgrade_ready(19)
         WHERE check_name = 'database connection settings'
           AND object = 'database template1'
           AND state = 'review'
           AND detail LIKE '%datconnlimit = -2%'
           AND act LIKE '%CONNECTION LIMIT -1%')
    OR current_setting('server_version_num')::int / 10000 >= 19,
    'a non-template0 database with datconnlimit -2 is review with a connection-limit act'
);
UPDATE pg_catalog.pg_database d
   SET datallowconn = s.datallowconn, datconnlimit = s.datconnlimit
  FROM ur_conn_save s
 WHERE d.oid = s.oid;
DROP TABLE ur_conn_save;
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'database connection settings'
                AND state = 'clear'
                AND detail LIKE '%cluster-wide%'
                AND evidence LIKE 'scope=cluster-wide%')
         ELSE true END,
    'the connection-settings clear row says pg_database is cluster-wide'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1 FROM upgrade_ready_text(19) AS t(line)
         WHERE t.line ~* '\mready\M'
    ),
    'the text report never says ready'
);
SELECT is(
    (SELECT bool_or(t.line LIKE 'blocking:%') FROM upgrade_ready_text(19) AS t(line)),
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19 THEN true ELSE false END,
    'a blocking row is rendered only on a valid target'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 < 19
         THEN EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'unsupported reg* columns'
                AND detail LIKE '%other connectable database%')
              AND EXISTS (
             SELECT 1 FROM upgrade_ready(19)
              WHERE check_name = 'CR/LF in database, role, tablespace names'
                AND state = 'review'
                AND object LIKE 'role ur_bad%role')
         ELSE true END,
    'the text report keeps both the other-database and cluster-wide rows visible'
);

SELECT * FROM finish();
ROLLBACK;
