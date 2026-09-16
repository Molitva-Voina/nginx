ARG NGINX_BASE_IMAGE=nginx:stable-alpine
FROM ${NGINX_BASE_IMAGE}

RUN apk add --no-cache openssl \
    && legacy_group="$(awk -F: '$3 == 33 { print $1; exit }' /etc/group)" \
    && if [ -z "$legacy_group" ]; then \
         addgroup -S -g 33 legacy-www-data; \
         legacy_group=legacy-www-data; \
       fi \
    && addgroup nginx "$legacy_group" \
    && mkdir -p /run/legacy-fpm /run/secrets \
    && printf 'disabled:!\n' > /run/secrets/db_admin_htpasswd

COPY --chmod=0755 scripts/10-ssl-bootstrap.sh /docker-entrypoint.d/10-ssl-bootstrap.sh
COPY --chmod=0755 scripts/15-db-admin-secret.sh /docker-entrypoint.d/15-db-admin-secret.sh
