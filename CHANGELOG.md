# pg_upgrade_ready changes

## 0.1.0 (2026-12-29)

The first public release.

- `upgrade_ready(target_major)` and `upgrade_ready_text(target_major)`: a catalog pre-check for a
  major upgrade to 15 to 19. `blocking` only where `pg_upgrade` refuses (stored `reg*` columns, and
  `aclitem` columns from 14 or 15); everything else is `review` or `not established`. The output
  never says "ready".
- Checks: unsupported `reg*` columns; changed column types; invalid indexes; logical replication
  slots; data checksums; prepared transactions; database connection settings; carriage returns and
  line feeds in names (19); `btree_gist` `inet`/`cidr` indexes (19); `pg_catalog` function
  shadowing, the Snowball stemmer change and full-text/pg_trgm locale-provider exposure (19);
  system-defined composite types and child-table `NOT NULL` gaps (18 or later); extension packages
  and pending updates; collation version drift; locale and encoding, including `MULE_INTERNAL`
  (19); Unicode-sensitive objects (source 17 or later); md5 passwords (18 or later); planner
  statistics the upgrade does not carry (all up to 17; extended statistics data on 18); the build
  settings the target must match.
- Database-scoped checks add a `not established` row naming the other connectable databases instead
  of a false clear. The target's packages, libraries, locales and build are always not established.
- Rows that `pg_upgrade --check` also reports were compared with it on real clusters (14→18, 15→19,
  17→18, 17→19, 18→19).
- `upgrade_ready_command(target_major)` prints one fix statement per finding with when to run it,
  its lock and its cost. It never executes anything.
- `upgrade_ready_after(source_major)` runs on the upgraded database and lists what is still left to
  do: collation version drift, extension updates, invalid indexes, md5 passwords,
  Unicode-sensitive objects, and relations or extended statistics objects with no planner
  statistics (each with its `ANALYZE`, plus one `vacuumdb` line for the cluster). It needs nothing
  stored from before the upgrade; the source major is the caller's statement, used only for the bundled Unicode version.
- Optional siblings: `upgrade_ready_family(target_major)` adds pg_migration_guard's lock, rewrite
  and safer sequence to printed `ALTER TABLE` statements, and pg_index_waste's drop-candidate
  reading to printed `REINDEX INDEX` statements. Neither is required.
- `EXECUTE` is revoked from `PUBLIC`; the documented reader role is `upgrade_ready_reader`. No
  function is `SECURITY DEFINER`. PostgreSQL 13 and older refuse the install.
- Every function sets `search_path = pg_catalog, pg_temp` and calls its own functions schema-qualified,
  so an object planted in the extension's schema with a built-in's name never runs inside it.
- Recorded defects: each fixed bug has a patch in `defects/` that puts it back, and CI requires the
  test that caught it to fail again (`scripts/check-defects.sh`).
- `scripts/check-upgrade.sh`, `scripts/check-uninstall.sh` and `scripts/bench-overhead.sh` (a
  1,203-relation fixture: medians of about 80 to 165 ms per call on 14 to 19).

Security contact: security@slonik.vip.
