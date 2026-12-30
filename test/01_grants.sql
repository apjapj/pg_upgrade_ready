-- 01_grants.sql: the measured grant matrix. The roles are transactional test fixtures; the
-- documented reader role is upgrade_ready_reader and the matrix is in docs/grants.md.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

DROP ROLE IF EXISTS ur_no_priv;
DROP ROLE IF EXISTS ur_stats;
DROP ROLE IF EXISTS ur_settings;
DROP ROLE IF EXISTS ur_reader;
CREATE ROLE ur_no_priv;
CREATE ROLE ur_stats;
CREATE ROLE ur_settings;
CREATE ROLE ur_reader;
GRANT pg_read_all_stats TO ur_stats;
GRANT pg_read_all_settings TO ur_settings;
GRANT EXECUTE ON FUNCTION upgrade_ready_version() TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_text(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_new_catalog_functions(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_collation_versions() TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_command(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_md5_roles() TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_family(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_unicode_objects() TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_after(integer) TO ur_reader;
GRANT EXECUTE ON FUNCTION upgrade_ready_missing_statistics() TO ur_reader;

SELECT plan(13);

SELECT ok(
    NOT has_function_privilege('ur_no_priv',
        (SELECT p.oid FROM pg_proc p WHERE p.proname = 'upgrade_ready_version'), 'EXECUTE'),
    'a role with no privilege cannot call upgrade_ready_version()'
);

SELECT ok(
    NOT has_function_privilege('ur_stats',
        (SELECT p.oid FROM pg_proc p WHERE p.proname = 'upgrade_ready_version'), 'EXECUTE'),
    'pg_read_all_stats does not confer EXECUTE'
);

SELECT ok(
    NOT has_function_privilege('ur_settings',
        (SELECT p.oid FROM pg_proc p WHERE p.proname = 'upgrade_ready_version'), 'EXECUTE'),
    'pg_read_all_settings does not confer EXECUTE'
);

SELECT ok(
    has_function_privilege('ur_reader',
        (SELECT p.oid FROM pg_proc p WHERE p.proname = 'upgrade_ready_version'), 'EXECUTE'),
    'the explicit reader grant gives EXECUTE'
);

SET LOCAL ROLE ur_reader;
SELECT is(
    upgrade_ready_version(),
    (SELECT extversion FROM pg_extension WHERE extname = 'pg_upgrade_ready'),
    'the reader role can call upgrade_ready_version()'
);
SELECT is(
    has_function_privilege('ur_reader', 'upgrade_ready(integer)', 'EXECUTE'),
    true,
    'the explicit reader grant gives EXECUTE on upgrade_ready()'
);
SELECT is(
    has_function_privilege('ur_reader', 'upgrade_ready_text(integer)', 'EXECUTE'),
    true,
    'the explicit reader grant gives EXECUTE on upgrade_ready_text()'
);
SELECT is(
    has_function_privilege('ur_reader', 'upgrade_ready_new_catalog_functions(integer)', 'EXECUTE'),
    true,
    'the explicit reader grant gives EXECUTE on the bundled signature helper'
);
RESET ROLE;

SELECT is(
    upgrade_ready_version(),
    (SELECT extversion FROM pg_extension WHERE extname = 'pg_upgrade_ready'),
    'the function still works for its installer'
);

-- Every function the extension installs, not only the ones named above.
CREATE TEMP TABLE ur_ext_functions AS
SELECT p.oid, p.prosecdef
  FROM pg_catalog.pg_proc p
  JOIN pg_catalog.pg_depend d ON d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
  JOIN pg_catalog.pg_extension e ON e.oid = d.refobjid AND e.extname = 'pg_upgrade_ready';
SELECT is(
    (SELECT count(*) FROM ur_ext_functions f, (VALUES ('ur_no_priv'), ('ur_stats'), ('ur_settings')) r(role)
      WHERE has_function_privilege(r.role, f.oid, 'EXECUTE')),
    0::bigint,
    'no extension function is executable without the reader grant, with or without pg_read_all_stats or pg_read_all_settings'
);
SELECT is(
    (SELECT count(*) FROM ur_ext_functions f WHERE NOT has_function_privilege('ur_reader', f.oid, 'EXECUTE')),
    0::bigint,
    'the documented reader grants cover every extension function'
);
SELECT is(
    (SELECT count(*) FROM ur_ext_functions WHERE prosecdef),
    0::bigint,
    'no extension function is SECURITY DEFINER'
);
SELECT cmp_ok(
    (SELECT count(*) FROM ur_ext_functions),
    '>=',
    10::bigint,
    'the extension functions were found'
);

SELECT * FROM finish();
ROLLBACK;
