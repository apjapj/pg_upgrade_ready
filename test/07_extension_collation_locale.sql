-- 07_extension_collation_locale.sql: extension packages and pending updates, collation version
-- drift and locale/encoding. Catalog edits make the cases; the transaction is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(16);

UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database() AND datname <> 'template0';

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;
CREATE TEMP TABLE ur_valid AS
SELECT (SELECT m FROM ur_major) < 19 AS v;

-- ---------------------------------------------------------------- target-side rows
SELECT is(
    (SELECT certainty FROM upgrade_ready(19)
      WHERE check_name = 'extension builds and pending updates' AND object = 'target packages'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'not established' ELSE NULL END,
    'the target packages are always not established'
);
SELECT ok(
    coalesce((SELECT detail LIKE '%pgtap %' FROM upgrade_ready(19)
               WHERE check_name = 'extension builds and pending updates' AND object = 'target packages'),
             NOT (SELECT v FROM ur_valid)),
    'the target packages row names the installed extensions'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'collation version drift' AND object = 'target libraries'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'not established' ELSE NULL END,
    'the target libc and ICU versions are always not established'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'locale and encoding' AND object = 'target locales'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'not established' ELSE NULL END,
    'the target locales are always not established'
);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'extension builds and pending updates' AND object = '*'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'clear' ELSE 'not established' END,
    'extensions at their default version with packages present are clear'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'extension builds and pending updates' AND object = 'extension plpgsql'),
    'plpgsql is not reported'
);

-- ---------------------------------------------------------------- extension cases
UPDATE pg_catalog.pg_extension SET extversion = '0.0.1' WHERE extname = 'pgtap';
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'extension builds and pending updates' AND object = 'extension pgtap'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'review' ELSE NULL END,
    'an extension behind this cluster''s default version is review'
);
SELECT ok(
    coalesce((SELECT act LIKE 'ALTER EXTENSION pgtap UPDATE TO %' FROM upgrade_ready(19)
               WHERE check_name = 'extension builds and pending updates' AND object = 'extension pgtap'),
             NOT (SELECT v FROM ur_valid)),
    'the pending update prints ALTER EXTENSION ... UPDATE TO'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'extension builds and pending updates' AND object = '*' AND state = 'clear'),
    'no clear row while an extension is behind'
);
UPDATE pg_catalog.pg_extension SET extversion = (SELECT default_version FROM pg_available_extensions WHERE name = 'pgtap'),
                                   extname = 'ur_no_package' WHERE extname = 'pgtap';
SELECT ok(
    coalesce((SELECT detail LIKE '%has no package%' FROM upgrade_ready(19)
               WHERE check_name = 'extension builds and pending updates' AND object = 'extension ur_no_package'),
             NOT (SELECT v FROM ur_valid)),
    'an installed extension with no package on this cluster is review'
);
UPDATE pg_catalog.pg_extension SET extname = 'pgtap' WHERE extname = 'ur_no_package';

-- ---------------------------------------------------------------- collation cases
CREATE COLLATION ur_cv (locale = 'C');
UPDATE pg_catalog.pg_collation SET collversion = '1.0' WHERE collname = 'ur_cv';
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'collation version drift' AND object = 'public.ur_cv'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'not established' ELSE NULL END,
    'a recorded version the library cannot confirm is not established, not clear'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'collation version drift' AND object = '*' AND state = 'clear'),
    'no clear row while a collation version is not established'
);
DELETE FROM pg_catalog.pg_collation WHERE collname = 'ur_cv';

-- Pick a collation whose version the library does report, and record a different one.
CREATE TEMP TABLE ur_coll AS
SELECT co.oid, format('%I.%I', n.nspname, co.collname) AS name
  FROM pg_catalog.pg_collation co
  JOIN pg_catalog.pg_namespace n ON n.oid = co.collnamespace
 WHERE co.collversion IS NOT NULL
   AND co.collencoding IN (-1, pg_char_to_encoding(getdatabaseencoding()))
   AND pg_collation_actual_version(co.oid) IS NOT NULL
 ORDER BY co.oid
 LIMIT 1;
UPDATE pg_catalog.pg_collation SET collversion = 'ur-recorded' WHERE oid = (SELECT oid FROM ur_coll);
SELECT ok(
    CASE WHEN NOT (SELECT v FROM ur_valid) OR NOT EXISTS (SELECT 1 FROM ur_coll) THEN true
         ELSE (SELECT state = 'review' AND evidence LIKE '%recorded=ur-recorded%'
                 FROM upgrade_ready(19)
                WHERE check_name = 'collation version drift' AND object = (SELECT name FROM ur_coll))
    END,
    'a recorded collation version that differs from the library is review'
);
SELECT ok(
    CASE WHEN NOT (SELECT v FROM ur_valid) OR NOT EXISTS (SELECT 1 FROM ur_coll) THEN true
         ELSE (SELECT act LIKE '%REFRESH VERSION%' AND act LIKE 'REINDEX%'
                 FROM upgrade_ready(19)
                WHERE check_name = 'collation version drift' AND object = (SELECT name FROM ur_coll))
    END,
    'the drift act reindexes before it refreshes the version'
);
SELECT ok(
    (SELECT m FROM ur_major) <> 14
    OR EXISTS (SELECT 1 FROM upgrade_ready_collation_versions()
                WHERE object = 'database default collations' AND NOT established),
    'on PostgreSQL 14 the database default version is not established'
);

-- ---------------------------------------------------------------- encoding
-- Encoding 7 was MULE_INTERNAL up to PostgreSQL 18; 19 no longer has it as a server encoding.
UPDATE pg_catalog.pg_database SET encoding = 7 WHERE datname = 'template1' AND (SELECT v FROM ur_valid);
SELECT is(
    (SELECT state FROM upgrade_ready(19)
      WHERE check_name = 'locale and encoding' AND object = 'database template1'),
    CASE WHEN (SELECT v FROM ur_valid) THEN 'review' ELSE NULL END,
    'a MULE_INTERNAL database is review for a 19 target'
);

SELECT * FROM finish();
ROLLBACK;
