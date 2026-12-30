-- 05_stage2_traps.sql: PostgreSQL 19 review rows for bundled pg_catalog function shadowing,
-- full-text Snowball exposure and full-text/pg_trgm locale-provider exposure. The fixture is
-- rolled back; database-local objects and pg_database edits live only in this transaction.
CREATE EXTENSION IF NOT EXISTS pgtap;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

BEGIN;

SELECT plan(15);

-- Keep the other connectable databases out of the current-database clear rows for this fixture.
UPDATE pg_catalog.pg_database
   SET datallowconn = false
 WHERE datname <> current_database();

-- Start from libc on providers that have a provider column.
DO $do$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                 JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'pg_catalog' AND c.relname = 'pg_database'
                  AND a.attname = 'datlocprovider') THEN
        EXECUTE 'UPDATE pg_catalog.pg_database SET datlocprovider = ''c'', datctype = ''C'' WHERE datname = current_database()';
    END IF;
END
$do$;

-- ---------------------------------------------------------------- bundled catalog list
SELECT is(
    (SELECT count(*) FROM upgrade_ready_new_catalog_functions(19)),
    49::bigint,
    'target 19 bundles 49 new pg_catalog input signatures'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready_new_catalog_functions(18)),
    0::bigint,
    'target 18 has no bundled new signatures'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN
        (WITH actual AS (
            SELECT p.proname::text AS function_name,
                   coalesce((SELECT string_agg(pg_catalog.format_type(x, NULL), ',' ORDER BY ord)
                               FROM unnest(p.proargtypes) WITH ORDINALITY AS u(x, ord)), '') AS arg_types,
                   p.prokind::text AS function_kind
              FROM pg_catalog.pg_proc p
              JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'pg_catalog'
         ), common AS (
            SELECT function_name, arg_types, function_kind FROM actual
            EXCEPT
            SELECT function_name, arg_types, function_kind FROM upgrade_ready_new_catalog_functions(19)
         )
         SELECT (SELECT count(*) FROM upgrade_ready_new_catalog_functions(19) s
                  WHERE NOT EXISTS (SELECT 1 FROM actual a
                                     WHERE a.function_name = s.function_name
                                       AND a.arg_types = s.arg_types
                                       AND a.function_kind = s.function_kind)) = 0
            AND (SELECT count(*) FROM common) = 3371)
    ELSE true END,
    'the bundled target 19 list agrees with the PostgreSQL 19.0 pg_catalog catalog'
);

-- ---------------------------------------------------------------- clean database: no review rows for A/B/C
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        NOT EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name IN ('pg_catalog function shadowing',
                                  'full-text Snowball stemmer change',
                                  'full-text/pg_trgm locale-provider classification')
               AND state IN ('review', 'blocking'))
    END,
    'a clean database produces no review row for the three PostgreSQL 19 checks'
);

-- ---------------------------------------------------------------- A: function shadowing
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'pg_catalog function shadowing'
                   AND state = 'clear' AND object = '*')
    END,
    'A is clear with no colliding user function and no other connectable database'
);

CREATE FUNCTION public.random(p_start timestamptz, p_end timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'USER_RANDOM'::text $$;
ALTER EXTENSION pg_trgm ADD FUNCTION public.random(timestamptz, timestamptz);

SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'pg_catalog function shadowing'
               AND state = 'review'
               AND certainty = 'certain'
               AND object = 'public.random(timestamp with time zone,timestamp with time zone)'
               AND evidence LIKE '%extension=pg_trgm%'
               AND detail LIKE '%owned by extension pg_trgm%'
               AND detail LIKE '%BEGIN ATOMIC%')
    END,
    'A reports a real collision and names the owning extension'
);

CREATE FUNCTION public.random(p_left text, p_right text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'OTHER'::text $$;

SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        NOT EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'pg_catalog function shadowing'
               AND object = 'public.random(text,text)')
    END,
    'A does not report a user overload that is not a bundled new signature'
);

-- ---------------------------------------------------------------- C: locale-provider exposure
DO $do$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                 JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'pg_catalog' AND c.relname = 'pg_database'
                  AND a.attname = 'datlocale') THEN
        EXECUTE 'UPDATE pg_catalog.pg_database SET datlocprovider = ''b'', datlocale = ''C.UTF-8'', datctype = ''C'' WHERE datname = current_database()';
    ELSIF EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                 JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'pg_catalog' AND c.relname = 'pg_database'
                  AND a.attname = 'daticulocale') THEN
        EXECUTE 'UPDATE pg_catalog.pg_database SET datlocprovider = ''i'', daticulocale = ''en-US'', datctype = ''C'' WHERE datname = current_database()';
    END IF;
END
$do$;

-- A provider mismatch with no full-text/pg_trgm object still must not fire.
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'full-text/pg_trgm locale-provider classification'
                   AND state = 'clear' AND object = '*'
                   AND detail LIKE '%provider locale%')
    END,
    'C is clear when the provider differs but no full-text or pg_trgm object is exposed'
);

-- ---------------------------------------------------------------- B: Snowball exposure
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (SELECT 1 FROM upgrade_ready(19)
                 WHERE check_name = 'full-text Snowball stemmer change'
                   AND state = 'clear' AND object = '*'
                   AND detail LIKE '%built-in Snowball dictionaries%')
    END,
    'B is clear when only the built-in dictionaries and configurations exist'
);

CREATE TABLE public.ur_fts_docs (id int, body text, tsv tsvector);
CREATE INDEX ur_fts_docs_tsv ON public.ur_fts_docs USING gin (tsv);

SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text Snowball stemmer change'
               AND state = 'review'
               AND certainty = 'not established'
               AND object = 'public.ur_fts_docs.tsv'
               AND detail LIKE '%source configuration%not recorded%')
    END,
    'B reports a stored tsvector column as review and not established'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text Snowball stemmer change'
               AND state = 'review'
               AND certainty = 'not established'
               AND object = 'public.ur_fts_docs_tsv'
               AND evidence LIKE '%access_method=gin%')
    END,
    'B reports a full-text GIN index as review and not established'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text Snowball stemmer change'
               AND detail LIKE '%Dutch%'
               AND detail LIKE '%dutch_porter%')
    END,
    'B names the updated languages and the old Dutch algorithm'
);

CREATE TABLE public.ur_trgm_docs (id int, body text);
CREATE INDEX ur_trgm_docs_gin ON public.ur_trgm_docs USING gin (body gin_trgm_ops);

SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19
              OR current_setting('server_version_num')::int / 10000 < 15 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text/pg_trgm locale-provider classification'
               AND state = 'review'
               AND certainty = 'not established'
               AND object = 'public.ur_trgm_docs_gin'
               AND evidence LIKE '%access_method=gin%')
    END,
    'C reports an exposed pg_trgm GIN index when the provider locale differs'
);
SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19
              OR current_setting('server_version_num')::int / 10000 < 15 THEN true ELSE
        EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text/pg_trgm locale-provider classification'
               AND object = 'public.ur_trgm_docs_gin'
               AND detail LIKE '%provider locale%'
               AND detail LIKE '%LC_CTYPE%')
    END,
    'C names the provider, provider locale and LC_CTYPE in its detail'
);

DO $do$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                 JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
                 JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'pg_catalog' AND c.relname = 'pg_database'
                  AND a.attname = 'datlocprovider') THEN
        EXECUTE 'UPDATE pg_catalog.pg_database SET datlocprovider = ''c'', datctype = ''C'' WHERE datname = current_database()';
    END IF;
END
$do$;

SELECT ok(
    CASE WHEN current_setting('server_version_num')::int / 10000 >= 19 THEN true ELSE
        NOT EXISTS (
            SELECT 1 FROM upgrade_ready(19)
             WHERE check_name = 'full-text/pg_trgm locale-provider classification'
               AND state = 'review')
    END,
    'C reports no review row when the provider is libc even with a pg_trgm index'
);

SELECT * FROM finish();
ROLLBACK;
