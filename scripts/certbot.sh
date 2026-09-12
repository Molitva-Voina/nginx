#!/bin/sh
set -eu

mode="${1:-}"
api_domain="${API_DOMAIN:-api.molitvavoina.ru}"
monitoring_domain="${MONITORING_DOMAIN:-monitoring.molitvavoina.ru}"
frontend_domain="${FRONTEND_DOMAIN:-frontend.invalid}"
cert_name="${CERTBOT_CERT_NAME:-molitvavoina}"
email="${CERTBOT_EMAIL:-}"
staging="${CERTBOT_STAGING:-0}"
retry_interval="${CERTBOT_RETRY_INTERVAL:-60}"
renew_interval="${CERTBOT_RENEW_INTERVAL:-43200}"
live_dir="/etc/letsencrypt/live/${cert_name}"

case "$mode" in
  init|renew) ;;
  *) echo "Usage: certbot.sh init|renew" >&2; exit 2 ;;
esac

case "$cert_name" in
  ''|*[!A-Za-z0-9._-]*) echo "Invalid CERTBOT_CERT_NAME" >&2; exit 1 ;;
esac

case "$api_domain:$monitoring_domain:$frontend_domain" in
  *[!A-Za-z0-9.:-]*) echo "Invalid public domain" >&2; exit 1 ;;
esac

for value in "$retry_interval" "$renew_interval"; do
  case "$value" in
    ''|*[!0-9]*|0) echo "Certbot intervals must be positive integers" >&2; exit 1 ;;
  esac
done

issue_certificate() {
  set -- certonly \
    --webroot \
    --webroot-path /var/www/certbot \
    --cert-name "$cert_name" \
    --domain "$api_domain" \
    --domain "$monitoring_domain" \
    --non-interactive \
    --agree-tos \
    --keep-until-expiring \
    --expand

  if [ "$frontend_domain" != "frontend.invalid" ]; then
    set -- "$@" --domain "$frontend_domain"
  fi

  if [ -n "$email" ]; then
    set -- "$@" --email "$email"
  else
    set -- "$@" --register-unsafely-without-email
  fi

  if [ "$staging" = "1" ]; then
    set -- "$@" --staging
  fi

  certbot "$@"
}

ensure_certificate() {
  until issue_certificate; do
    echo "Certificate issuance failed; retrying in ${retry_interval}s" >&2
    sleep "$retry_interval"
  done
}

wait_for_next_cycle() {
  remaining="$renew_interval"
  while [ "$remaining" -gt 0 ]; do
    step="$retry_interval"
    if [ "$step" -gt "$remaining" ]; then
      step="$remaining"
    fi
    sleep "$step"
    if [ ! -s "$live_dir/fullchain.pem" ] || [ ! -s "$live_dir/privkey.pem" ]; then
      return 0
    fi
    remaining=$((remaining - step))
  done
}

if [ "$mode" = "init" ]; then
  ensure_certificate
  exit 0
fi

while :; do
  if [ ! -s "$live_dir/fullchain.pem" ] || [ ! -s "$live_dir/privkey.pem" ]; then
    ensure_certificate
  else
    certbot renew --webroot --webroot-path /var/www/certbot --quiet || true
  fi
  wait_for_next_cycle
done
