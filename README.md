# Migration Proof

Shows what a database migration will really do **before you merge it**: "this deletes 1,200 values", not just "this drops a column".

**Works with EF Core migrations and `.sql` files** — it works out from the SQL whether a file is for PostgreSQL, SQL Server, MySQL, SQLite or Oracle, or you can set `provider` (Flyway, goose, dbmate, Prisma, or Django via `sqlmigrate`). It does not read Hibernate mappings, Liquibase XML or Rails migrations.

> **Pilot.** For use in development only, on pull requests. Do not point it at a production database.

On each pull request it reads the changed EF Core migrations and `.sql` files, comments with what it found, and fails the check on dangerous changes until someone adds the `migration-approved` label.

- **Finds** data loss, changes that fail on existing data, and possible race conditions
- **Reads** EF Core migrations and plain SQL (Flyway, goose, dbmate, Prisma, Django via `sqlmigrate`)
- **Measures** against PostgreSQL, SQL Server, MySQL, MariaDB, SQLite or Oracle
- **Stays in your CI.** Your code and data are not sent anywhere except the comment on your own pull request. With a subscription key, only the key and repository name are sent to our licence server, to check your subscription

## What you get

A comment on the pull request. Part of a real report on a made-up demo database (5 of its 9 findings):

**1 file checked: 6 dangerous, 3 warnings.**

| Rule | Level | Affected | Finding |
|---|---|---|---|
| MG002 | Danger | 1,200 values | Drops column paymentmethods.CardNumber and its data. |
| MG002 | Danger | 900 values | Drops column paymentmethods.CardHolderName and its data. |
| MG052 | Danger | 1,200 rows | Raw SQL updates or deletes every row (no WHERE clause). |
| MG001 | Danger | 3 rows | Drops table cardtypes and every row in it. |
| MG060 | Warning | - | Possible race: data is copied, then the old copy is dropped. Rows the running app writes in between are lost. |

## Use it

```yaml
name: Migration Proof
on:
  pull_request:
    types: [opened, synchronize, reopened, labeled, unlabeled]
permissions:
  contents: read
  pull-requests: write
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: codingwithstephen/migration-proof@v2
        with:
          path: src/Data/Migrations
```

Linux (x64) runners only.

## On the pull request

- A comment on each risky line: why it matters and how to fix it
- A summary with the same advice and a review checklist (ticks survive new pushes)
- With a database: the views that read a table you drop, rename or retype

To see **before and after**, give it two copies: `connection-string` (before) and `after-connection-string` (your workflow applies the migration to this one first, for example with `dotnet ef database update`). It reports tables and columns added or removed, type changes, row counts and non-empty value counts. It counts every column, so use small copies.

## Price

| | Price |
|---|---|
| File checks, any repository | Free |
| Row counts on public repositories | Free |
| Row counts on private repositories | £29 per repository per month |
| Row counts on every private repository in one organisation | £99 per month |

**[Subscribe to the pilot](https://codingwithstephen.github.io/migration-proof/)** and your licence key is shown straight after payment. You add it once. Save it as a secret and add `licence-key: ${{ secrets.MIGRATION_PROOF_KEY }}`. Without a key, private repositories still get the file checks.

## Measure against your data

Restore a **development copy** of your database, as it is before the migration, never the production database itself, in an earlier step. Then add:

```yaml
          provider: postgres   # sqlserver, mysql (also MariaDB), sqlite, oracle
          connection-string: ${{ secrets.MIGRATION_DB_COPY }}
```

Use a read-only user. It only runs counts and never executes the migration. Row counts appear in the pull request comment, so consider who can read it. Findings that affect no data are cleared.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `path` | `.` | Folder holding your migrations |
| `provider` | worked out from `.sql` files | Database type. Required with `connection-string` |
| `connection-string` | | A read-only copy of your database |
| `licence-key` | | Needed for row counts on private repositories |
| `sign-off-label` | `migration-approved` | Label that approves dangerous findings |
| `github-token` | the job token | Lists changed files and comments |

Anyone who can label pull requests can approve. Pull requests from forks get a read-only token, so the report appears in the job summary instead of a comment.

## Rules

| Rule | Meaning |
|---|---|
| MG001, MG002 | Drops a table or column |
| MG010, MG011, MG012 | Makes a column required, shortens it, or changes its type. Shortening is dangerous when the database copy has values that would be cut |
| MG020 | Adds a required column with no default |
| MG030 | Adds a unique index or key |
| MG031 | Adds a foreign key; counts rows that point to a missing parent |
| MG040 | Renames a table or column |
| MG050, MG051, MG052 | SQL it cannot read, TRUNCATE or DROP DATABASE/SCHEMA, update/delete with no WHERE |
| MG060 to MG063 | Possible race: copy then drop, clean up then constrain, check then insert, MAX() + 1 |
| MG070, MG071, MG072 | PostgreSQL: index, foreign key or check constraint that blocks writes while it runs |
| MG073 | `CONCURRENTLY` inside EF's transaction, which fails on deploy |
| MG013 | Narrows a type (long to int, less precision) |
| MG032 | Adds a check constraint that existing rows may break |
| MG053 | Passes the builder to a helper it can't follow (one in another file) |
| MG054 to MG057 | Seed data overwrites, `CASCADE`, permission changes, checks switched off |
| MG076, MG077, MG078 | PostgreSQL: table rewrite, `SET NOT NULL` scan, blocking index drop |
| MG080 to MG085 | Drops a view, routine, sequence, index, constraint or default; allows NULL |
| MG090, MG091 | New table with no primary key; money as floating point |
| MG100, MG101 | `COMMIT` inside EF's transaction; password in a migration |
| MG140 | SQL Server: offline index build |

To silence a warning, put `-- migration-proof:ignore MG070 reason` (`//` in C#) on that line or the line above. It stays listed in the report. Dangers still need the label.

## Limits

It is a safety net, not a guarantee. It does not execute your migration, SQL is read by a lightweight parser, and race checks do not look at application code. Results against data are only as good as the copy. No Cosmos DB, MongoDB, Liquibase XML or Rails Ruby files.

## Licence

[Migration Proof Licence](LICENSE.md). Third-party components keep their own licences, listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
