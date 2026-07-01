# boro/pgautoupgrade

**Postgres that upgrades its own data directory in place, on boot, with [`pgvector`](https://github.com/pgvector/pgvector) built in.**

[![Docker Pulls](https://img.shields.io/docker/pulls/boro/pgautoupgrade?logo=docker)](https://hub.docker.com/r/boro/pgautoupgrade)
[![Image Size](https://img.shields.io/docker/image-size/boro/pgautoupgrade/17?logo=docker&label=17)](https://hub.docker.com/r/boro/pgautoupgrade/tags)
[![PostgreSQL](https://img.shields.io/badge/PostgreSQL-13%20%7C%2014%20%7C%2015%20%7C%2016%20%7C%2017%20%7C%2018-336791?logo=postgresql&logoColor=white)](https://www.postgresql.org/)

Point this image at an existing Postgres volume and the first time it starts it runs `pg_upgrade` for you, then comes up on the new major version. No `pg_dump` / restore dance, no separate migration tooling. When the next major ships, you bump the tag and restart.

It is a drop-in replacement for the official `postgres` image, built on top of [`pgautoupgrade`](https://github.com/pgautoupgrade/docker-pgautoupgrade) (which does the auto-upgrade) with `pgvector` compiled in so that databases using the `vector` type actually survive the upgrade. The stock image can't do that — see [Why pgvector matters](#why-pgvector-matters-for-upgrades).

## Supported tags

The primary tag is the bare Postgres major. Every image builds on Debian 13 (trixie) and bakes in the same pgvector version.

| Tag | Postgres | Base | pgvector |
| --- | --- | --- | --- |
| `18` | 18 | Debian 13 (trixie) | 0.8.3 |
| `17` | 17 | Debian 13 (trixie) | 0.8.3 |
| `16` | 16 | Debian 13 (trixie) | 0.8.3 |
| `15` | 15 | Debian 13 (trixie) | 0.8.3 |
| `14` | 14 | Debian 13 (trixie) | 0.8.3 |
| `13` | 13 | Debian 13 (trixie) | 0.8.3 |

Each major also publishes a version-pinned tag if you want to lock the exact pgvector build, for example `17-pgvector0.8.3`. All tags build from the same [Dockerfile](https://github.com/TheBoroer/docker-pgautoupgrade/blob/main/Dockerfile).

```bash
docker pull boro/pgautoupgrade:17
```

## Quick start

Run it like the official `postgres` image:

```bash
docker run -d --name pg \
  -e POSTGRES_PASSWORD=secret \
  -p 5432:5432 \
  -v pgdata:/var/lib/postgresql/data \
  boro/pgautoupgrade:17
```

Or with Compose:

```yaml
services:
  db:
    image: boro/pgautoupgrade:17
    environment:
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    volumes:
      - pgdata:/var/lib/postgresql/data
    ports:
      - "5432:5432"

volumes:
  pgdata:
```

**Upgrading an existing database?** Stop your current Postgres container, keep the same volume, and start this image at the major you want to land on. On first boot it detects the old cluster, runs `pg_upgrade` in place, reindexes, and starts serving. Subsequent boots are a no-op. Read the [production checklist](#upgrading-in-production) before doing this on data you care about.

## Extensions

**`pgvector` is baked in** on the target major. It's a third-party extension that has to be compiled against the server, so it can't be enabled with a plain `CREATE EXTENSION` on the stock image — this one ships it ready to use:

```sql
CREATE EXTENSION vector;
```

The other extensions I reach for are all standard [contrib](https://www.postgresql.org/docs/current/contrib.html) modules that already ship in the base Postgres image, so they need no baking — just enable them:

| Extension | Enable with | Notes |
| --- | --- | --- |
| `pg_stat_statements` | `CREATE EXTENSION pg_stat_statements;` | Query performance stats. Also add `pg_stat_statements` to `shared_preload_libraries` for it to collect. |
| `pg_trgm` | `CREATE EXTENSION pg_trgm;` | Trigram fuzzy text search and similarity. |
| `hstore` | `CREATE EXTENSION hstore;` | Key/value column type. |
| `uuid-ossp` | `CREATE EXTENSION "uuid-ossp";` | UUID generation functions. |
| `pgcrypto` | `CREATE EXTENSION pgcrypto;` | Cryptographic functions. |

Because contrib modules exist in both the old and new clusters, `pg_upgrade` carries them across without any extra work.

## How the in-place upgrade works

`pgautoupgrade` bundles the *old* Postgres binaries alongside the target major. On boot it reads `PG_VERSION` in your data directory:

- **Data dir is already the target major** → normal startup, nothing to do.
- **Data dir is older** → runs `pg_upgrade --link` in place (hard-links files, fast and space-efficient), optionally reindexes, then starts the server on the new major.

So the whole "upgrade" is: change the image tag, restart. The upgrade happens exactly once per major jump.

## Environment variables

Standard `postgres` image variables all work (`POSTGRES_PASSWORD`, `POSTGRES_USER`, `POSTGRES_DB`, `PGDATA`, `POSTGRES_INITDB_ARGS`, …). On top of those, `pgautoupgrade` adds:

| Variable | Default | Purpose |
| --- | --- | --- |
| `PGAUTO_REINDEX` | `yes` | Reindex the cluster after an upgrade. Recommended: collation and index changes across majors can otherwise leave subtly broken indexes. |
| `PGAUTO_ONESHOT` | `no` | If `yes`, run the upgrade and then **exit** instead of starting the server. Handy as a Kubernetes `initContainer` or a one-off migration job. |

One-shot example:

```bash
docker run --rm -e PGAUTO_ONESHOT=yes \
  -v pgdata:/var/lib/postgresql/data \
  boro/pgautoupgrade:17
```

## Upgrading in production

`pg_upgrade --link` hard-links files into the new cluster and mutates the old data directory. There is no clean rollback if it fails midway, so treat it like any other one-way migration:

1. **Back up first.** A verified `pg_dump`, snapshot, or volume copy. Not optional.
2. **Check your pgvector version.** This image ships the version in the [tags table](#supported-tags). It must be **>=** the version your current cluster has, or `CREATE EXTENSION` will fail on a version mismatch during the upgrade. If prod runs a newer pgvector, [build](#build-from-source) with a matching `PGVECTOR_REF` first.
3. **Stop the app**, start this image on the same volume, and watch the logs for the `pg_upgrade` run to finish.
4. **Bump the extension** once the server is up: `ALTER EXTENSION vector UPDATE;`
5. **Sanity check** vector queries and indexes, then bring the app back.

## Build from source

The image is a single parameterized Dockerfile. A `Makefile` wraps the common builds:

```bash
# Defaults: PG 17 (Debian trixie base), pgvector v0.8.3
make build

# Override the target major:
make build PG_MAJOR=16

# Override pgvector too:
make build PG_MAJOR=16 PGVECTOR_REF=v0.8.3

# Multi-arch build + push (needs `docker buildx` + `docker login`):
make push PG_MAJOR=17
```

Under the hood the Makefile passes two build args to the Dockerfile:

- `PGAUTO_TAG` — base `pgautoupgrade` tag, `<major>-trixie` (e.g. `17-trixie`).
- `PGVECTOR_REF` — pgvector git tag to compile (e.g. `v0.8.3`). See [pgvector releases](https://github.com/pgvector/pgvector/tags).

CI builds the full major matrix (13 through 18, linux/amd64 + linux/arm64) on push to `main` and on release tags — see [`.github/workflows/build-and-push.yml`](https://github.com/TheBoroer/docker-pgautoupgrade/blob/main/.github/workflows/build-and-push.yml).

## Caveats

- **Debian trixie only.** Every tag is pinned to the Debian 13 (trixie) base for reproducible glibc/collation. The Alpine base builds Postgres from source and needs a different set of build deps for pgvector (`clang`, `llvm`, `build-base`, `postgresql-dev`); not shipped, add an Alpine Dockerfile if you need it.
- **PG 13 is end-of-life upstream** (final community release Nov 2025). The `13` tag exists mainly so you can land legacy data on it before moving further; prefer a supported major as the target.
- **Only the target major gets pgvector.** That's all `pg_upgrade` needs (the old server dumps schema only). Don't expect the bundled old binaries to carry the extension.
- **Reindexing large vector indexes is slow.** The post-upgrade reindex rebuilds HNSW / IVFFlat indexes, which can take a while on big tables.
- Inherits every upstream `pgautoupgrade` caveat. Have backups.

### Why pgvector matters for upgrades

`pg_upgrade` refuses to proceed unless **every extension in the old cluster also exists in the new one**: it loads each extension library against the new server during its compatibility check, then runs `CREATE EXTENSION` while restoring the schema. The stock `pgautoupgrade` image has no `pgvector`, so any database using the `vector` type fails to upgrade. Baking `pgvector` into the target major is what makes the upgrade "just work".

## Credits & source

- **This image:** [TheBoroer/docker-pgautoupgrade](https://github.com/TheBoroer/docker-pgautoupgrade)
- **Auto-upgrade base:** [pgautoupgrade/docker-pgautoupgrade](https://github.com/pgautoupgrade/docker-pgautoupgrade)
- **Vector extension:** [pgvector/pgvector](https://github.com/pgvector/pgvector)

Component licenses apply: PostgreSQL (PostgreSQL License), pgvector (PostgreSQL License). This packaging is provided as-is.
