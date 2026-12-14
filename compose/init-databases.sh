#!/bin/sh
set -eu

# Provision logically isolated PostgreSQL databases so vbot-controld and vcoder-cloudd
# never share tables, credentials, or schema state in Compose deployments.
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
  SELECT 'CREATE DATABASE vcoder_cloud'
  WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'vcoder_cloud')\gexec
EOSQL
