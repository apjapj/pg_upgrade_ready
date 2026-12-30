-- pg_upgrade_ready 0.3.0: installable skeleton plus Stage 2 catalog checks.
--
-- The extension is pure SQL. It never runs pg_upgrade or pg_upgrade --check, never reads a binary,
-- log, data file or pg_control, and never connects to another database or a target cluster.
-- scripts/check-contract.sh and test/02_negative_contract.sql enforce the negative contract.

DO $floor$
BEGIN
  IF current_setting('server_version_num')::int < 140000 THEN
    RAISE EXCEPTION 'pg_upgrade_ready needs PostgreSQL 14 or later; this is %', current_setting('server_version');
  END IF;
END
$floor$;

-- Every function sets search_path = pg_catalog, pg_temp, and calls the extension's own functions as
-- @extschema@.name. The extension's schema is never searched for a built-in: in a schema where
-- ordinary roles may create objects (public on PostgreSQL 14), a planted function or operator with
-- a built-in's name would otherwise run with the rights of whoever calls a reader.
-- test/12_search_path.sql plants such objects and checks that none runs.
--
-- Reader role: the installer creates a role (the documented name is upgrade_ready_reader) and
-- grants EXECUTE explicitly. The extension creates no role and grants nothing to PUBLIC.
CREATE FUNCTION @extschema@.upgrade_ready_version()
RETURNS text
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT e.extversion
    FROM pg_catalog.pg_extension e
   WHERE e.extname = 'pg_upgrade_ready';
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_version() IS
  'The installed extension version. Read-only; reads the extension catalog.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_version() FROM PUBLIC;

-- Reviewed new pg_catalog input signatures for target major 19, derived by comparing clean 18.7
-- and 19.0 catalogs by function name, kind and input argument types. Each row is a signature a
-- user function could share; no table is created.
CREATE FUNCTION @extschema@.upgrade_ready_new_catalog_functions(
    p_target_major integer
)
RETURNS TABLE (
    function_name text,
    arg_types     text,
    function_kind text
)
LANGUAGE sql
IMMUTABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v.function_name, v.arg_types, v.function_kind
    FROM (VALUES
        ('binary_upgrade_check_logical_slot_pending_wal', 'name,pg_lsn', 'f'),
        ('binary_upgrade_create_conflict_detection_slot', '', 'f'),
        ('btoid8cmp', 'oid8,oid8', 'f'),
        ('btoid8skipsupport', 'internal', 'f'),
        ('btoid8sortsupport', 'internal', 'f'),
        ('bytea', 'uuid', 'f'),
        ('error_on_null', 'anyelement', 'f'),
        ('hashoid8', 'oid8', 'f'),
        ('hashoid8extended', 'oid8,bigint', 'f'),
        ('max', 'oid8', 'a'),
        ('min', 'oid8', 'a'),
        ('multirange_minus_multi', 'anymultirange,anymultirange', 'f'),
        ('oid8', 'oid', 'f'),
        ('oid8eq', 'oid8,oid8', 'f'),
        ('oid8ge', 'oid8,oid8', 'f'),
        ('oid8gt', 'oid8,oid8', 'f'),
        ('oid8in', 'cstring', 'f'),
        ('oid8larger', 'oid8,oid8', 'f'),
        ('oid8le', 'oid8,oid8', 'f'),
        ('oid8lt', 'oid8,oid8', 'f'),
        ('oid8ne', 'oid8,oid8', 'f'),
        ('oid8out', 'oid8', 'f'),
        ('oid8recv', 'internal', 'f'),
        ('oid8send', 'oid8', 'f'),
        ('oid8smaller', 'oid8,oid8', 'f'),
        ('pg_clear_extended_stats', 'text,text,text,text,boolean', 'f'),
        ('pg_get_dsm_registry_allocations', '', 'f'),
        ('pg_get_multixact_stats', '', 'f'),
        ('pg_get_publication_sequences', 'text', 'f'),
        ('pg_get_publication_tables', 'text[],oid', 'f'),
        ('pg_replication_origin_session_setup', 'text,integer', 'f'),
        ('pg_restore_extended_stats', '"any"', 'f'),
        ('pg_stat_get_autovacuum_scores', '', 'f'),
        ('pg_stat_get_function_stat_reset_time', 'oid', 'f'),
        ('pg_stat_get_lock', '', 'f'),
        ('pg_stat_get_recovery', '', 'f'),
        ('pg_stat_get_stat_reset_time', 'oid', 'f'),
        ('random', 'date,date', 'f'),
        ('random', 'timestamp with time zone,timestamp with time zone', 'f'),
        ('random', 'timestamp without time zone,timestamp without time zone', 'f'),
        ('range_minus_multi', 'anyrange,anyrange', 'f'),
        ('regdatabasein', 'cstring', 'f'),
        ('regdatabaseout', 'regdatabase', 'f'),
        ('regdatabaserecv', 'internal', 'f'),
        ('regdatabasesend', 'regdatabase', 'f'),
        ('tid_block', 'tid', 'f'),
        ('tid_offset', 'tid', 'f'),
        ('to_regdatabase', 'text', 'f'),
        ('uuid', 'bytea', 'f')
    ) AS v(function_name, arg_types, function_kind)
   WHERE p_target_major = 19
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_new_catalog_functions(integer) IS
  'Reviewed new PostgreSQL 19 pg_catalog input signatures used by the function-shadowing review row; target 19 only.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_new_catalog_functions(integer) FROM PUBLIC;

-- Collation versions as this server sees them: the recorded version beside the actual one from the
-- operating system or ICU library. PL/pgSQL so the PostgreSQL 15 function
-- pg_database_collation_actual_version() is only called where it exists, and so one collation whose
-- library cannot be loaded becomes a not-established row instead of an error for the whole report.
-- It reads pg_collation (current database) and pg_database (cluster-wide); it changes nothing.
CREATE FUNCTION @extschema@.upgrade_ready_collation_versions()
RETURNS TABLE (
    scope       text,
    object      text,
    provider    text,
    recorded    text,
    actual      text,
    established boolean,
    reason      text
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    c record;
    v text;
BEGIN
    FOR c IN
        SELECT co.oid, n.nspname, co.collname, co.collprovider::text AS prov, co.collversion
          FROM pg_catalog.pg_collation co
          JOIN pg_catalog.pg_namespace n ON n.oid = co.collnamespace
         WHERE co.collversion IS NOT NULL
           AND co.collencoding IN (-1, pg_catalog.pg_char_to_encoding(pg_catalog.getdatabaseencoding()))
         ORDER BY n.nspname, co.collname
    LOOP
        scope := 'collation';
        object := format('%I.%I', c.nspname, c.collname);
        provider := c.prov;
        recorded := c.collversion;
        BEGIN
            v := pg_catalog.pg_collation_actual_version(c.oid);
            actual := v;
            established := v IS NOT NULL;
            reason := CASE WHEN v IS NULL THEN 'the library reports no version for this collation' END;
        EXCEPTION WHEN OTHERS THEN
            actual := NULL;
            established := false;
            reason := format('the actual version could not be read: %s', SQLERRM);
        END;
        RETURN NEXT;
    END LOOP;

    IF pg_catalog.to_regproc('pg_catalog.pg_database_collation_actual_version') IS NULL THEN
        scope := 'database';
        object := 'database default collations';
        provider := NULL;
        recorded := NULL;
        actual := NULL;
        established := false;
        reason := 'PostgreSQL 14 records no database collation version; datcollversion and pg_database_collation_actual_version() arrive in 15';
        RETURN NEXT;
        RETURN;
    END IF;

    FOR c IN
        EXECUTE $q$
            SELECT d.oid, d.datname, (pg_catalog.to_jsonb(d) ->> 'datlocprovider') AS prov,
                   (pg_catalog.to_jsonb(d) ->> 'datcollversion') AS collversion
              FROM pg_catalog.pg_database d
             WHERE (pg_catalog.to_jsonb(d) ->> 'datcollversion') IS NOT NULL
             ORDER BY d.datname
        $q$
    LOOP
        scope := 'database';
        object := format('database %I', c.datname);
        provider := c.prov;
        recorded := c.collversion;
        BEGIN
            EXECUTE 'SELECT pg_catalog.pg_database_collation_actual_version($1)' INTO v USING c.oid;
            actual := v;
            established := v IS NOT NULL;
            reason := CASE WHEN v IS NULL THEN 'the library reports no version for this database default collation' END;
        EXCEPTION WHEN OTHERS THEN
            actual := NULL;
            established := false;
            reason := format('the actual version could not be read: %s', SQLERRM);
        END;
        RETURN NEXT;
    END LOOP;
END;
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_collation_versions() IS
  'Recorded and actual collation versions on this server: collations in the current database and every database default (15+). A version that cannot be read is not established. Read only.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_collation_versions() FROM PUBLIC;

-- Roles that still store an md5 password hash. pg_authid is readable only by a superuser, and a SQL
-- function that names it fails for anyone else, so this PL/pgSQL helper checks the privilege first
-- and returns one not-established row instead. It returns role names only, never a hash.
CREATE FUNCTION @extschema@.upgrade_ready_md5_roles()
RETURNS TABLE (
    rolname     text,
    established boolean,
    reason      text
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
    IF NOT pg_catalog.has_table_privilege('pg_catalog.pg_authid', 'SELECT') THEN
        rolname := NULL;
        established := false;
        reason := 'pg_authid is readable only by a superuser; the caller cannot see which roles store an md5 password';
        RETURN NEXT;
        RETURN;
    END IF;
    RETURN QUERY EXECUTE
        $q$SELECT a.rolname::text, true, NULL::text
             FROM pg_catalog.pg_authid a
            WHERE a.rolpassword LIKE 'md5%'
            ORDER BY a.rolname$q$;
END;
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_md5_roles() IS
  'Roles whose stored password is an md5 hash (names only), or one not-established row when the caller cannot read pg_authid.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_md5_roles() FROM PUBLIC;

-- Relations in the current database with no planner statistics, and extended statistics objects
-- with no data, for the after report. pg_upgrade carries no planner statistics up to target 17,
-- carries table and column statistics but not the data of CREATE STATISTICS objects to 18, and
-- carries both to 19 (measured with real pg_upgrade runs, 14 and 17 to 17, 18 and 19). Tables are
-- seen through pg_stats, which shows only columns the caller may read, so a table the caller cannot
-- SELECT is counted as not established. Extended statistics data (pg_statistic_ext_data) is
-- readable only by a superuser; it is read dynamically, only when readable, so that a reader
-- without that right gets one not-established row instead of a permission error.
CREATE FUNCTION @extschema@.upgrade_ready_missing_statistics()
RETURNS TABLE (
    kind        text,
    nspname     name,
    relname     name,
    relkind     "char",
    stxnspname  name,
    stxname     name,
    relpages    integer,
    established boolean,
    reason      text
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    v_hidden bigint;
    v_objects bigint;
BEGIN
    -- A relation with columns, not known to be empty (reltuples 0 means analysed and empty, which
    -- records no column statistics), readable by the caller, with no pg_stats row at all.
    RETURN QUERY
        SELECT 'table'::text, n.nspname, c.relname, c.relkind, NULL::name, NULL::name, c.relpages, true, NULL::text
          FROM pg_catalog.pg_class c
          JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
         WHERE c.relkind IN ('r', 'm', 'p')
           AND c.relnatts OPERATOR(pg_catalog.>) 0
           AND c.reltuples OPERATOR(pg_catalog.<>) 0
           AND n.nspname NOT IN ('pg_catalog', 'information_schema')
           AND n.nspname NOT LIKE 'pg_toast%'
           AND n.nspname NOT LIKE 'pg_temp%'
           AND pg_catalog.has_table_privilege(c.oid, 'SELECT')
           AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_stats s
                            WHERE s.schemaname OPERATOR(pg_catalog.=) n.nspname
                              AND s.tablename OPERATOR(pg_catalog.=) c.relname)
         ORDER BY c.relpages DESC, n.nspname, c.relname;

    SELECT pg_catalog.count(*) INTO v_hidden
      FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE c.relkind IN ('r', 'm', 'p')
       AND c.relnatts OPERATOR(pg_catalog.>) 0
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
       AND NOT pg_catalog.has_table_privilege(c.oid, 'SELECT');
    IF v_hidden OPERATOR(pg_catalog.>) 0 THEN
        kind := 'table'; nspname := NULL; relname := NULL; relkind := NULL; stxnspname := NULL; stxname := NULL; relpages := NULL;
        established := false;
        reason := pg_catalog.format('%s table%s in this database cannot be read by this role, and pg_statistic shows only columns the caller may read (pg_stats)',
                                    v_hidden, CASE WHEN v_hidden OPERATOR(pg_catalog.=) 1 THEN '' ELSE 's' END);
        RETURN NEXT;
    END IF;

    SELECT pg_catalog.count(*) INTO v_objects
      FROM pg_catalog.pg_statistic_ext x
      JOIN pg_catalog.pg_class c ON c.oid = x.stxrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_temp%';
    IF v_objects OPERATOR(pg_catalog.=) 0 THEN
        RETURN;
    END IF;
    IF NOT pg_catalog.has_table_privilege('pg_catalog.pg_statistic_ext_data', 'SELECT') THEN
        kind := 'extended'; nspname := NULL; relname := NULL; relkind := NULL; stxnspname := NULL; stxname := NULL; relpages := NULL;
        established := false;
        reason := pg_catalog.format('%s extended statistics object%s exist here, and pg_statistic_ext_data, which holds their data, is readable only by a superuser',
                                    v_objects, CASE WHEN v_objects OPERATOR(pg_catalog.=) 1 THEN '' ELSE 's' END);
        RETURN NEXT;
        RETURN;
    END IF;
    -- An object with no data (no row, or on 14 an empty row that CREATE STATISTICS makes), on a table that has column statistics (a table without any is
    -- already listed above, and its ANALYZE builds the object too).
    RETURN QUERY EXECUTE
        $q$SELECT 'extended'::text, n.nspname, c.relname, c.relkind, sn.nspname, x.stxname, c.relpages, true, NULL::text
             FROM pg_catalog.pg_statistic_ext x
             JOIN pg_catalog.pg_namespace sn ON sn.oid = x.stxnamespace
             JOIN pg_catalog.pg_class c ON c.oid = x.stxrelid
             JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
              AND n.nspname NOT LIKE 'pg_temp%'
              AND c.reltuples OPERATOR(pg_catalog.<>) 0
              AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_statistic_ext_data d
                               WHERE d.stxoid OPERATOR(pg_catalog.=) x.oid
                                 AND (d.stxdndistinct IS NOT NULL OR d.stxddependencies IS NOT NULL
                                      OR d.stxdmcv IS NOT NULL OR d.stxdexpr IS NOT NULL))
              AND EXISTS (SELECT 1 FROM pg_catalog.pg_statistic st
                           WHERE st.starelid OPERATOR(pg_catalog.=) c.oid)
            ORDER BY n.nspname, c.relname, x.stxname$q$;
END;
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_missing_statistics() IS
  'Relations in the current database with no planner statistics, and extended statistics objects with no data, for the after report; not-established rows for what this role cannot read. Names only.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_missing_statistics() FROM PUBLIC;

-- Relations in the current UTF8 database whose stored expressions depend on Unicode character
-- semantics: pg_upgrade's check_for_unicode_update() query. Constraints, index expressions and
-- predicates, partition keys and materialized views that call normalize(), unicode_assigned(),
-- unicode_version() or is_normalized(), or collation-aware functions and operators under a builtin
-- C.UTF-8 or PG_UNICODE_FAST collation. The 17+ catalog columns are read through to_jsonb so the
-- function installs on 14 to 16. Used by the before report and by upgrade_ready_after().
CREATE FUNCTION @extschema@.upgrade_ready_unicode_objects()
RETURNS TABLE (nspname name, relname name, relkind "char")
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
SET jit = off
AS $fn$
WITH collations(collid) AS (
    SELECT co.oid FROM pg_catalog.pg_collation co
     WHERE co.collprovider = 'b'
       AND (pg_catalog.to_jsonb(co) ->> 'colllocale') IN ('C.UTF-8', 'PG_UNICODE_FAST')
    UNION
    SELECT 'pg_catalog.default'::pg_catalog.regcollation::oid FROM pg_catalog.pg_database d
     WHERE d.datname = pg_catalog.current_database()
       AND (pg_catalog.to_jsonb(d) ->> 'datlocprovider') = 'b'
       AND (pg_catalog.to_jsonb(d) ->> 'datlocale') IN ('C.UTF-8', 'PG_UNICODE_FAST')
),
functions(procid) AS (
    SELECT pr.oid FROM pg_catalog.pg_proc pr
     WHERE pr.proname IN ('normalize', 'unicode_assigned', 'unicode_version', 'is_normalized')
       AND pr.pronamespace = 'pg_catalog'::pg_catalog.regnamespace
),
coll_operators(operid, procid, collid) AS (
    SELECT o.oid, o.oprcode, collid FROM pg_catalog.pg_operator o, collations
     WHERE o.oprname IN ('~', '~*', '!~', '!~*', '~~*', '!~~*')
       AND o.oprnamespace = 'pg_catalog'::pg_catalog.regnamespace
       AND o.oprright = 'pg_catalog.text'::pg_catalog.regtype
),
coll_functions(procid, collid) AS (
    SELECT pr.oid, collid FROM pg_catalog.pg_proc pr, collations
     WHERE pr.pronamespace = 'pg_catalog'::pg_catalog.regnamespace
       AND ((pr.proname IN ('lower', 'initcap', 'upper', 'casefold') AND pr.pronargs = 1
             AND pr.proargtypes[0] = 'pg_catalog.text'::pg_catalog.regtype)
         OR (pr.proname = 'substring' AND pr.pronargs = 2
             AND pr.proargtypes[0] = 'pg_catalog.text'::pg_catalog.regtype
             AND pr.proargtypes[1] = 'pg_catalog.text'::pg_catalog.regtype)
         OR pr.proname LIKE 'regexp_%')
    UNION
    SELECT procid, collid FROM coll_operators
),
patterns(p) AS (
    SELECT '{FUNCEXPR :funcid ' || procid::text || '[ }]' FROM functions
    UNION
    SELECT '{OPEXPR :opno ' || operid::text || ' (:\w+ \w+ )*' || ':inputcollid ' || collid::text || '[ }]' FROM coll_operators
    UNION
    SELECT '{FUNCEXPR :funcid ' || procid::text || ' (:\w+ \w+ )*' || ':inputcollid ' || collid::text || '[ }]' FROM coll_functions
)
SELECT DISTINCT n.nspname, c.relname, c.relkind
  FROM (
      SELECT conrelid FROM pg_catalog.pg_constraint, patterns WHERE conbin::text ~ p
      UNION
      SELECT indexrelid FROM pg_catalog.pg_index, patterns WHERE indexprs::text ~ p OR indpred::text ~ p
      UNION
      SELECT partrelid FROM pg_catalog.pg_partitioned_table, patterns WHERE partexprs::text ~ p
      UNION
      SELECT ev_class FROM pg_catalog.pg_rewrite, pg_catalog.pg_class, patterns
       WHERE ev_class = pg_class.oid AND relkind = 'm' AND ev_action::text ~ p
  ) s(reloid)
  JOIN pg_catalog.pg_class c ON c.oid = s.reloid
  JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
  JOIN pg_catalog.pg_database d ON d.datname = pg_catalog.current_database()
 WHERE d.encoding = pg_catalog.pg_char_to_encoding('UTF8')
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_unicode_objects() IS
  'Relations in the current UTF8 database whose stored expressions depend on Unicode character semantics (pg_upgrade''s check_for_unicode_update query).';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_unicode_objects() FROM PUBLIC;

-- Stage 2: the before report. It reads the current database's catalog plus the cluster-wide
-- catalogs and settings visible to the caller. It never runs pg_upgrade or pg_upgrade --check,
-- never opens another database connection, and never reads a target cluster. Database-scoped
-- checks say so when other connectable databases exist; cluster-wide checks say they are
-- cluster-wide. The output never says "ready"; pg_upgrade --check is the authority for both clusters.
CREATE FUNCTION @extschema@.upgrade_ready(
    p_target_major integer
)
RETURNS TABLE (
    check_name text,
    object     text,
    state      text,
    detail     text,
    evidence   text,
    certainty  text,
    act        text,
    cost       text,
    risk       text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
-- The catalog query is small, but its estimated cost passes jit_above_cost; on a server with JIT
-- on, compiling it took about four seconds of a four-second run on PostgreSQL 14. Off for this call.
SET jit = off
AS $fn$
WITH RECURSIVE params AS (
    SELECT current_setting('server_version_num')::integer / 10000 AS cur_major,
           p_target_major AS target_major,
           (p_target_major IS NOT NULL
            AND p_target_major BETWEEN 15 AND 19
            AND p_target_major > current_setting('server_version_num')::integer / 10000) AS valid
),
check_names(check_name) AS (
    VALUES ('unsupported reg* columns'), ('invalid indexes'),
           ('logical replication slots'), ('checksums'),
           ('btree_gist inet/cidr indexes'),
           ('CR/LF in database, role, tablespace names'),
           ('prepared transactions'), ('database connection settings'),
           ('pg_catalog function shadowing'),
           ('full-text Snowball stemmer change'),
           ('full-text/pg_trgm locale-provider classification'),
           ('changed column types'), ('system-defined composite types'),
           ('child-table NOT NULL inheritance'),
           ('extension builds and pending updates'), ('collation version drift'),
           ('locale and encoding'), ('Unicode-sensitive objects'),
           ('control data and build compatibility'), ('md5 passwords'),
           ('planner statistics'), ('column options and target minor release'),
           ('removed settings'), ('removed catalog functions and columns'),
           ('removed contrib extensions')
),
other_db AS (
    SELECT count(*)::bigint AS n
      FROM pg_catalog.pg_database d
     WHERE d.datallowconn
       AND d.datname <> pg_catalog.current_database()
),

new_catalog_functions AS (
    SELECT n.function_name, n.arg_types, n.function_kind
      FROM @extschema@.upgrade_ready_new_catalog_functions((SELECT target_major FROM params)) n
),
user_functions AS (
    SELECT n.nspname, p.proname, p.prokind,
           coalesce((SELECT string_agg(pg_catalog.format_type(x, NULL), ',' ORDER BY ord)
                       FROM unnest(p.proargtypes) WITH ORDINALITY AS u(x, ord)), '') AS arg_types,
           ext.extname AS extension_name
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      LEFT JOIN LATERAL (
          SELECT e.extname::text AS extname
            FROM pg_catalog.pg_depend d
            JOIN pg_catalog.pg_extension e ON e.oid = d.refobjid
           WHERE d.classid = 'pg_catalog.pg_proc'::regclass
             AND d.objid = p.oid
             AND d.refclassid = 'pg_catalog.pg_extension'::regclass
             AND d.deptype = 'e'
           LIMIT 1
      ) ext ON true
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
       AND p.prokind IN ('f', 'a', 'w')
),
shadowed AS (
    SELECT u.nspname, u.proname, u.prokind, u.arg_types, u.extension_name,
           format('%I.%I(%s)', u.nspname, u.proname, u.arg_types) AS signature
      FROM user_functions u
      JOIN new_catalog_functions n
        ON n.function_name = u.proname
       AND n.arg_types = u.arg_types
),
tsvector_columns AS (
    SELECT n.nspname, c.relname, a.attname
      FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE a.attnum > 0 AND NOT a.attisdropped
       AND a.atttypid = 'pg_catalog.tsvector'::regtype
       AND c.relkind IN ('r', 'p', 'm', 'f')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
fulltext_indexes AS (
    SELECT DISTINCT n.nspname, i.relname AS index_name, am.amname AS access_method
      FROM pg_catalog.pg_index x
      JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = i.relnamespace
      JOIN pg_catalog.pg_am am ON am.oid = i.relam
      JOIN pg_catalog.pg_opclass oc ON oc.oid = ANY(x.indclass) AND oc.opcmethod = i.relam
     WHERE am.amname IN ('gin', 'gist')
       AND oc.opcname = 'tsvector_ops'
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
trgm_indexes AS (
    SELECT DISTINCT n.nspname, i.relname AS index_name, am.amname AS access_method,
           oc.opcname
      FROM pg_catalog.pg_index x
      JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = i.relnamespace
      JOIN pg_catalog.pg_am am ON am.oid = i.relam
      JOIN pg_catalog.pg_opclass oc ON oc.oid = ANY(x.indclass) AND oc.opcmethod = i.relam
     WHERE am.amname IN ('gin', 'gist')
       AND oc.opcname IN ('gin_trgm_ops', 'gist_trgm_ops')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
fulltext_exposure AS (
    SELECT 'stored tsvector column'::text AS object_kind,
           format('%I.%I.%I', c.nspname, c.relname, c.attname) AS object,
           format('table=%I.%I column=%I', c.nspname, c.relname, c.attname) AS object_evidence,
           NULL::text AS access_method
      FROM tsvector_columns c
    UNION ALL
    SELECT 'full-text index', format('%I.%I', i.nspname, i.index_name),
           format('index=%I.%I opclass=tsvector_ops', i.nspname, i.index_name), i.access_method
      FROM fulltext_indexes i
),
classified_exposure AS (
    SELECT * FROM fulltext_exposure
    UNION ALL
    SELECT 'pg_trgm index', format('%I.%I', i.nspname, i.index_name),
           format('index=%I.%I opclass=%s', i.nspname, i.index_name, i.opcname), i.access_method
      FROM trgm_indexes i
),
db_locale AS (
    SELECT d.datname,
           coalesce(to_jsonb(d) ->> 'datlocprovider',
                    CASE WHEN coalesce(to_jsonb(d) ->> 'daticulocale', '') <> '' THEN 'i' ELSE 'c' END) AS locprovider,
           coalesce(to_jsonb(d) ->> 'datlocale', to_jsonb(d) ->> 'daticulocale') AS provider_locale,
           to_jsonb(d) ->> 'datctype' AS datctype
      FROM pg_catalog.pg_database d
     WHERE d.datname = pg_catalog.current_database()
),
provider_exposed AS (
    SELECT db.datname, db.locprovider, db.provider_locale, db.datctype,
           (db.locprovider IN ('b', 'i')
            AND db.provider_locale IS NOT NULL
            AND db.datctype IS NOT NULL
            AND db.provider_locale <> db.datctype) AS exposed
      FROM db_locale db
),
base_types(oid, path) AS (
    SELECT t.oid, ARRAY[t.oid]
      FROM pg_catalog.pg_type t
      JOIN pg_catalog.pg_namespace n ON n.oid = t.typnamespace
     WHERE n.nspname = 'pg_catalog'
       AND t.typname IN ('regcollation', 'regconfig', 'regdictionary', 'regnamespace',
                         'regoper', 'regoperator', 'regproc', 'regprocedure')
),
unsupported(oid, path) AS (
    SELECT oid, path FROM base_types
    UNION ALL
    SELECT t.oid, u.path || t.oid
      FROM pg_catalog.pg_type t
      JOIN unsupported u ON (
          t.typbasetype = u.oid
          OR t.typelem = u.oid
          OR EXISTS (
              SELECT 1 FROM pg_catalog.pg_range r
               WHERE (r.rngsubtype = u.oid OR r.rngmultitypid = u.oid)
                 AND (r.rngtypid = t.oid OR r.rngmultitypid = t.oid)
          )
          OR (t.typrelid <> 0 AND EXISTS (
              SELECT 1 FROM pg_catalog.pg_attribute a
               WHERE a.attrelid = t.typrelid
                 AND a.attnum > 0 AND NOT a.attisdropped
                 AND a.atttypid = u.oid
          ))
      )
     WHERE NOT t.oid = ANY(u.path)
),
reg_columns AS (
    SELECT n.nspname, c.relname, a.attname, a.atttypid,
           pg_catalog.format_type(a.atttypid, a.atttypmod) AS type_name
      FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE a.attnum > 0 AND NOT a.attisdropped
       AND a.atttypid IN (SELECT oid FROM unsupported)
       AND c.relkind IN ('r', 'p', 'm', 'f')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
-- Data type usage, the way pg_upgrade's check_for_data_types_usage() walks it: seed types, then
-- domains, arrays, composite row types and ranges over any type found so far. Two seeds:
--   aclitem    its on-disk format changed in PostgreSQL 16; pg_upgrade checks old clusters up to 15.
--   composite  system-defined composite types (OID below 16384, or information_schema), whose OIDs
--              are not stable across majors; pg_upgrade checks every old cluster.
dt_types(check_key, oid) AS (
    SELECT 'aclitem'::text, 'pg_catalog.aclitem'::pg_catalog.regtype::oid
      FROM params p
     WHERE p.valid AND p.cur_major <= 15
    UNION ALL
    SELECT 'composite'::text, t.oid
      FROM pg_catalog.pg_type t
      LEFT JOIN pg_catalog.pg_namespace n ON n.oid = t.typnamespace
     WHERE t.typtype = 'c' AND (t.oid < 16384 OR n.nspname = 'information_schema')
       AND (SELECT p.valid FROM params p)
    UNION
    SELECT * FROM (
        WITH x AS (SELECT check_key, oid FROM dt_types)
        SELECT x.check_key, t.oid FROM pg_catalog.pg_type t, x
         WHERE t.typbasetype = x.oid AND t.typtype = 'd'
        UNION ALL
        SELECT x.check_key, t.oid FROM pg_catalog.pg_type t, x
         WHERE t.typelem = x.oid AND t.typtype = 'b'
        UNION ALL
        SELECT x.check_key, t.oid
          FROM pg_catalog.pg_type t, pg_catalog.pg_class c, pg_catalog.pg_attribute a, x
         WHERE t.typtype = 'c' AND t.oid = c.reltype AND c.oid = a.attrelid
           AND NOT a.attisdropped AND a.atttypid = x.oid
        UNION ALL
        SELECT x.check_key, t.oid FROM pg_catalog.pg_type t, pg_catalog.pg_range r, x
         WHERE t.typtype = 'r' AND r.rngtypid = t.oid AND r.rngsubtype = x.oid
    ) dt_step
),
-- Stored columns of those types, with pg_upgrade's relation kinds (table, materialized view,
-- index) and schema exclusions.
dt_columns AS (
    SELECT DISTINCT d.check_key, n.nspname, c.relname, c.relkind, a.attname,
           pg_catalog.format_type(a.atttypid, a.atttypmod) AS type_name
      FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      JOIN dt_types d ON d.oid = a.atttypid
     WHERE NOT a.attisdropped
       AND c.relkind IN ('r', 'm', 'i')
       AND n.nspname !~ '^pg_temp_'
       AND n.nspname !~ '^pg_toast_temp_'
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
),
-- A child column that lacks the NOT NULL its inheritance parent has. The target 18 and later
-- pg_upgrade checks old clusters up to 17 (check_for_not_null_inheritance()); the query is its own.
notnull_gaps AS (
    SELECT nc.nspname, cc.relname, ac.attname, pc.relname AS parent_name, np.nspname AS parent_nspname
      FROM pg_catalog.pg_inherits i
      JOIN pg_catalog.pg_attribute ac ON ac.attrelid = i.inhrelid
      JOIN pg_catalog.pg_attribute ap ON ap.attrelid = i.inhparent AND ap.attname = ac.attname
      JOIN pg_catalog.pg_class cc ON cc.oid = i.inhrelid
      JOIN pg_catalog.pg_namespace nc ON nc.oid = cc.relnamespace
      JOIN pg_catalog.pg_class pc ON pc.oid = i.inhparent
      JOIN pg_catalog.pg_namespace np ON np.oid = pc.relnamespace
      JOIN params p ON p.valid AND p.cur_major <= 17 AND p.target_major >= 18
     WHERE ap.attnum > 0 AND ap.attnotnull AND NOT ac.attnotnull
),
-- Installed extensions in the current database beside this cluster's available packages.
ext_state AS (
    SELECT e.extname, e.extversion, a.default_version, (a.name IS NOT NULL) AS available
      FROM pg_catalog.pg_extension e
      LEFT JOIN pg_catalog.pg_available_extensions a ON a.name = e.extname
     WHERE e.extname <> 'plpgsql'
),
coll_versions AS (
    SELECT * FROM @extschema@.upgrade_ready_collation_versions()
     WHERE (SELECT p.valid FROM params p)
),
db_locales AS (
    SELECT d.datname,
           pg_catalog.pg_encoding_to_char(d.encoding) AS encoding_name,
           coalesce(pg_catalog.to_jsonb(d) ->> 'datlocprovider', 'c') AS locprovider,
           d.datcollate, d.datctype,
           coalesce(pg_catalog.to_jsonb(d) ->> 'datlocale', pg_catalog.to_jsonb(d) ->> 'daticulocale') AS provider_locale
      FROM pg_catalog.pg_database d
),
-- The Unicode version each PostgreSQL major bundles (src/include/common/unicode_version.h); it does
-- not change within a major. The builtin provider and unicode_version() arrive in 17.
unicode_versions(major, version) AS (
    VALUES (17, '15.1'), (18, '16.0'), (19, '17.0')
),
unicode_pair AS (
    SELECT (SELECT u.version FROM unicode_versions u WHERE u.major = p.cur_major) AS source_unicode,
           (SELECT u.version FROM unicode_versions u WHERE u.major = p.target_major) AS target_unicode
      FROM params p
     WHERE p.valid AND p.cur_major >= 17
),
-- pg_upgrade's check_for_unicode_update() query, with the 17+ catalog columns read through
-- to_jsonb so the function still installs on 14 to 16: expressions in constraints, indexes,
-- partition keys and materialized views that use Unicode-dependent functions, or collation-aware
-- functions and operators under a builtin C.UTF-8 or PG_UNICODE_FAST collation.
unicode_objects AS (
    SELECT o.nspname, o.relname, o.relkind FROM @extschema@.upgrade_ready_unicode_objects() o
     WHERE EXISTS (SELECT 1 FROM unicode_pair u WHERE u.source_unicode IS DISTINCT FROM u.target_unicode)
),
-- Build settings visible as read-only server settings; pg_upgrade compares these, and more, in
-- pg_control. Only this cluster's side is visible.
control_settings AS (
    SELECT string_agg(format('%s=%s', s.name, s.setting), ' ' ORDER BY s.name) AS settings
      FROM pg_catalog.pg_settings s
     WHERE s.name IN ('block_size', 'wal_block_size', 'wal_segment_size', 'segment_size',
                      'max_identifier_length', 'max_index_keys', 'integer_datetimes', 'data_checksums')
),
md5_roles AS (
    SELECT * FROM @extschema@.upgrade_ready_md5_roles()
     WHERE (SELECT p.valid AND p.target_major >= 18 FROM params p)
),
invalid_indexes AS (
    SELECT n.nspname, i.relname AS index_name, c.relname AS table_name,
           x.indisvalid, x.indisready, x.indislive
      FROM pg_catalog.pg_index x
      JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
      JOIN pg_catalog.pg_class c ON c.oid = x.indrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = i.relnamespace
     WHERE (NOT x.indisvalid OR NOT x.indisready OR NOT x.indislive)
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
gist_inet_indexes AS (
    SELECT n.nspname, i.relname AS index_name, t.relname AS table_name,
           oc.opcname, oc.opcdefault
      FROM pg_catalog.pg_opclass oc
      JOIN pg_catalog.pg_index x ON oc.oid = ANY(x.indclass)
      JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
      JOIN pg_catalog.pg_class t ON t.oid = x.indrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = i.relnamespace
     WHERE oc.opcmethod = (SELECT a.oid FROM pg_catalog.pg_am a WHERE a.amname = 'gist')
       AND oc.opcname IN ('gist_inet_ops', 'gist_cidr_ops')
       AND oc.opcdefault
),
bad_names AS (
    SELECT x.objtype, x.objname,
           replace(replace(x.objname, chr(13), E'\\r'), chr(10), E'\\n') AS display_name
      FROM (
          SELECT 'database'::text AS objtype, d.datname AS objname
            FROM pg_catalog.pg_database d
          UNION ALL
          SELECT 'role'::text, r.rolname
            FROM pg_catalog.pg_roles r
          UNION ALL
          SELECT 'tablespace'::text, t.spcname
            FROM pg_catalog.pg_tablespace t
      ) x
     WHERE position(chr(13) in x.objname) > 0
        OR position(chr(10) in x.objname) > 0
),
prepared AS (
    SELECT p.gid, p.owner, p.database, p.prepared
      FROM pg_catalog.pg_prepared_xacts p
),
bad_conn AS (
    SELECT d.datname, d.datallowconn, d.datconnlimit,
           concat_ws('; ',
               CASE WHEN d.datname = 'template0' AND d.datallowconn
                    THEN 'template0 allows connections' END,
               CASE WHEN d.datname <> 'template0' AND NOT d.datallowconn
                    THEN 'non-template0 database does not allow connections' END,
               CASE WHEN d.datname <> 'template0' AND d.datconnlimit = -2
                    THEN 'non-template0 database has datconnlimit = -2' END
           ) AS reason,
           concat_ws(' ',
               CASE WHEN d.datname <> 'template0' AND NOT d.datallowconn
                    THEN format('ALTER DATABASE %I ALLOW_CONNECTIONS true;', d.datname) END,
               CASE WHEN d.datname <> 'template0' AND d.datconnlimit = -2
                    THEN format('ALTER DATABASE %I CONNECTION LIMIT -1;', d.datname) END,
               CASE WHEN d.datname = 'template0' AND d.datallowconn
                    THEN 'ALTER DATABASE template0 ALLOW_CONNECTIONS false;' END
           ) AS act
      FROM pg_catalog.pg_database d
     WHERE (d.datname = 'template0' AND d.datallowconn)
        OR (d.datname <> 'template0' AND (NOT d.datallowconn OR d.datconnlimit = -2))
),
logical_slots AS (
    SELECT s.slot_name, s.plugin, s.database, s.active
      FROM pg_catalog.pg_replication_slots s
     WHERE s.slot_type = 'logical'
),
checksum AS (
    SELECT (SELECT s.setting FROM pg_catalog.pg_settings s
             WHERE s.name = 'data_checksums') AS old_checksums
),
-- Extended statistics objects on user tables: target 18 carries their definition, not their data.
ext_stat_objects AS (
    SELECT sn.nspname AS stat_schema, x.stxname, n.nspname, c.relname
      FROM pg_catalog.pg_statistic_ext x
      JOIN pg_catalog.pg_namespace sn ON sn.oid = x.stxnamespace
      JOIN pg_catalog.pg_class c ON c.oid = x.stxrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_temp%'
),
user_tables AS (
    SELECT count(*)::bigint AS n
      FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE c.relkind IN ('r', 'm', 'p')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
-- Column options in the current database. The PostgreSQL releases of 2026-11-12 (14.25, 15.20,
-- 16.16, 17.12, 18.7 and 19.0; CVE-2026-6460) store a version for every column created or altered
-- on them in pg_attribute.attoptions, under the internal key pg_attver. Measured with real
-- pg_upgrade: pg_dump of the new major writes it back as ALTER TABLE ... SET (pg_attver=...) for
-- tables, partitioned tables, materialized views and foreign tables (not views, composite types or
-- indexes), and a new server from before those releases rejects it while it restores the schema,
-- after pg_upgrade --check has passed. Released servers know only n_distinct and
-- n_distinct_inherited as column options (reloptions.c, 14 to 19); any other key was written by a
-- different build.
attver_columns AS (
    SELECT n.nspname, c.relname, a.attname
      FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE a.attnum > 0 AND NOT a.attisdropped
       AND a.attoptions IS NOT NULL
       AND c.relkind IN ('r', 'p', 'm', 'f')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
       AND EXISTS (SELECT 1 FROM unnest(a.attoptions) o
                    WHERE pg_catalog.split_part(o, '=', 1) = 'pg_attver')
),
attver_summary AS (
    SELECT count(*)::bigint AS n_columns,
           count(DISTINCT (ac.nspname, ac.relname))::bigint AS n_relations,
           (SELECT string_agg(format('%I.%I', e.nspname, e.relname), ', ' ORDER BY e.nspname, e.relname)
              FROM (SELECT DISTINCT x.nspname, x.relname FROM attver_columns x
                     ORDER BY x.nspname, x.relname LIMIT 3) e) AS examples
      FROM attver_columns ac
),
attver_floor AS (
    SELECT CASE p.target_major
               WHEN 15 THEN '15.20' WHEN 16 THEN '16.16' WHEN 17 THEN '17.12'
               WHEN 18 THEN '18.7' WHEN 19 THEN '19.0'
           END AS release
      FROM params p
),
unknown_column_options AS (
    SELECT n.nspname, c.relname, c.relkind, a.attname,
           pg_catalog.split_part(o, '=', 1) AS option_name
      FROM pg_catalog.pg_attribute a
      JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      CROSS JOIN LATERAL unnest(a.attoptions) o
     WHERE a.attnum > 0 AND NOT a.attisdropped
       AND a.attoptions IS NOT NULL
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
       AND pg_catalog.split_part(o, '=', 1) NOT IN ('n_distinct', 'n_distinct_inherited', 'pg_attver')
),
-- Things a later major removed: settings, catalog functions, catalog columns and contrib
-- extensions. Derived by comparing clean 14.25, 15.20, 16.16, 17.12, 18.7 and 19.0 catalogs
-- (pg_settings, pg_proc input signatures that no longer resolve, pg_catalog and
-- information_schema columns, pg_available_extensions), and measured with real pg_upgrade runs:
-- a removed setting stored on a role, database or function, or a view, rule, default, constraint,
-- index expression, policy, trigger condition or BEGIN ATOMIC body that uses a removed function or
-- column, passes pg_upgrade --check and fails while the schema is restored; a removed contrib
-- extension stops pg_upgrade --check ("presence of required libraries"). ssl_ecdh_curve is still
-- accepted as an alias and is not listed.
removed_items(kind, item, removed_in, replacement) AS (
    VALUES
        ('setting', 'stats_temp_directory', 15, 'none; statistics live in shared memory from 15'),
        ('setting', 'force_parallel_mode', 16, 'debug_parallel_query'),
        ('setting', 'promote_trigger_file', 16, 'pg_ctl promote or pg_promote()'),
        ('setting', 'vacuum_defer_cleanup_age', 16, 'hot_standby_feedback or a replication slot'),
        ('setting', 'db_user_namespace', 17, 'none'),
        ('setting', 'old_snapshot_threshold', 17, 'none'),
        ('setting', 'trace_recovery_messages', 17, 'none'),
        ('setting', 'extension_destdir', 18, 'extension_control_path (extension_destdir came from the Debian and Ubuntu packages)'),
        ('setting', 'escape_string_warning', 19, 'none'),
        ('setting', 'io_workers', 19, 'io_min_workers and io_max_workers'),
        ('function', 'pg_start_backup(text,boolean,boolean)', 15, 'pg_backup_start(text, boolean)'),
        ('function', 'pg_stop_backup()', 15, 'pg_backup_stop(boolean)'),
        ('function', 'pg_stop_backup(boolean,boolean)', 15, 'pg_backup_stop(boolean)'),
        ('function', 'pg_is_in_backup()', 15, 'none; exclusive backup mode was removed'),
        ('function', 'pg_backup_start_time()', 15, 'none; exclusive backup mode was removed'),
        ('function', 'close_lb(line,box)', 15, 'none'),
        ('function', 'close_sl(lseg,line)', 15, 'none'),
        ('function', 'dist_bl(box,line)', 15, 'none'),
        ('function', 'dist_lb(line,box)', 15, 'none'),
        ('function', 'path_center(path)', 15, 'none'),
        ('function', 'point(path)', 15, 'none'),
        ('function', 'interval_accum(interval[],interval)', 17, 'none; internal support of avg(interval) and sum(interval)'),
        ('function', 'interval_accum_inv(interval[],interval)', 17, 'none; internal support of avg(interval) and sum(interval)'),
        ('function', 'interval_avg(interval[])', 17, 'none; internal support of avg(interval)'),
        ('function', 'interval_combine(interval[],interval[])', 17, 'none; internal support of avg(interval) and sum(interval)'),
        ('function', 'pg_read_file_old(text,bigint,bigint)', 17, 'pg_read_file(text, bigint, bigint)'),
        ('function', 'pg_rotate_logfile_old()', 17, 'pg_rotate_logfile()'),
        ('function', 'pg_stat_get_bgwriter_buf_written_checkpoints()', 17, 'pg_stat_checkpointer.buffers_written'),
        ('function', 'pg_stat_get_bgwriter_requested_checkpoints()', 17, 'pg_stat_checkpointer.num_requested'),
        ('function', 'pg_stat_get_bgwriter_timed_checkpoints()', 17, 'pg_stat_checkpointer.num_timed'),
        ('function', 'pg_stat_get_buf_fsync_backend()', 17, 'pg_stat_io'),
        ('function', 'pg_stat_get_buf_written_backend()', 17, 'pg_stat_io'),
        ('function', 'pg_stat_get_checkpoint_sync_time()', 17, 'pg_stat_checkpointer.sync_time'),
        ('function', 'pg_stat_get_checkpoint_write_time()', 17, 'pg_stat_checkpointer.write_time'),
        ('function', 'pg_stat_have_stats(text,oid,oid)', 18, 'pg_stat_have_stats(text, oid, bigint)'),
        ('function', 'pg_timezone_abbrevs()', 18, 'the pg_timezone_abbrevs view, or pg_timezone_abbrevs_zone() and pg_timezone_abbrevs_abbrevs()'),
        ('column', 'pg_catalog.pg_database.datlastsysoid', 15, 'none'),
        ('column', 'information_schema.element_types.domain_default', 17, 'none'),
        ('column', 'pg_catalog.pg_collation.colliculocale', 17, 'colllocale'),
        ('column', 'pg_catalog.pg_database.daticulocale', 17, 'datlocale'),
        ('column', 'pg_catalog.pg_stat_bgwriter.buffers_backend', 17, 'pg_stat_io'),
        ('column', 'pg_catalog.pg_stat_bgwriter.buffers_backend_fsync', 17, 'pg_stat_io'),
        ('column', 'pg_catalog.pg_stat_bgwriter.buffers_checkpoint', 17, 'pg_stat_checkpointer.buffers_written'),
        ('column', 'pg_catalog.pg_stat_bgwriter.checkpoint_sync_time', 17, 'pg_stat_checkpointer.sync_time'),
        ('column', 'pg_catalog.pg_stat_bgwriter.checkpoint_write_time', 17, 'pg_stat_checkpointer.write_time'),
        ('column', 'pg_catalog.pg_stat_bgwriter.checkpoints_req', 17, 'pg_stat_checkpointer.num_requested'),
        ('column', 'pg_catalog.pg_stat_bgwriter.checkpoints_timed', 17, 'pg_stat_checkpointer.num_timed'),
        ('column', 'pg_catalog.pg_stat_progress_vacuum.max_dead_tuples', 17, 'max_dead_tuple_bytes'),
        ('column', 'pg_catalog.pg_stat_progress_vacuum.num_dead_tuples', 17, 'num_dead_item_ids'),
        ('column', 'pg_catalog.pg_attribute.attcacheoff', 18, 'none'),
        ('column', 'pg_catalog.pg_backend_memory_contexts.parent', 18, 'path'),
        ('column', 'pg_catalog.pg_stat_io.op_bytes', 18, 'read_bytes, write_bytes and extend_bytes'),
        ('column', 'pg_catalog.pg_stat_wal.wal_sync', 18, 'pg_stat_io (object wal)'),
        ('column', 'pg_catalog.pg_stat_wal.wal_sync_time', 18, 'pg_stat_io (object wal)'),
        ('column', 'pg_catalog.pg_stat_wal.wal_write', 18, 'pg_stat_io (object wal)'),
        ('column', 'pg_catalog.pg_stat_wal.wal_write_time', 18, 'pg_stat_io (object wal)'),
        ('column', 'pg_catalog.pg_stat_subscription_stats.sync_error_count', 19, 'sync_table_error_count and sync_seq_error_count'),
        ('extension', 'adminpack', 17, 'none'),
        ('extension', 'old_snapshot', 17, 'none')
),
removed_hit AS (
    SELECT ri.kind, ri.item, ri.removed_in, ri.replacement
      FROM removed_items ri CROSS JOIN params p
     WHERE p.valid AND ri.removed_in > p.cur_major AND ri.removed_in <= p.target_major
),
removed_setting_stored AS (
    SELECT CASE WHEN s.setdatabase = 0 THEN format('role %I', r.rolname)
                WHEN s.setrole = 0 THEN format('database %I', d.datname)
                ELSE format('role %I in database %I', r.rolname, d.datname) END AS object,
           CASE WHEN s.setdatabase = 0 THEN format('ALTER ROLE %I RESET %s;', r.rolname, h.item)
                WHEN s.setrole = 0 THEN format('ALTER DATABASE %I RESET %s;', d.datname, h.item)
                ELSE format('ALTER ROLE %I IN DATABASE %I RESET %s;', r.rolname, d.datname, h.item) END AS stmt,
           h.item, h.removed_in, h.replacement
      FROM pg_catalog.pg_db_role_setting s
      LEFT JOIN pg_catalog.pg_roles r ON r.oid = s.setrole
      LEFT JOIN pg_catalog.pg_database d ON d.oid = s.setdatabase
      CROSS JOIN LATERAL unnest(s.setconfig) c
      JOIN removed_hit h ON h.kind = 'setting' AND pg_catalog.lower(pg_catalog.split_part(c, '=', 1)) = h.item
),
removed_setting_routines AS (
    SELECT p.oid::regprocedure::text AS signature, p.prokind, h.item, h.removed_in, h.replacement
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      CROSS JOIN LATERAL unnest(p.proconfig) c
      JOIN removed_hit h ON h.kind = 'setting' AND pg_catalog.lower(pg_catalog.split_part(c, '=', 1)) = h.item
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_temp%'
       AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend d
                        WHERE d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
),
removed_setting_files AS (
    SELECT st.name, st.sourcefile, st.sourceline, h.removed_in, h.replacement
      FROM pg_catalog.pg_settings st
      JOIN removed_hit h ON h.kind = 'setting' AND h.item = st.name
     WHERE st.source = 'configuration file'
),
removed_funcs AS (
    SELECT h.item, h.removed_in, h.replacement, pg_catalog.to_regprocedure('pg_catalog.' || h.item)::oid AS fn
      FROM removed_hit h
     WHERE h.kind = 'function'
       AND pg_catalog.to_regprocedure('pg_catalog.' || h.item) IS NOT NULL
),
removed_cols AS (
    SELECT h.item, h.removed_in, h.replacement, c.oid AS relid, a.attnum, a.attname::text AS attname,
           c.relname::text AS relname
      FROM removed_hit h
      JOIN pg_catalog.pg_namespace n ON n.nspname = pg_catalog.split_part(h.item, '.', 1)
      JOIN pg_catalog.pg_class c ON c.relnamespace = n.oid AND c.relname = pg_catalog.split_part(h.item, '.', 2)
      JOIN pg_catalog.pg_attribute a ON a.attrelid = c.oid AND a.attname = pg_catalog.split_part(h.item, '.', 3)
                                    AND a.attnum > 0 AND NOT a.attisdropped
     WHERE h.kind = 'column'
),
-- Stored expression trees of user objects: a call to a removed function is bound by OID there.
user_trees AS (
    SELECT 'pg_catalog.pg_rewrite'::regclass AS classid, rw.oid AS objid, rw.ev_action::text AS tree, rw.ev_class AS relid
      FROM pg_catalog.pg_rewrite rw
      JOIN pg_catalog.pg_class c ON c.oid = rw.ev_class
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%'
    UNION ALL
    SELECT 'pg_catalog.pg_proc'::regclass, p.oid, p.prosqlbody::text, NULL::oid
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
     WHERE p.prosqlbody IS NOT NULL
       AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_temp%'
    UNION ALL
    SELECT 'pg_catalog.pg_attrdef'::regclass, ad.oid, ad.adbin::text, ad.adrelid
      FROM pg_catalog.pg_attrdef ad
      JOIN pg_catalog.pg_class c ON c.oid = ad.adrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%'
    UNION ALL
    SELECT 'pg_catalog.pg_constraint'::regclass, co.oid, co.conbin::text, NULL::oid
      FROM pg_catalog.pg_constraint co
      JOIN pg_catalog.pg_namespace n ON n.oid = co.connamespace
     WHERE co.conbin IS NOT NULL
       AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%'
    UNION ALL
    SELECT 'pg_catalog.pg_class'::regclass, x.indexrelid, coalesce(x.indexprs::text, '') || ' ' || coalesce(x.indpred::text, ''), NULL::oid
      FROM pg_catalog.pg_index x
      JOIN pg_catalog.pg_class c ON c.oid = x.indexrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
     WHERE (x.indexprs IS NOT NULL OR x.indpred IS NOT NULL)
       AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%'
    UNION ALL
    SELECT 'pg_catalog.pg_policy'::regclass, po.oid, coalesce(po.polqual::text, '') || ' ' || coalesce(po.polwithcheck::text, ''), NULL::oid
      FROM pg_catalog.pg_policy po
    UNION ALL
    SELECT 'pg_catalog.pg_trigger'::regclass, tg.oid, tg.tgqual::text, NULL::oid
      FROM pg_catalog.pg_trigger tg
     WHERE tg.tgqual IS NOT NULL AND NOT tg.tgisinternal
    UNION ALL
    SELECT 'pg_catalog.pg_statistic_ext'::regclass, se.oid, se.stxexprs::text, NULL::oid
      FROM pg_catalog.pg_statistic_ext se
     WHERE se.stxexprs IS NOT NULL
    UNION ALL
    SELECT 'pg_catalog.pg_class'::regclass, pt.partrelid, pt.partexprs::text, NULL::oid
      FROM pg_catalog.pg_partitioned_table pt
     WHERE pt.partexprs IS NOT NULL
),
removed_uses AS (
    -- A removed function called in a stored expression: bound by OID, certain.
    SELECT t.classid, t.objid, 'function'::text AS what, f.item, f.removed_in, f.replacement, 'certain'::text AS certainty
      FROM user_trees t
      JOIN removed_funcs f ON t.tree ~ (':(funcid|aggfnoid|winfnoid|opfuncid) ' || f.fn::text || '[ }]')
    UNION ALL
    -- A user aggregate or operator built on a removed function.
    SELECT 'pg_catalog.pg_proc'::regclass, ag.aggfnoid::oid, 'function', f.item, f.removed_in, f.replacement, 'certain'
      FROM pg_catalog.pg_aggregate ag
      JOIN pg_catalog.pg_proc p ON p.oid = ag.aggfnoid
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      JOIN removed_funcs f ON f.fn IN (ag.aggtransfn::oid, ag.aggfinalfn::oid, ag.aggcombinefn::oid, ag.aggserialfn::oid,
                                       ag.aggdeserialfn::oid, ag.aggmtransfn::oid, ag.aggminvtransfn::oid, ag.aggmfinalfn::oid)
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
    UNION ALL
    SELECT 'pg_catalog.pg_operator'::regclass, o.oid, 'function', f.item, f.removed_in, f.replacement, 'certain'
      FROM pg_catalog.pg_operator o
      JOIN pg_catalog.pg_namespace n ON n.oid = o.oprnamespace
      JOIN removed_funcs f ON f.fn = o.oprcode::oid
     WHERE n.nspname NOT IN ('pg_catalog', 'information_schema')
    UNION ALL
    -- A removed column of a system view: pg_depend records the column.
    SELECT d.classid::regclass, d.objid, 'column', rc.item, rc.removed_in, rc.replacement, 'certain'
      FROM pg_catalog.pg_depend d
      JOIN removed_cols rc ON rc.relid = d.refobjid AND rc.attnum = d.refobjsubid
     WHERE d.refclassid = 'pg_catalog.pg_class'::regclass
       AND d.deptype = 'n'
    UNION ALL
    -- A removed column of a pinned catalog (pg_database, pg_collation, pg_attribute): no pg_depend
    -- row is kept, so a view whose rule reads that catalog and whose definition names the column.
    SELECT 'pg_catalog.pg_rewrite'::regclass, t.objid, 'column', rc.item, rc.removed_in, rc.replacement, 'likely'
      FROM user_trees t
      JOIN removed_cols rc ON t.classid = 'pg_catalog.pg_rewrite'::regclass
                          AND t.tree ~ (':relid ' || rc.relid::text || '[ }]')
                          AND pg_catalog.pg_get_viewdef(t.relid) ~ ('\m' || rc.attname || '\M')
),
-- One row per object: everything removed that it uses, certain when any use is bound by OID or
-- recorded in pg_depend. Members of this extension are left out.
removed_uses_described AS (
    SELECT pg_catalog.pg_describe_object(u.classid, u.objid, 0) AS object,
           string_agg(DISTINCT u.item, ', ') AS items,
           min(u.removed_in) AS removed_in,
           string_agg(DISTINCT u.item || ' -> ' || u.replacement, '; ') AS replacements,
           CASE WHEN bool_or(u.certainty = 'certain') THEN 'certain' ELSE 'likely' END AS certainty
      FROM removed_uses u
     -- Extension members, and objects that belong to one (a view's rule, a table's default), come
     -- back from the extension's own scripts, not from the dump.
     WHERE NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend d
                        WHERE d.classid = u.classid AND d.objid = u.objid AND d.deptype = 'e')
       AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend o
                         JOIN pg_catalog.pg_depend d ON d.classid = o.refclassid AND d.objid = o.refobjid AND d.deptype = 'e'
                        WHERE o.classid = u.classid AND o.objid = u.objid AND o.deptype IN ('a', 'i'))
     GROUP BY 1
),
-- Function bodies kept as text are not parsed during the restore: they survive the upgrade and
-- fail when called.
-- Extension members are left out: their bodies come back from the extension's own scripts.
removed_text_bodies AS (
    SELECT p.oid::regprocedure::text AS signature, l.lanname::text AS lanname,
           string_agg(DISTINCT f.item, ', ') AS items, min(f.removed_in) AS removed_in,
           string_agg(DISTINCT f.item || ' -> ' || f.replacement, '; ') AS replacements
      FROM pg_catalog.pg_proc p
      JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
      JOIN pg_catalog.pg_language l ON l.oid = p.prolang
      JOIN removed_funcs f ON p.prosrc ~* ('\m' || pg_catalog.split_part(f.item, '(', 1) || '\s*\(')
     WHERE p.prosqlbody IS NULL
       AND l.lanname IN ('sql', 'plpgsql')
       AND n.nspname NOT IN ('pg_catalog', 'information_schema') AND n.nspname NOT LIKE 'pg_temp%'
       AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend d
                        WHERE d.classid = 'pg_catalog.pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
     GROUP BY 1, 2
),
removed_extensions AS (
    SELECT e.extname::text AS extname, e.extversion::text AS extversion, h.removed_in, h.replacement
      FROM pg_catalog.pg_extension e
      JOIN removed_hit h ON h.kind = 'extension' AND h.item = e.extname
),
rows AS (
    -- Unsupported reg* columns: database-scoped; the current database row is blocking, and
    -- other connectable databases are an explicit not-established row rather than a false clear.
    SELECT 'unsupported reg* columns'::text AS check_name,
           format('%I.%I.%I', c.nspname, c.relname, c.attname) AS object,
           'blocking'::text AS state,
           'column uses a reg* OID-referencing type that pg_upgrade refuses to upgrade; the check is current database only'::text AS detail,
           format('type=%s column=%I.%I.%I', c.type_name, c.nspname, c.relname, c.attname) AS evidence,
           'certain'::text AS certainty,
           format('ALTER TABLE %I.%I ALTER COLUMN %I TYPE text USING %I::text;', c.nspname, c.relname, c.attname, c.attname) AS act,
           'a table rewrite; the stored OID text no longer carries the typed reference'::text AS cost,
           'a rewrite and a change in what the stored OID means; inspect the application use first'::text AS risk
      FROM reg_columns c CROSS JOIN params p WHERE p.valid
    UNION ALL
    SELECT 'unsupported reg* columns', '*', 'clear',
           'no stored column of the PostgreSQL 19 unsupported reg* types, or a domain, array, composite or range over one, in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s reg_types=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0 AND NOT EXISTS (SELECT 1 FROM reg_columns)
    UNION ALL
    SELECT 'unsupported reg* columns',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM reg_columns)
                       THEN '; the current database has reg* findings above'
                       ELSE '; the current database has no reg* finding' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_reg_types=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM reg_columns) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- Invalid indexes: database-scoped with the same other-database rule.
    SELECT 'invalid indexes', format('%I.%I', x.nspname, x.index_name), 'review',
           format('index on %I.%I is invalid, unfinished or not live; pg_upgrade reports invalid indexes and may generate a rebuild or reindex step; the target result is target-dependent; current database only', x.nspname, x.table_name),
           format('valid=%s usable=%s live=%s', x.indisvalid, x.indisready, x.indislive),
           'certain',
           format('REINDEX INDEX CONCURRENTLY %I.%I;', x.nspname, x.index_name),
           'a full index rebuild; extra disk and time; it can fail again',
           'the cause and the target behaviour are not established; the rebuild may fail again'
      FROM invalid_indexes x CROSS JOIN params p WHERE p.valid
    UNION ALL
    SELECT 'invalid indexes', '*', 'clear',
           'no invalid, unfinished or not-live index in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s invalid_indexes=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0 AND NOT EXISTS (SELECT 1 FROM invalid_indexes)
    UNION ALL
    SELECT 'invalid indexes',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM invalid_indexes)
                       THEN '; the current database has invalid-index findings above'
                       ELSE '; the current database has no invalid-index finding' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_invalid_indexes=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM invalid_indexes) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- PostgreSQL 19 only: btree_gist inet/cidr indexes. Database-scoped, same other-db rule.
    SELECT 'btree_gist inet/cidr indexes',
           format('%I.%I', g.nspname, g.index_name), 'review',
           format('index on %I.%I uses btree_gist operator class %s (opcdefault true); PostgreSQL 19 pg_upgrade refuses indexes using gist_inet_ops or gist_cidr_ops and requires the built-in GiST inet_ops operator class; current database only',
                  g.nspname, g.table_name, g.opcname),
           format('scope=current_database; opclass=%s opcdefault=%s index=%I.%I table=%I.%I',
                  g.opcname, g.opcdefault, g.nspname, g.index_name, g.nspname, g.table_name),
           'certain',
           format('DROP INDEX %I.%I; then recreate the index with the built-in GiST inet_ops operator class (for example CREATE INDEX ... USING gist (column inet_ops))', g.nspname, g.index_name),
           'drop and rebuild the index; extra disk, time and a scan of the table',
           'the btree_gist opclasses can exclude rows that should be returned; dropping the index removes its enforcement and slows queries until rebuilt'
      FROM gist_inet_indexes g CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 19
    UNION ALL
    SELECT 'btree_gist inet/cidr indexes', '*', 'clear',
           'no index using btree_gist gist_inet_ops or gist_cidr_ops (opcdefault true) in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s gist_inet_cidr_indexes=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM gist_inet_indexes)
    UNION ALL
    SELECT 'btree_gist inet/cidr indexes',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM gist_inet_indexes)
                       THEN '; the current database has btree_gist findings above'
                       ELSE '; the current database has no btree_gist finding' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_gist_inet_cidr=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM gist_inet_indexes) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n > 0
    UNION ALL
    -- PostgreSQL 19 only: carriage return or line feed in a database, role or tablespace name.
    -- These three catalogs are cluster-wide, so no per-database note is needed.
    SELECT 'CR/LF in database, role, tablespace names',
           format('%s %s', n.objtype, n.display_name), 'review',
           format('%s name contains a carriage return or line feed; PostgreSQL 19 rejects such names and pg_upgrade refuses to upgrade the cluster; cluster-wide check of pg_database, pg_roles and pg_tablespace', n.objtype),
           format('scope=cluster-wide; object_type=%s; escaped_name=%s; target_major=%s', n.objtype, n.display_name, p.target_major),
           'certain',
           CASE n.objtype
               WHEN 'database' THEN format('ALTER DATABASE %I RENAME TO %I;', n.objname, left(replace(replace(n.objname, chr(13), '_'), chr(10), '_'), 63))
               WHEN 'role' THEN format('ALTER ROLE %I RENAME TO %I;', n.objname, left(replace(replace(n.objname, chr(13), '_'), chr(10), '_'), 63))
               ELSE format('ALTER TABLESPACE %I RENAME TO %I;', n.objname, left(replace(replace(n.objname, chr(13), '_'), chr(10), '_'), 63))
           END,
           'metadata-only rename; clients and scripts using the old name must change; the suggested replacement may collide and should be chosen or changed',
           'renaming a database, role or tablespace changes who and what can connect or use it; PostgreSQL 19 refuses the old name'
      FROM bad_names n CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 19
    UNION ALL
    SELECT 'CR/LF in database, role, tablespace names', '*', 'clear',
           'no database, role or tablespace name contains a carriage return or line feed; cluster-wide check of pg_database, pg_roles and pg_tablespace',
           format('scope=cluster-wide; server_major=%s target_major=%s bad_names=none', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is cluster-wide; every database, role and tablespace is included'
      FROM params p
     WHERE p.valid AND p.target_major >= 19 AND NOT EXISTS (SELECT 1 FROM bad_names)
    UNION ALL
    -- Prepared transactions: cluster-wide view.
    SELECT 'prepared transactions',
           format('prepared transaction %s in database %I',
                  replace(replace(x.gid, chr(13), E'\\r'), chr(10), E'\\n'), x.database),
           'review',
           format('prepared transaction %L in database %I owned by %I is present; pg_upgrade refuses when the source or target cluster contains prepared transactions; cluster-wide pg_prepared_xacts',
                  x.gid, x.database, x.owner),
           format('scope=cluster-wide; gid=%L owner=%I database=%I prepared=%s',
                  x.gid, x.owner, x.database, x.prepared),
           'certain',
           format('in database %I: COMMIT PREPARED %L; or ROLLBACK PREPARED %L;',
                  x.database, x.gid, x.gid),
           'ends the prepared transaction and releases its locks; commit keeps its changes, rollback discards them',
           'the application may still expect the transaction; commit or rollback is a data decision'
      FROM prepared x CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'prepared transactions', '*', 'clear',
           'no prepared transaction in this cluster; cluster-wide pg_prepared_xacts',
           format('scope=cluster-wide; server_major=%s target_major=%s prepared_transactions=none', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'pg_upgrade also checks the target cluster; the target is not visible here'
      FROM params p
     WHERE p.valid AND NOT EXISTS (SELECT 1 FROM prepared)
    UNION ALL
    -- Database connection settings: cluster-wide pg_database.
    SELECT 'database connection settings',
           format('database %I', b.datname), 'review',
           format('database %I: %s; cluster-wide pg_database; pg_upgrade requires non-template0 databases to allow connections with datconnlimit not -2 and template0 not to allow connections',
                  b.datname, b.reason),
           format('scope=cluster-wide; database=%I datallowconn=%s datconnlimit=%s',
                  b.datname, b.datallowconn, b.datconnlimit),
           'certain',
           b.act,
           'metadata only; changes who can connect to the database or its connection limit',
           'allowing connections or removing the connection limit changes access; template0 must stay non-connectable for pg_dumpall restore'
      FROM bad_conn b CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'database connection settings', '*', 'clear',
           'all non-template0 databases allow connections, none has datconnlimit = -2, and template0 does not allow connections; cluster-wide pg_database',
           format('scope=cluster-wide; server_major=%s target_major=%s bad_connection_settings=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'pg_upgrade also checks the target cluster; the target is not visible here'
      FROM params p
     WHERE p.valid AND NOT EXISTS (SELECT 1 FROM bad_conn)
    UNION ALL
    -- Logical replication slots: cluster-wide.
    SELECT 'logical replication slots', s.slot_name, 'review',
           CASE WHEN p.cur_major < 17
                THEN 'logical slot on an old cluster below 17; pg_upgrade does not migrate logical slots from this old major; drop it before the upgrade and recreate the subscriber; cluster-wide pg_replication_slots'
                ELSE 'logical slot on an old cluster at 17 or later; pg_upgrade may migrate it; target wal_level, max_replication_slots and the output plugin are target-dependent and not visible from this cluster; cluster-wide pg_replication_slots'
           END,
           format('scope=cluster-wide; slot=%s plugin=%s database=%s active=%s target_major=%s', s.slot_name, coalesce(s.plugin, 'null'), coalesce(s.database, 'null'), s.active, p.target_major),
           'certain',
           CASE WHEN p.cur_major < 17
                THEN format('SELECT pg_drop_replication_slot(%L); recreate the slot and resync the subscriber after the upgrade', s.slot_name)
                ELSE format('keep only if the target wal_level, max_replication_slots and plugin are confirmed; otherwise SELECT pg_drop_replication_slot(%L); and resync', s.slot_name)
           END,
           'the subscriber must be rebuilt or resynchronised from a fresh base backup after a drop; retained WAL is released',
           'dropping an active slot interrupts replication; the tool never runs this'
      FROM logical_slots s CROSS JOIN params p WHERE p.valid
    UNION ALL
    SELECT 'logical replication slots', '*', 'clear',
           'no logical replication slot on this cluster; cluster-wide pg_replication_slots',
           format('scope=cluster-wide; server_major=%s target_major=%s logical_slots=none', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'target logical-slot prerequisites are not exercised by a clear old-side result'
      FROM params p
     WHERE p.valid AND NOT EXISTS (SELECT 1 FROM logical_slots)
    UNION ALL
    -- Data checksums: cluster-wide pg_settings.data_checksums.
    SELECT 'checksums', 'pg_controldata', CASE WHEN c.old_checksums IS NULL THEN 'not established' ELSE 'review' END,
           CASE WHEN c.old_checksums IS NULL
                THEN 'old cluster data_checksums is not readable (cluster-wide setting); the target checksum setting is target-dependent'
                ELSE format('old cluster data_checksums = %s (cluster-wide setting); the target cluster checksum setting is target-dependent and not visible from this cluster; pg_upgrade --check compares both pg_control checksum settings', c.old_checksums)
           END,
           format('scope=cluster-wide; old_data_checksums=%s target_major=%s target_data_checksums=not visible', coalesce(c.old_checksums, 'null'), p.target_major),
           'not established',
           'initialise the target with the same checksum setting; converting the old cluster with pg_checksums needs a clean shutdown and a full scan',
           'a full cluster scan if checksums are converted; a new target cluster if they differ',
           'pg_upgrade refuses a checksum mismatch; pg_checksums cannot run on a live writable cluster'
      FROM checksum c CROSS JOIN params p WHERE p.valid
    UNION ALL
    -- PostgreSQL 19 only, database-scoped: bundled pg_catalog input signatures shadowing user functions.
    SELECT 'pg_catalog function shadowing', u.signature, 'review',
           format('user function %s collides by name and input argument types with a new PostgreSQL %s pg_catalog function%s; unqualified calls re-resolve, while views, defaults and SQL-standard BEGIN ATOMIC bodies stay bound by OID and SQL string bodies and client SQL re-resolve',
                  u.signature, p.target_major,
                  CASE WHEN u.extension_name IS NULL THEN ''
                       ELSE format('; the function is owned by extension %s', u.extension_name) END),
           format('scope=current_database; server_major=%s target_major=%s signature=%s; function_kind=%s; extension=%s',
                  p.cur_major, p.target_major, u.signature, u.prokind, coalesce(u.extension_name, 'none')),
           'certain',
           CASE WHEN u.extension_name IS NULL
                THEN format('review calls: schema-qualify with %I, or rename or drop the user function %s; no automatic statement', u.nspname, u.signature)
                ELSE format('the function is owned by extension %s; review or change it through that extension, otherwise schema-qualify calls or replace it; no automatic statement', u.extension_name)
           END,
           'an application change; renaming or dropping breaks callers not updated; schema-qualifying preserves the user function behaviour',
           'silent semantic change, not an error; views, defaults and SQL-standard BEGIN ATOMIC bodies keep the user function while SQL string bodies and unqualified client SQL re-resolve'
      FROM shadowed u CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 19
    UNION ALL
    SELECT 'pg_catalog function shadowing', '*', 'clear',
           'no user function in this connectable database collides by name and input argument types with a bundled new PostgreSQL 19 pg_catalog signature; views, defaults and SQL-standard BEGIN ATOMIC bodies stay bound by OID while SQL string bodies and client SQL re-resolve; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s shadowed_user_functions=none_in_current_database; other_connectable_databases=0',
                  p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; collisions use only function names and input types; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM shadowed)
    UNION ALL
    SELECT 'pg_catalog function shadowing',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM shadowed)
                       THEN '; the current database has function-shadowing findings above'
                       ELSE '; the current database has no function-shadowing finding' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_shadowed_user_functions=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM shadowed) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean current-database result does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n > 0
    UNION ALL
    -- PostgreSQL 19 only, database-scoped: Snowball stemmer exposure on stored tsvector columns and full-text indexes.
    SELECT 'full-text Snowball stemmer change', e.object, 'review',
           format('PostgreSQL 19 changes the Snowball stems for English, French, German, Lithuanian, Norwegian, Spanish, Swedish, Turkish and Dutch (old Dutch is dutch_porter); %s %s is exposed; stored lexemes keep the old stems and the source configuration of a plain stored tsvector is not recorded; built-in dictionaries alone are not a finding',
                  e.object_kind, e.object),
           format('scope=current_database; server_major=%s target_major=%s object_kind=%s; %s; access_method=%s',
                  p.cur_major, p.target_major, e.object_kind, e.object_evidence, coalesce(e.access_method, 'none')),
           'not established',
           'after the upgrade recompute stored tsvector values from their source text and REINDEX every full-text index including expression indexes; no automatic statement',
           'a table scan and recompute for each stored tsvector column; a rebuild and extra disk/time for each full-text GIN/GiST index',
           'stored values and expression indexes keep old stems while to_tsquery() uses new stems; a plain stored tsvector source configuration is unknown, so this row is a screen, not proof of a changed result'
      FROM fulltext_exposure e CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 19
    UNION ALL
    SELECT 'full-text Snowball stemmer change', '*', 'clear',
           'no stored tsvector column and no full-text GIN/GiST index (tsvector_ops) in this connectable database; built-in Snowball dictionaries or configurations alone are not a finding; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s fulltext_exposure=none_in_current_database; other_connectable_databases=0',
                  p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM fulltext_exposure)
    UNION ALL
    SELECT 'full-text Snowball stemmer change',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM fulltext_exposure)
                       THEN '; the current database has full-text stemmer exposure above'
                       ELSE '; the current database has no full-text stemmer exposure' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_fulltext_exposure=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM fulltext_exposure) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean current-database result does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major >= 19 AND od.n > 0
    UNION ALL
    -- PostgreSQL 19 only, database-scoped: full-text and pg_trgm character classification by locale provider.
    SELECT 'full-text/pg_trgm locale-provider classification', e.object, 'review',
           format('database locale provider %s with provider locale %s differs from LC_CTYPE %s; %s %s is exposed because PostgreSQL 19 uses the database locale provider for full-text and pg_trgm character classification; existing full-text and pg_trgm indexes and stored tsvector values may be stale',
                  pe.locprovider, pe.provider_locale, pe.datctype, e.object_kind, e.object),
           format('scope=current_database; server_major=%s target_major=%s locprovider=%s provider_locale=%s datctype=%s object_kind=%s; %s; access_method=%s',
                  p.cur_major, p.target_major, pe.locprovider, pe.provider_locale, pe.datctype,
                  e.object_kind, e.object_evidence, coalesce(e.access_method, 'none')),
           'not established',
           'after the upgrade recompute stored tsvector values and REINDEX all full-text and pg_trgm indexes on this database; no automatic statement',
           'a rebuild of each full-text and pg_trgm GIN/GiST index and a table scan/recompute for stored tsvector values; extra disk/time',
           'stale pg_trgm trigrams and full-text tokens can silently miss rows; the locale-provider condition is a screen, not proof that any token or trigram changes'
      FROM classified_exposure e CROSS JOIN params p CROSS JOIN provider_exposed pe
     WHERE p.valid AND p.target_major >= 19 AND pe.exposed
    UNION ALL
    SELECT 'full-text/pg_trgm locale-provider classification', '*', 'clear',
           CASE WHEN NOT pe.exposed
                THEN format('locale provider %s with provider locale %s and LC_CTYPE %s does not meet the PostgreSQL 19 ICU/builtin provider-locale mismatch condition; no other connectable database exists (datallowconn true)',
                            pe.locprovider, coalesce(pe.provider_locale, 'null'), coalesce(pe.datctype, 'null'))
                ELSE format('locale provider %s with provider locale %s differs from LC_CTYPE %s but this connectable database has no stored tsvector column, full-text GIN/GiST index or pg_trgm GIN/GiST index; built-in dictionaries alone are not a finding; no other connectable database exists (datallowconn true)',
                            pe.locprovider, pe.provider_locale, pe.datctype)
           END,
           format('scope=current_database; server_major=%s target_major=%s locprovider=%s provider_locale=%s datctype=%s provider_exposed=%s exposure=none_in_current_database; other_connectable_databases=0',
                  p.cur_major, p.target_major, pe.locprovider, coalesce(pe.provider_locale, 'null'),
                  coalesce(pe.datctype, 'null'), pe.exposed),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od CROSS JOIN provider_exposed pe
     WHERE p.valid AND p.target_major >= 19 AND od.n = 0
       AND NOT (pe.exposed AND EXISTS (SELECT 1 FROM classified_exposure))
    UNION ALL
    SELECT 'full-text/pg_trgm locale-provider classification',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN pe.exposed AND EXISTS (SELECT 1 FROM classified_exposure)
                       THEN '; the current database has locale-provider exposure above'
                       ELSE '; the current database has no locale-provider exposure' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_locale_exposure=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN pe.exposed AND EXISTS (SELECT 1 FROM classified_exposure) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean current-database result does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od CROSS JOIN provider_exposed pe
     WHERE p.valid AND p.target_major >= 19 AND od.n > 0
    UNION ALL
    -- Changed column types: aclitem changed its on-disk format in PostgreSQL 16, so a stored
    -- aclitem column blocks an old cluster of 14 or 15. pg_upgrade's other changed-format types
    -- (line, unknown, sql_identifier) and the types removed in 12 apply only to old clusters of 11
    -- or earlier, below this extension's floor. No row is emitted when the source is 16 or later.
    SELECT 'changed column types', format('%I.%I.%I', d.nspname, d.relname, d.attname), 'blocking',
           format('%s column uses aclitem, whose on-disk format changed in PostgreSQL 16; pg_upgrade refuses an old cluster of %s with a stored aclitem; current database only',
                  CASE d.relkind WHEN 'i' THEN 'index' WHEN 'm' THEN 'materialized view' ELSE 'table' END, p.cur_major),
           format('scope=current_database; type=%s relkind=%s column=%I.%I.%I source_major=%s target_major=%s',
                  d.type_name, d.relkind, d.nspname, d.relname, d.attname, p.cur_major, p.target_major),
           'certain',
           CASE d.relkind
               WHEN 'i' THEN format('DROP INDEX %I.%I; then recreate it without the aclitem expression', d.nspname, d.relname)
               WHEN 'm' THEN format('DROP MATERIALIZED VIEW %I.%I; then recreate it with the column cast to text', d.nspname, d.relname)
               ELSE format('ALTER TABLE %I.%I ALTER COLUMN %I TYPE text USING %I::text;', d.nspname, d.relname, d.attname, d.attname)
           END,
           'a table rewrite (or a drop and rebuild); the privileges stay readable as text but are no longer typed aclitem',
           'the application or a query that reads the column as aclitem must change; dropping the column loses the data'
      FROM dt_columns d CROSS JOIN params p
     WHERE p.valid AND p.cur_major <= 15 AND d.check_key = 'aclitem'
    UNION ALL
    SELECT 'changed column types', '*', 'clear',
           'no stored aclitem column, or a domain, array, composite or range over aclitem, in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; source_major=%s target_major=%s aclitem=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.cur_major <= 15 AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'aclitem')
    UNION ALL
    SELECT 'changed column types',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'aclitem')
                       THEN '; the current database has aclitem findings above'
                       ELSE '; the current database has no aclitem finding' END,
                  p.target_major),
           format('scope=current_database; source_major=%s target_major=%s other_connectable_databases=%s; current_database_aclitem=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'aclitem') THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.cur_major <= 15 AND od.n > 0
    UNION ALL
    -- System-defined composite types stored in user relations: pg_upgrade refuses every old
    -- cluster because those type OIDs are not stable across majors. Review, per the severity rule.
    SELECT 'system-defined composite types', format('%I.%I.%I', d.nspname, d.relname, d.attname), 'review',
           format('%s column stores type %s, which is or contains a system-defined composite type (OID below 16384 or information_schema); pg_upgrade refuses it because those type OIDs are not stable across majors; current database only',
                  CASE d.relkind WHEN 'i' THEN 'index' WHEN 'm' THEN 'materialized view' ELSE 'table' END, d.type_name),
           format('scope=current_database; type=%s relkind=%s column=%I.%I.%I', d.type_name, d.relkind, d.nspname, d.relname, d.attname),
           'certain',
           CASE d.relkind
               WHEN 'i' THEN format('DROP INDEX %I.%I; then recreate it without the system composite expression', d.nspname, d.relname)
               WHEN 'm' THEN format('DROP MATERIALIZED VIEW %I.%I; then recreate it without the system composite column', d.nspname, d.relname)
               ELSE format('ALTER TABLE %I.%I ALTER COLUMN %I TYPE text USING %I::text; or drop the column', d.nspname, d.relname, d.attname, d.attname)
           END,
           'a table rewrite (or a drop and rebuild); a row stored as text loses its typed fields',
           'the stored row shape belongs to a system catalog or information_schema view; the application use decides whether text, a user type or a drop is right'
      FROM dt_columns d CROSS JOIN params p
     WHERE p.valid AND d.check_key = 'composite'
    UNION ALL
    SELECT 'system-defined composite types', '*', 'clear',
           'no user table, materialized view or index stores a system-defined composite type, or a domain, array, composite or range over one, in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s system_composites=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'composite')
    UNION ALL
    SELECT 'system-defined composite types',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'composite')
                       THEN '; the current database has system-composite findings above'
                       ELSE '; the current database has no system-composite finding' END,
                  p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s; current_database_system_composites=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM dt_columns WHERE check_key = 'composite') THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- Child-table NOT NULL inheritance: only when the target is 18 or later and the source 17 or
    -- earlier, the pairs where the target pg_upgrade carries the check. No row otherwise.
    SELECT 'child-table NOT NULL inheritance', format('%I.%I.%I', g.nspname, g.relname, g.attname), 'review',
           format('column %I of child table %I.%I is nullable while the same column of its parent %I.%I is NOT NULL; pg_upgrade %s refuses this because the schema restore would fail; current database only',
                  g.attname, g.nspname, g.relname, g.parent_nspname, g.parent_name, p.target_major),
           format('scope=current_database; child=%I.%I parent=%I.%I column=%I source_major=%s target_major=%s',
                  g.nspname, g.relname, g.parent_nspname, g.parent_name, g.attname, p.cur_major, p.target_major),
           'certain',
           format('ALTER TABLE %I.%I ALTER COLUMN %I SET NOT NULL;', g.nspname, g.relname, g.attname),
           'a full scan of the child table under an ACCESS EXCLUSIVE lock',
           'the statement fails if the child already holds NULLs in that column; those rows need a value or a decision first'
      FROM notnull_gaps g CROSS JOIN params p
     WHERE p.valid AND p.cur_major <= 17 AND p.target_major >= 18
    UNION ALL
    SELECT 'child-table NOT NULL inheritance', '*', 'clear',
           'no inheritance child lacks a NOT NULL its parent column has, in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; source_major=%s target_major=%s notnull_gaps=none_in_current_database; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.cur_major <= 17 AND p.target_major >= 18 AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM notnull_gaps)
    UNION ALL
    SELECT 'child-table NOT NULL inheritance',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist%s; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END,
                  CASE WHEN EXISTS (SELECT 1 FROM notnull_gaps)
                       THEN '; the current database has NOT NULL findings above'
                       ELSE '; the current database has no NOT NULL finding' END,
                  p.target_major),
           format('scope=current_database; source_major=%s target_major=%s other_connectable_databases=%s; current_database_notnull_gaps=%s',
                  p.cur_major, p.target_major, od.n,
                  CASE WHEN EXISTS (SELECT 1 FROM notnull_gaps) THEN 'found' ELSE 'none' END),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.cur_major <= 17 AND p.target_major >= 18 AND od.n > 0
    UNION ALL
    -- Extensions: database-scoped. A version behind this cluster's default, or an extension whose
    -- package is not installed here, is review. The target's packages and shared libraries are
    -- never visible, so a not-established row names what the target must provide.
    SELECT 'extension builds and pending updates', format('extension %I', x.extname), 'review',
           CASE WHEN NOT x.available
                THEN format('extension %I %s is installed but this cluster has no package for it (no control file in pg_available_extensions); the target needs a build of it and pg_upgrade --check fails when a shared library is missing; current database only', x.extname, x.extversion)
                ELSE format('extension %I is at %s while this cluster''s package defaults to %s; pg_upgrade carries the installed version over and writes update_extensions.sql for the updates the target offers; current database only', x.extname, x.extversion, x.default_version)
           END,
           format('scope=current_database; extension=%I installed=%s available_default=%s',
                  x.extname, x.extversion, coalesce(x.default_version, 'none')),
           'certain',
           CASE WHEN NOT x.available
                THEN format('install the %I package for the target major before the upgrade; there is no SQL fix', x.extname)
                ELSE format('ALTER EXTENSION %I UPDATE TO %L; before the upgrade, or run pg_upgrade''s update_extensions.sql after it', x.extname, x.default_version)
           END,
           'an extension update can rewrite objects or take locks; read its release notes first',
           'an update changes the extension''s behaviour; a missing package stops pg_upgrade'
      FROM ext_state x CROSS JOIN params p
     WHERE p.valid AND (NOT x.available OR x.extversion IS DISTINCT FROM x.default_version)
    UNION ALL
    SELECT 'extension builds and pending updates', 'target packages', 'not established',
           format('the target cluster must have a build of every installed extension; installed here: %s; the target''s packages and shared libraries are not visible from this catalog; current database only',
                  coalesce((SELECT string_agg(format('%I %s', x.extname, x.extversion), ', ' ORDER BY x.extname) FROM ext_state x), 'none besides plpgsql')),
           format('scope=current_database; target_major=%s installed_extensions=%s', p.target_major, (SELECT count(*) FROM ext_state)),
           'not established',
           format('install the PostgreSQL %s build of each listed extension on the target host; pg_upgrade --check reports a library it cannot load', p.target_major),
           'one package per extension on the target host',
           'a missing shared library stops pg_upgrade; pg_available_extensions describes this cluster, not the target'
      FROM params p
     WHERE p.valid
    UNION ALL
    SELECT 'extension builds and pending updates', '*', 'clear',
           'every installed extension in this connectable database is at this cluster''s default version and has its package here; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s pending_updates=none; other_connectable_databases=0', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'the check is database-scoped; the target packages row above stays not established'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM ext_state x WHERE NOT x.available OR x.extversion IS DISTINCT FROM x.default_version)
    UNION ALL
    SELECT 'extension builds and pending updates',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s', p.cur_major, p.target_major, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- Collation version drift: a recorded version that differs from what this server's library
    -- reports is review now, before any upgrade; a version that cannot be read is not established.
    -- The target's libraries are never visible, so one not-established row always says so.
    SELECT 'collation version drift', v.object, 'review',
           format('%s records version %s but this server''s %s library reports %s; indexes that use it may be out of order now, and the upgrade keeps the recorded version; %s',
                  CASE v.scope WHEN 'database' THEN v.object ELSE 'collation ' || v.object END, v.recorded,
                  CASE v.provider WHEN 'i' THEN 'ICU' WHEN 'b' THEN 'builtin' ELSE 'libc' END, v.actual,
                  CASE v.scope WHEN 'database' THEN 'cluster-wide pg_database' ELSE 'current database only' END),
           format('scope=%s; object=%s provider=%s recorded=%s actual=%s', CASE v.scope WHEN 'database' THEN 'cluster-wide' ELSE 'current_database' END,
                  v.object, coalesce(v.provider, 'unknown'), v.recorded, v.actual),
           'certain',
           CASE v.scope
               WHEN 'database' THEN format('in database %s: REINDEX DATABASE; then ALTER DATABASE %s REFRESH COLLATION VERSION;', substr(v.object, 10), substr(v.object, 10))
               ELSE format('REINDEX the indexes that use %s; then ALTER COLLATION %s REFRESH VERSION;', v.object, v.object)
           END,
           'the version refresh is metadata only; the REINDEX is a full rebuild of each dependent index',
           'refreshing the version without the REINDEX hides the warning and leaves a misordered index'
      FROM coll_versions v CROSS JOIN params p
     WHERE p.valid AND v.established AND v.actual IS DISTINCT FROM v.recorded
    UNION ALL
    SELECT 'collation version drift', v.object, 'not established',
           format('%s: %s', CASE v.scope WHEN 'collation' THEN 'collation ' || v.object ELSE v.object END, v.reason),
           format('scope=%s; object=%s provider=%s recorded=%s', CASE v.scope WHEN 'database' THEN 'cluster-wide' ELSE 'current_database' END,
                  v.object, coalesce(v.provider, 'unknown'), coalesce(v.recorded, 'none')),
           'not established',
           'check the operating system or ICU library on this host; the actual version is an operating-system fact',
           'none',
           'drift on this object cannot be ruled out from the catalog'
      FROM coll_versions v CROSS JOIN params p
     WHERE p.valid AND NOT v.established
    UNION ALL
    SELECT 'collation version drift', 'target libraries', 'not established',
           format('the target host''s libc and ICU versions are not in this catalog; here %s collation%s in this database and %s database default%s carry a recorded version; if the target library differs, the indexes that use them need a REINDEX after the upgrade',
                  (SELECT count(*) FROM coll_versions WHERE scope = 'collation'),
                  CASE WHEN (SELECT count(*) FROM coll_versions WHERE scope = 'collation') = 1 THEN '' ELSE 's' END,
                  (SELECT count(*) FROM coll_versions WHERE scope = 'database' AND recorded IS NOT NULL),
                  CASE WHEN (SELECT count(*) FROM coll_versions WHERE scope = 'database' AND recorded IS NOT NULL) = 1 THEN '' ELSE 's' END),
           format('target_major=%s recorded_collations=%s recorded_database_defaults=%s', p.target_major,
                  (SELECT count(*) FROM coll_versions WHERE scope = 'collation'),
                  (SELECT count(*) FROM coll_versions WHERE scope = 'database' AND recorded IS NOT NULL)),
           'not established',
           'compare the libc (ldd --version) and ICU versions of the source and target hosts; where they differ, plan a REINDEX of collation-dependent indexes',
           'none until a library version differs; then a REINDEX of each dependent index',
           'a library change on the target silently reorders text and can corrupt index order'
      FROM params p
     WHERE p.valid
    UNION ALL
    SELECT 'collation version drift', '*', 'clear',
           'every recorded collation version in this connectable database, and every database default version, matches what this server''s library reports; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=%s drift=none', p.cur_major, p.target_major),
           'certain', 'none', 'none', 'source side only; the target libraries row above stays not established'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0
       AND NOT EXISTS (SELECT 1 FROM coll_versions v WHERE NOT v.established OR v.actual IS DISTINCT FROM v.recorded)
    UNION ALL
    SELECT 'collation version drift',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('collations are per database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database; database default versions above are cluster-wide',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; server_major=%s target_major=%s other_connectable_databases=%s', p.cur_major, p.target_major, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- Locale and encoding: cluster-wide pg_database. MULE_INTERNAL is no longer a server encoding
    -- in PostgreSQL 19, and pg_upgrade 19 refuses it. The locales the target must provide are never
    -- visible here, so one not-established row lists them.
    SELECT 'locale and encoding', format('database %I', l.datname), 'review',
           format('database %I uses encoding MULE_INTERNAL, which PostgreSQL %s no longer supports as a server encoding; pg_upgrade refuses it; cluster-wide pg_database', l.datname, p.target_major),
           format('scope=cluster-wide; database=%I encoding=%s target_major=%s', l.datname, l.encoding_name, p.target_major),
           'certain',
           format('dump database %I and restore it into a UTF8 database; there is no in-place fix', l.datname),
           'a dump and restore of the database, with an encoding conversion',
           'characters without a UTF8 mapping need a decision before the restore'
      FROM db_locales l CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 19 AND l.encoding_name = 'MULE_INTERNAL'
    UNION ALL
    SELECT 'locale and encoding', 'target locales', 'not established',
           format('the target host must provide every locale these databases use; the target''s locales, ICU and encodings are not visible from this catalog, and pg_upgrade --check stops before it copies the old template0 locale; in use: %s',
                  (SELECT string_agg(DISTINCT format('provider=%s collate=%s ctype=%s%s encoding=%s',
                                                     CASE l.locprovider WHEN 'i' THEN 'icu' WHEN 'b' THEN 'builtin' ELSE 'libc' END,
                                                     l.datcollate, l.datctype,
                                                     CASE WHEN coalesce(l.provider_locale, '') <> '' THEN ' locale=' || l.provider_locale ELSE '' END,
                                                     l.encoding_name), '; ')
                     FROM db_locales l)),
           format('scope=cluster-wide; target_major=%s databases=%s', p.target_major, (SELECT count(*) FROM db_locales)),
           'not established',
           'initialise the target with the same locale, provider and encoding as template0, and install every listed locale (and the ICU version, where used) on the target host',
           'none before the upgrade; a mismatch found later costs a new cluster',
           'a locale missing on the target fails the restore of that database during the real upgrade'
      FROM params p
     WHERE p.valid
    UNION ALL
    -- Unicode-sensitive objects: only from a 17 or later source, where the builtin provider exists
    -- and the bundled Unicode version differs between the two majors. pg_upgrade warns, it does not
    -- refuse; review. Database-scoped with the other-database rule.
    SELECT 'Unicode-sensitive objects', format('%I.%I', o.nspname, o.relname), 'review',
           format('%s %I.%I has an expression that depends on Unicode character semantics; PostgreSQL %s bundles Unicode %s and PostgreSQL %s bundles Unicode %s, so its results can change after the upgrade; pg_upgrade warns about it; current database only',
                  CASE o.relkind WHEN 'i' THEN 'index' WHEN 'm' THEN 'materialized view' WHEN 'p' THEN 'partitioned table' ELSE 'table' END,
                  o.nspname, o.relname, p.cur_major, u.source_unicode, p.target_major, u.target_unicode),
           format('scope=current_database; relation=%I.%I relkind=%s source_unicode=%s target_unicode=%s', o.nspname, o.relname, o.relkind, u.source_unicode, u.target_unicode),
           'certain',
           CASE o.relkind
               WHEN 'i' THEN format('REINDEX INDEX CONCURRENTLY %I.%I; after the upgrade', o.nspname, o.relname)
               WHEN 'm' THEN format('REFRESH MATERIALIZED VIEW %I.%I; after the upgrade', o.nspname, o.relname)
               ELSE format('after the upgrade, check the constraint or partition key on %I.%I against its rows (for example re-validate the constraint); no automatic statement', o.nspname, o.relname)
           END,
           'a reindex, refresh or re-validation of the named object after the upgrade',
           'characters whose properties changed between Unicode versions may now index, partition or validate differently; most data is unaffected'
      FROM unicode_objects o CROSS JOIN unicode_pair u CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'Unicode-sensitive objects', '*', 'clear',
           CASE WHEN u.source_unicode IS NOT DISTINCT FROM u.target_unicode
                THEN format('PostgreSQL %s and %s bundle the same Unicode version (%s); no object can change; no other connectable database exists (datallowconn true)', p.cur_major, p.target_major, u.source_unicode)
                ELSE format('no constraint, index, partition key or materialized view in this connectable database depends on Unicode character semantics under the builtin provider; no other connectable database exists (datallowconn true)')
           END,
           format('scope=current_database; source_unicode=%s target_unicode=%s unicode_objects=none_in_current_database', u.source_unicode, u.target_unicode),
           'certain', 'none', 'none', 'the check is database-scoped; no other database with datallowconn true exists in pg_database'
      FROM unicode_pair u CROSS JOIN params p CROSS JOIN other_db od
     WHERE p.valid AND od.n = 0 AND NOT EXISTS (SELECT 1 FROM unicode_objects)
    UNION ALL
    SELECT 'Unicode-sensitive objects',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; source_unicode=%s target_unicode=%s other_connectable_databases=%s', u.source_unicode, u.target_unicode, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases; pg_upgrade --check reads them'
      FROM unicode_pair u CROSS JOIN params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0 AND u.source_unicode IS DISTINCT FROM u.target_unicode
    UNION ALL
    -- Planner statistics: measured with real pg_upgrade runs (14 and 17 to 17, 18 and 19). Up to
    -- target 17 nothing is carried; 18 carries table and column statistics but not the data of
    -- CREATE STATISTICS objects; 19 carries both. Not a refusal: review.
    SELECT 'planner statistics', 'all tables', 'review',
           format('pg_upgrade to PostgreSQL %s carries no planner statistics (it carries them from 18 on): every table, index and extended statistics object in every database starts without them, and queries plan on default estimates until ANALYZE has run; %s table%s in this database; cluster-wide',
                  p.target_major, ut.n, CASE WHEN ut.n = 1 THEN '' ELSE 's' END),
           format('scope=cluster-wide; target_major=%s statistics_carried=none; user_tables_in_current_database=%s', p.target_major, ut.n),
           'certain',
           'after the upgrade, on the new cluster: vacuumdb --all --analyze-in-stages',
           'ANALYZE reads a sample of every table; --analyze-in-stages gives rough statistics within minutes and full ones after',
           'until it has run, row estimates are guesses: expect slow plans right after the upgrade; upgrade_ready_after() lists the tables still without statistics'
      FROM params p CROSS JOIN user_tables ut
     WHERE p.valid AND p.target_major <= 17
    UNION ALL
    SELECT 'planner statistics', format('%I.%I', x.stat_schema, x.stxname), 'review',
           format('extended statistics object %I.%I on %I.%I: pg_upgrade to PostgreSQL 18 carries table and column statistics but not the data of CREATE STATISTICS objects, so estimates across its columns or expressions fall back to defaults until the table is analysed; current database only',
                  x.stat_schema, x.stxname, x.nspname, x.relname),
           format('scope=current_database; target_major=18 statistics_object=%I.%I table=%I.%I carried=definition_only', x.stat_schema, x.stxname, x.nspname, x.relname),
           'certain',
           format('ANALYZE %I.%I;', x.nspname, x.relname),
           'reads a sample of the table; for the whole cluster: vacuumdb --all --analyze-in-stages --missing-stats-only',
           'until then the planner treats the columns as independent; plans that relied on the object can change'
      FROM ext_stat_objects x CROSS JOIN params p
     WHERE p.valid AND p.target_major = 18
    UNION ALL
    SELECT 'planner statistics', '*', 'clear',
           'pg_upgrade to PostgreSQL 18 carries table and column statistics; no extended statistics object (CREATE STATISTICS), whose data it does not carry, exists in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s target_major=18 extended_statistics_objects=none_in_current_database; other_connectable_databases=0', p.cur_major),
           'certain', 'none', 'none', 'a table never analysed before the upgrade still has no statistics after it; upgrade_ready_after() lists them'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major = 18 AND od.n = 0 AND NOT EXISTS (SELECT 1 FROM ext_stat_objects)
    UNION ALL
    SELECT 'planner statistics',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist; extended statistics objects there lose their data too; run this report (18) in each database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           format('scope=current_database; server_major=%s target_major=18 other_connectable_databases=%s', p.cur_major, od.n),
           'not established',
           'run this report (18) in each of the other connectable databases, or after the upgrade run vacuumdb --all --analyze-in-stages --missing-stats-only',
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND p.target_major = 18 AND od.n > 0
    UNION ALL
    SELECT 'planner statistics', '*', 'clear',
           format('pg_upgrade to PostgreSQL %s carries table, column and extended statistics; a table never analysed before the upgrade still has none, and the cumulative activity counters (pg_stat_*) start again at zero; cluster-wide', p.target_major),
           format('scope=cluster-wide; target_major=%s statistics_carried=table,column,extended', p.target_major),
           'certain', 'none', 'none', 'upgrade_ready_after() lists the tables that still have no statistics after the upgrade'
      FROM params p
     WHERE p.valid AND p.target_major >= 19
    UNION ALL
    -- Control data and build: pg_upgrade compares pg_control and build options of both clusters.
    -- The target side is never visible, so this row is always not established, never clear.
    SELECT 'control data and build compatibility', 'target build', 'not established',
           format('pg_upgrade refuses unless both clusters share block size, WAL block and segment size, maximum identifier length, maximum index keys, TOAST and large-object chunk sizes, date/time storage, alignment and the checksum version%s; the target build is not visible from this catalog; this cluster reports: %s',
                  CASE WHEN EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'isn')
                       THEN '; contrib/isn is installed here, so pg_upgrade also refuses a target whose int8 passing (float8 by value) differs'
                       ELSE '' END,
                  coalesce(cs.settings, 'no settings readable')),
           format('scope=cluster-wide; target_major=%s source_settings=%s', p.target_major, coalesce(cs.settings, 'none')),
           'not established',
           'build or install the target with the same compile-time options; compare pg_controldata of both clusters before the upgrade',
           'none when the builds match; a mismatch costs a new cluster or a dump and restore',
           'a mismatched build stops pg_upgrade; there is no SQL fix'
      FROM params p CROSS JOIN control_settings cs
     WHERE p.valid
    UNION ALL
    -- md5 passwords: PostgreSQL 18 deprecates md5 password authentication and warns when one is
    -- used or set (md5_password_warnings). Not a pg_upgrade refusal: review, target 18 or later.
    SELECT 'md5 passwords', format('role %I', m.rolname), 'review',
           format('role %I stores an md5 password hash; PostgreSQL %s deprecates md5 passwords, warns at login and when one is set, and a future release will remove them; cluster-wide pg_authid', m.rolname, p.target_major),
           format('scope=cluster-wide; role=%I password_hash=md5 target_major=%s', m.rolname, p.target_major),
           'certain',
           format('with password_encryption = ''scram-sha-256'', have role %I set its password again (\password in psql, or ALTER ROLE %I PASSWORD ...); then change md5 lines in pg_hba.conf to scram-sha-256', m.rolname, m.rolname),
           'one password change per role, and a reload for pg_hba.conf',
           'clients that only speak md5 cannot log in once the role has a SCRAM verifier; check client drivers first'
      FROM md5_roles m CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 18 AND m.established
    UNION ALL
    SELECT 'md5 passwords', '*', 'clear',
           'no role stores an md5 password hash; cluster-wide pg_authid',
           format('scope=cluster-wide; target_major=%s md5_roles=none', p.target_major),
           'certain', 'none', 'none', 'pg_hba.conf md5 lines are not visible here; with SCRAM verifiers they authenticate with SCRAM'
      FROM params p
     WHERE p.valid AND p.target_major >= 18
       AND NOT EXISTS (SELECT 1 FROM md5_roles)
    UNION ALL
    SELECT 'md5 passwords', 'pg_authid', 'not established', m.reason,
           format('scope=cluster-wide; target_major=%s pg_authid_readable=false', p.target_major),
           'not established',
           'run this report as a superuser to see which roles store an md5 password',
           'none', 'roles with md5 passwords cannot be ruled out'
      FROM md5_roles m CROSS JOIN params p
     WHERE p.valid AND p.target_major >= 18 AND NOT m.established
    UNION ALL
    -- Column options and target minor release: database-scoped, with the other-database rule.
    -- The target's minor release is never visible here, so a pg_attver row is review: it states
    -- the oldest release of the target major that accepts the option.
    SELECT 'column options and target minor release',
           format('%s column%s in %s relation%s', s.n_columns, CASE WHEN s.n_columns = 1 THEN '' ELSE 's' END,
                  s.n_relations, CASE WHEN s.n_relations = 1 THEN '' ELSE 's' END),
           'review',
           format('%s column%s in %s table%s, materialized view%s or foreign table%s (for example %s) carry the internal column option pg_attver, which the PostgreSQL releases of 2026-11-12 (14.25, 15.20, 16.16, 17.12, 18.7, 19.0) store for every column created or altered on them; pg_upgrade restores it, and a PostgreSQL %s server older than %s rejects it with unrecognized parameter "pg_attver" while it restores the schema, after pg_upgrade --check has passed; current database only',
                  s.n_columns, CASE WHEN s.n_columns = 1 THEN '' ELSE 's' END,
                  s.n_relations, CASE WHEN s.n_relations = 1 THEN '' ELSE 's' END,
                  CASE WHEN s.n_relations = 1 THEN '' ELSE 's' END, CASE WHEN s.n_relations = 1 THEN '' ELSE 's' END,
                  s.examples, p.target_major, f.release),
           format('scope=current_database; columns_with_pg_attver=%s relations=%s target_major=%s oldest_target_release=%s',
                  s.n_columns, s.n_relations, p.target_major, f.release),
           'certain',
           format('use PostgreSQL %s or later for the new cluster and its pg_upgrade (postgres --version in the new bin directory shows it); a plain dump of this database restores into an older server only when a pg_dump of the 2026-11-12 releases or later made it', f.release),
           'none when the new binaries are current; otherwise a minor update of the target packages before the upgrade',
           'with older new binaries pg_upgrade stops while it restores the schema, before it copies or links any data file: the old cluster still starts, the new one has to be created again'
      FROM attver_summary s CROSS JOIN attver_floor f CROSS JOIN params p
     WHERE p.valid AND s.n_columns > 0
    UNION ALL
    SELECT 'column options and target minor release', format('%I.%I.%I', u.nspname, u.relname, u.attname), 'review',
           format('column %I.%I.%I has the column option %s, which no released PostgreSQL %s or %s knows (they know n_distinct, n_distinct_inherited and the internal pg_attver); a different build wrote it, and a new server from another build rejects it while pg_upgrade restores the schema; current database only',
                  u.nspname, u.relname, u.attname, u.option_name, p.cur_major, p.target_major),
           format('scope=current_database; column=%I.%I.%I option=%s relkind=%s', u.nspname, u.relname, u.attname, u.option_name, u.relkind),
           'certain',
           format('use new binaries from the same build as this server, or remove the option from the column before the upgrade (ALTER TABLE ... ALTER COLUMN %I RESET (%I), run on this server)', u.attname, u.option_name),
           'none with the same build; otherwise one catalog change per column',
           'what the option does is defined by the build that wrote it; read its documentation before removing it'
      FROM unknown_column_options u CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'column options and target minor release', '*', 'clear',
           format('no column in this connectable database carries pg_attver or a column option that released PostgreSQL does not know, so the minor release of the PostgreSQL %s server does not matter for column options; no other connectable database exists (datallowconn true)', p.target_major),
           format('scope=current_database; target_major=%s columns_with_pg_attver=0 unknown_column_options=0 other_connectable_databases=0', p.target_major),
           'certain', 'none', 'none',
           'a column created or altered after this report on a release of 2026-11-12 or later gets pg_attver; run the report again before the upgrade'
      FROM params p CROSS JOIN attver_summary s CROSS JOIN other_db od
     WHERE p.valid AND s.n_columns = 0 AND od.n = 0 AND NOT EXISTS (SELECT 1 FROM unknown_column_options)
    UNION ALL
    SELECT 'column options and target minor release',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist, and their columns can carry pg_attver too; run this report (%s) in each database, or use PostgreSQL %s or later for the new cluster',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major, f.release),
           format('scope=current_database; target_major=%s oldest_target_release=%s other_connectable_databases=%s', p.target_major, f.release, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM params p CROSS JOIN attver_floor f CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0
    UNION ALL
    -- Removed settings stored on roles and databases: cluster-wide pg_db_role_setting. pg_upgrade
    -- --check passes and the restore stops (measured 15->16 and 18->19): blocking.
    SELECT 'removed settings', s.object, 'blocking',
           format('%s stores the setting %s, which PostgreSQL %s removed; pg_upgrade --check passes and the restore stops with unrecognized configuration parameter "%s"; replacement: %s; cluster-wide pg_db_role_setting',
                  s.object, s.item, s.removed_in, s.item, s.replacement),
           format('scope=cluster-wide; setting=%s removed_in=%s target_major=%s', s.item, s.removed_in, p.target_major),
           'certain',
           s.stmt,
           'a catalog change; sessions started after it no longer get the setting',
           'anything that relied on the setting for that role or database loses it; the replacement, where there is one, has to be set separately'
      FROM removed_setting_stored s CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'removed settings', r.signature, 'blocking',
           format('%s %s sets %s, which PostgreSQL %s removed; pg_upgrade --check passes and the restore stops with unrecognized configuration parameter "%s"; replacement: %s; current database only',
                  CASE r.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END, r.signature, r.item, r.removed_in, r.item, r.replacement),
           format('scope=current_database; routine=%s setting=%s removed_in=%s', r.signature, r.item, r.removed_in),
           'certain',
           format('ALTER %s %s RESET %s;', CASE r.prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.signature, r.item),
           'a catalog change to one routine',
           'the routine runs with the session value of the setting from then on'
      FROM removed_setting_routines r CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    -- Configuration files: pg_upgrade does not copy them, but a new server started with the old
    -- file refuses to start (measured on 17 with old_snapshot_threshold, also in postgresql.auto.conf).
    SELECT 'removed settings', format('setting %s', f.name), 'review',
           format('%s is set in %s, and PostgreSQL %s removed it; pg_upgrade does not copy configuration files, but a new server started with this file refuses to start (configuration file contains errors); replacement: %s; cluster-wide',
                  f.name, coalesce(f.sourcefile || coalesce(' line ' || f.sourceline::text, ''), 'a configuration file (its name is shown to superusers and pg_read_all_settings)'),
                  f.removed_in, f.replacement),
           format('scope=cluster-wide; setting=%s source=configuration_file removed_in=%s target_major=%s', f.name, f.removed_in, p.target_major),
           'certain',
           format('leave %s out of the new cluster''s postgresql.conf and postgresql.auto.conf; on this server ALTER SYSTEM RESET removes it from postgresql.auto.conf', f.name),
           'an edit of the new configuration file',
           'a copied file that still holds it keeps the new server from starting'
      FROM removed_setting_files f CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'removed settings', '*', 'clear',
           CASE WHEN NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'setting')
                THEN format('PostgreSQL %s removed no setting that PostgreSQL %s has', p.target_major, p.cur_major)
                ELSE format('no role, database, configuration file or routine in this connectable database sets a setting that PostgreSQL %s removed (%s); no other connectable database exists (datallowconn true)',
                            p.target_major, (SELECT string_agg(h.item, ', ' ORDER BY h.item) FROM removed_hit h WHERE h.kind = 'setting'))
           END,
           format('scope=current_database; target_major=%s removed_settings_in_range=%s', p.target_major, (SELECT count(*) FROM removed_hit h WHERE h.kind = 'setting')),
           'certain', 'none', 'none', 'a setting added after this report is not covered; run the report again before the upgrade'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid
       AND NOT EXISTS (SELECT 1 FROM removed_setting_stored)
       AND NOT EXISTS (SELECT 1 FROM removed_setting_routines)
       AND NOT EXISTS (SELECT 1 FROM removed_setting_files)
       AND (od.n = 0 OR NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'setting'))
    UNION ALL
    SELECT 'removed settings',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('roles, databases and configuration files are read cluster-wide, but routines are per database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; target_major=%s other_connectable_databases=%s', p.target_major, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a routine in another database that sets a removed setting stops the restore of that database'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0 AND EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'setting')
    UNION ALL
    -- Removed catalog functions and columns in stored definitions: database-scoped. The restore
    -- re-creates each object from its definition and stops on the missing name (measured 14->15,
    -- 16->17, 17->18, 18->19): blocking.
    SELECT 'removed catalog functions and columns', u.object, 'blocking',
           format('%s uses %s, removed by PostgreSQL %s; pg_upgrade --check passes and the restore stops when it re-creates this object; replacements: %s; current database only',
                  u.object, u.items, p.target_major, u.replacements),
           format('scope=current_database; object=%s uses=%s first_removed_in=%s target_major=%s', u.object, u.items, u.removed_in, p.target_major),
           u.certainty,
           format('change %s so that it no longer uses %s, or drop it, before the upgrade', u.object, u.items),
           'one definition change; a view used by other views is replaced with them',
           'callers of the object see the replacement''s columns or results, which can differ'
      FROM removed_uses_described u CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'removed catalog functions and columns', r.signature, 'review',
           format('%s function %s names %s in its body, removed by PostgreSQL %s; the body is kept as text, so the upgrade succeeds and the function fails when that call runs; replacements: %s; current database only',
                  r.lanname, r.signature, r.items, p.target_major, r.replacements),
           format('scope=current_database; routine=%s language=%s mentions=%s first_removed_in=%s', r.signature, r.lanname, r.items, r.removed_in),
           'possible',
           format('rewrite the calls to %s in %s, before or after the upgrade; the match is on the name in the body text, so check it first', r.items, r.signature),
           'one function change',
           'until it is rewritten every call fails after the upgrade'
      FROM removed_text_bodies r CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'removed catalog functions and columns', '*', 'clear',
           CASE WHEN NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind IN ('function', 'column'))
                THEN format('PostgreSQL %s removed no catalog function or column that PostgreSQL %s has', p.target_major, p.cur_major)
                ELSE format('no view, rule, default, constraint, index expression, policy, trigger condition, statistics expression, partition key, aggregate, operator or function in this connectable database uses a catalog function or column that PostgreSQL %s removed; no other connectable database exists (datallowconn true)', p.target_major)
           END,
           format('scope=current_database; target_major=%s removed_functions_in_range=%s removed_columns_in_range=%s', p.target_major,
                  (SELECT count(*) FROM removed_hit h WHERE h.kind = 'function'), (SELECT count(*) FROM removed_hit h WHERE h.kind = 'column')),
           'certain', 'none', 'none', 'client queries and scripts outside the database are not visible here'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid
       AND NOT EXISTS (SELECT 1 FROM removed_uses_described)
       AND NOT EXISTS (SELECT 1 FROM removed_text_bodies)
       AND (od.n = 0 OR NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind IN ('function', 'column')))
    UNION ALL
    SELECT 'removed catalog functions and columns',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; target_major=%s other_connectable_databases=%s', p.target_major, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0 AND EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind IN ('function', 'column'))
    UNION ALL
    -- Removed contrib extensions: pg_upgrade --check refuses ("presence of required libraries",
    -- measured 16->17 with adminpack and old_snapshot): blocking. Database-scoped.
    SELECT 'removed contrib extensions', format('extension %I', e.extname), 'blocking',
           format('extension %I %s is installed, and PostgreSQL %s no longer ships it; pg_upgrade --check stops at "presence of required libraries"; replacement: %s; current database only',
                  e.extname, e.extversion, e.removed_in, e.replacement),
           format('scope=current_database; extension=%s version=%s removed_in=%s target_major=%s', e.extname, e.extversion, e.removed_in, p.target_major),
           'certain',
           format('find what uses it, then DROP EXTENSION %I; before the upgrade', e.extname),
           'a drop of the extension and of whatever depends on it',
           'anything that calls its functions fails once it is dropped'
      FROM removed_extensions e CROSS JOIN params p
     WHERE p.valid
    UNION ALL
    SELECT 'removed contrib extensions', '*', 'clear',
           CASE WHEN NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'extension')
                THEN format('PostgreSQL %s removed no contrib extension that PostgreSQL %s ships', p.target_major, p.cur_major)
                ELSE format('no extension that PostgreSQL %s no longer ships is installed in this connectable database; no other connectable database exists (datallowconn true)', p.target_major)
           END,
           format('scope=current_database; target_major=%s removed_extensions_in_range=%s', p.target_major, (SELECT count(*) FROM removed_hit h WHERE h.kind = 'extension')),
           'certain', 'none', 'none', 'third-party extensions are covered by the extension builds check'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid
       AND NOT EXISTS (SELECT 1 FROM removed_extensions)
       AND (od.n = 0 OR NOT EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'extension'))
    UNION ALL
    SELECT 'removed contrib extensions',
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('extensions are installed per database; %s other connectable database%s (datallowconn true) exist; run this report (%s) in each database; pg_upgrade --check reads every database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, p.target_major),
           format('scope=current_database; target_major=%s other_connectable_databases=%s', p.target_major, od.n),
           'not established',
           format('run this report (%s) in each of the other connectable databases; this function does not connect to other databases', p.target_major),
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM params p CROSS JOIN other_db od
     WHERE p.valid AND od.n > 0 AND EXISTS (SELECT 1 FROM removed_hit h WHERE h.kind = 'extension')
    UNION ALL
    SELECT cn.check_name, '*', 'not established',
           format('target_major %s is not a later target major in the supported range 15 to 19 for source major %s; no check was run; pg_upgrade --check is the authority',
                  coalesce(p.target_major::text, 'null'), p.cur_major),
           format('source_major=%s target_major=%s', p.cur_major, coalesce(p.target_major::text, 'null')),
           'not established',
           'pass a later target_major from 15 to 19; run pg_upgrade --check on a copy',
           'none',
           'the target pair was not assessed'
      FROM check_names cn CROSS JOIN params p WHERE NOT p.valid
)
SELECT r.check_name, r.object, r.state, r.detail, r.evidence, r.certainty, r.act, r.cost, r.risk
  FROM rows r
 ORDER BY CASE r.state
            WHEN 'blocking' THEN 1
            WHEN 'review' THEN 2
            WHEN 'not established' THEN 3
            WHEN 'not recognised' THEN 4
            ELSE 5
          END,
          r.check_name, r.object
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready(integer) IS
  'Stage 2 before report: database-scoped reg* columns, invalid indexes and target-19 btree_gist checks plus cluster-wide slots, checksums, target-19 CR/LF names, prepared transactions and connection settings, plus database-scoped aclitem (source 14-15), system-defined composite and child-table NOT NULL (target 18+, source 17 or earlier) checks, extension packages, collation version drift, locale/encoding, Unicode-sensitive objects (source 17+) control-data compatibility, md5 passwords (target 18+), planner statistics the upgrade does not carry (target 17 or earlier: all; 18: extended statistics data) column options the target must accept (pg_attver needs a target release of 2026-11-12 or later), and settings, catalog functions, catalog columns and contrib extensions the target removed. Never connects to another database or target and never says ready.';

-- After the upgrade: what is still left to do, read from the upgraded database alone. No stored
-- baseline and no second cluster. Run it on the new major after pg_upgrade (or after any upgrade).
-- Six checks, each one a job that pg_upgrade leaves to the operator or that only the new host can
-- answer: collation version drift against this host's libraries, extension updates, invalid
-- indexes, md5 passwords (18 or later), planner statistics the upgrade did not carry, and
-- Unicode-sensitive objects, which need the major the caller upgraded from. That major is the caller's statement, used only to look up the bundled
-- Unicode version; the function never claims to know where the database came from.
-- Database-scoped checks follow the other-connectable-database rule. The output never says done.
CREATE FUNCTION @extschema@.upgrade_ready_after(
    p_source_major integer DEFAULT NULL
)
RETURNS TABLE (
    check_name text,
    object     text,
    state      text,
    detail     text,
    evidence   text,
    certainty  text,
    act        text,
    cost       text,
    risk       text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
SET jit = off
AS $fn$
WITH params AS (
    SELECT current_setting('server_version_num')::integer / 10000 AS cur_major,
           p_source_major AS source_major,
           (p_source_major IS NOT NULL
            AND p_source_major >= 9
            AND p_source_major < current_setting('server_version_num')::integer / 10000) AS source_ok
),
other_db AS (
    SELECT count(*)::bigint AS n
      FROM pg_catalog.pg_database d
     WHERE d.datallowconn
       AND d.datname <> pg_catalog.current_database()
),
-- Database-scoped checks: one not-established row each when other connectable databases exist.
db_scoped(check_name) AS (
    VALUES ('collation version drift'), ('extension updates'), ('invalid indexes'),
           ('Unicode-sensitive objects'), ('planner statistics')
),
coll_versions AS (
    SELECT * FROM @extschema@.upgrade_ready_collation_versions()
),
ext_state AS (
    SELECT e.extname, e.extversion, a.default_version, (a.name IS NOT NULL) AS available
      FROM pg_catalog.pg_extension e
      LEFT JOIN pg_catalog.pg_available_extensions a ON a.name = e.extname
     WHERE e.extname <> 'plpgsql'
),
invalid_indexes AS (
    SELECT n.nspname, i.relname AS index_name, c.relname AS table_name,
           x.indisvalid, x.indisready, x.indislive
      FROM pg_catalog.pg_index x
      JOIN pg_catalog.pg_class i ON i.oid = x.indexrelid
      JOIN pg_catalog.pg_class c ON c.oid = x.indrelid
      JOIN pg_catalog.pg_namespace n ON n.oid = i.relnamespace
     WHERE (NOT x.indisvalid OR NOT x.indisready OR NOT x.indislive)
       AND n.nspname NOT IN ('pg_catalog', 'information_schema')
       AND n.nspname NOT LIKE 'pg_toast%'
       AND n.nspname NOT LIKE 'pg_temp%'
),
md5_roles AS (
    SELECT * FROM @extschema@.upgrade_ready_md5_roles()
     WHERE (SELECT p.cur_major >= 18 FROM params p)
),
-- The Unicode version each PostgreSQL major bundles (src/include/common/unicode_version.h). The
-- same table as the before report; pg_upgrade compares Unicode only from a 17 or later source.
unicode_versions(major, version) AS (
    VALUES (17, '15.1'), (18, '16.0'), (19, '17.0')
),
unicode_pair AS (
    SELECT (SELECT u.version FROM unicode_versions u WHERE u.major = p.source_major) AS source_unicode,
           (SELECT u.version FROM unicode_versions u WHERE u.major = p.cur_major) AS current_unicode
      FROM params p
     WHERE p.source_ok
),
unicode_objects AS (
    SELECT o.nspname, o.relname, o.relkind FROM @extschema@.upgrade_ready_unicode_objects() o
),
missing_stats AS (
    SELECT * FROM @extschema@.upgrade_ready_missing_statistics()
),
rows AS (
    -- Planner statistics: relations with none and extended statistics objects with no data, the
    -- usual reason for slow plans after an upgrade that did not carry them (up to target 17, and
    -- extended statistics on 18). A table never analysed shows here whatever the upgrade did.
    SELECT 'planner statistics' AS check_name, format('%I.%I', m.nspname, m.relname) AS object, 'review' AS state,
           format('%s %I.%I has no planner statistics: never analysed, or analysed before an upgrade that did not carry them (pg_upgrade carries them from 18 on); queries on it plan on default estimates; %s; current database only',
                  CASE m.relkind WHEN 'p' THEN 'partitioned table' WHEN 'm' THEN 'materialized view' ELSE 'table' END,
                  m.nspname, m.relname,
                  CASE m.relkind WHEN 'p' THEN 'autovacuum never analyses a partitioned table, so only a manual ANALYZE builds them'
                                 ELSE 'autovacuum analyses it only after enough rows change' END) AS detail,
           format('scope=current_database; relation=%I.%I relkind=%s relpages=%s pg_stats_rows=0', m.nspname, m.relname, m.relkind, m.relpages) AS evidence,
           'certain' AS certainty,
           format('ANALYZE %I.%I;', m.nspname, m.relname) AS act,
           CASE m.relkind WHEN 'p' THEN 'reads a sample of every partition' ELSE 'reads a sample of the table' END AS cost,
           'none beyond the read; plans can change once the estimates are real' AS risk
      FROM missing_stats m
     WHERE m.kind = 'table' AND m.established
    UNION ALL
    SELECT 'planner statistics', format('%I.%I', m.stxnspname, m.stxname), 'review',
           format('extended statistics object %I.%I on %I.%I has no data: pg_upgrade to 18 does not carry it, and ANALYZE has not run on the table since; estimates across its columns or expressions fall back to defaults; current database only',
                  m.stxnspname, m.stxname, m.nspname, m.relname),
           format('scope=current_database; statistics_object=%I.%I table=%I.%I data=none', m.stxnspname, m.stxname, m.nspname, m.relname),
           'certain',
           format('ANALYZE %I.%I;', m.nspname, m.relname),
           'reads a sample of the table',
           'none beyond the read; plans can change once the estimates are real'
      FROM missing_stats m
     WHERE m.kind = 'extended' AND m.established
    UNION ALL
    SELECT 'planner statistics', 'whole cluster', 'review',
           format('%s relation%s or statistics object%s in this database %s no planner statistics; vacuumdb analyses every database in one run%s',
                  n.cnt, CASE WHEN n.cnt = 1 THEN '' ELSE 's' END, CASE WHEN n.cnt = 1 THEN '' ELSE 's' END,
                  CASE WHEN n.cnt = 1 THEN 'has' ELSE 'have' END,
                  CASE WHEN p.cur_major >= 18 THEN ', and with --missing-stats-only it skips what already has statistics' ELSE '' END),
           format('scope=cluster-wide; server_major=%s missing_in_current_database=%s', p.cur_major, n.cnt),
           'certain',
           CASE WHEN p.cur_major >= 18 THEN 'vacuumdb --all --analyze-in-stages --missing-stats-only'
                ELSE 'vacuumdb --all --analyze-in-stages' END,
           'ANALYZE reads a sample of every table it visits; --analyze-in-stages gives rough statistics first',
           'none beyond the reads; plans can change once the estimates are real'
      FROM params p CROSS JOIN (SELECT count(*)::bigint AS cnt FROM missing_stats WHERE established) n
     WHERE n.cnt > 0
    UNION ALL
    SELECT 'planner statistics', CASE m.kind WHEN 'table' THEN 'unreadable tables' ELSE 'extended statistics data' END,
           'not established', m.reason,
           format('scope=current_database; server_major=%s kind=%s', p.cur_major, m.kind),
           'not established',
           'run this report as a superuser, or as the owner of the tables, to see every relation''s statistics',
           'none', 'relations without statistics cannot be ruled out'
      FROM missing_stats m CROSS JOIN params p
     WHERE NOT m.established
    UNION ALL
    SELECT 'planner statistics', '*', 'clear',
           'every relation in this connectable database that has columns and is not known to be empty has planner statistics, and every extended statistics object has data; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s missing_statistics=none; other_connectable_databases=0', p.cur_major),
           'certain', 'none', 'none', 'statistics age as data changes; autovacuum keeps tables current but never analyses a partitioned table'
      FROM params p CROSS JOIN other_db od
     WHERE od.n = 0 AND NOT EXISTS (SELECT 1 FROM missing_stats)
    UNION ALL
    -- Collation version drift: on the upgraded host the recorded versions meet this host's
    -- libraries for the first time. Drift is review; an unreadable version is not established.
    SELECT 'collation version drift' AS check_name, v.object, 'review' AS state,
           format('%s records version %s but this server''s %s library reports %s; indexes that use it may be out of order; %s',
                  CASE v.scope WHEN 'database' THEN v.object ELSE 'collation ' || v.object END, v.recorded,
                  CASE v.provider WHEN 'i' THEN 'ICU' WHEN 'b' THEN 'builtin' ELSE 'libc' END, v.actual,
                  CASE v.scope WHEN 'database' THEN 'cluster-wide pg_database' ELSE 'current database only' END) AS detail,
           format('scope=%s; object=%s provider=%s recorded=%s actual=%s', CASE v.scope WHEN 'database' THEN 'cluster-wide' ELSE 'current_database' END,
                  v.object, coalesce(v.provider, 'unknown'), v.recorded, v.actual) AS evidence,
           'certain' AS certainty,
           CASE v.scope
               WHEN 'database' THEN format('in database %s: REINDEX DATABASE; then ALTER DATABASE %s REFRESH COLLATION VERSION;', substr(v.object, 10), substr(v.object, 10))
               ELSE format('REINDEX the indexes that use %s; then ALTER COLLATION %s REFRESH VERSION;', v.object, v.object)
           END AS act,
           'the version refresh is metadata only; the REINDEX is a full rebuild of each dependent index' AS cost,
           'refreshing the version without the REINDEX hides the warning and leaves a misordered index' AS risk
      FROM coll_versions v
     WHERE v.established AND v.actual IS DISTINCT FROM v.recorded
    UNION ALL
    SELECT 'collation version drift', v.object, 'not established',
           format('%s: %s', CASE v.scope WHEN 'collation' THEN 'collation ' || v.object ELSE v.object END, v.reason),
           format('scope=%s; object=%s provider=%s recorded=%s', CASE v.scope WHEN 'database' THEN 'cluster-wide' ELSE 'current_database' END,
                  v.object, coalesce(v.provider, 'unknown'), coalesce(v.recorded, 'none')),
           'not established',
           'check the operating system or ICU library on this host; the actual version is an operating-system fact',
           'none',
           'drift on this object cannot be ruled out from the catalog'
      FROM coll_versions v
     WHERE NOT v.established
    UNION ALL
    SELECT 'collation version drift', '*', 'clear',
           'every recorded collation version in this connectable database, and every database default version, matches what this server''s library reports; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s drift=none; other_connectable_databases=0', p.cur_major),
           'certain', 'none', 'none', 'a library upgrade on this host later can still change a version'
      FROM params p CROSS JOIN other_db od
     WHERE od.n = 0
       AND NOT EXISTS (SELECT 1 FROM coll_versions v WHERE NOT v.established OR v.actual IS DISTINCT FROM v.recorded)
    UNION ALL
    -- Extension updates: pg_upgrade carries each extension's installed version over and leaves the
    -- updates to the operator (update_extensions.sql). A missing package is review too.
    SELECT 'extension updates', format('extension %I', x.extname), 'review',
           CASE WHEN NOT x.available
                THEN format('extension %I %s is installed but this server has no package for it (no control file in pg_available_extensions); its functions may fail to load; current database only', x.extname, x.extversion)
                ELSE format('extension %I is still at %s while this server''s package defaults to %s; pg_upgrade keeps the old version until it is updated; current database only', x.extname, x.extversion, x.default_version)
           END,
           format('scope=current_database; extension=%I installed=%s available_default=%s',
                  x.extname, x.extversion, coalesce(x.default_version, 'none')),
           'certain',
           CASE WHEN NOT x.available
                THEN format('install the %I package for PostgreSQL %s on this host; there is no SQL fix', x.extname, p.cur_major)
                ELSE format('ALTER EXTENSION %I UPDATE TO %L;', x.extname, x.default_version)
           END,
           'an extension update can rewrite objects or take locks; read its release notes first',
           'an update changes the extension''s behaviour'
      FROM ext_state x CROSS JOIN params p
     WHERE NOT x.available OR x.extversion IS DISTINCT FROM x.default_version
    UNION ALL
    SELECT 'extension updates', '*', 'clear',
           'every installed extension in this connectable database is at this server''s default version and has its package here; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s pending_updates=none; other_connectable_databases=0', p.cur_major),
           'certain', 'none', 'none', 'the check is database-scoped'
      FROM params p CROSS JOIN other_db od
     WHERE od.n = 0
       AND NOT EXISTS (SELECT 1 FROM ext_state x WHERE NOT x.available OR x.extversion IS DISTINCT FROM x.default_version)
    UNION ALL
    -- Invalid indexes: one left invalid or unfinished before the upgrade stays so after it.
    SELECT 'invalid indexes', format('%I.%I', x.nspname, x.index_name), 'review',
           format('index on %I.%I is invalid, unfinished or not live; the planner does not use it and it may still cost writes; current database only', x.nspname, x.table_name),
           format('valid=%s usable=%s live=%s', x.indisvalid, x.indisready, x.indislive),
           'certain',
           format('REINDEX INDEX CONCURRENTLY %I.%I;', x.nspname, x.index_name),
           'a full index rebuild; extra disk and time; it can fail again',
           'the cause is not established; the rebuild may fail again'
      FROM invalid_indexes x
    UNION ALL
    SELECT 'invalid indexes', '*', 'clear',
           'no invalid, unfinished or not-live index in this connectable database; no other connectable database exists (datallowconn true)',
           format('scope=current_database; server_major=%s invalid_indexes=none; other_connectable_databases=0', p.cur_major),
           'certain', 'none', 'none', 'the check is database-scoped'
      FROM params p CROSS JOIN other_db od
     WHERE od.n = 0 AND NOT EXISTS (SELECT 1 FROM invalid_indexes)
    UNION ALL
    -- md5 passwords: PostgreSQL 18 and later deprecate md5 passwords and warn when one is used.
    SELECT 'md5 passwords', format('role %I', m.rolname), 'review',
           format('role %I stores an md5 password hash; PostgreSQL %s deprecates md5 passwords and warns at login and when one is set; cluster-wide pg_authid', m.rolname, p.cur_major),
           format('scope=cluster-wide; role=%I password_hash=md5 server_major=%s', m.rolname, p.cur_major),
           'certain',
           format('with password_encryption = ''scram-sha-256'', have role %I set its password again (\password in psql, or ALTER ROLE %I PASSWORD ...); then change md5 lines in pg_hba.conf to scram-sha-256', m.rolname, m.rolname),
           'one password change per role, and a reload for pg_hba.conf',
           'clients that only speak md5 cannot log in once the role has a SCRAM verifier; check client drivers first'
      FROM md5_roles m CROSS JOIN params p
     WHERE m.established
    UNION ALL
    SELECT 'md5 passwords', 'pg_authid', 'not established', m.reason,
           format('scope=cluster-wide; server_major=%s pg_authid_readable=false', p.cur_major),
           'not established',
           'run this report as a superuser to see which roles store an md5 password',
           'none', 'roles with md5 passwords cannot be ruled out'
      FROM md5_roles m CROSS JOIN params p
     WHERE NOT m.established
    UNION ALL
    SELECT 'md5 passwords', '*', 'clear',
           CASE WHEN p.cur_major >= 18
                THEN 'no role stores an md5 password hash; cluster-wide pg_authid'
                ELSE format('PostgreSQL %s does not deprecate md5 passwords; the deprecation starts in 18', p.cur_major)
           END,
           format('scope=cluster-wide; server_major=%s md5_roles=%s', p.cur_major, CASE WHEN p.cur_major >= 18 THEN 'none' ELSE 'not checked' END),
           'certain', 'none', 'none', 'pg_hba.conf md5 lines are not visible here'
      FROM params p
     WHERE NOT EXISTS (SELECT 1 FROM md5_roles)
    UNION ALL
    -- Unicode-sensitive objects: needs the major the caller upgraded from.
    SELECT 'Unicode-sensitive objects', format('%I.%I', o.nspname, o.relname), 'review',
           format('%s %I.%I has an expression that depends on Unicode character semantics; PostgreSQL %s bundled Unicode %s and this server (PostgreSQL %s) bundles Unicode %s, so its stored results may no longer match; source major as stated by the caller; current database only',
                  CASE o.relkind WHEN 'i' THEN 'index' WHEN 'm' THEN 'materialized view' WHEN 'p' THEN 'partitioned table' ELSE 'table' END,
                  o.nspname, o.relname, p.source_major, u.source_unicode, p.cur_major, u.current_unicode),
           format('scope=current_database; relation=%I.%I relkind=%s source_major=%s (stated) source_unicode=%s current_unicode=%s', o.nspname, o.relname, o.relkind, p.source_major, u.source_unicode, u.current_unicode),
           'certain',
           CASE o.relkind
               WHEN 'i' THEN format('REINDEX INDEX CONCURRENTLY %I.%I;', o.nspname, o.relname)
               WHEN 'm' THEN format('REFRESH MATERIALIZED VIEW %I.%I;', o.nspname, o.relname)
               ELSE format('check the constraint or partition key on %I.%I against its rows (for example re-validate the constraint); no automatic statement', o.nspname, o.relname)
           END,
           'a reindex, refresh or re-validation of the named object',
           'characters whose properties changed between Unicode versions may index, partition or validate differently; most data is unaffected'
      FROM unicode_objects o CROSS JOIN unicode_pair u CROSS JOIN params p
     WHERE u.source_unicode IS NOT NULL AND u.current_unicode IS NOT NULL
       AND u.source_unicode IS DISTINCT FROM u.current_unicode
    UNION ALL
    SELECT 'Unicode-sensitive objects', '*', 'clear',
           CASE WHEN u.source_unicode = u.current_unicode
                THEN format('PostgreSQL %s and %s bundle the same Unicode version (%s); no object can change; source major as stated by the caller', p.source_major, p.cur_major, u.current_unicode)
                ELSE 'no constraint, index, partition key or materialized view in this connectable database depends on Unicode character semantics; no other connectable database exists (datallowconn true)'
           END,
           format('scope=current_database; source_major=%s (stated) source_unicode=%s current_unicode=%s unicode_objects=%s',
                  p.source_major, u.source_unicode, u.current_unicode,
                  CASE WHEN EXISTS (SELECT 1 FROM unicode_objects) THEN 'present' ELSE 'none' END),
           'certain', 'none', 'none', 'the source major is the caller''s statement'
      FROM unicode_pair u CROSS JOIN params p CROSS JOIN other_db od
     WHERE u.source_unicode IS NOT NULL AND u.current_unicode IS NOT NULL
       AND (u.source_unicode = u.current_unicode
            OR (od.n = 0 AND NOT EXISTS (SELECT 1 FROM unicode_objects)))
    UNION ALL
    SELECT 'Unicode-sensitive objects', 'source major', 'not established',
           CASE WHEN p.source_major IS NULL
                THEN format('the major this database was upgraded from is not in the catalog; call upgrade_ready_after(<source major>) to compare bundled Unicode versions; %s object%s here depend%s on Unicode character semantics',
                            (SELECT count(*) FROM unicode_objects), CASE WHEN (SELECT count(*) FROM unicode_objects) = 1 THEN '' ELSE 's' END,
                            CASE WHEN (SELECT count(*) FROM unicode_objects) = 1 THEN 's' ELSE '' END)
                WHEN NOT p.source_ok
                THEN format('source major %s is not an earlier major than this server (%s); no comparison was made', p.source_major, p.cur_major)
                ELSE format('no reviewed Unicode version for PostgreSQL %s or %s (the table covers 17 to 19; pg_upgrade compares Unicode only from a 17 or later source); %s object%s here depend%s on Unicode character semantics',
                            p.source_major, p.cur_major,
                            (SELECT count(*) FROM unicode_objects), CASE WHEN (SELECT count(*) FROM unicode_objects) = 1 THEN '' ELSE 's' END,
                            CASE WHEN (SELECT count(*) FROM unicode_objects) = 1 THEN 's' ELSE '' END)
           END,
           format('scope=current_database; server_major=%s source_major=%s unicode_objects=%s', p.cur_major, coalesce(p.source_major::text, 'not given'), (SELECT count(*) FROM unicode_objects)),
           'not established',
           CASE WHEN p.source_major IS NULL OR NOT p.source_ok
                THEN 'run upgrade_ready_after(<the major you upgraded from>)'
                ELSE 'compare the release notes of both majors for Unicode changes; reindex the listed objects if in doubt'
           END,
           'none', 'objects that depend on Unicode semantics cannot be ruled in or out without the source major'
      FROM params p
     WHERE NOT EXISTS (SELECT 1 FROM unicode_pair u WHERE u.source_unicode IS NOT NULL AND u.current_unicode IS NOT NULL)
    UNION ALL
    -- The other-connectable-database rule for every database-scoped check.
    SELECT ds.check_name,
           format('%s other connectable database%s', od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END),
           'not established',
           format('a catalog function sees only the current database; %s other connectable database%s (datallowconn true) exist; run upgrade_ready_after(%s) in each database',
                  od.n, CASE WHEN od.n = 1 THEN '' ELSE 's' END, coalesce(p.source_major::text, '')),
           format('scope=current_database; server_major=%s other_connectable_databases=%s', p.cur_major, od.n),
           'not established',
           'run this report in each of the other connectable databases; this function does not connect to other databases',
           'one report per connectable database',
           'a clean result in the current database does not cover the other databases'
      FROM db_scoped ds CROSS JOIN params p CROSS JOIN other_db od
     WHERE od.n > 0
       AND NOT (ds.check_name = 'Unicode-sensitive objects'
                AND EXISTS (SELECT 1 FROM unicode_pair u WHERE u.source_unicode = u.current_unicode))
)
SELECT r.check_name, r.object, r.state, r.detail, r.evidence, r.certainty, r.act, r.cost, r.risk
  FROM rows r
 ORDER BY CASE r.state WHEN 'review' THEN 1 WHEN 'not established' THEN 2 ELSE 3 END,
          r.check_name, r.object
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_after(integer) IS
  'After the upgrade: what is still left to do, read from the upgraded database alone: collation version drift, extension updates, invalid indexes, md5 passwords (18+), Unicode-sensitive objects (needs the source major as an argument) and relations or extended statistics objects with no planner statistics. No stored baseline; never says done.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_after(integer) FROM PUBLIC;

CREATE FUNCTION @extschema@.upgrade_ready_text(
    p_target_major integer
)
RETURNS SETOF text
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
    r record;
    v_count bigint;
    v_blocking boolean := false;
    v_any_ran boolean := false;
    v_checks text[] := '{}';
BEGIN
    FOR r IN
        SELECT u.*
          FROM @extschema@.upgrade_ready(p_target_major) u
         ORDER BY CASE u.state
                    WHEN 'blocking' THEN 1
                    WHEN 'review' THEN 2
                    WHEN 'not established' THEN 3
                    WHEN 'not recognised' THEN 4
                    ELSE 5
                  END,
                  u.check_name, u.object
    LOOP
        IF r.state = 'blocking' THEN
            v_blocking := true;
        END IF;
        IF r.state <> 'not established' THEN
            v_any_ran := true;
        END IF;
        IF NOT r.check_name = ANY (v_checks) THEN
            v_checks := v_checks || r.check_name;
        END IF;
        RETURN NEXT format('%s: %s [%s] %s; evidence: %s; certainty: %s; act: %s; cost: %s; risk: %s',
                           r.state, r.check_name, r.object, r.detail, r.evidence,
                           r.certainty, r.act, r.cost, r.risk);
    END LOOP;
    -- The checks counted are the ones in the rows above; the report is read once.
    v_count := coalesce(array_length(v_checks, 1), 0);
    IF NOT v_blocking AND v_any_ran THEN
        RETURN NEXT format('No blocker found among these %s checks. Run pg_upgrade --check on a copy.', v_count);
    END IF;
END;
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_text(integer) IS
  'The Stage 2 report as sentences, worst first, with the no-blocker sentence when no blocking row is present. It never says ready.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_text(integer) FROM PUBLIC;

-- Stage 3: Act. One row per blocking or review finding, with the statement that fixes it when a
-- single complete statement exists. It prints and never executes. The statement is taken from the
-- finding's reviewed act text, never invented: only ALTER TABLE ... TYPE / SET NOT NULL, ALTER
-- DATABASE / ROLE / TABLESPACE / FUNCTION / PROCEDURE, ALTER EXTENSION ... UPDATE, REINDEX INDEX / TABLE / DATABASE and
-- REFRESH MATERIALIZED VIEW statements at the start of the act qualify. A drop that needs a
-- rebuild, a data decision (COMMIT or ROLLBACK PREPARED) or an operating-system step has no
-- statement; the row says so and repeats the reviewed act.
CREATE FUNCTION @extschema@.upgrade_ready_command(
    p_target_major integer
)
RETURNS TABLE (
    check_name text,
    object     text,
    state      text,
    statement  text,
    run_when   text,
    lock_level text,
    cost       text,
    cannot_fix text
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
SET jit = off
AS $fn$
WITH findings AS (
    SELECT u.check_name, u.object, u.state, u.act, u.cost, u.risk,
           (regexp_match(u.act,
               '^((?:(?:ALTER (?:TABLE|DATABASE|ROLE|TABLESPACE|EXTENSION|FUNCTION|PROCEDURE)|REINDEX (?:INDEX|TABLE|DATABASE)|REFRESH MATERIALIZED VIEW|ANALYZE) [^;]*;\s*)+)'))[1] AS lead
      FROM @extschema@.upgrade_ready(p_target_major) u
     WHERE u.state IN ('blocking', 'review')
),
statements AS (
    SELECT f.*,
           -- A quoted identifier or literal holding a semicolon would cut the statement short;
           -- an odd number of quotes shows that, and the statement is then withheld.
           CASE WHEN f.lead IS NOT NULL
                 AND (length(f.lead) - length(replace(f.lead, '"', ''))) % 2 = 0
                 AND (length(f.lead) - length(replace(f.lead, '''', ''))) % 2 = 0
                THEN btrim(f.lead)
           END AS stmt
      FROM findings f
)
SELECT s.check_name, s.object, s.state,
       s.stmt,
       CASE WHEN s.stmt IS NULL THEN 'not applicable'
            WHEN s.check_name = 'Unicode-sensitive objects' THEN 'after the upgrade'
            WHEN s.check_name = 'planner statistics' THEN 'after the upgrade, on the new cluster'
            WHEN s.check_name = 'extension builds and pending updates' THEN 'before the upgrade, or after it through pg_upgrade''s update_extensions.sql'
            ELSE 'before the upgrade, on the old cluster'
       END,
       CASE WHEN s.stmt IS NULL THEN 'not applicable'
            WHEN s.stmt ~ '^ALTER TABLE .* TYPE ' THEN 'ACCESS EXCLUSIVE on the table for the whole rewrite'
            WHEN s.stmt ~ '^ALTER TABLE .* SET NOT NULL' THEN 'ACCESS EXCLUSIVE on the table while it is scanned'
            WHEN s.stmt ~ '^REINDEX INDEX CONCURRENTLY' THEN 'SHARE UPDATE EXCLUSIVE on the table; reads and writes continue'
            WHEN s.stmt ~ '^REINDEX' THEN 'ACCESS EXCLUSIVE on each index and SHARE on its table while it is rebuilt'
            WHEN s.stmt ~ '^REFRESH MATERIALIZED VIEW' THEN 'ACCESS EXCLUSIVE on the materialized view'
            WHEN s.stmt ~ '^ANALYZE' THEN 'SHARE UPDATE EXCLUSIVE on the table; reads and writes continue'
            WHEN s.stmt ~ '^ALTER EXTENSION' THEN 'whatever the extension''s update script takes; read it first'
            WHEN s.stmt ~ '^ALTER (DATABASE|ROLE|TABLESPACE|FUNCTION|PROCEDURE)' THEN 'a catalog row lock only; no table lock'
            ELSE 'not assessed'
       END,
       s.cost,
       CASE WHEN s.stmt IS NULL
            THEN format('no single statement fixes this; the reviewed act is: %s', s.act)
            ELSE s.risk
       END
  FROM statements s
 ORDER BY CASE s.state WHEN 'blocking' THEN 1 ELSE 2 END, s.check_name, s.object
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_command(integer) IS
  'Stage 3 Act: the fix statement for each blocking or review finding, with when to run it, its lock and cost. Printed, never executed; a finding with no single complete statement says so.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_command(integer) FROM PUBLIC;

-- Optional family links. pg_upgrade_ready's report is complete without any sibling; this function
-- only adds what an installed sibling knows about a finding:
--   pg_migration_guard (0.1.0+)  the lock, rewrite, live blockers and a proved safer sequence for each
--                                ALTER TABLE statement upgrade_ready_command() prints;
--   pg_index_waste (0.1.0+)      for each index the report would have rebuilt, whether pg_index_waste
--                                calls it a drop candidate, so dropping replaces the rebuild.
-- A sibling that is not installed gives one 'not installed' row; a sibling call that fails (an older
-- version, no EXECUTE grant) gives 'not established' with the error. Sibling functions are called by
-- name through EXECUTE, so this extension installs and works without them.
CREATE FUNCTION @extschema@.upgrade_ready_family(
    p_target_major integer
)
RETURNS TABLE (
    sibling     text,
    check_name  text,
    object      text,
    reading     text,
    detail      text
)
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, pg_temp
SET jit = off
AS $fn$
DECLARE
    v_schema  text;
    v_version text;
    c         record;
    g         record;
    s         record;
    w         record;
BEGIN
    -- ------------------------------------------------------------ pg_migration_guard
    SELECT n.nspname, e.extversion INTO v_schema, v_version
      FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
     WHERE e.extname = 'pg_migration_guard';
    IF v_schema IS NULL THEN
        sibling := 'pg_migration_guard'; check_name := NULL; object := NULL;
        reading := 'not installed';
        detail := 'pg_upgrade_ready''s commands are complete without it; with pg_migration_guard 0.1.0 or later installed, each printed ALTER TABLE also shows its lock, rewrite, live blockers and a proved safer sequence';
        RETURN NEXT;
    ELSE
        FOR c IN
            SELECT u.check_name, u.object, u.statement
              FROM @extschema@.upgrade_ready_command(p_target_major) u
             WHERE u.statement ~ '^ALTER TABLE '
        LOOP
            sibling := 'pg_migration_guard ' || v_version; check_name := c.check_name; object := c.object;
            BEGIN
                EXECUTE format('SELECT lock_mode, rewrites, scans, blocker_count, would_wait, certainty, form FROM %I.migration_guard($1) LIMIT 1', v_schema)
                   INTO g USING c.statement;
                EXECUTE format('SELECT command FROM %I.migration_guard_command($1) WHERE command IS NOT NULL LIMIT 1', v_schema)
                   INTO s USING c.statement;
                IF g.form = 'not recognised' THEN
                    reading := 'not established';
                    detail := format('pg_migration_guard does not recognise %s', c.statement);
                ELSE
                    reading := 'read';
                    detail := format('lock %s; rewrites: %s; scans: %s; %s live session%s it would queue behind now%s; certainty %s',
                                     g.lock_mode, g.rewrites, g.scans, coalesce(g.blocker_count, 0),
                                     CASE WHEN coalesce(g.blocker_count, 0) = 1 THEN '' ELSE 's' END,
                                     CASE WHEN s.command IS NOT NULL THEN '; proved safer sequence: ' || s.command ELSE '; no proved safer sequence' END,
                                     g.certainty);
                END IF;
            EXCEPTION WHEN OTHERS THEN
                reading := 'not established';
                detail := format('pg_migration_guard %s could not be read: %s', v_version, SQLERRM);
            END;
            RETURN NEXT;
        END LOOP;
    END IF;

    -- ------------------------------------------------------------ pg_index_waste
    v_schema := NULL; v_version := NULL;
    SELECT n.nspname, e.extversion INTO v_schema, v_version
      FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
     WHERE e.extname = 'pg_index_waste';
    IF v_schema IS NULL THEN
        sibling := 'pg_index_waste'; check_name := NULL; object := NULL;
        reading := 'not installed';
        detail := 'pg_upgrade_ready''s report is complete without it; with pg_index_waste 0.1.0 or later installed, each index the report would rebuild also says whether pg_index_waste calls it a drop candidate';
        RETURN NEXT;
    ELSE
        FOR c IN
            SELECT u.check_name, u.object
              FROM @extschema@.upgrade_ready_command(p_target_major) u
             WHERE u.statement ~ '^REINDEX INDEX '
        LOOP
            sibling := 'pg_index_waste ' || v_version; check_name := c.check_name; object := c.object;
            BEGIN
                EXECUTE format('SELECT kind, certainty, drop_candidate, detail FROM %I.index_waste() w WHERE format(''%%I.%%I'', w.schema_name, w.index_name) = $1 ORDER BY w.drop_candidate DESC LIMIT 1', v_schema)
                   INTO w USING c.object;
                IF w IS NULL OR w.kind IS NULL THEN
                    reading := 'read';
                    detail := 'pg_index_waste has no finding for this index; rebuild it';
                ELSIF w.drop_candidate THEN
                    reading := 'read';
                    detail := format('pg_index_waste calls it %s (certainty %s) and a drop candidate; if nothing needs it, dropping it with index_waste_command() replaces the rebuild', w.kind, w.certainty);
                ELSE
                    reading := 'read';
                    detail := format('pg_index_waste reports %s (certainty %s) but not as a drop candidate; rebuild it', w.kind, w.certainty);
                END IF;
            EXCEPTION WHEN OTHERS THEN
                reading := 'not established';
                detail := format('pg_index_waste %s could not be read: %s', v_version, SQLERRM);
            END;
            RETURN NEXT;
        END LOOP;
    END IF;
END;
$fn$;

COMMENT ON FUNCTION @extschema@.upgrade_ready_family(integer) IS
  'Optional family links: what an installed pg_migration_guard or pg_index_waste adds to the printed commands. Never required; a missing sibling is one not-installed row.';

REVOKE ALL ON FUNCTION @extschema@.upgrade_ready_family(integer) FROM PUBLIC;
