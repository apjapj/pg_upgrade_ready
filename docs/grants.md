# Grants matrix

Measured by `test/01_grants.sql` on PostgreSQL 14 to 19. The test creates four roles inside a
transaction (no privilege, `pg_read_all_stats`, `pg_read_all_settings`, and the reader role with
the documented grants), checks `EXECUTE` on every function the extension installs, and rolls back.

The extension does not create a role and grants nothing to `PUBLIC`; the installer grants `EXECUTE`
to the documented reader role explicitly. `upgrade_ready_new_catalog_functions()`,
`upgrade_ready_collation_versions()`, `upgrade_ready_md5_roles()`,
`upgrade_ready_unicode_objects()` and `upgrade_ready_missing_statistics()` are called by the reports as the invoker, so the reader role needs
them too.

| Capability | No privilege | `pg_read_all_stats` | `pg_read_all_settings` | Reader role (`upgrade_ready_reader`) |
|---|---|---|---|---|
| `upgrade_ready_version()` | denied | denied | denied | **allowed** |
| `upgrade_ready(target_major integer)` | denied | denied | denied | **allowed** |
| `upgrade_ready_text(target_major integer)` | denied | denied | denied | **allowed** |
| `upgrade_ready_new_catalog_functions(target_major integer)` | denied | denied | denied | **allowed** |
| `upgrade_ready_collation_versions()` | denied | denied | denied | **allowed** |
| `upgrade_ready_command(target_major integer)` | denied | denied | denied | **allowed** |
| `upgrade_ready_md5_roles()` | denied | denied | denied | **allowed** (role names only for a superuser; otherwise one not-established row) |
| `upgrade_ready_family(target_major integer)` | denied | denied | denied | **allowed** |
| `upgrade_ready_unicode_objects()` | denied | denied | denied | **allowed** |
| `upgrade_ready_missing_statistics()` | denied | denied | denied | **allowed** (tables the role cannot read and extended statistics data without superuser are one not-established row each) |
| `upgrade_ready_after(source_major integer)` | denied | denied | denied | **allowed** |
| any table | none exists | none exists | none exists | none exists |

## What the grants do and do not do

- `EXECUTE` on every extension function is revoked from `PUBLIC`. The installer creates the
  documented reader role and grants it explicitly:

  ```sql
  CREATE ROLE upgrade_ready_reader NOLOGIN;
  GRANT EXECUTE ON FUNCTION upgrade_ready_version() TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_text(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_new_catalog_functions(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_collation_versions() TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_command(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_md5_roles() TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_family(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_unicode_objects() TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_after(integer) TO upgrade_ready_reader;
  GRANT EXECUTE ON FUNCTION upgrade_ready_missing_statistics() TO upgrade_ready_reader;
  ```

- `pg_read_all_stats` and `pg_read_all_settings` do **not** confer `EXECUTE` on an extension
  function. A role holding either still needs the explicit grant. The catalog checks read
  `pg_catalog` views and settings that are readable without those memberships; a reader role with
  only the explicit `EXECUTE` grants sees the same rows.
- No extension function is `SECURITY DEFINER`; every call runs with the caller's rights.
- Every function sets `search_path = pg_catalog, pg_temp`. A role that can create objects in the
  extension's schema (public on PostgreSQL 14) cannot make a reader call its function or operator
  instead of a built-in; `test/12_search_path.sql` plants such objects and checks that none runs.
- The extension writes no table and reads no user table.

The extension has no alert sender, history table, or sample or prune function;
`test/02_negative_contract.sql` fails if any appears.
