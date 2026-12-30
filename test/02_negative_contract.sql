-- 02_negative_contract.sql: v0.1 has no alert sender, no history table and no sample or prune
-- function. The Stage 2 first slice installs upgrade_ready(), upgrade_ready_text() and
-- upgrade_ready_version(), and still no relation.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(8);

SELECT is(
    (SELECT count(*)
       FROM pg_proc p
       JOIN pg_depend d ON d.objid = p.oid
                       AND d.classid = 'pg_proc'::regclass
                       AND d.refclassid = 'pg_extension'::regclass
       JOIN pg_extension e ON e.oid = d.refobjid
      WHERE e.extname = 'pg_upgrade_ready'),
    11::bigint,
    'only the eleven report, command and helper functions exist'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
          JOIN pg_depend d ON d.objid = p.oid
                          AND d.classid = 'pg_proc'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND p.proname LIKE '%notify%'
    ),
    'there is no alert sender function'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
          JOIN pg_depend d ON d.objid = p.oid
                          AND d.classid = 'pg_proc'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND p.proname LIKE '%sample%'
    ),
    'there is no sample function'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
          JOIN pg_depend d ON d.objid = p.oid
                          AND d.classid = 'pg_proc'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND p.proname LIKE '%prune%'
    ),
    'there is no prune function'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_class c
          JOIN pg_depend d ON d.objid = c.oid
                          AND d.classid = 'pg_class'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND c.relname LIKE '%history%'
    ),
    'there is no history table'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_class c
          JOIN pg_depend d ON d.objid = c.oid
                          AND d.classid = 'pg_class'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND c.relname LIKE '%alert%'
    ),
    'there is no alert table'
);

SELECT is(
    (SELECT count(*)
       FROM pg_class c
       JOIN pg_depend d ON d.objid = c.oid
                       AND d.classid = 'pg_class'::regclass
                       AND d.refclassid = 'pg_extension'::regclass
       JOIN pg_extension e ON e.oid = d.refobjid
      WHERE e.extname = 'pg_upgrade_ready'
        AND c.relkind IN ('r', 'p', 'v', 'm', 'f', 'S')),
    0::bigint,
    'stage 1 creates no relation at all'
);

SELECT ok(
    NOT EXISTS (
        SELECT 1
          FROM pg_proc p
          JOIN pg_depend d ON d.objid = p.oid
                          AND d.classid = 'pg_proc'::regclass
                          AND d.refclassid = 'pg_extension'::regclass
          JOIN pg_extension e ON e.oid = d.refobjid
         WHERE e.extname = 'pg_upgrade_ready'
           AND p.prosrc ~ 'pg_notify[[:space:]]*\('
    ),
    'no extension function body calls pg_notify'
);

SELECT * FROM finish();
ROLLBACK;
