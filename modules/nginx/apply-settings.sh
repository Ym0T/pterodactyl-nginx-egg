#!/usr/bin/env bash
# Applies the panel startup variables to PHP and nginx on every start.

ROOT="${NGINX_PREFIX:-/home/container}"
PHP_INI="${PHP_INI:-$ROOT/php/php.ini}"
POOL="$ROOT/php/pool.d/www.conf"
NGINX_SITE="$ROOT/nginx/conf.d/default.conf"
PANEL_DIR="$ROOT/php/conf.d"
PANEL_INI="$PANEL_DIR/zz-panel.ini"
PANEL_NGINX="$ROOT/nginx/conf.d/panel-extra.conf"
TRUSTED_REAL_IP_CONF="$ROOT/nginx/conf.d/trusted_real_ip.conf"
PHP_MODE_CONF="${PHP_MODE_CONF:-$ROOT/tmp/php-mode.conf}"

size_or() {
  local value="$1" fallback="$2"
  if [[ "$value" =~ ^[0-9]+[KkMmGg]?$ ]]; then
    printf '%s' "$value"
  else
    printf '%s' "$fallback"
  fi
}

number_or() {
  local value="$1" fallback="$2"
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    printf '%s' "$value"
  else
    printf '%s' "$fallback"
  fi
}

migrate_legacy_real_ip() {
  local conf base
  for conf in "$ROOT/nginx/conf.d/"*.conf; do
    [[ -f "$conf" ]] || continue
    base=$(basename "$conf")
    case "$base" in
      panel-extra.conf|trusted_real_ip.conf) continue ;;
      cloudflare_real_ip.conf)
        if grep -qE '^[[:space:]]*(real_ip_header|real_ip_recursive)[[:space:]]+' "$conf"; then
          sed -i -E \
            -e '/^[[:space:]]*real_ip_header[[:space:]]+/d' \
            -e '/^[[:space:]]*real_ip_recursive[[:space:]]+/d' \
            "$conf"
          echo "[Settings] Removed legacy real_ip_header/real_ip_recursive from ${base}"
        fi
        continue
        ;;
    esac
    # Existing installs keep default.conf across auto-updates; remove the old
    # server-block real_ip directives so global http-block rules take effect.
    if grep -qE '^[[:space:]]*set_real_ip_from[[:space:]]+172\.18\.0\.0/16;' "$conf" \
      && grep -qE '^[[:space:]]*real_ip_header[[:space:]]+CF-Connecting-IP;' "$conf"; then
      sed -i -E \
        -e '/^[[:space:]]*set_real_ip_from[[:space:]]+127\.0\.0\.1;[[:space:]]*$/d' \
        -e '/^[[:space:]]*set_real_ip_from[[:space:]]+172\.18\.0\.0\/16;[[:space:]]*$/d' \
        -e '/^[[:space:]]*real_ip_header[[:space:]]+CF-Connecting-IP;[[:space:]]*$/d' \
        -e '/^[[:space:]]*real_ip_recursive[[:space:]]+on;[[:space:]]*$/d' \
        "$conf"
      echo "[Settings] Migrated legacy real_ip directives from ${base} to global nginx.conf"
    fi
    if grep -qE '^[[:space:]]*set_real_ip_from[[:space:]]+' "$conf"; then
      echo "[Settings] WARNING: ${base} still contains set_real_ip_from; global real_ip settings (Cloudflare / NGINX_TRUSTED_IPS) will be ignored for that server block."
    fi
  done
}

apply_panel_settings() {
  local memory execution input_time post_size upload_size body children opcache
  memory="$(size_or "${PHP_MEMORY_LIMIT:-512M}" "512M")"
  execution="$(number_or "${PHP_MAX_EXECUTION_TIME:-300}" "300")"
  input_time="$(number_or "${PHP_MAX_INPUT_TIME:-300}" "300")"
  post_size="$(size_or "${PHP_POST_MAX_SIZE:-128M}" "128M")"
  upload_size="$(size_or "${PHP_UPLOAD_MAX_FILESIZE:-128M}" "128M")"
  body="$(size_or "${NGINX_CLIENT_MAX_BODY_SIZE:-128M}" "128M")"
  children="$(number_or "${PHP_FPM_MAX_CHILDREN:-10}" "10")"
  if [[ "${PHP_OPCACHE:-1}" =~ ^(0|false|off)$ ]]; then
    opcache=0
  else
    opcache=1
  fi

  mkdir -p "$PANEL_DIR" "$ROOT/nginx/conf.d" "$ROOT/tmp"
  rm -f "$ROOT/php/conf.d-active/zz-panel.ini"
  cat > "$PANEL_INI" <<EOF
memory_limit = ${memory}
max_execution_time = ${execution}
max_input_time = ${input_time}
post_max_size = ${post_size}
upload_max_filesize = ${upload_size}
opcache.enable = ${opcache}
EOF
  if [[ -n "${PHP_EXTRA_DIRECTIVES:-}" ]]; then
    printf '%s\n' "${PHP_EXTRA_DIRECTIVES//$'\r'/}" >> "$PANEL_INI"
  fi

  if [[ -n "${PHP_INI_SCAN_DIR:-}" ]]; then
    case ":${PHP_INI_SCAN_DIR}:" in
      *":${PANEL_DIR}:"*) ;;
      *) export PHP_INI_SCAN_DIR="${PHP_INI_SCAN_DIR}:${PANEL_DIR}" ;;
    esac
  else
    export PHP_INI_SCAN_DIR=":${PANEL_DIR}"
  fi

  if [[ -f "$POOL" ]]; then
    sed -i -E "s/^pm\\.max_children[[:space:]]*=.*/pm.max_children = ${children}/" "$POOL"
  fi

  if [[ -f "$NGINX_SITE" ]]; then
    sed -i -E "s/client_max_body_size[[:space:]]+[^;]+;/client_max_body_size ${body};/" "$NGINX_SITE"
    if ! grep -q "panel-extra.conf" "$NGINX_SITE"; then
      sed -i '$s/^}/include \/home\/container\/nginx\/conf.d\/panel-extra.conf;\n}/' "$NGINX_SITE"
    fi
  fi

  migrate_legacy_real_ip

  if [[ -n "${NGINX_EXTRA_DIRECTIVES:-}" ]]; then
    printf '%s\n' "${NGINX_EXTRA_DIRECTIVES//$'\r'/}" > "$PANEL_NGINX"
  else
    printf '%s\n' '# none' > "$PANEL_NGINX"
  fi

  if [[ -n "${NGINX_TRUSTED_IPS:-}" ]]; then
    local normalized_ips ip
    normalized_ips="${NGINX_TRUSTED_IPS//$'\r'/}"
    normalized_ips="${normalized_ips//,/ }"
    : > "$TRUSTED_REAL_IP_CONF"
    for ip in $normalized_ips; do
      if [[ "$ip" =~ ^[0-9a-fA-F.:/]+$ ]]; then
        printf 'set_real_ip_from %s;\n' "$ip" >> "$TRUSTED_REAL_IP_CONF"
      else
        echo "[Settings] WARNING: Ignoring invalid NGINX_TRUSTED_IPS entry: ${ip}"
      fi
    done
    if [[ ! -s "$TRUSTED_REAL_IP_CONF" ]]; then
      printf '%s\n' '# none' > "$TRUSTED_REAL_IP_CONF"
    fi
  else
    printf '%s\n' '# none' > "$TRUSTED_REAL_IP_CONF"
  fi

  echo "[Settings] PHP memory=${memory} upload=${upload_size} post=${post_size} execution=${execution}s children=${children} body=${body}"
}

apply_php_mode_limits() {
  local post_size upload_size
  post_size="$(size_or "${PHP_POST_MAX_SIZE:-128M}" "128M")"
  upload_size="$(size_or "${PHP_UPLOAD_MAX_FILESIZE:-128M}" "128M")"
  if [[ -f "$PHP_MODE_CONF" ]]; then
    sed -i -E "s|fastcgi_param PHP_VALUE .*|fastcgi_param PHP_VALUE \"upload_max_filesize = ${upload_size} \\n post_max_size=${post_size}\";|" "$PHP_MODE_CONF"
  fi
}

case "${1:-base}" in
  phpmode) apply_php_mode_limits ;;
  *) apply_panel_settings ;;
esac
