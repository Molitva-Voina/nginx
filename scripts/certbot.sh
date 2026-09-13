#!/bin/sh
set -eu

mode="${1:-}"
api_domain="${API_DOMAIN:-api.molitvavoina.ru}"
monitoring_domain="${MONITORING_DOMAIN:-monitoring.molitvavoina.ru}"
frontend_domain="${FRONTEND_DOMAIN:-frontend.invalid}"
cert_base_name="${CERTBOT_CERT_NAME:-molitvavoina}"
api_cert_name="${cert_base_name}-api"
monitoring_cert_name="${cert_base_name}-monitoring"
frontend_cert_name="${cert_base_name}-frontend"
email="${CERTBOT_EMAIL:-}"
staging="${CERTBOT_STAGING:-0}"
retry_interval="${CERTBOT_RETRY_INTERVAL:-60}"
renew_interval="${CERTBOT_RENEW_INTERVAL:-43200}"

case "$mode" in
  init|renew) ;;
  *) echo "Usage: certbot.sh init|renew" >&2; exit 2 ;;
esac

for cert_name in "$cert_base_name" "$api_cert_name" "$monitoring_cert_name" "$frontend_cert_name"; do
  case "$cert_name" in
    ''|*[!A-Za-z0-9._-]*) echo "Invalid certificate name" >&2; exit 1 ;;
  esac
done

case "$api_domain:$monitoring_domain:$frontend_domain" in
  *[!A-Za-z0-9.:-]*) echo "Invalid public domain" >&2; exit 1 ;;
esac

for value in "$retry_interval" "$renew_interval"; do
  case "$value" in
    ''|*[!0-9]*|0) echo "Certbot intervals must be positive integers" >&2; exit 1 ;;
  esac
done

issue_certificate() {
  requested_name="$1"
  requested_domain="$2"

  set -- certonly \
    --webroot \
    --webroot-path /var/www/certbot \
    --cert-name "$requested_name" \
    --domain "$requested_domain" \
    --non-interactive \
    --agree-tos \
    --keep-until-expiring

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
  requested_name="$1"
  requested_domain="$2"

  until issue_certificate "$requested_name" "$requested_domain"; do
    echo "Certificate issuance for ${requested_domain} failed; retrying in ${retry_interval}s" >&2
    sleep "$retry_interval"
  done
}

ensure_all_certificates() {
  ensure_certificate "$api_cert_name" "$api_domain"
  ensure_certificate "$monitoring_cert_name" "$monitoring_domain"
  if [ "$frontend_domain" != "frontend.invalid" ]; then
    ensure_certificate "$frontend_cert_name" "$frontend_domain"
  fi
}

wait_for_next_cycle() {
  remaining="$renew_interval"
  while [ "$remaining" -gt 0 ]; do
    step="$retry_interval"
    if [ "$step" -gt "$remaining" ]; then
      step="$remaining"
    fi
    sleep "$step"
    remaining=$((remaining - step))
  done
}

if [ "$mode" = "init" ]; then
  ensure_all_certificates
  exit 0
fi

while :; do
  ensure_all_certificates
  wait_for_next_cycle
done
