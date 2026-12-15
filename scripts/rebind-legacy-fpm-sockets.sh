#!/bin/sh
set -eu

nginx_repo="${MOLITVA_NGINX_REPO:-/opt/molitva/repositories/nginx}"
env_file="${MOLITVA_ENV_FILE:-/opt/molitva/config/.env.prod}"
lock_file="${MOLITVA_FPM_REBIND_LOCK:-/opt/molitva/state/deploy.lock}"
container_name="${MOLITVA_NGINX_CONTAINER:-molitva-nginx-nginx-1}"

socket_dir="${MOLITVA_FPM_SOCKET_DIR:-/var/run}"
socket_bindings="
$socket_dir/net.molitvavoina.ru.sock|/run/legacy-fpm/net.sock
$socket_dir/test.molitvavoina.ru.sock|/run/legacy-fpm/test.sock
$socket_dir/xn--80aaeb1adqhpdf8b.xn--p1ai.sock|/run/legacy-fpm/site.sock
"

exec 9>"$lock_file"
flock -w 1800 9
check_sockets() {
  needs_rebind=0
  for binding in $socket_bindings; do
    host_socket="${binding%%|*}"
    container_socket="${binding#*|}"
    [ -S "$host_socket" ] || return 1
    host_identity="$(stat -Lc '%d:%i' "$host_socket")" || return 1
    container_identity="$(docker exec "$container_name" stat -Lc '%d:%i' "$container_socket" 2>/dev/null || true)"
    [ "$host_identity" = "$container_identity" ] || needs_rebind=1
  done
  return 0
}

wait_sockets() {
  left="${MOLITVA_FPM_WAIT_SECONDS:-60}"
  while :; do
    if check_sockets && { [ "$1" = host ] || [ "$needs_rebind" = 0 ]; }; then return 0; fi
    if [ "$left" -le 0 ]; then
      echo "FPM sockets did not converge ($1): $host_socket" >&2
      return 1
    fi
    left=$((left - 1))
    sleep 1
  done
}
wait_sockets host
[ "$needs_rebind" -eq 1 ] || exit 0

nginx_repo="$(readlink -f "$nginx_repo")"
if [ ! -f "$nginx_repo/docker-compose.yml" ] ||
   [ ! -f "$nginx_repo/docker-compose.production.yml" ]; then
  echo "Current nginx release is unavailable: $nginx_repo" >&2
  exit 1
fi

docker compose \
  --project-directory "$nginx_repo" \
  --env-file "$env_file" \
  -f "$nginx_repo/docker-compose.yml" \
  -f "$nginx_repo/docker-compose.production.yml" \
  up -d --force-recreate --no-deps nginx
wait_sockets mounts
docker exec "$container_name" nginx -t
