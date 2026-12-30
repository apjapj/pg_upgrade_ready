-- Test-only stand-in: index_waste() with pg_index_waste 0.1.0's leading columns, answering from
-- index_waste_stub, which the test fills.
CREATE TABLE @extschema@.index_waste_stub (schema_name name, index_name name, kind text,
                                           certainty text, drop_candidate boolean);
CREATE FUNCTION @extschema@.index_waste(p_window interval DEFAULT '30 days')
RETURNS TABLE (schema_name name, table_name name, index_name name, kind text, certainty text,
               drop_candidate boolean, detail text)
LANGUAGE sql STABLE AS $$
    SELECT s.schema_name, NULL::name, s.index_name, s.kind, s.certainty, s.drop_candidate, 'stand-in'
      FROM @extschema@.index_waste_stub s
$$;
