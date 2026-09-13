#!/bin/sh
set -eu

mode="${1:-}"
api_domain="${API_DOMAIN:-api.molitvavoina.ru}"
monitoring_domain="${MONITORING_DOMAIN:-monitoring.molitvavoina.ru}"
frontend_domain="${FRONTEND_DOMAIN:-frontend.invalid}"
legacy_site_domain="${LEGACY_SITE_DOMAIN:-xn--80aaeb1adqhpdf8b.xn--p1ai}"
legacy_redirect_domain="${LEGACY_REDIRECT_DOMAIN:-molitvamira.ru}"
media_domain="${MEDIA_DOMAIN:-media.molitvavoina.ru}"
net_domain="${NET_DOMAIN:-net.molitvavoina.ru}"
test_domain="${TEST_DOMAIN:-test.molitvavoina.ru}"
cert_base_name="${CERTBOT_CERT_NAME:-molitvavoina}"
api_cert_name="${cert_base_name}-api"
monitoring_cert_name="${cert_base_name}-monitoring"
frontend_cert_name="${cert_base_name}-frontend"
legacy_site_cert_name="${cert_base_name}-legacy-site"
legacy_redirect_cert_name="${cert_base_name}-legacy-redirect"
media_cert_name="${cert_base_name}-media"
net_cert_name="${cert_base_name}-net"
test_cert_name="${cert_base_name}-test"
email="${CERTBOT_EMAIL:-}"
staging="${CERTBOT_STAGING:-0}"
retry_interval="${CERTBOT_RETRY_INTERVAL:-60}"
renew_interval="${CERTBOT_RENEW_INTERVAL:-43200}"

case "$mode" in
  init|renew) ;;
  *) echo "Usage: certbot.sh init|renew" >&2; exit 2 ;;
esac

for cert_name in "$cert_base_name" "$api_cert_name" "$monitoring_cert_name" "$frontend_cert_name" \
  "$legacy_site_cert_name" "$legacy_redirect_cert_name" "$media_cert_name" "$net_cert_name" "$test_cert_name"; do
  case "$cert_name" in
    ''|*[!A-Za-z0-9._-]*) echo "Invalid certificate name" >&2; exit 1 ;;
  esac
done

case "$api_domain:$monitoring_domain:$frontend_domain:$legacy_site_domain:$legacy_redirect_domain:$media_domain:$net_domain:$test_domain" in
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
  ensure_certificate "$legacy_site_cert_name" "$legacy_site_domain"
  ensure_certificate "$legacy_redirect_cert_name" "$legacy_redirect_domain"
  ensure_certificate "$media_cert_name" "$media_domain"
  ensure_certificate "$net_cert_name" "$net_domain"
  ensure_certificate "$test_cert_name" "$test_domain"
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
