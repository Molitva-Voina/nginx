ARG NGINX_BASE_IMAGE=nginx:stable-alpine
FROM ${NGINX_BASE_IMAGE}

RUN apk add --no-cache openssl

COPY --chmod=0755 scripts/10-ssl-bootstrap.sh /docker-entrypoint.d/10-ssl-bootstrap.sh
