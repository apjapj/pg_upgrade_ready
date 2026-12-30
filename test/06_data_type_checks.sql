-- 06_data_type_checks.sql: changed column types (aclitem), system-defined composite types and
-- child-table NOT NULL inheritance. The fixture is rolled back, including the catalog edits.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(15);

-- Keep the other connectable databases out of the current-database clear rows for this fixture.
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database() AND datname <> 'template0';

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

-- ---------------------------------------------------------------- clean database
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'system-defined composite types'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'clear' ELSE 'not established' END,
    'no system composite column is clear on a valid target'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'changed column types'),
    CASE WHEN (SELECT m FROM ur_major) <= 15 THEN 'clear'
         WHEN (SELECT m FROM ur_major) < 19 THEN NULL
         ELSE 'not established' END,
    'no aclitem column is clear for a 14 or 15 source and absent for a 16 or later source'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'child-table NOT NULL inheritance'),
    CASE WHEN (SELECT m FROM ur_major) <= 17 THEN 'clear'
         WHEN (SELECT m FROM ur_major) < 19 THEN NULL
         ELSE 'not established' END,
    'no NOT NULL gap is clear for a 17 or earlier source and absent for an 18 source'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(18) WHERE check_name = 'child-table NOT NULL inheritance'),
    CASE WHEN (SELECT m FROM ur_major) <= 17 THEN 1::bigint ELSE 1::bigint END,
    'target 18 carries the NOT NULL check for a 17 or earlier source (one not-established row otherwise)'
);

UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT is(
    (SELECT string_agg(state, ',' ORDER BY state) FROM upgrade_ready(19)
      WHERE check_name = 'system-defined composite types'),
    'not established',
    'with no finding here but another connectable database, the composite check says only not established, never clear'
);
UPDATE pg_catalog.pg_database SET datallowconn = false WHERE datname = 'template1';

-- ---------------------------------------------------------------- the fixture
CREATE DOMAIN ur_acl_domain AS aclitem;
CREATE TABLE ur_acl_probe (a aclitem, b aclitem[], d ur_acl_domain);
CREATE TYPE ur_acl_row AS (x aclitem);
CREATE TABLE ur_acl_nested (r ur_acl_row);
CREATE TABLE ur_comp_probe (c pg_catalog.pg_class, i information_schema.sql_identifier);
CREATE TABLE ur_comp_array (c pg_catalog.pg_type[]);
CREATE TABLE ur_nn_parent (x integer NOT NULL, y integer);
CREATE TABLE ur_nn_child () INHERITS (ur_nn_parent);
-- Before 18 a child could lose an inherited NOT NULL in several ways; set the flag directly so the
-- same fixture works on every major. From 18 the flag is backed by pg_constraint and the check
-- does not apply, so the edit is skipped there.
DO $do$
BEGIN
    IF current_setting('server_version_num')::int < 180000 THEN
        UPDATE pg_catalog.pg_attribute SET attnotnull = false
         WHERE attrelid = 'ur_nn_child'::regclass AND attname = 'x';
    END IF;
END
$do$;

SELECT is(
    (SELECT count(*) FROM upgrade_ready(19)
      WHERE check_name = 'changed column types' AND state = 'blocking'),
    CASE WHEN (SELECT m FROM ur_major) <= 15 THEN 6::bigint ELSE 0::bigint END,
    'aclitem, its array, a domain and a composite over it are blocking for a 14 or 15 source, and so are the pg_class and pg_type[] columns, whose row types hold aclitem[] (pg_upgrade walks them the same way)'
);
SELECT is(
    (SELECT certainty FROM upgrade_ready(16) WHERE check_name = 'changed column types'
        AND object = 'public.ur_acl_probe.a'),
    CASE WHEN (SELECT m FROM ur_major) <= 15 THEN 'certain' ELSE NULL END,
    'the aclitem finding is certain'
);
SELECT ok(
    coalesce((SELECT act FROM upgrade_ready(19) WHERE check_name = 'changed column types'
        AND object = 'public.ur_acl_probe.a') = 'ALTER TABLE public.ur_acl_probe ALTER COLUMN a TYPE text USING a::text;',
        (SELECT m FROM ur_major) > 15),
    'the aclitem act text is the printed column change'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19)
      WHERE check_name = 'system-defined composite types' AND state = 'review'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 2::bigint ELSE 0::bigint END,
    'a pg_class row column and a pg_type[] column are review; sql_identifier (a domain) is not'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'system-defined composite types'
                   AND object LIKE 'public.ur_acl_%'),
    'a user composite type is not a system-defined composite'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'child-table NOT NULL inheritance'
        AND object = 'public.ur_nn_child.x'),
    CASE WHEN (SELECT m FROM ur_major) <= 17 THEN 'review' ELSE NULL END,
    'a child that lost its inherited NOT NULL is review for a 17 or earlier source'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(17) WHERE check_name = 'child-table NOT NULL inheritance'
        AND state <> 'not established'),
    0::bigint,
    'a target of 17 or earlier does not carry the NOT NULL check'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'child-table NOT NULL inheritance'
                   AND object = 'public.ur_nn_child.y'),
    'a column nullable in both parent and child is not a finding'
);

-- ---------------------------------------------------------------- other databases
UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'system-defined composite types'
        AND object = '1 other connectable database'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'not established' ELSE NULL END,
    'another connectable database makes the composite check not established there, not clear'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name IN ('changed column types', 'system-defined composite types',
                                      'child-table NOT NULL inheritance')
                   AND object = '*' AND state = 'clear'),
    'no clear row is claimed while another connectable database is unread'
);

SELECT * FROM finish();
ROLLBACK;
