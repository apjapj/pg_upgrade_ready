-- 15_removed_items.sql: settings, catalog functions and columns, and contrib extensions that a
-- newer PostgreSQL removed. Each case was confirmed with a real pg_upgrade: pg_upgrade --check
-- passes and the schema restore stops (adminpack is the exception: --check stops). Objects are
-- created only on the majors that still have what they use. Everything is rolled back.
CREATE EXTENSION IF NOT EXISTS pgtap;

BEGIN;

SELECT plan(18);

SET LOCAL client_min_messages = warning;
CREATE TEMP TABLE ur_major AS
SELECT current_setting('server_version_num')::int / 10000 AS m;

-- No other connectable database, so the clear rows can appear.
CREATE TEMP TABLE ur_db_save AS
SELECT oid, datallowconn FROM pg_catalog.pg_database;
UPDATE pg_catalog.pg_database SET datallowconn = false WHERE datname <> current_database();

-- A packaged server may already set a removed setting in its configuration file (Debian and
-- Ubuntu clusters of 14 set stats_temp_directory in postgresql.conf); that review row is the
-- server's, not the fixture's, so the assertions below leave it out.
CREATE TEMP TABLE ur_file_rows AS
SELECT count(*) AS n FROM upgrade_ready(19) WHERE check_name = 'removed settings' AND object LIKE 'setting %';

CREATE SCHEMA ur_rm;
CREATE TEMP TABLE ur_rm_checks(check_name text);
INSERT INTO ur_rm_checks VALUES ('removed settings'), ('removed catalog functions and columns'), ('removed contrib extensions');

SELECT is(
    (SELECT string_agg(r.state, ',' ORDER BY r.check_name) FROM upgrade_ready(19) r JOIN ur_rm_checks c USING (check_name)
      WHERE r.object NOT LIKE 'setting %'),
    CASE WHEN (SELECT m FROM ur_major) = 19 THEN 'not established,not established,not established'
         WHEN (SELECT n FROM ur_file_rows) > 0 THEN 'clear,clear'
         ELSE 'clear,clear,clear' END,
    'with nothing removed in use, the three checks are clear (a configuration-file row is the server''s own)'
);
SELECT is(
    (SELECT string_agg(r.state, ',' ORDER BY r.check_name) FROM upgrade_ready((SELECT m FROM ur_major) + 1) r JOIN ur_rm_checks c USING (check_name)
      WHERE r.object NOT LIKE 'setting %'),
    CASE WHEN (SELECT m FROM ur_major) = 19 THEN 'not established,not established,not established'
         WHEN (SELECT n FROM ur_file_rows) > 0 THEN 'clear,clear'
         ELSE 'clear,clear,clear' END,
    'the next major alone is clear too'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) r JOIN ur_rm_checks c USING (check_name)
                 WHERE r.object LIKE '%upgrade_ready%' OR r.object LIKE '%pgtap%'),
    'functions of installed extensions are never reported: their scripts re-create them'
);

-- Objects that use what the next majors removed, created only where it still exists.
DO $$
DECLARE m int := current_setting('server_version_num')::int / 10000;
BEGIN
    CREATE ROLE ur_rm_role NOLOGIN;
    IF m <= 18 THEN
        EXECUTE 'ALTER ROLE ur_rm_role SET escape_string_warning = off';
        EXECUTE format('ALTER DATABASE %I SET escape_string_warning = off', current_database());
        EXECUTE format('ALTER ROLE ur_rm_role IN DATABASE %I SET escape_string_warning = off', current_database());
        EXECUTE 'CREATE FUNCTION ur_rm.f_set() RETURNS int LANGUAGE sql SET escape_string_warning = off AS ''SELECT 1''';
        EXECUTE 'CREATE PROCEDURE ur_rm.p_set() LANGUAGE sql SET escape_string_warning = off AS ''SELECT 1''';
    END IF;
    IF m <= 17 THEN
        EXECUTE 'CREATE VIEW ur_rm.v_fn AS SELECT abbrev FROM pg_timezone_abbrevs()';
        EXECUTE 'CREATE FUNCTION ur_rm.f_atomic() RETURNS bigint LANGUAGE sql BEGIN ATOMIC SELECT count(*) FROM pg_timezone_abbrevs(); END';
        EXECUTE 'CREATE FUNCTION ur_rm.f_text() RETURNS bigint LANGUAGE sql AS ''SELECT count(*) FROM pg_timezone_abbrevs()''';
    END IF;
    IF m <= 16 THEN
        EXECUTE 'CREATE TABLE ur_rm.t_def (n bigint DEFAULT pg_stat_get_bgwriter_timed_checkpoints())';
        EXECUTE 'CREATE VIEW ur_rm.v_cols AS SELECT checkpoints_timed, checkpoints_req, buffers_backend FROM pg_stat_bgwriter';
    END IF;
    IF m = 14 THEN
        EXECUTE 'CREATE VIEW ur_rm.v_pinned AS SELECT datname, datlastsysoid FROM pg_database';
    END IF;
    IF m BETWEEN 15 AND 18 THEN
        EXECUTE 'CREATE VIEW ur_rm.v_sub AS SELECT subname, sync_error_count FROM pg_stat_subscription_stats';
    END IF;
END $$;
CREATE VIEW ur_rm.v_ok AS SELECT datname FROM pg_catalog.pg_database;

-- Removed settings.
SELECT is(
    (SELECT string_agg(object, '|' ORDER BY object) FROM upgrade_ready(19) WHERE check_name = 'removed settings' AND state = 'blocking'),
    CASE WHEN (SELECT m FROM ur_major) <= 18
         THEN format('database %s|role ur_rm_role|role ur_rm_role in database %s|ur_rm.f_set()|ur_rm.p_set()', current_database(), current_database()) END,
    'a removed setting stored on a role, a database, a role in a database and a routine is blocking'
);
SELECT is(
    (SELECT string_agg(statement, '|' ORDER BY statement) FROM upgrade_ready_command(19) WHERE check_name = 'removed settings'),
    CASE WHEN (SELECT m FROM ur_major) <= 18
         THEN format('ALTER DATABASE %s RESET escape_string_warning;|ALTER FUNCTION ur_rm.f_set() RESET escape_string_warning;|ALTER PROCEDURE ur_rm.p_set() RESET escape_string_warning;|ALTER ROLE ur_rm_role IN DATABASE %s RESET escape_string_warning;|ALTER ROLE ur_rm_role RESET escape_string_warning;',
                     current_database(), current_database()) END,
    'the command report prints one RESET statement for each stored setting'
);
SELECT ok(
    (SELECT bool_and(detail LIKE '%pg_upgrade --check passes%' AND detail LIKE '%unrecognized configuration parameter%')
       FROM upgrade_ready(19) WHERE check_name = 'removed settings' AND state = 'blocking')
    IS NOT FALSE,
    'the detail says pg_upgrade --check does not catch it and names the restore error'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(18) WHERE check_name = 'removed settings' AND state = 'blocking'),
    0::bigint,
    'a setting removed in 19 is not reported for target 18'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19) WHERE check_name = 'removed settings' AND state = 'clear'),
    CASE WHEN (SELECT m FROM ur_major) <= 18 THEN 0::bigint ELSE 0::bigint END,
    'no clear row while a removed setting is stored'
);

-- Removed catalog functions and columns.
SELECT is(
    (SELECT string_agg(object || '=' || certainty, '|' ORDER BY object) FROM upgrade_ready(19)
      WHERE check_name = 'removed catalog functions and columns' AND state = 'blocking'),
    (SELECT string_agg(o, '|' ORDER BY o) FROM (VALUES
        (16, 'default value for column n of table ur_rm.t_def=certain'),
        (17, 'function ur_rm.f_atomic()=certain'),
        (17, 'rule _RETURN on view ur_rm.v_fn=certain'),
        (16, 'rule _RETURN on view ur_rm.v_cols=certain'),
        (14, 'rule _RETURN on view ur_rm.v_pinned=likely'),
        (18, 'rule _RETURN on view ur_rm.v_sub=certain')) x(top, o)
      WHERE (SELECT m FROM ur_major) <= top
        AND (o NOT LIKE '%v_sub%' OR (SELECT m FROM ur_major) >= 15)),
    'views, a parsed function body and a column default that use removed catalog objects are blocking'
);
SELECT ok(
    (SELECT evidence LIKE '%pg_stat_bgwriter.buffers_backend%' AND evidence LIKE '%pg_stat_bgwriter.checkpoints_req%'
            AND evidence LIKE '%pg_stat_bgwriter.checkpoints_timed%'
            AND (SELECT count(*) FROM upgrade_ready(19) WHERE check_name = 'removed catalog functions and columns' AND object = 'rule _RETURN on view ur_rm.v_cols') = 1
       FROM upgrade_ready(19) WHERE check_name = 'removed catalog functions and columns' AND object = 'rule _RETURN on view ur_rm.v_cols')
    IS NOT FALSE,
    'one row per object lists every removed column it uses'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) WHERE check_name = 'removed catalog functions and columns' AND object LIKE '%v_ok%'),
    'a view on columns that remain is not reported'
);
SELECT is(
    (SELECT string_agg(object || '=' || state || '/' || certainty, '|') FROM upgrade_ready(19)
      WHERE check_name = 'removed catalog functions and columns' AND state = 'review'),
    CASE WHEN (SELECT m FROM ur_major) <= 17 THEN 'ur_rm.f_text()=review/possible' END,
    'a function body kept as text is review: it survives the upgrade and fails when called'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(15) WHERE check_name = 'removed catalog functions and columns' AND object LIKE '%v_cols%'),
    0::bigint,
    'a column removed in 17 is not reported for target 15'
);
SELECT is(
    (SELECT count(*) FROM upgrade_ready(19) WHERE check_name = 'removed catalog functions and columns' AND state = 'clear'),
    0::bigint,
    'no clear row while an object uses something removed'
);

-- Removed contrib extensions: adminpack where this server still ships it.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_available_extensions WHERE name = 'adminpack') THEN
        EXECUTE 'CREATE EXTENSION adminpack';
    END IF;
END $$;
SELECT is(
    (SELECT string_agg(object || '=' || state, '|') FROM upgrade_ready(19) WHERE check_name = 'removed contrib extensions' AND object <> '*'),
    CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'adminpack') THEN 'extension adminpack=blocking' END,
    'an installed adminpack is blocking for target 17 and later'
);
SELECT ok(
    NOT EXISTS (SELECT 1 FROM upgrade_ready(19) r JOIN ur_rm_checks c USING (check_name)
                 WHERE r.object LIKE '%adminpack%' AND r.check_name <> 'removed contrib extensions'),
    'the functions and objects of the adminpack extension are not reported a second time'
);

-- Other connectable databases: not established, never clear.
DROP SCHEMA ur_rm CASCADE;
DO $$ BEGIN
    IF current_setting('server_version_num')::int / 10000 <= 18 THEN
        EXECUTE 'ALTER ROLE ur_rm_role RESET escape_string_warning';
        EXECUTE format('ALTER DATABASE %I RESET escape_string_warning', current_database());
        EXECUTE format('ALTER ROLE ur_rm_role IN DATABASE %I RESET escape_string_warning', current_database());
    END IF;
END $$;
DROP EXTENSION IF EXISTS adminpack;
UPDATE pg_catalog.pg_database d SET datallowconn = s.datallowconn FROM ur_db_save s WHERE d.oid = s.oid;
UPDATE pg_catalog.pg_database SET datallowconn = true WHERE datname = 'template1';
SELECT is(
    (SELECT string_agg(r.state, ',' ORDER BY r.check_name) FROM upgrade_ready(19) r JOIN ur_rm_checks c USING (check_name)
      WHERE r.object NOT LIKE 'setting %'),
    CASE WHEN (SELECT m FROM ur_major) IN (17, 18) THEN 'not established,clear,not established'
         ELSE 'not established,not established,not established' END,
    'with another connectable database the clean checks are not established, not clear (a check with nothing removed in range stays clear)'
);

-- An invalid target gives the one not-established row of every check.
SELECT is(
    (SELECT string_agg(r.state, ',') FROM upgrade_ready(13) r JOIN ur_rm_checks c USING (check_name)),
    'not established,not established,not established',
    'an invalid target is not established'
);

SELECT * FROM finish();
ROLLBACK;
