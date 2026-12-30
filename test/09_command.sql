-- 09_command.sql: upgrade_ready_command() prints the fix statement for each blocking or review
-- finding and never runs it. The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(11);

CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

CREATE TABLE ur_cmd_reg (r regprocedure);
CREATE TABLE "ur;semi" (r regproc);
CREATE TABLE ur_cmd_idx (id integer);
CREATE INDEX ur_cmd_idx_i ON ur_cmd_idx (id);
UPDATE pg_catalog.pg_index SET indisvalid = false WHERE indexrelid = 'ur_cmd_idx_i'::regclass;

SELECT is(
    (SELECT count(*) FROM upgrade_ready_command(19)),
    (SELECT count(*) FROM upgrade_ready(19) WHERE state IN ('blocking', 'review')),
    'one command row per blocking or review finding'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_command(19) WHERE state NOT IN ('blocking', 'review')),
    'clear and not-established rows get no command'
);
SELECT is(
    (SELECT statement FROM upgrade_ready_command(19) WHERE object = 'public.ur_cmd_reg.r'),
    CASE WHEN (SELECT m FROM ur_major) < 19
         THEN 'ALTER TABLE public.ur_cmd_reg ALTER COLUMN r TYPE text USING r::text;' END,
    'a reg* column prints its ALTER TABLE ... TYPE statement'
);
SELECT is(
    (SELECT lock_level FROM upgrade_ready_command(19) WHERE object = 'public.ur_cmd_reg.r'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'ACCESS EXCLUSIVE on the table for the whole rewrite' END,
    'the column rewrite names its ACCESS EXCLUSIVE lock'
);
SELECT is(
    (SELECT statement FROM upgrade_ready_command(19) WHERE object = 'public.ur_cmd_idx_i'),
    CASE WHEN (SELECT m FROM ur_major) < 19 THEN 'REINDEX INDEX CONCURRENTLY public.ur_cmd_idx_i;' END,
    'an invalid index prints REINDEX INDEX CONCURRENTLY'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT statement IS NULL AND cannot_fix LIKE 'no single statement fixes this%'
                 FROM upgrade_ready_command(19) WHERE object = 'public."ur;semi".r') END,
    'a statement cut short by a quoted semicolon is withheld, not printed broken'
);
SELECT ok(
    CASE WHEN (SELECT m FROM ur_major) >= 19 THEN true
         ELSE (SELECT statement IS NULL AND run_when = 'not applicable'
                 FROM upgrade_ready_command(19) WHERE check_name = 'checksums') END,
    'the checksum finding has no SQL statement and says so'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_command(19)
                 WHERE statement IS NOT NULL
                   AND statement !~ '^(ALTER (TABLE|DATABASE|ROLE|TABLESPACE|EXTENSION)|REINDEX (INDEX|TABLE|DATABASE)|REFRESH MATERIALIZED VIEW) '),
    'only the reviewed statement kinds are ever printed'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready_command(19) c
                  JOIN upgrade_ready(19) u USING (check_name, object)
                 WHERE c.statement IS NOT NULL AND position(c.statement IN u.act) <> 1),
    'every printed statement is the start of the finding''s reviewed act text'
);
SELECT is(
    (SELECT pg_catalog.format_type(a.atttypid, a.atttypmod) FROM pg_attribute a
      WHERE a.attrelid = 'ur_cmd_reg'::regclass AND a.attname = 'r'),
    'regprocedure',
    'calling the command function changes nothing: the column keeps its type'
);
SELECT is(
    (SELECT indisvalid FROM pg_index WHERE indexrelid = 'ur_cmd_idx_i'::regclass),
    false,
    'calling the command function does not rebuild the index'
);

SELECT * FROM finish();
ROLLBACK;
