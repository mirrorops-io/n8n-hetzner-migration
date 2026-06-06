#!/usr/bin/env bash
#
# postgres-backup.sh — nightly encrypted Postgres dump → Hetzner Storage Box.
#
# Wire this up via cron (root):
#   0 3 * * *  /opt/n8n-hetzner-migration/backup/postgres-backup.sh \
#                 >> /var/log/n8n-backup.log 2>&1
#
# Requires on the host:
#   * docker
#   * gpg with the public key for ${BACKUP_GPG_RECIPIENT} already imported
#   * rclone configured for ${BACKUP_RCLONE_REMOTE}
#
# Reads from .env in the parent dir.
#
# Exit codes:
#   0   success
#   1   missing env / tool
#   2   pg_dump failed
#   3   gpg encryption failed
#   4   upload failed

set -euo pipefail

cd "$(dirname "$0")/.."

if [[ -f .env ]]; then
    set -a
    # shellcheck disable=SC1091
    source .env
    set +a
else
    echo "FATAL: .env not found in $(pwd)" >&2
    exit 1
fi

: "${POSTGRES_USER:?must be set in .env}"
: "${POSTGRES_DB:?must be set in .env}"
: "${BACKUP_GPG_RECIPIENT:?must be set in .env}"
: "${BACKUP_RCLONE_REMOTE:?must be set in .env}"
: "${BACKUP_RETENTION_DAYS:=30}"

for bin in docker gpg rclone; do
    command -v "$bin" >/dev/null 2>&1 || { echo "FATAL: $bin not in PATH" >&2; exit 1; }
done

TIMESTAMP="$(date -u +%Y%m%d_%H%M%S)"
FILENAME="n8n_${TIMESTAMP}.sql.gpg"
TMPFILE="$(mktemp --suffix=.sql.gpg)"
trap 'rm -f "$TMPFILE"' EXIT

echo "[$(date -Iseconds)] starting backup → $FILENAME"

# Dump → encrypt → tmpfile (streamed, never written to disk plaintext)
if ! docker exec -i n8n-postgres \
        pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --clean --if-exists \
     | gpg --batch --yes --trust-model always \
           --encrypt --recipient "$BACKUP_GPG_RECIPIENT" \
           --output "$TMPFILE"; then
    echo "FATAL: pg_dump or gpg failed" >&2
    exit 2
fi

DUMP_BYTES="$(stat -c%s "$TMPFILE" 2>/dev/null || stat -f%z "$TMPFILE")"
echo "[$(date -Iseconds)] dump encrypted: ${DUMP_BYTES} bytes"

# Upload to Hetzner Storage Box
if ! rclone copyto "$TMPFILE" "${BACKUP_RCLONE_REMOTE}/${FILENAME}"; then
    echo "FATAL: rclone upload failed" >&2
    exit 4
fi

echo "[$(date -Iseconds)] uploaded → ${BACKUP_RCLONE_REMOTE}/${FILENAME}"

# Prune anything older than retention window
echo "[$(date -Iseconds)] pruning > ${BACKUP_RETENTION_DAYS}d old"
rclone delete --min-age "${BACKUP_RETENTION_DAYS}d" "$BACKUP_RCLONE_REMOTE" || true

echo "[$(date -Iseconds)] backup complete"
