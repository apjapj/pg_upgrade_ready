# pg_upgrade_ready changes

## 0.3.0 (2026-12-30)

The first release after 0.1.0. It carries the 0.2.0 changes below; 0.2.0 itself was never
published.

Three checks for what a newer major removed. Each was confirmed with real `pg_upgrade` runs between
neighbouring majors: in every case below except the contrib extensions, `pg_upgrade --check`
passes and the upgrade stops later, while the schema is restored.

- **removed settings**: a setting the target removed (for example `force_parallel_mode` in 16,
  `old_snapshot_threshold` in 17, `escape_string_warning` in 19) stored with `ALTER ROLE`,
  `ALTER DATABASE`, `ALTER ROLE ... IN DATABASE` or on a function or procedure is `blocking`, and
  `upgrade_ready_command()` prints the `RESET` statement. A removed setting in `postgresql.conf` or
  `postgresql.auto.conf` is `review`: `pg_upgrade` does not copy those files, but a new server
  started with them refuses to start. Every reader gets that row; the file name is shown to
  superusers and members of `pg_read_all_settings`.
- **removed catalog functions and columns**: a view, rule, column default, constraint, index
  expression or predicate, policy, trigger condition, statistics expression, partition key,
  aggregate, operator or SQL-standard (`BEGIN ATOMIC`) function body that uses a removed catalog
  function or column (for example `pg_start_backup()` in 15, `pg_stat_bgwriter.checkpoints_timed`
  in 17, `pg_stat_subscription_stats.sync_error_count` in 19) is `blocking`, one row per object.
  Uses that PostgreSQL records in `pg_depend`, or that the stored tree binds by OID, are
  `certain`; a column of a pinned catalog such as `pg_database.datlastsysoid` is `likely`. A plain
  SQL or PL/pgSQL body that names a removed function is `review` `possible`: it is kept as text,
  so the upgrade succeeds and the call fails later.
- **removed contrib extensions**: `adminpack` and `old_snapshot` are not shipped from 17;
  `pg_upgrade --check` stops at "presence of required libraries". `blocking`.
- The removed lists come from a catalog comparison of stock 14.25, 15.20, 16.16, 17.12, 18.7 and
  19.0 servers. Members of installed extensions are left out: their scripts re-create them.
- Update path from 0.1.0: `ALTER EXTENSION pg_upgrade_ready UPDATE` runs the 0.1.0 to 0.2.0 and 0.2.0
  to 0.3.0 scripts in turn and replaces `upgrade_ready()` and `upgrade_ready_command()` in place;
  grants and the other functions are kept.

## 0.2.0 (not published; shipped in 0.3.0)

- New check in `upgrade_ready()`: column options and target minor release. The PostgreSQL releases
  of 2026-11-12 (14.25, 15.20, 16.16, 17.12, 18.7 and 19.0, the CVE-2026-6460 fix) store an
  internal column option, `pg_attver`, for every column created or altered on them. `pg_upgrade`
  writes it back on the new cluster, and a new server older than those releases rejects it with
  `unrecognized parameter "pg_attver"` while it restores the schema, after `pg_upgrade --check` has
  passed. Measured with real `pg_upgrade`: 17.12 to 18.6 fails; 17.12 to 18.7 and 17.11 to 18.6
  work. Tables, partitioned tables, materialized views and foreign tables carry it back; views,
  composite types and indexes do not. The `review` row counts the columns and names the oldest
  release of the target major that accepts the option (15.20, 16.16, 17.12, 18.7 or 19.0). A
  column option that no released PostgreSQL knows gets its own `review` row. Released servers know
  only `n_distinct` and `n_distinct_inherited` as column options, and no built-in table or index
  option was removed between 14 and 19, so those cannot cause this failure.
- Update path from 0.1.0: `ALTER EXTENSION pg_upgrade_ready UPDATE` replaces `upgrade_ready()` in
  place; grants and the other functions are kept.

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
