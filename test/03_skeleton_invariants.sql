-- 03_skeleton_invariants.sql: repository-specific invariants kept out of the template-owned
-- test/00_install.sql when the current shared template was adopted. The Stage 2 first slice
-- installs the version reader, upgrade_ready() and upgrade_ready_text(), and no relation.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(3);

SELECT is(
    upgrade_ready_version(),
    (SELECT extversion FROM pg_extension WHERE extname = 'pg_upgrade_ready'),
    'upgrade_ready_version() returns the installed version'
);

SELECT is(
    (SELECT count(*)
       FROM pg_proc p
       JOIN pg_depend d ON d.objid = p.oid
                       AND d.classid = 'pg_proc'::regclass
                       AND d.refclassid = 'pg_extension'::regclass
       JOIN pg_extension e ON e.oid = d.refobjid
      WHERE e.extname = 'pg_upgrade_ready'),
    11::bigint,
    'the extension installs exactly the eleven functions'
);

SELECT is(
    (SELECT count(*)
       FROM pg_class c
       JOIN pg_depend d ON d.objid = c.oid
                       AND d.classid = 'pg_class'::regclass
                       AND d.refclassid = 'pg_extension'::regclass
       JOIN pg_extension e ON e.oid = d.refobjid
      WHERE e.extname = 'pg_upgrade_ready'),
    0::bigint,
    'stage 1 installs no table, view or sequence'
);

SELECT * FROM finish();
ROLLBACK;
