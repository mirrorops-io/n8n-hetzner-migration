# Hetzner Cloud Firewall — Production Rules

Layered defense, layer 1: drop unwanted traffic at the cloud edge before it
ever hits the VM.  Free, configured in the Hetzner console under
**Firewalls -> Create Firewall**, then attached to the n8n server.

## Inbound rules

| # | Protocol | Port  | Source IPs            | Purpose                                |
|---|----------|-------|------------------------|----------------------------------------|
| 1 | TCP      | 80    | `0.0.0.0/0`, `::/0`    | HTTP -> Caddy redirects to HTTPS       |
| 2 | TCP      | 443   | `0.0.0.0/0`, `::/0`    | HTTPS for n8n + webhooks               |
| 3 | UDP      | 443   | `0.0.0.0/0`, `::/0`    | HTTP/3 (QUIC) — same purpose as TCP 443 |
| 4 | TCP      | 22    | `<your home IP>/32`    | SSH — restricted                       |
| 5 | TCP      | 22    | `<vpn exit nodes>/32`  | SSH from VPN                           |
| 6 | ICMP     | —     | `0.0.0.0/0`            | Ping (optional — useful for monitoring)|

**Block everything else inbound.**  Outbound stays open (n8n calls APIs).

## Hardening notes

- **Do not open Postgres (5432) or Redis (6379)** — they live on the Docker
  network only, never on the host's public interface.
- **Do not open the n8n port (5678) directly** — Caddy is the only entry
  point for HTTP traffic, and it adds basic auth + TLS.
- If you have a static IP, drop port 22 from VPN exit nodes and pin SSH to
  your `/32`.  If you have a dynamic IP, the VPN entry plus `fail2ban` on
  the host is the right tradeoff.

## Reference: Hetzner CLI

If you prefer infra-as-code over the web console, the [hcloud CLI](https://github.com/hetznercloud/cli)
can apply these rules.  Skeleton command:

```bash
hcloud firewall create --name n8n-prod
hcloud firewall add-rule n8n-prod --direction in --protocol tcp \
    --port 80   --source-ips 0.0.0.0/0 --source-ips ::/0
hcloud firewall add-rule n8n-prod --direction in --protocol tcp \
    --port 443  --source-ips 0.0.0.0/0 --source-ips ::/0
hcloud firewall add-rule n8n-prod --direction in --protocol tcp \
    --port 22   --source-ips "$YOUR_HOME_IP/32"
hcloud firewall apply-to-resource n8n-prod --type server --server n8n-prod
```
