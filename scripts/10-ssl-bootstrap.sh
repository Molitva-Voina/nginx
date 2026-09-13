#!/bin/sh
set -eu

cert_base_name="${CERTBOT_CERT_NAME:-molitvavoina}"
api_domain="${API_DOMAIN:-api.molitvavoina.ru}"
monitoring_domain="${MONITORING_DOMAIN:-monitoring.molitvavoina.ru}"
frontend_domain="${FRONTEND_DOMAIN:-frontend.invalid}"
legacy_site_domain="${LEGACY_SITE_DOMAIN:-xn--80aaeb1adqhpdf8b.xn--p1ai}"
legacy_redirect_domain="${LEGACY_REDIRECT_DOMAIN:-molitvamira.ru}"
media_domain="${MEDIA_DOMAIN:-media.molitvavoina.ru}"
net_domain="${NET_DOMAIN:-net.molitvavoina.ru}"
test_domain="${TEST_DOMAIN:-test.molitvavoina.ru}"
api_cert_name="${cert_base_name}-api"
monitoring_cert_name="${cert_base_name}-monitoring"
frontend_cert_name="${cert_base_name}-frontend"
legacy_site_cert_name="${cert_base_name}-legacy-site"
legacy_redirect_cert_name="${cert_base_name}-legacy-redirect"
media_cert_name="${cert_base_name}-media"
net_cert_name="${cert_base_name}-net"
test_cert_name="${cert_base_name}-test"
identity_storage_bucket="${IDENTITY_STORAGE_BUCKET:-identity}"
content_storage_bucket="${CONTENT_STORAGE_BUCKET:-content}"
community_storage_bucket="${COMMUNITY_STORAGE_BUCKET:-community-private}"
prayer_storage_bucket="${PRAYER_STORAGE_BUCKET:-prayer-assets}"
reload_interval="${CERT_RELOAD_INTERVAL:-60}"
runtime_root=/etc/nginx/certs
shared_live_dir="/etc/letsencrypt/live/${cert_base_name}"

for cert_name in "$cert_base_name" "$api_cert_name" "$monitoring_cert_name" "$frontend_cert_name" \
  "$legacy_site_cert_name" "$legacy_redirect_cert_name" "$media_cert_name" "$net_cert_name" "$test_cert_name"; do
  case "$cert_name" in
    ''|*[!A-Za-z0-9._-]*) echo "Invalid certificate name" >&2; exit 1 ;;
  esac
done

case "$api_domain:$monitoring_domain:$frontend_domain:$legacy_site_domain:$legacy_redirect_domain:$media_domain:$net_domain:$test_domain" in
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

mkdir -p "$runtime_root"

certificate_source_dir() {
  dedicated_live_dir="/etc/letsencrypt/live/$1"

  if [ -s "$dedicated_live_dir/fullchain.pem" ] && [ -s "$dedicated_live_dir/privkey.pem" ]; then
    printf '%s\n' "$dedicated_live_dir"
    return 0
  fi

  # Keep serving the existing valid SAN certificate during the first migration
  # start, until Certbot has issued the new per-domain certificate.
  if [ -s "$shared_live_dir/fullchain.pem" ] && [ -s "$shared_live_dir/privkey.pem" ]; then
    printf '%s\n' "$shared_live_dir"
    return 0
  fi

  return 1
}

install_certificate() {
  role="$1"
  cert_name="$2"
  target_dir="$runtime_root/$role"
  source_dir="$(certificate_source_dir "$cert_name")" || return 1

  mkdir -p "$target_dir"
  if [ -s "$target_dir/fullchain.pem" ] && [ -s "$target_dir/privkey.pem" ] &&
     cmp -s "$source_dir/fullchain.pem" "$target_dir/fullchain.pem" &&
     cmp -s "$source_dir/privkey.pem" "$target_dir/privkey.pem"; then
    return 1
  fi

  cp "$source_dir/fullchain.pem" "$target_dir/fullchain.pem.next"
  cp "$source_dir/privkey.pem" "$target_dir/privkey.pem.next"
  chmod 0644 "$target_dir/fullchain.pem.next"
  chmod 0600 "$target_dir/privkey.pem.next"
  mv -f "$target_dir/fullchain.pem.next" "$target_dir/fullchain.pem"
  mv -f "$target_dir/privkey.pem.next" "$target_dir/privkey.pem"
}

generate_temporary_certificate() {
  role="$1"
  domain="$2"
  target_dir="$runtime_root/$role"

  mkdir -p "$target_dir"
  openssl req -x509 -nodes -newkey rsa:2048 -days 1 \
    -keyout "$target_dir/privkey.pem" \
    -out "$target_dir/fullchain.pem" \
    -subj "/CN=${domain}" \
    -addext "subjectAltName=DNS:${domain}" >/dev/null 2>&1
  chmod 0600 "$target_dir/privkey.pem"
  chmod 0644 "$target_dir/fullchain.pem"
}

initialize_certificate() {
  role="$1"
  cert_name="$2"
  domain="$3"

  if ! install_certificate "$role" "$cert_name"; then
    [ -s "$runtime_root/$role/fullchain.pem" ] && [ -s "$runtime_root/$role/privkey.pem" ] ||
      generate_temporary_certificate "$role" "$domain"
  fi
}

initialize_certificate api "$api_cert_name" "$api_domain"
initialize_certificate monitoring "$monitoring_cert_name" "$monitoring_domain"
initialize_certificate frontend "$frontend_cert_name" "$frontend_domain"
initialize_certificate legacy-site "$legacy_site_cert_name" "$legacy_site_domain"
initialize_certificate legacy-redirect "$legacy_redirect_cert_name" "$legacy_redirect_domain"
initialize_certificate media "$media_cert_name" "$media_domain"
initialize_certificate net "$net_cert_name" "$net_domain"
initialize_certificate test "$test_cert_name" "$test_domain"

(
  while sleep "$reload_interval"; do
    changed=0
    install_certificate api "$api_cert_name" && changed=1 || true
    install_certificate monitoring "$monitoring_cert_name" && changed=1 || true
    install_certificate frontend "$frontend_cert_name" && changed=1 || true
    install_certificate legacy-site "$legacy_site_cert_name" && changed=1 || true
    install_certificate legacy-redirect "$legacy_redirect_cert_name" && changed=1 || true
    install_certificate media "$media_cert_name" && changed=1 || true
    install_certificate net "$net_cert_name" && changed=1 || true
    install_certificate test "$test_cert_name" && changed=1 || true
    if [ "$changed" = "1" ]; then
      nginx -s reload || true
    fi
  done
) &
