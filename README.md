# n8n on Hetzner — Production Stack

The exact `docker-compose.yml`, `Caddyfile`, firewall rules, and backup
script behind the video [I Migrated 47 Production Workflows From n8n Cloud
to Hetzner. Here Is Every Cost.](https://youtube.com/@MirrorOps)

This is not a five-minute tutorial.  It is the production stack that took
me one weekend to migrate to and has been running 47 workflows in
production since.

## What you get

- `docker-compose.yml` — n8n + Postgres + Redis + Caddy, queue mode enabled
- `Caddyfile` — automatic Let's Encrypt SSL, basic auth on the editor,
  webhook endpoints stay open, security headers default-on
- `backup/postgres-backup.sh` — nightly GPG-encrypted dump to a Hetzner
  Storage Box with 30-day rotation
- `backup/restore.sh` — companion restore script
- `firewall/hetzner-rules.md` — Cloud Firewall config for layer 1
- `firewall/fail2ban-jail.local` — host-level SSH brute-force protection

Everything is MIT licensed.  Use it however you like.

## Architecture

```
                       ┌──────────────────────────────┐
   Internet ───443──▶  │  Hetzner Cloud Firewall      │
   Internet ───80───▶  │  (drops everything else)     │
   Internet ───22───▶  │  (only your IPs)             │
                       └──────────────┬───────────────┘
                                      │
                       ┌──────────────▼───────────────┐
                       │  Hetzner CX22 — 5.83 €/mo    │
                       │  ┌────────────────────────┐  │
                       │  │ caddy   (reverse proxy)│  │  ◀── TLS + basic auth
                       │  └──────────┬─────────────┘  │
                       │             │                │
                       │  ┌──────────▼─────────────┐  │
                       │  │ n8n     (app)          │  │
                       │  └──────┬───────────┬─────┘  │
                       │         │           │        │
                       │  ┌──────▼──┐   ┌────▼─────┐  │
                       │  │postgres │   │  redis   │  │
                       │  │ (state) │   │ (queue)  │  │
                       │  └─────────┘   └──────────┘  │
                       └──────────────────────────────┘
                                      │ nightly 03:00
                                      ▼
                       ┌──────────────────────────────┐
                       │  Hetzner Storage Box BX11    │
                       │  (1 TB, 3.30 €/mo)           │
                       │  GPG-encrypted Postgres dumps│
                       └──────────────────────────────┘
```

**Why these four containers:**

- **Caddy** — terminates TLS, handles Let's Encrypt automatically, basic-auths
  the editor UI without blocking webhook callers.
- **n8n** — the application itself, official image, no fork.
- **Postgres** — replaces n8n's default SQLite, which becomes the bottleneck
  above a few hundred executions per day.
- **Redis** — required for queue mode (`EXECUTIONS_MODE=queue`), which lets
  worker processes run workflows in parallel.

## Cost

| Item                                     | Monthly cost   |
|------------------------------------------|----------------|
| Hetzner CX22 (2 vCPU, 4 GB RAM, 40 GB)   | 5.83 €         |
| Hetzner Storage Box BX11 (1 TB)          | 3.30 €         |
| Hetzner Cloud Firewall                   | 0.00 €         |
| Domain (amortized)                       | ~1.00 €        |
| **Total**                                | **~10 €/mo**   |

For context, n8n Cloud Pro was 240 USD/month for the same workload.

## Setup

Requirements on a fresh Ubuntu 24.04 server:

```bash
# 1.  Docker + Compose
curl -fsSL https://get.docker.com | sh
apt install -y docker-compose-plugin gpg rclone fail2ban ufw

# 2.  Clone this repo
git clone https://github.com/mirrorops-io/n8n-hetzner-migration.git \
    /opt/n8n-hetzner-migration
cd /opt/n8n-hetzner-migration

# 3.  Configure
cp .env.example .env
$EDITOR .env  # fill in every variable

# Generate values the .env asks for
openssl rand -hex 16            # N8N_ENCRYPTION_KEY
openssl rand -base64 24         # POSTGRES_PASSWORD
docker run --rm caddy:2-alpine caddy hash-password \
    --plaintext 'your-editor-password'  # BASICAUTH_HASH

# 4.  Firewall + fail2ban (layer 1 + layer 2)
cp firewall/fail2ban-jail.local /etc/fail2ban/jail.local
systemctl enable --now fail2ban
# Cloud Firewall: configure in Hetzner console per firewall/hetzner-rules.md

# 5.  Backups (layer 3)
gpg --import backup-pubkey.asc  # whichever recipient key you generated
rclone config                   # set up hetzner-storage remote
crontab -e
# Add:  0 3 * * *  /opt/n8n-hetzner-migration/backup/postgres-backup.sh \
#                      >> /var/log/n8n-backup.log 2>&1

# 6.  Boot
docker compose up -d
docker compose logs -f n8n
```

DNS your domain to the server's IPv4 (and IPv6 if you want).  Caddy will
fetch a Let's Encrypt cert on first request, usually within 30 seconds.

## Migration — what other tutorials skip

If you are migrating from n8n Cloud, four things break that nobody warns
you about.  All four are covered in the video, but the short version:

1. **Webhook URLs.**  Every third-party service registered with your
   `n8n.cloud` webhook URL needs to be updated.  Audit them all before you
   cut over.
2. **Credentials.**  n8n Cloud's export does not include credentials in
   usable form.  Plan ~4 hours to re-enter OAuth tokens by hand.
3. **Timezone.**  `TZ` defaults to UTC.  Set it explicitly in `.env` to
   your local timezone, then test every scheduled workflow.
4. **Execution history.**  The cloud export does not include it.  If you
   need an audit trail, export the relevant records via the n8n API before
   you migrate.

The migration runbook with the credential audit template and webhook
tracker spreadsheet is a free download at
<https://mirrorops.io/n8n-migration>.

## Security model

Three layers, in this order:

1. **Hetzner Cloud Firewall** drops everything that is not 80/443/22 at
   the cloud edge.  Postgres and Redis never touch the public internet.
2. **fail2ban** bans IPs that fail 3 SSH attempts within 10 minutes for
   24 hours.  Reduces SSH log noise by ~99 %.
3. **Caddy** terminates TLS, basic-auths the n8n editor, and adds HSTS +
   nosniff + frame-ancestors + Referrer-Policy headers by default.

Plus:

4. **Encrypted backups** to a separate host (Storage Box).  A compromise
   of the n8n VM cannot read its own backups because the GPG private key
   lives elsewhere.

## Updating n8n

```bash
cd /opt/n8n-hetzner-migration
docker compose pull
docker compose up -d
```

Skim the [n8n release notes](https://docs.n8n.io/release-notes/) before
each pull — breaking changes are rare but they happen.

## Restoring from backup

```bash
# list available backups
rclone ls hetzner-storage:n8n-backups

# restore — n8n container will be stopped during restore
docker compose stop n8n
./backup/restore.sh n8n_20260601_030000.sql.gpg
docker compose start n8n
```

## Credits

Built by [MirrorOps](https://mirrorops.io).  Production AI agents you
actually own — self-hosted stacks, MCP servers, real cost breakdowns.

License: [MIT](./LICENSE).  Issues and PRs welcome.
