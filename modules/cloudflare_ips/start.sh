#!/usr/bin/env bash
set -euo pipefail
trap 'echo -e "${RED}[Cloudflare-IPs] Error on line $LINENO${NC}"' ERR

# Color definitions
BLUE='\033[0;34m'; BOLD_BLUE='\033[1;34m'
WHITE='\033[0;37m'; GREEN='\033[0;32m'
YELLOW='\033[0;33m'; RED='\033[0;31m'
NC='\033[0m'

header() {
  echo -e "${BLUE}───────────────────────────────────────────────${NC}"
  echo -e "${BOLD_BLUE}[Cloudflare-IPs] $1${NC}"
}

enabled() { [[ "$1" =~ ^(true|1)$ ]]; }

CLOUDFLARE_IPS_STATUS="${CLOUDFLARE_IPS_STATUS:-false}"
NGINX_PREFIX="${NGINX_PREFIX:-/home/container}"
OUTPUT_FILE="${NGINX_PREFIX}/nginx/conf.d/cloudflare_real_ip.conf"
TEMP_FILE="${NGINX_PREFIX}/tmp/cloudflare_real_ip.conf.tmp"
LOG_FILE="${NGINX_PREFIX}/logs/cloudflare_update.log"

IPV4_URL="https://www.cloudflare.com/ips-v4"
IPV6_URL="https://www.cloudflare.com/ips-v6"

if ! enabled "$CLOUDFLARE_IPS_STATUS"; then
  exit 0
fi

header "Updating Cloudflare IP ranges"

mkdir -p "${NGINX_PREFIX}/nginx/conf.d" "${NGINX_PREFIX}/tmp" "${NGINX_PREFIX}/logs"

# Ensure output file exists so nginx include never fails
if [[ ! -f "$OUTPUT_FILE" ]]; then
  echo "# Initial empty file" > "$OUTPUT_FILE"
fi

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') - $1" >> "$LOG_FILE"
}

log "Starting Cloudflare IP ranges update..."

ipv4_list=$(curl -fsSL --connect-timeout 10 --max-time 20 --retry 2 --retry-delay 3 "$IPV4_URL" 2>/dev/null) || ipv4_list=""
ipv6_list=$(curl -fsSL --connect-timeout 10 --max-time 20 --retry 2 --retry-delay 3 "$IPV6_URL" 2>/dev/null) || ipv6_list=""
ipv4_list=$(grep -E '^[0-9a-fA-F.:]+/[0-9]{1,3}$' <<< "${ipv4_list//$'\r'/}" || true)
ipv6_list=$(grep -E '^[0-9a-fA-F.:]+/[0-9]{1,3}$' <<< "${ipv6_list//$'\r'/}" || true)

{
  echo "# Cloudflare Real IP configuration"
  echo "# Generated at: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
  echo ""
  if [[ -n "$ipv4_list" ]]; then
    echo "### IPv4 ###"
    printf '%s\n' "$ipv4_list" | sed '/^[[:space:]]*$/d; s/^/set_real_ip_from /; s/$/;/'
    echo ""
  fi
  if [[ -n "$ipv6_list" ]]; then
    echo "### IPv6 ###"
    printf '%s\n' "$ipv6_list" | sed '/^[[:space:]]*$/d; s/^/set_real_ip_from /; s/$/;/'
    echo ""
  fi
} > "$TEMP_FILE"

if grep -q "set_real_ip_from" "$TEMP_FILE"; then
  mv "$TEMP_FILE" "$OUTPUT_FILE"
  count=$(grep -c "set_real_ip_from" "$OUTPUT_FILE")
  log "Updated $OUTPUT_FILE with $count Cloudflare CIDR ranges."
  echo -e "${GREEN}[Cloudflare-IPs] Updated ${OUTPUT_FILE} (${count} CIDR ranges).${NC}"
else
  rm -f "$TEMP_FILE"
  log "ERROR: Failed to fetch Cloudflare IPs. Keeping previous configuration."
  echo -e "${YELLOW}[Cloudflare-IPs] WARNING: Could not fetch Cloudflare IPs; keeping previous ${OUTPUT_FILE}.${NC}"
fi
