# Installing pg_upgrade_ready

**For: whoever installs it and whoever grants a reader role access to it.**

## Requirements

| | |
|---|---|
| PostgreSQL | **14 or later.** On 13 and earlier `CREATE EXTENSION` refuses and says why. |
| Preloaded libraries | None. Pure SQL, no restart. |
| Privileges to install | A superuser, for `CREATE EXTENSION`. |
| Input | `target_major` (15 to 19, later than the server's major) for the before report and the commands; `source_major` (optional) for the after report. |

## Install

```bash
pgxn install pg_upgrade_ready
```

or from a checkout:

```bash
git clone <this repository>
cd pg_upgrade_ready
sudo make install
```

```sql
CREATE EXTENSION pg_upgrade_ready;
```

The extension files must be on the server. Managed services that do not allow this are not promised.

## Alternative script pair

After `make install`, the same extension can be created or removed with:

```bash
psql -f scripts/sql/install.sql
psql -f scripts/sql/uninstall.sql
```

## Grants matrix

| Object | Grant | Why | Without it |
|---|---|---|---|
| `CREATE EXTENSION` | superuser | installs the extension files | refused |
| `upgrade_ready_version()` | `EXECUTE` to `upgrade_ready_reader` | returns the installed version | refused |
| `upgrade_ready(integer)`, `upgrade_ready_text(integer)` | `EXECUTE` to `upgrade_ready_reader` | the before report and its text | refused |
| `upgrade_ready_new_catalog_functions(integer)` | `EXECUTE` to `upgrade_ready_reader` | the bundled new-in-target signature list called by the report | refused |
| `upgrade_ready_collation_versions()` | `EXECUTE` to `upgrade_ready_reader` | recorded and actual collation versions, called by the report | refused |
| `upgrade_ready_command(integer)` | `EXECUTE` to `upgrade_ready_reader` | the printed fix statement per finding; never executed | refused |
| `upgrade_ready_md5_roles()` | `EXECUTE` to `upgrade_ready_reader` | role names with an md5 password, called by the report; reads `pg_authid` only for a superuser, otherwise one not-established row | refused |
| `upgrade_ready_family(integer)` | `EXECUTE` to `upgrade_ready_reader` | what an installed pg_migration_guard or pg_index_waste adds to the printed statements; optional | refused |
| `upgrade_ready_unicode_objects()` | `EXECUTE` to `upgrade_ready_reader` | relations whose expressions depend on Unicode semantics, called by both reports | refused |
| `upgrade_ready_missing_statistics()` | `EXECUTE` to `upgrade_ready_reader` | relations with no planner statistics and statistics objects with no data, called by the after report; extended statistics data only for a superuser, otherwise one not-established row | refused |
| `upgrade_ready_after(integer)` | `EXECUTE` to `upgrade_ready_reader` | what is still left to do after the upgrade, from the upgraded database alone | refused |
| any table | none | the extension creates none | not applicable |
| `pg_read_all_stats`, `pg_read_all_settings` | not needed | the catalog checks read public catalogs and `pg_settings` without them | no change |

Every function runs with the caller's rights, never `SECURITY DEFINER`. `EXECUTE` is revoked from
`PUBLIC`; grant it to the reader role explicitly:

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

The extension never creates a role. It writes no table, has no history or alert table, and
needs no write grant. The measured matrix is in [docs/grants.md](docs/grants.md).
