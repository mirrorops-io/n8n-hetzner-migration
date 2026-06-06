#!/usr/bin/env bash
#
# restore.sh — pull an encrypted Postgres dump from Hetzner Storage Box,
# decrypt, and restore into the live n8n-postgres container.
#
# Usage:
#   ./backup/restore.sh n8n_20260601_030000.sql.gpg
#
# Run this with the n8n container STOPPED if you want a clean restore:
#   docker compose stop n8n
#   ./backup/restore.sh <file>
#   docker compose start n8n
#
# Requires gpg with the matching PRIVATE key on the host that runs this.
# This is intentionally separate from the backup host so a single-host
# compromise cannot read its own backups.

set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 <backup-filename.sql.gpg>" >&2
    echo "Tip: list available backups with:" >&2
    echo "     rclone ls \"\$BACKUP_RCLONE_REMOTE\"" >&2
    exit 1
fi

FILE="$1"
cd "$(dirname "$0")/.."

if [[ -f .env ]]; then
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
else
    echo "FATAL: .env not found" >&2
    exit 1
fi

: "${POSTGRES_USER:?}"
: "${POSTGRES_DB:?}"
: "${BACKUP_RCLONE_REMOTE:?}"

TMPDIR_REAL="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_REAL"' EXIT

echo "[$(date -Iseconds)] downloading ${FILE}"
rclone copyto "${BACKUP_RCLONE_REMOTE}/${FILE}" "${TMPDIR_REAL}/${FILE}"

echo "[$(date -Iseconds)] decrypt + restore (you may be prompted for the GPG passphrase)"
gpg --decrypt "${TMPDIR_REAL}/${FILE}" \
    | docker exec -i n8n-postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"

echo "[$(date -Iseconds)] restore complete"
