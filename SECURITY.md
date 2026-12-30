# Security policy

## Supported versions

| Version | Supported | Why |
|---|---|---|
| 0.1.0 | **yes** | the current tree; the tag decision is still pending |

Fixes are made on `main` and released as a new version. Released tags are not edited.

## Reporting a vulnerability

**Do not open a public issue.** There are two ways to report privately, and either is fine.

**By e-mail: security@slonik.vip.** This works today, and it keeps working: the
address does not depend on anything about this repository.

**By GitHub:** the **Report a vulnerability** button, on this repository's Security tab, under
Advisories. A report there is a private advisory that only you and the maintainers can see, and you
are credited on it. GitHub offers this on public repositories only, so it appears here once this
repository is public; the e-mail above is the channel that works either way.

Either way, please include the pg_upgrade_ready version (`SELECT extversion FROM pg_extension WHERE
extname = 'pg_upgrade_ready'`), the PostgreSQL major version, the roles the statements ran as and its
grants, and the smallest set of statements that shows the problem.

You will get an acknowledgement within 7 days. This is a small project maintained in spare time, so
there is no fixed date for a fix; you will be told what is planned, and credited in the CHANGELOG
unless you ask not to be.

## What counts

pg_upgrade_ready is pure SQL and runs inside the database with the privileges INSTALL.md describes, so
the issues that matter most are about privilege and plan handling:

- a role reading plan fields or local catalog data its grants should hide;
- a caller able to make the optional sibling lookup exceed its documented read-only surface or its
  `pg_bloat_cause` grants;
- a role able to execute a reader without the `EXECUTE` grant INSTALL.md says it needs;
- an extension function that runs with more privilege than the caller (`SECURITY DEFINER`) or changes
  a grant silently.

Plan data shown to a role that is entitled to see it is not a vulnerability, and neither is the
reader's cost on a large plan; those are ordinary issues.
