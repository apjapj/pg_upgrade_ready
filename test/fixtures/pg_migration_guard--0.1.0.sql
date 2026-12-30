-- Test-only stand-in: the shape of pg_migration_guard 0.1.0's migration_guard() and
-- migration_guard_command(), with fixed answers so the family link can be tested without the real
-- extension.
CREATE FUNCTION @extschema@.migration_guard(statement text)
RETURNS TABLE (action_no integer, object_name text, form text, lock_mode text, blocks_reads boolean,
               blocks_writes boolean, rewrites text, scans text, size_estimate text,
               blocking_sessions integer[], blocker_count integer, would_wait boolean,
               certainty text, detail text)
LANGUAGE sql STABLE AS $$
    SELECT 1, 'stand-in', CASE WHEN statement ~ 'SET NOT NULL' THEN 'set not null' ELSE 'alter column type' END,
           'ACCESS EXCLUSIVE', true, true,
           CASE WHEN statement ~ 'SET NOT NULL' THEN 'no' ELSE 'yes' END, 'yes', NULL,
           '{}'::integer[], 0, false, 'measured', 'stand-in'
$$;
CREATE FUNCTION @extschema@.migration_guard_command(statement text)
RETURNS TABLE (action_no integer, object_name text, form text, command text, cost text,
               certainty text, detail text)
LANGUAGE sql STABLE AS $$
    SELECT 1, 'stand-in', 'set not null',
           CASE WHEN statement ~ 'SET NOT NULL' THEN 'stand-in staged sequence' END,
           'stand-in', 'measured', 'stand-in'
$$;
