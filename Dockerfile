# syntax=docker/dockerfile:1
#
# boro/pgautoupgrade
# ------------------
# pgautoupgrade (auto in-place pg_upgrade on boot) + the pgvector extension.
#
# Why this image exists:
#   pgautoupgrade bundles the OLD Postgres binaries so it can run pg_upgrade
#   automatically when it detects an older data directory. But pg_upgrade
#   refuses to proceed unless every extension referenced by the old cluster is
#   also present in the NEW cluster (it LOADs each extension library against the
#   new server during its compatibility check, then runs CREATE EXTENSION while
#   restoring the schema). The stock pgautoupgrade image has no pgvector, so a
#   database that uses the `vector` type fails to upgrade. This image bakes
#   pgvector into the target major so the upgrade just works.
#
# Build args:
#   PGAUTO_TAG     base pgautoupgrade tag = <PG_MAJOR>-<variant>, e.g. 17-trixie
#   PGVECTOR_REF   pgvector git tag to build, e.g. v0.8.3
#
# Notes:
#   - Debian trixie only (the -trixie tag exists for every major 13-18, pinned
#     to Debian 13 for reproducible glibc/collation). It descends from the
#     official postgres image, so PGDG apt + postgresql-server-dev-$PG_MAJOR are
#     present and pgvector compiles cleanly. The Alpine variant needs different
#     build deps (see README).
#   - pgvector is installed for the TARGET major only. That is all pg_upgrade
#     needs: the old server dumps schema-only (no library load), the new server
#     is where the extension must exist.

ARG PGAUTO_TAG=17-trixie
FROM pgautoupgrade/pgautoupgrade:${PGAUTO_TAG}

# Pin the pgvector release. Bump to upgrade pgvector itself.
# Releases: https://github.com/pgvector/pgvector/tags
ARG PGVECTOR_REF=v0.8.3

# PG_MAJOR is exported by the official postgres base layer.
RUN set -eux; \
    savedAptMark="$(apt-mark showmanual)"; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    git \
    postgresql-server-dev-"$PG_MAJOR"; \
    git clone --branch "$PGVECTOR_REF" --depth 1 https://github.com/pgvector/pgvector.git /tmp/pgvector; \
    cd /tmp/pgvector; \
    # OPTFLAGS="" drops -march=native so the binary is portable across CPUs.
    make OPTFLAGS=""; \
    make install; \
    cd /; \
    rm -rf /tmp/pgvector; \
    # Drop build-only packages so the runtime image stays slim.
    apt-mark auto '.*' > /dev/null; \
    apt-mark manual $savedAptMark > /dev/null; \
    apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false \
    build-essential git postgresql-server-dev-"$PG_MAJOR"; \
    rm -rf /var/lib/apt/lists/*

# Smoke test: the control file must be installed where Postgres expects it.
RUN test -f "$(pg_config --sharedir)/extension/vector.control"
