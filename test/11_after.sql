-- 11_after.sql: upgrade_ready_after(), what is still left to do after the upgrade, read from the
-- upgraded database alone. The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(16);

SET LOCAL client_min_messages = warning;
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database() AND datname <> 'template0';

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m,
       current_setting('server_encoding') = 'UTF8' AS utf8;

-- ---------------------------------------------------------------- shape
SELECT is(
    (SELECT count(DISTINCT check_name) FROM upgrade_ready_after()),
    6::bigint,
    'the after report covers its six checks with no argument'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after(14)
                 WHERE detail ~* '\m(ready|done|complete|finished)\M' OR act ~* '\m(ready|done)\M'),
    'the after report never says ready or done'
);
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'Unicode-sensitive objects' AND object = 'source major'),
    'not established',
    'without the source major the Unicode check is not established'
);
SELECT ok(
    (SELECT detail LIKE 'source major % is not an earlier major%'
       FROM upgrade_ready_after((SELECT m FROM ur_major)) WHERE check_name = 'Unicode-sensitive objects'),
    'a source major that is not earlier than this server is refused, not compared'
);

-- ---------------------------------------------------------------- clean database
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'invalid indexes'),
    'clear',
    'no invalid index and no other connectable database is clear'
);

-- ---------------------------------------------------------------- fixture
CREATE TABLE ur_after_t (id integer, s text);
CREATE INDEX ur_after_i ON ur_after_t (id);
UPDATE pg_catalog.pg_index SET indisvalid = false WHERE indexrelid = 'ur_after_i'::regclass;

SELECT is(
    (SELECT act FROM upgrade_ready_after() WHERE check_name = 'invalid indexes' AND object = 'public.ur_after_i'),
    'REINDEX INDEX CONCURRENTLY public.ur_after_i;',
    'an invalid index left after the upgrade is review with its rebuild'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'invalid indexes' AND state = 'clear'),
    'with an invalid index the check is not clear'
);

-- An extension still at an older version: pg_trgm 1.3 updates to this server's default.
DROP EXTENSION IF EXISTS pg_trgm CASCADE;
CREATE EXTENSION pg_trgm VERSION '1.3';
SELECT is(
    (SELECT act FROM upgrade_ready_after() WHERE check_name = 'extension updates' AND object = 'extension pg_trgm'),
    format('ALTER EXTENSION pg_trgm UPDATE TO %L;', (SELECT default_version FROM pg_available_extensions WHERE name = 'pg_trgm')),
    'an extension behind this server''s default prints its update'
);
ALTER EXTENSION pg_trgm UPDATE;
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'extension updates' AND object = 'extension pg_trgm'),
    'once updated, the extension is no longer listed'
);

-- md5 passwords, 18 or later.
SET LOCAL password_encryption TO md5;
DO $do$ BEGIN EXECUTE format('CREATE ROLE ur_after_md5 PASSWORD %L', md5(random()::text)); END $do$;
RESET password_encryption;
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'md5 passwords' AND object = 'role ur_after_md5'),
    CASE WHEN (SELECT m FROM ur_major) >= 18 THEN 'review' END,
    'on 18 or later a role with an md5 password is review'
);
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'md5 passwords' AND object = '*'),
    CASE WHEN (SELECT m FROM ur_major) < 18 THEN 'clear' END,
    'before 18 the md5 row is clear and says the deprecation starts in 18'
);

-- Unicode-sensitive objects (UTF8 databases only; elsewhere the check finds none).
CREATE INDEX ur_after_norm ON ur_after_t (normalize(s));
SELECT is(
    (SELECT state FROM upgrade_ready_after((SELECT m FROM ur_major) - 1)
      WHERE check_name = 'Unicode-sensitive objects' AND object = 'public.ur_after_norm'),
    CASE WHEN (SELECT m FROM ur_major) >= 18 AND (SELECT utf8 FROM ur_major) THEN 'review' END,
    'from the previous major with a different bundled Unicode version, a normalize() index is review'
);
SELECT ok(
    CASE WHEN NOT (SELECT utf8 FROM ur_major) THEN true
         WHEN (SELECT m FROM ur_major) >= 18 THEN
        (SELECT act = 'REINDEX INDEX CONCURRENTLY public.ur_after_norm;' AND evidence LIKE '%(stated)%'
           FROM upgrade_ready_after((SELECT m FROM ur_major) - 1)
          WHERE check_name = 'Unicode-sensitive objects' AND object = 'public.ur_after_norm')
    ELSE
        (SELECT state = 'not established' AND detail LIKE '%1 object here depends%'
           FROM upgrade_ready_after((SELECT m FROM ur_major) - 1)
          WHERE check_name = 'Unicode-sensitive objects')
    END,
    'the Unicode row prints the rebuild and marks the source major as stated; below 17 it is not established and counts the objects'
);

-- Other connectable databases.
UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
DROP INDEX ur_after_i;
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'invalid indexes' AND state = 'clear')
    AND EXISTS (SELECT 1 FROM upgrade_ready_after() WHERE check_name = 'invalid indexes' AND object = '1 other connectable database'),
    'with another connectable database a database-scoped check is never clear'
);
UPDATE pg_catalog.pg_database SET datallowconn = false WHERE datname = 'template1';

-- Without access to pg_authid.
CREATE ROLE ur_after_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_after(integer), upgrade_ready_collation_versions(),
      upgrade_ready_md5_roles(), upgrade_ready_unicode_objects(), upgrade_ready_missing_statistics() TO ur_after_reader;
SET LOCAL ROLE ur_after_reader;
SELECT is(
    (SELECT state FROM upgrade_ready_after() WHERE check_name = 'md5 passwords'),
    CASE WHEN current_setting('server_version_num')::int >= 180000 THEN 'not established' ELSE 'clear' END,
    'without access to pg_authid the md5 row is not established on 18 or later'
);
RESET ROLE;

SELECT is(
    (SELECT count(*) FROM upgrade_ready_after() WHERE state = 'clear' AND detail IS NULL),
    0::bigint,
    'every row explains itself'
);

SELECT * FROM finish();
ROLLBACK;
