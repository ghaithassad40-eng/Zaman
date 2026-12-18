#!/usr/bin/env bash
# Rebuilds a throwaway database from the migrations and runs the checks for
# 0008. Needs a local Postgres you can create databases on, e.g.:
#   PGURL="postgresql://postgres@localhost:5432" supabase/tests/run.sh
#
# 01_live_only_stubs.sql approximates objects that exist only in production
# (the migrations folder is incomplete). Replace it with a real
# `supabase db pull` once the project is restored.
set -euo pipefail
cd "$(dirname "$0")/.."
DB=zaman_test
P="psql ${PGURL:-postgresql://postgres@localhost:5432}"
$P/postgres -qc "drop database if exists $DB" -c "create database $DB"
PSQL="$P/$DB -v ON_ERROR_STOP=1 -q -X"
# The old migrations create functions before the tables they use.
export PGOPTIONS='-c check_function_bodies=off'
$PSQL -f tests/00_supabase_stubs.sql
for f in migrations/000[1-5]*.sql; do $PSQL -f "$f"; done
$PSQL -f tests/01_live_only_stubs.sql
for f in migrations/000[6-7]*.sql; do $PSQL -f "$f"; done
unset PGOPTIONS
$PSQL -f migrations/0008_critical_integrity_and_roles.sql
$PSQL -f migrations/0008_critical_integrity_and_roles.sql   # must be re-runnable
$P/$DB -X -f tests/0008_checks.sql | grep -v '^$'
