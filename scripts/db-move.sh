#!/usr/bin/env bash
# Copies FLIQ's database into Supabase. Run by the GitHub workflow
# "Move database to Supabase" (.github/workflows/db-move.yml); see
# docs/move-database-to-supabase.md for the whole procedure.
#
#   OLD_DATABASE_URL     the current database (a direct, non-pooled address)
#   SUPABASE_DIRECT_URL  Supabase's "Session pooler" address (port 5432)
#   FREEZE_OLD=yes       make the old database read-only first, so nothing
#                        written during the copy is lost (undo: "unfreeze")
#   OVERWRITE=yes        replace FLIQ tables already in Supabase (a re-run)
#
#   scripts/db-move.sh copy | unfreeze
set -euo pipefail

: "${OLD_DATABASE_URL:?Set OLD_DATABASE_URL}"
: "${SUPABASE_DIRECT_URL:?Set SUPABASE_DIRECT_URL}"

old() { psql "$OLD_DATABASE_URL" -v ON_ERROR_STOP=1 -qAt "$@"; }
new() { psql "$SUPABASE_DIRECT_URL" -v ON_ERROR_STOP=1 -qAt "$@"; }

set_old_read_only() {
  old -c "SET default_transaction_read_only = off" -c "DO \$\$ BEGIN EXECUTE format('ALTER DATABASE %I SET default_transaction_read_only = $1', current_database()); END \$\$;"
}

case "${1:-}" in
  unfreeze)
    set_old_read_only off
    echo "The old database accepts changes again."
    exit 0
    ;;
  copy) ;;
  *)
    echo "Usage: $0 copy | unfreeze" >&2
    exit 2
    ;;
esac

echo "== Checking both databases can be reached"
echo "Old database:  $(old -c 'SHOW server_version')"
echo "Supabase:      $(new -c 'SHOW server_version')"

existing=$(new -c "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")
if [ "$existing" != "0" ] && [ "${OVERWRITE:-no}" != "yes" ]; then
  echo "Supabase already has $existing table(s) in its public schema." >&2
  echo "If they are from an earlier copy, run again with 'overwrite' ticked." >&2
  exit 1
fi

if [ "${FREEZE_OLD:-no}" = "yes" ]; then
  echo "== Making the old database read-only (the website keeps showing content)"
  set_old_read_only on
  # Close existing connections so they pick up the read-only setting. Some
  # hosts don't allow this; the setting still applies to every new connection.
  old -c "SELECT count(pg_terminate_backend(pid)) FROM pg_stat_activity
          WHERE datname = current_database() AND pid <> pg_backend_pid() AND usename = current_user" \
    >/dev/null 2>&1 || echo "(Couldn't close open connections; continuing.)"
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "== Copying"
pg_dump "$OLD_DATABASE_URL" --schema=public --no-owner --no-privileges --format=plain --file="$work/fliq.sql"
{
  echo "SET client_min_messages = warning;"
  if [ "${OVERWRITE:-no}" = "yes" ]; then
    # Drop only tables, views and types in public; the schema itself and
    # Supabase's grants on it stay.
    cat <<'SQL'
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
    EXECUTE format('DROP TABLE IF EXISTS public.%I CASCADE', r.tablename);
  END LOOP;
  FOR r IN SELECT t.typname FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
           WHERE n.nspname = 'public' AND t.typtype = 'e' LOOP
    EXECUTE format('DROP TYPE IF EXISTS public.%I CASCADE', r.typname);
  END LOOP;
END $$;
SQL
  fi
  # Supabase already has a public schema.
  sed -e 's/^CREATE SCHEMA public;$/CREATE SCHEMA IF NOT EXISTS public;/' "$work/fliq.sql"
  # Lock every table against Supabase's automatic web API. The website and
  # backend connect as the table owner, which isn't affected.
  cat <<'SQL'
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', r.tablename);
  END LOOP;
END $$;
SQL
} > "$work/restore.sql"

# One transaction: if anything fails, Supabase is left exactly as it was.
new --single-transaction -f "$work/restore.sql" >/dev/null

echo "== Copy finished"
