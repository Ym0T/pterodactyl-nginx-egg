# Cloudflare IPs Module

Automatically fetches Cloudflare's official IPv4 and IPv6 CIDR ranges on container startup and writes them to `/home/container/nginx/conf.d/cloudflare_real_ip.conf` before Nginx starts.

## Environment Variables

- `CLOUDFLARE_IPS_STATUS` (default: `false` / `0`): Set to `1` or `true` to enable downloading and updating Cloudflare `set_real_ip_from` directives on startup.
