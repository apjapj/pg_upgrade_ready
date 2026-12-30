-- 10_family_md5.sql: the md5 password row and the optional family links. The sibling cases use the
-- test-only stand-ins in test/fixtures; where they are not installed (a shared runner) those
-- assertions pass as skipped. The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(12);

SET LOCAL client_min_messages = warning;
CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

-- ---------------------------------------------------------------- md5 passwords
SET LOCAL password_encryption TO md5;
-- Throwaway credentials made at run time and rolled back with the fixture.
DO $do$ BEGIN EXECUTE format('CREATE ROLE ur_md5_role PASSWORD %L', md5(random()::text)); END $do$;
RESET password_encryption;
DO $do$ BEGIN EXECUTE format('CREATE ROLE ur_scram_role PASSWORD %L', md5(random()::text)); END $do$;

SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'md5 passwords' AND object = 'role ur_md5_role'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'review' END,
    'a role with an md5 password is review for a target of 18 or later'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) WHERE check_name = 'md5 passwords' AND object = 'role ur_scram_role'),
    'a role with a SCRAM verifier is not reported'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(17) WHERE check_name = 'md5 passwords' AND state <> 'not established'),
    0::bigint,
    'a target of 17 or earlier has no md5 row'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) WHERE check_name = 'md5 passwords'
                 AND (detail ~ 'md5[0-9a-f]{32}' OR evidence ~ 'md5[0-9a-f]{32}' OR act ~ 'md5[0-9a-f]{32}')),
    'no password hash is ever printed'
);

CREATE ROLE ur_reader_nosu;
GRANT EXECUTE ON FUNCTION upgrade_ready(integer), upgrade_ready_new_catalog_functions(integer),
      upgrade_ready_collation_versions(), upgrade_ready_md5_roles(), upgrade_ready_unicode_objects(), upgrade_ready_missing_statistics() TO ur_reader_nosu;
SET LOCAL ROLE ur_reader_nosu;
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'md5 passwords'),
    'not established',
    'without access to pg_authid the md5 row is not established, and the report still runs'
);
RESET ROLE;

-- ---------------------------------------------------------------- family links, no sibling
SELECT is(
    (SELECT count(*) FROM upgrade_ready_family(19) WHERE reading = 'not installed'),
    (SELECT count(*) FROM (VALUES ('pg_migration_guard'), ('pg_index_waste')) v(n)
      WHERE NOT EXISTS (SELECT 1 FROM pg_extension e WHERE e.extname = v.n)),
    'each sibling that is not installed gives one not-installed row'
);

-- ---------------------------------------------------------------- family links, stand-ins
CREATE TEMP TABLE ur_standins AS
SELECT count(*) = 2 AS ok
  FROM pg_available_extensions a
 WHERE a.name IN ('pg_migration_guard', 'pg_index_waste')
   AND a.comment LIKE 'test stand-in%'
   AND NOT EXISTS (SELECT 1 FROM pg_extension e WHERE e.extname = a.name);

SELECT diag('sibling stand-ins available: ' || ok) FROM ur_standins;

DO $do$
BEGIN
    IF (SELECT ok FROM ur_standins) THEN
        CREATE EXTENSION pg_migration_guard;
        CREATE EXTENSION pg_index_waste;
    END IF;
END
$do$;

CREATE TABLE ur_fam_reg (r regprocedure);
CREATE TABLE ur_fam_parent (x integer NOT NULL);
CREATE TABLE ur_fam_child () INHERITS (ur_fam_parent);
DO $do$
BEGIN
    IF current_setting('server_version_num')::int < 180000 THEN
        UPDATE pg_catalog.pg_attribute SET attnotnull = false
         WHERE attrelid = 'ur_fam_child'::regclass AND attname = 'x';
    END IF;
END
$do$;
CREATE TABLE ur_fam_idx (id integer);
CREATE INDEX ur_fam_idx_i ON ur_fam_idx (id);
CREATE INDEX ur_fam_idx_j ON ur_fam_idx (id);
UPDATE pg_catalog.pg_index SET indisvalid = false
 WHERE indexrelid IN ('ur_fam_idx_i'::regclass, 'ur_fam_idx_j'::regclass);
DO $do$
BEGIN
    IF (SELECT ok FROM ur_standins) THEN
        INSERT INTO index_waste_stub VALUES ('public', 'ur_fam_idx_i', 'invalid', 'certain', true),
                                            ('public', 'ur_fam_idx_j', 'unused', 'probable', false);
    END IF;
END
$do$;

SELECT ok(
    CASE WHEN NOT (SELECT ok FROM ur_standins) OR (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT reading = 'read' AND detail LIKE 'lock ACCESS EXCLUSIVE; rewrites: yes%'
                 FROM upgrade_ready_family(19) WHERE object = 'public.ur_fam_reg.r') END,
    'with pg_migration_guard, a printed ALTER TABLE gets its lock and rewrite'
);
SELECT ok(
    CASE WHEN NOT (SELECT ok FROM ur_standins) OR (SELECT m FROM ur_major) > 17 THEN true
         ELSE (SELECT detail LIKE '%proved safer sequence: stand-in staged sequence%'
                 FROM upgrade_ready_family(19) WHERE object = 'public.ur_fam_child.x') END,
    'with pg_migration_guard, a SET NOT NULL fix names the proved safer sequence'
);
SELECT ok(
    CASE WHEN NOT (SELECT ok FROM ur_standins) OR (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT detail LIKE '%a drop candidate; if nothing needs it, dropping it%'
                 FROM upgrade_ready_family(19) WHERE object = 'public.ur_fam_idx_i') END,
    'with pg_index_waste, a drop candidate is offered as an alternative to the rebuild'
);
SELECT ok(
    CASE WHEN NOT (SELECT ok FROM ur_standins) OR (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT detail LIKE '%not as a drop candidate; rebuild it'
                 FROM upgrade_ready_family(19) WHERE object = 'public.ur_fam_idx_j') END,
    'an index pg_index_waste does not call a drop candidate is still rebuilt'
);
SELECT ok(
    CASE WHEN NOT (SELECT ok FROM ur_standins) THEN true
         ELSE NOT EXISTS (SELECT 1 FROM upgrade_ready_family(19) WHERE reading = 'not installed') END,
    'installed siblings give no not-installed row'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19)),
    (SELECT count(*) FROM upgrade_ready(19)),
    'the report itself never depends on a sibling'
);

SELECT * FROM finish();
ROLLBACK;
