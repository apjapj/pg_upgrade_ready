# pg_upgrade_ready

**What will break when I upgrade?**

![Terminal output of pg_upgrade_ready on PostgreSQL 17 checking an upgrade to 18: a regproc column blocks pg_upgrade, checksums and an extension update need review, and the ALTER statements to run first are printed.](https://github.com/apjapj/pg_incident_watch/raw/main/images/pg_upgrade_ready.png)

A catalog pre-check for a PostgreSQL major upgrade, in pure SQL. It reads the catalog of the cluster
you are on and lists what `pg_upgrade` will refuse, what needs a look, and what it cannot see. It
never runs `pg_upgrade`, never connects to the target cluster and never changes anything.

```sql
SELECT check_name, object, state FROM upgrade_ready(18) WHERE state IN ('blocking', 'review');
```

```text
              check_name              |        object         |  state
--------------------------------------+-----------------------+----------
 unsupported reg* columns             | public.orders.handler | blocking
 checksums                            | pg_controldata        | review
 extension builds and pending updates | extension pg_trgm     | review
(3 rows)
```

```sql
SELECT object, statement FROM upgrade_ready_command(18) WHERE statement IS NOT NULL;
```

```text
        object         |                                   statement
-----------------------+-------------------------------------------------------------------------------
 public.orders.handler | ALTER TABLE public.orders ALTER COLUMN handler TYPE text USING handler::text;
 extension pg_trgm     | ALTER EXTENSION pg_trgm UPDATE TO '1.6';
(2 rows)
```

(PostgreSQL 17, target 18; a table with a `regproc` column and an older pg_trgm.)

**This is a catalog pre-check; `pg_upgrade --check` is the authority.** The report never says
"ready" or "compatible". What the catalog cannot show, such as the target's packages, libraries and
locales, is reported as **not established**, never as a pass.

## Install

Requirements: PostgreSQL 14 or later, a superuser to run `CREATE EXTENSION`. Pure SQL: no compiled
code, no `shared_preload_libraries`, no restart.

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

`EXECUTE` is revoked from `PUBLIC`. Grant the functions to a reader role as shown in
[INSTALL.md](INSTALL.md); the measured grant matrix is in [docs/grants.md](docs/grants.md).
PostgreSQL 13 and older refuse the install with a clear version error.

## What it does

- `upgrade_ready(target_major)` returns one row per finding, worst first: the check, the object,
  its state (`blocking`, `review`, `not established`, `not recognised` or `clear`), the detail,
  the evidence, a certainty, the fix (printed, never run), its cost and its risk. Targets 15 to 19,
  later than the server's own major.
- `upgrade_ready_text(target_major)` renders the same rows as sentences.
- `upgrade_ready_command(target_major)` prints one fix statement per finding, with when to run it,
  the lock it takes and its cost. It never executes anything; a finding without one complete
  statement says so.
- `upgrade_ready_after(source_major)` runs on the upgraded database and lists what is still left to
  do: collation version drift against the new host's libraries, extension updates, invalid indexes,
  md5 passwords, Unicode-sensitive objects, and tables or extended statistics objects that have no
  planner statistics, each with its `ANALYZE` and one `vacuumdb` line for the whole cluster. It needs
  nothing stored from before the upgrade.

`blocking` is used only where `pg_upgrade` refuses to run: stored `reg*` columns it cannot carry
over, and stored `aclitem` columns from 14 or 15 to 16 or later. Everything else is `review` or
`not established`.

The checks:

- unsupported `reg*` columns, and changed column types (`aclitem`);
- invalid indexes;
- logical replication slots, data checksums, prepared transactions;
- database connection settings, and carriage returns or line feeds in database, role and
  tablespace names (19);
- `btree_gist` `inet`/`cidr` indexes, `pg_catalog` function shadowing, the Snowball stemmer change
  and full-text/pg_trgm locale-provider exposure (19);
- system-defined composite types and child-table `NOT NULL` gaps (18 or later);
- extension packages and pending updates, collation version drift, locale and encoding
  (including `MULE_INTERNAL` for 19);
- Unicode-sensitive constraints, indexes, partition keys and materialized views (source 17 or
  later);
- md5 passwords (18 or later);
- planner statistics the upgrade does not carry: none up to 17, the data of `CREATE STATISTICS`
  objects on 18, everything from 19 (measured with real `pg_upgrade` runs);
- column options the new server must accept: the PostgreSQL releases of 2026-11-12 (14.25, 15.20,
  16.16, 17.12, 18.7 and 19.0) store an internal column option, `pg_attver`, and a new server older
  than those releases rejects it while `pg_upgrade` restores the schema, after `pg_upgrade --check`
  has passed. The row names the oldest release of the target major that accepts it. Column options
  that no released PostgreSQL knows (written by a different build) get a row each;
- what a newer major removed (measured with real `pg_upgrade` runs, where `pg_upgrade --check`
  passes and the schema restore stops): settings stored on roles, databases, roles in a database or
  functions and procedures (`blocking`, with the `RESET` statement), and settings in configuration
  files (`review`: a new server started with that file refuses to start); views, defaults,
  constraints, index expressions, policies, triggers, statistics, partition keys, aggregates,
  operators and SQL-standard function bodies that use a removed catalog function or column
  (`blocking`, one row per object); plain SQL and PL/pgSQL function bodies that name a removed
  function (`review`: the upgrade succeeds and the call fails later); and `adminpack` and
  `old_snapshot`, which PostgreSQL 17 no longer ships (`blocking`). Extension members are left out:
  their scripts re-create them;
- the build settings the target must match (always not established: only this side is visible).

Database-scoped checks read only the connected database. When other connectable databases exist,
they add a `not established` row naming the count; run the report in each database. Cluster-wide
rows say so.

## Optional siblings

`upgrade_ready_family(target_major)` adds what two other extensions know, when they are installed in
the same database:

- with `pg_migration_guard` 0.1.0 or later, each printed `ALTER TABLE` gets that extension's lock and
  rewrite reading, and its safer staged sequence where it proves one;
- with `pg_index_waste` 0.1.0 or later, each printed `REINDEX INDEX` says whether the index is a drop
  candidate, in which case dropping it, if nothing needs it, replaces the rebuild.

Neither is required. A sibling that is not installed gives one `not installed` row; the report
itself is complete without them.

## What it does not do

It reads no table rows, data files, binaries, logs or `pg_control`, opens no other connection and
runs no operating-system command. It does not compare a stored snapshot from before the upgrade
with the cluster after it.

## Testing

```bash
make lint      # database-free checks
make prove     # pgTAP, against a database with the extension installed
```

## License

PostgreSQL License. See [LICENSE](LICENSE).

<!-- BEGIN family section: generated from scripts/family.toml by scripts/family-section.py; edit the list, not this text -->
## The family

pg_upgrade_ready is one of a family of small, pure-SQL PostgreSQL extensions. Each one answers one question and installs on its own. Any combination can share a database. The family at the time of this release:

| Extension | Question it answers |
|---|---|
| [pg_lock_tree](https://github.com/apjapj/pg_lock_tree) | What is stuck right now? |
| [pg_bloat_cause](https://github.com/apjapj/pg_bloat_cause) | What is keeping dead rows from being cleaned up? |
| [pg_limit_runway](https://github.com/apjapj/pg_limit_runway) | Which hard limit will we hit next, and when? |
| [pg_migration_guard](https://github.com/apjapj/pg_migration_guard) | Will this change lock production? |
| [pg_config_risk](https://github.com/apjapj/pg_config_risk) | Which setting is putting my data at risk? |
| [pg_query_regress](https://github.com/apjapj/pg_query_regress) | What got slower since yesterday? |
| [pg_index_waste](https://github.com/apjapj/pg_index_waste) | Which indexes cost more than they give? |
| [pg_slow_cause](https://github.com/apjapj/pg_slow_cause) | What in this plan is making the query slow? |
| [pg_wal_pressure](https://github.com/apjapj/pg_wal_pressure) | Why is WAL piling up? |
| [pg_lag_cause](https://github.com/apjapj/pg_lag_cause) | Why is the standby behind? |
| **pg_upgrade_ready** (this extension) | What will break when I upgrade? |
| [pg_privilege_drift](https://github.com/apjapj/pg_privilege_drift) | Who can do more than they should? |
| [pg_connection_cause](https://github.com/apjapj/pg_connection_cause) | Who is using all the connections? |
| [pg_corruption_scope](https://github.com/apjapj/pg_corruption_scope) | What is damaged, and how far does it go? |

The current list, the shared alert format and the reference listener are in [pg_incident_watch](https://github.com/apjapj/pg_incident_watch). That repository also has the script that installs the extensions together in one database and runs their tests.
<!-- END family section -->
