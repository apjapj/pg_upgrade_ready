-- 08_unicode_control.sql: Unicode-sensitive objects (source 17 or later) and the control-data row.
-- The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(10);

SELECT diag('database encoding: ' || current_setting('server_encoding'));

UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database() AND datname <> 'template0';

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m,
       current_setting('server_encoding') = 'UTF8' AS utf8;

-- ---------------------------------------------------------------- control data
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'control data and build compatibility'),
    'not established',
    'the control-data row is always not established, never clear'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT evidence ~ 'block_size=[0-9]+' AND evidence ~ 'max_identifier_length=[0-9]+'
                 FROM upgrade_ready(19) WHERE check_name = 'control data and build compatibility') END,
    'the control-data row shows this cluster''s build settings'
);

-- ---------------------------------------------------------------- Unicode, clean
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19) WHERE check_name = 'Unicode-sensitive objects'),
    CASE WHEN (SELECT m FROM ur_major) BETWEEN 17 AND 18 THEN 1::bigint
         WHEN (SELECT m FROM ur_major) >= 19 THEN 1::bigint
         ELSE 0::bigint END,
    'a source below 17 has no Unicode row (pg_upgrade skips it); 17 and 18 get a clear row'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19) WHERE check_name = 'Unicode-sensitive objects' AND object = '*'),
    CASE WHEN (SELECT m FROM ur_major) BETWEEN 17 AND 18 THEN 'clear'
         WHEN (SELECT m FROM ur_major) >= 19 THEN 'not established'
         ELSE NULL END,
    'no Unicode-dependent object is clear for a 17 or 18 source'
);

UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'Unicode-sensitive objects' AND state = 'clear'),
    'with no finding here but another connectable database, the Unicode check is never clear'
);
UPDATE pg_catalog.pg_database SET datallowconn = false WHERE datname = 'template1';

-- ---------------------------------------------------------------- Unicode, fixture
DO $do$
BEGIN
    -- The builtin C.UTF-8 collation, and the check itself, need a UTF8 database.
    IF current_setting('server_version_num')::int >= 170000 AND current_setting('server_encoding') = 'UTF8' THEN
        EXECUTE 'CREATE COLLATION ur_bu (provider = builtin, locale = ''C.UTF-8'')';
        EXECUTE 'CREATE TABLE ur_u (t text COLLATE ur_bu, s text COLLATE ucs_basic)';
        EXECUTE 'CREATE INDEX ur_u_lower ON ur_u (lower(t))';
        EXECUTE 'CREATE INDEX ur_u_norm ON ur_u (normalize(s))';
        EXECUTE 'CREATE INDEX ur_u_plain ON ur_u (t)';
        EXECUTE 'CREATE INDEX ur_u_c_lower ON ur_u (lower(s))';
    END IF;
END
$do$;

SELECT is(
    (SELECT string_agg(object, ',' ORDER BY object) FROM upgrade_ready(19)
      WHERE check_name = 'Unicode-sensitive objects' AND state = 'review'),
    CASE WHEN (SELECT m FROM ur_major) BETWEEN 17 AND 18 AND (SELECT utf8 FROM ur_major) THEN 'public.ur_u_lower,public.ur_u_norm' ELSE NULL END,
    'lower() under builtin C.UTF-8 and normalize() under any collation are review; a plain index and lower() under the builtin C collation ucs_basic are not'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) <> 17 OR NOT (SELECT utf8 FROM ur_major) THEN true
         ELSE (SELECT detail LIKE '%Unicode 15.1%Unicode 17.0%' FROM upgrade_ready(19)
                WHERE check_name = 'Unicode-sensitive objects' AND object = 'public.ur_u_lower') END,
    'a 17 source names Unicode 15.1 against 17.0 for a 19 target'
);
SELECT ok(
    coalesce((SELECT act LIKE 'REINDEX INDEX CONCURRENTLY public.ur_u_lower%' FROM upgrade_ready(19)
               WHERE check_name = 'Unicode-sensitive objects' AND object = 'public.ur_u_lower'),
             (SELECT m FROM ur_major) NOT BETWEEN 17 AND 18 OR NOT (SELECT utf8 FROM ur_major)),
    'an affected index prints a reindex after the upgrade'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(18) WHERE check_name = 'Unicode-sensitive objects' AND state = 'review'),
    CASE WHEN (SELECT m FROM ur_major) = 17 AND (SELECT utf8 FROM ur_major) THEN 2::bigint ELSE 0::bigint END,
    'a 17 to 18 upgrade also changes Unicode (15.1 to 16.0)'
);
UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'Unicode-sensitive objects' AND state = 'clear'),
    'no Unicode clear row while another connectable database is unread'
);

SELECT * FROM finish();
ROLLBACK;
