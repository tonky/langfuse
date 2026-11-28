#!/usr/bin/env bash
set -euo pipefail

if [ -n "${ENACT_COLLECT_ONLY:-}" ]; then
  exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

PG_PORT="${ENVE_SERVICE_POSTGRES_PORT:?missing ENVE_SERVICE_POSTGRES_PORT}"
CH_PORT="${ENVE_SERVICE_CLICKHOUSE_PORT:?missing ENVE_SERVICE_CLICKHOUSE_PORT}"
S3_PORT="${ENVE_SERVICE_SEAWEEDFS_PORT:?missing ENVE_SERVICE_SEAWEEDFS_PORT}"

LOCK_DIR="/tmp/enact-prep-dbs-${PG_PORT}-${CH_PORT}-${S3_PORT}"

is_db_ready() {
  if [ "${LANGFUSE_SEED_DB:-0}" = "1" ]; then
    psql "$DATABASE_URL" -Atqc "SELECT 1 FROM projects WHERE id = '7a88fb47-b4e2-43b8-a06c-a5ce950dc53a' LIMIT 1" 2>/dev/null | grep -qx "1"
  else
    psql "$DATABASE_URL" -Atqc "SELECT to_regclass('public.datasets') IS NOT NULL" 2>/dev/null | grep -qx "t"
  fi
}

if is_db_ready; then
  exit 0
fi

while ! mkdir "$LOCK_DIR" 2>/dev/null; do
  if is_db_ready; then
    exit 0
  fi
  sleep 0.2
done
trap 'rmdir "$LOCK_DIR" 2>/dev/null || true' EXIT

if is_db_ready; then
  exit 0
fi

# Create SeaweedFS bucket in parallel with DB setup.
(
  for _ in $(seq 1 30); do
    if curl -fsS -o /dev/null "http://127.0.0.1:${S3_PORT}/" 2>/dev/null || curl -sS -o /dev/null "http://127.0.0.1:${S3_PORT}/langfuse" 2>/dev/null; then
      break
    fi
    sleep 0.5
  done
  curl -fsS -X PUT "http://127.0.0.1:${S3_PORT}/langfuse" >/dev/null || true
) &
S3_PID=$!

# Run ClickHouse migrations + dev-tables in parallel with Postgres migrate/seed!
(
  CH_NATIVE_PORT="${ENVE_SERVICE_CLICKHOUSE_PORT_NATIVE:-9000}"
  CH_USER="${CLICKHOUSE_USER:-clickhouse}"
  CH_PASS="${CLICKHOUSE_PASSWORD:-clickhouse}"
  CH_DB="${CLICKHOUSE_DB:-default}"
  CH_TEMPLATE_DIR="$ROOT/.enact/state/ch-template"
  CH_TEMPLATE_SQL="$CH_TEMPLATE_DIR/ch-schema.sql"
  CH_TEMPLATE_SHA="$CH_TEMPLATE_DIR/ch-schema.sha256"

  ch_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum "$@" | awk '{print $1}'
    else
      shasum -a 256 "$@" | awk '{print $1}'
    fi
  }

  ch_schema_digest() {
    (
      cd "$ROOT"
      {
        find packages/shared/clickhouse/migrations -type f | LC_ALL=C sort
        printf '%s\n' packages/shared/clickhouse/scripts/dev-tables.sh
      } | while IFS= read -r f; do
        [ -f "$f" ] || continue
        printf '%s %s\n' "$f" "$(ch_sha256 "$f")"
      done | ch_sha256
    )
  }

  ch_client() {
    clickhouse client \
      --host="127.0.0.1" \
      --port="$CH_NATIVE_PORT" \
      --user="$CH_USER" \
      --password="$CH_PASS" \
      --database="$CH_DB" \
      "$@"
  }

  CH_EXPECTED_SHA="$(ch_schema_digest)"
  CH_RESTORE_ATTEMPTED=0
  if [ -n "$CH_EXPECTED_SHA" ] \
    && [ -s "$CH_TEMPLATE_SQL" ] \
    && [ -s "$CH_TEMPLATE_SHA" ] \
    && [ "$(cat "$CH_TEMPLATE_SHA" 2>/dev/null || true)" = "$CH_EXPECTED_SHA" ]; then
    CH_RESTORE_ATTEMPTED=1
  fi

  if [ "$CH_RESTORE_ATTEMPTED" = "1" ] && ch_client --multiquery < "$CH_TEMPLATE_SQL" >/dev/null 2>&1; then
    :
  else
    # Drop stale template files on digest mismatch or failed restore.
    rm -f "$CH_TEMPLATE_SQL" "$CH_TEMPLATE_SHA"
    # Clean any partial state from a failed template restore before running migrations.
    if [ "$CH_RESTORE_ATTEMPTED" = "1" ]; then
      for tbl in $(ch_client --query="SELECT name FROM system.tables WHERE database = currentDatabase() ORDER BY engine IN ('View', 'MaterializedView', 'LiveView', 'WindowView') DESC, name" 2>/dev/null || true); do
        ch_client --query="DROP TABLE IF EXISTS \`${tbl}\`" >/dev/null 2>&1 || true
      done
    fi
    pnpm --filter @langfuse/shared run ch:up
    pnpm --filter @langfuse/shared run ch:dev-tables
    mkdir -p "$CH_TEMPLATE_DIR"
    if ch_client --format=TabSeparatedRaw --query="SELECT concat(create_table_query, ';') FROM system.tables WHERE database = currentDatabase() AND name NOT LIKE '.inner%' ORDER BY engine IN ('View', 'MaterializedView', 'LiveView', 'WindowView') ASC, name ASC" > "$CH_TEMPLATE_SQL.tmp" 2>/dev/null \
      && [ -s "$CH_TEMPLATE_SQL.tmp" ] \
      && [ -n "$CH_EXPECTED_SHA" ]; then
      mv "$CH_TEMPLATE_SQL.tmp" "$CH_TEMPLATE_SQL"
      printf '%s\n' "$CH_EXPECTED_SHA" > "$CH_TEMPLATE_SHA.tmp" \
        && mv "$CH_TEMPLATE_SHA.tmp" "$CH_TEMPLATE_SHA" \
        || rm -f "$CH_TEMPLATE_SQL" "$CH_TEMPLATE_SHA.tmp"
    else
      rm -f "$CH_TEMPLATE_SQL.tmp" "$CH_TEMPLATE_SHA.tmp"
    fi
  fi
) &
CH_PID=$!

export DIRECT_URL="${DIRECT_URL:-$DATABASE_URL}"
export SHADOW_DATABASE_URL="postgresql://postgres@127.0.0.1:${PG_PORT}/postgres_shadow"

TEMPLATE_DIR="$ROOT/.enact/state/db-template"
if [ "${LANGFUSE_SEED_DB:-0}" = "1" ]; then
  TEMPLATE_SQL="$TEMPLATE_DIR/pg-seeded.sql"
  TEMPLATE_SHA="$TEMPLATE_DIR/pg-seeded.sha256"
else
  TEMPLATE_SQL="$TEMPLATE_DIR/pg-migrated.sql"
  TEMPLATE_SHA="$TEMPLATE_DIR/pg-migrated.sha256"
fi

pg_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@" | awk '{print $1}'
  else
    shasum -a 256 "$@" | awk '{print $1}'
  fi
}

pg_schema_digest() {
  (
    cd "$ROOT"
    {
      printf 'seed=%s\n' "${LANGFUSE_SEED_DB:-0}"
      {
        find packages/shared/prisma -type f
        if [ "${LANGFUSE_SEED_DB:-0}" = "1" ] && [ -d packages/shared/scripts/seeder ]; then
          find packages/shared/scripts/seeder -type f
        fi
      } | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s %s\n' "$f" "$(pg_sha256 "$f")"
      done
    } | pg_sha256
  )
}

PG_EXPECTED_SHA="$(pg_schema_digest || true)"
PG_RESTORED=0
if [ -n "$PG_EXPECTED_SHA" ] \
  && [ -s "$TEMPLATE_SQL" ] \
  && [ -s "$TEMPLATE_SHA" ] \
  && [ "$(cat "$TEMPLATE_SHA" 2>/dev/null || true)" = "$PG_EXPECTED_SHA" ]; then
  if psql "$DATABASE_URL" -q -f "$TEMPLATE_SQL" >/dev/null 2>&1 && is_db_ready; then
    PG_RESTORED=1
  fi
fi

if [ "$PG_RESTORED" -ne 1 ]; then
  rm -f "$TEMPLATE_SQL" "$TEMPLATE_SHA"
  pnpm --filter @langfuse/shared exec prisma migrate deploy
  if [ "${LANGFUSE_SEED_DB:-0}" = "1" ]; then
    pnpm --filter @langfuse/shared run db:seed
  fi
  mkdir -p "$TEMPLATE_DIR"
  if [ -n "$PG_EXPECTED_SHA" ] \
    && pg_dump "$DATABASE_URL" --no-owner --no-privileges --clean --if-exists > "$TEMPLATE_SQL.tmp" 2>/dev/null \
    && [ -s "$TEMPLATE_SQL.tmp" ]; then
    mv "$TEMPLATE_SQL.tmp" "$TEMPLATE_SQL"
    printf '%s\n' "$PG_EXPECTED_SHA" > "$TEMPLATE_SHA.tmp" \
      && mv "$TEMPLATE_SHA.tmp" "$TEMPLATE_SHA" \
      || rm -f "$TEMPLATE_SQL" "$TEMPLATE_SHA.tmp"
  else
    rm -f "$TEMPLATE_SQL.tmp" "$TEMPLATE_SHA.tmp"
  fi
fi

wait "$CH_PID"
wait "$S3_PID"

if [ "${LANGFUSE_SEED_EXAMPLES:-0}" = "1" ]; then
  pnpm --filter @langfuse/shared run db:seed:examples
fi
