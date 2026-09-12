#!/bin/sh
set -eu

cert_name="${CERTBOT_CERT_NAME:-molitvavoina}"
api_domain="${API_DOMAIN:-api.molitvavoina.ru}"
monitoring_domain="${MONITORING_DOMAIN:-monitoring.molitvavoina.ru}"
frontend_domain="${FRONTEND_DOMAIN:-frontend.invalid}"
identity_storage_bucket="${IDENTITY_STORAGE_BUCKET:-identity}"
content_storage_bucket="${CONTENT_STORAGE_BUCKET:-content}"
community_storage_bucket="${COMMUNITY_STORAGE_BUCKET:-community-private}"
prayer_storage_bucket="${PRAYER_STORAGE_BUCKET:-prayer-assets}"
reload_interval="${CERT_RELOAD_INTERVAL:-60}"
runtime_dir=/etc/nginx/certs
live_dir="/etc/letsencrypt/live/${cert_name}"

case "$cert_name" in
  ''|*[!A-Za-z0-9._-]*) echo "Invalid CERTBOT_CERT_NAME" >&2; exit 1 ;;
esac

case "$api_domain:$monitoring_domain:$frontend_domain" in
  *[!A-Za-z0-9.:-]*) echo "Invalid public domain" >&2; exit 1 ;;
esac

for bucket in "$identity_storage_bucket" "$content_storage_bucket" "$community_storage_bucket" "$prayer_storage_bucket"; do
  case "$bucket" in
    ''|*[!a-z0-9.-]*|.*|*.) echo "Invalid storage bucket prefix: $bucket" >&2; exit 1 ;;
  esac
done

if [ "$identity_storage_bucket" = "$content_storage_bucket" ] ||
   [ "$identity_storage_bucket" = "$community_storage_bucket" ] ||
   [ "$identity_storage_bucket" = "$prayer_storage_bucket" ] ||
   [ "$content_storage_bucket" = "$community_storage_bucket" ] ||
   [ "$content_storage_bucket" = "$prayer_storage_bucket" ] ||
   [ "$community_storage_bucket" = "$prayer_storage_bucket" ]; then
  echo "Storage bucket prefixes must be unique" >&2
  exit 1
fi

case "$reload_interval" in
  ''|*[!0-9]*) echo "CERT_RELOAD_INTERVAL must be a positive integer" >&2; exit 1 ;;
  0) echo "CERT_RELOAD_INTERVAL must be greater than zero" >&2; exit 1 ;;
esac

mkdir -p "$runtime_dir"

install_real_certificate() {
  [ -s "$live_dir/fullchain.pem" ] && [ -s "$live_dir/privkey.pem" ] || return 1
  cp "$live_dir/fullchain.pem" "$runtime_dir/fullchain.pem.next"
  cp "$live_dir/privkey.pem" "$runtime_dir/privkey.pem.next"
  chmod 0644 "$runtime_dir/fullchain.pem.next"
  chmod 0600 "$runtime_dir/privkey.pem.next"
  mv -f "$runtime_dir/fullchain.pem.next" "$runtime_dir/fullchain.pem"
  mv -f "$runtime_dir/privkey.pem.next" "$runtime_dir/privkey.pem"
}

if ! install_real_certificate; then
  certificate_sans="DNS:${api_domain},DNS:${monitoring_domain}"
  if [ "$frontend_domain" != "frontend.invalid" ]; then
    certificate_sans="${certificate_sans},DNS:${frontend_domain}"
  fi
  openssl req -x509 -nodes -newkey rsa:2048 -days 1 \
    -keyout "$runtime_dir/privkey.pem" \
    -out "$runtime_dir/fullchain.pem" \
    -subj "/CN=${api_domain}" \
    -addext "subjectAltName=${certificate_sans}" >/dev/null 2>&1
  chmod 0600 "$runtime_dir/privkey.pem"
  chmod 0644 "$runtime_dir/fullchain.pem"
fi

(
  while sleep "$reload_interval"; do
    [ -s "$live_dir/fullchain.pem" ] && [ -s "$live_dir/privkey.pem" ] || continue
    if ! cmp -s "$live_dir/fullchain.pem" "$runtime_dir/fullchain.pem" || \
       ! cmp -s "$live_dir/privkey.pem" "$runtime_dir/privkey.pem"; then
      if install_real_certificate; then
        nginx -s reload || true
      fi
    fi
  done
) &
