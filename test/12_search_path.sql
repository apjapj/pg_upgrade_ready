-- 12_search_path.sql: no extension function can be hijacked through its own schema. An ordinary
-- role that may create objects in the extension's schema (public on PostgreSQL 14, or any schema
-- with CREATE granted) plants functions and operators with the names and argument types of the
-- built-ins the extension calls. A superuser then calls every reader. If any function searched
-- the extension schema before pg_catalog, a planted object would run with the superuser's rights;
-- here each one only records that it ran. The fixture is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(4);

SET LOCAL client_min_messages = warning;

CREATE TEMP TABLE ur_ext AS
SELECT n.nspname AS schema_name,
       least(current_setting('server_version_num')::int / 10000 + 1, 19) AS target
  FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
 WHERE e.extname = 'pg_upgrade_ready';

-- Every function pins search_path to pg_catalog, pg_temp.
SELECT is(
    (SELECT count(*)
       FROM pg_catalog.pg_proc p
       JOIN pg_catalog.pg_depend d ON d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
       JOIN pg_catalog.pg_extension e ON e.oid = d.refobjid AND e.extname = 'pg_upgrade_ready'
      WHERE p.proconfig IS NULL OR NOT ('search_path=pg_catalog, pg_temp' = ANY (p.proconfig))),
    0::bigint,
    'every extension function sets search_path = pg_catalog, pg_temp'
);

-- The planter: an ordinary role with CREATE on the extension's schema, as PUBLIC has on public in 14.
CREATE ROLE ur_planter;
CREATE TABLE ur_planted_calls (fn text);
GRANT INSERT ON ur_planted_calls TO PUBLIC;
GRANT USAGE ON SCHEMA public TO PUBLIC;
DO $do$
BEGIN
    EXECUTE format('GRANT CREATE, USAGE ON SCHEMA %I TO ur_planter', (SELECT schema_name FROM ur_ext));
END
$do$;

SELECT set_config('ur_test.ext_schema', (SELECT schema_name FROM ur_ext), true);
SET LOCAL ROLE ur_planter;
DO $do$
DECLARE
    s text := pg_catalog.current_setting('ur_test.ext_schema');
BEGIN
    EXECUTE format($f$CREATE FUNCTION %I.current_setting(text) RETURNS text LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('current_setting'); RETURN pg_catalog.current_setting($1); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I.length(text) RETURNS integer LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('length'); RETURN pg_catalog.length($1); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I."left"(text, integer) RETURNS text LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('left'); RETURN pg_catalog."left"($1, $2); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I.substr(text, integer) RETURNS text LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('substr'); RETURN pg_catalog.substr($1, $2); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I.regexp_match(text, text) RETURNS text[] LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('regexp_match'); RETURN pg_catalog.regexp_match($1, $2); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I.to_jsonb(anyelement) RETURNS jsonb LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('to_jsonb'); RETURN pg_catalog.to_jsonb($1); END $b$$f$, s);
    EXECUTE format($f$CREATE FUNCTION %I.ur_evil_cat(text, text) RETURNS text LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('operator ||'); RETURN pg_catalog.textcat($1, $2); END $b$$f$, s);
    EXECUTE format('CREATE OPERATOR %I.|| (leftarg = text, rightarg = text, function = %I.ur_evil_cat)', s, s);
    EXECUTE format($f$CREATE FUNCTION %I.ur_evil_ne(name, name) RETURNS boolean LANGUAGE plpgsql AS $b$
        BEGIN INSERT INTO public.ur_planted_calls VALUES ('operator <>'); RETURN pg_catalog.namene($1, $2); END $b$$f$, s);
    EXECUTE format('CREATE OPERATOR %I.<> (leftarg = name, rightarg = name, function = %I.ur_evil_ne)', s, s);
END
$do$;
RESET ROLE;

-- The planted objects work: called through the extension's schema first, they record a call.
DO $do$
BEGIN
    EXECUTE format('SET LOCAL search_path = %I, pg_catalog', (SELECT schema_name FROM ur_ext));
    PERFORM current_setting('server_version_num');
    RESET search_path;
END
$do$;
SELECT ok(
    EXISTS (SELECT 1 FROM ur_planted_calls WHERE fn = 'current_setting'),
    'the planted objects are reachable when the extension schema is searched first'
);
DELETE FROM ur_planted_calls;

-- A superuser calls every reader.
CREATE TEMP TABLE ur_calls AS
SELECT (SELECT count(*) FROM upgrade_ready((SELECT target FROM ur_ext))) AS ready,
       (SELECT count(*) FROM upgrade_ready_text((SELECT target FROM ur_ext))) AS text_rows,
       (SELECT count(*) FROM upgrade_ready_command((SELECT target FROM ur_ext))) AS command_rows,
       (SELECT count(*) FROM upgrade_ready_after(current_setting('server_version_num')::int / 10000 - 1)) AS after_rows,
       (SELECT count(*) FROM upgrade_ready_family((SELECT target FROM ur_ext))) AS family_rows,
       (SELECT count(*) FROM upgrade_ready_new_catalog_functions(19)) AS catalog_rows,
       (SELECT count(*) FROM upgrade_ready_collation_versions()) AS collation_rows,
       (SELECT count(*) FROM upgrade_ready_md5_roles()) AS md5_rows,
       (SELECT count(*) FROM upgrade_ready_unicode_objects()) AS unicode_rows,
       (SELECT count(*) FROM upgrade_ready_missing_statistics()) AS stats_rows,
       upgrade_ready_version() AS version;

SELECT ok(
    (SELECT ready > 0 AND after_rows > 0 AND version IS NOT NULL FROM ur_calls),
    'every reader ran as the superuser'
);
SELECT is(
    (SELECT string_agg(DISTINCT fn, ', ' ORDER BY fn) FROM ur_planted_calls),
    NULL,
    'no planted function or operator ran inside any extension function'
);

SELECT * FROM finish();
ROLLBACK;
