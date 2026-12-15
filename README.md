# Molitva nginx gateway

Docker Compose gateway for the Molitva backend. It publishes the API and four
isolated S3 backends below `api.molitvavoina.ru`, and Grafana at
`monitoring.molitvavoina.ru`. It redirects HTTP to HTTPS, obtains a separate
Let's Encrypt certificate for every configured public name and renews them
automatically.

The same stack runs Adminer at `https://api.molitvavoina.ru/db/`. Adminer has
no host port and reaches PostgreSQL only over the private `molitva-backend`
network. The public path is protected first by an nginx password file and then
by the selected database's own credentials.

The primary frontend at `molitvavoina.ru` is proxied to the `frontend:3000`
service on the shared Docker network.

The production override also preserves the legacy FastPanel sites while they
are being rewritten. Their document roots are mounted read-only, only the three
required PHP-FPM sockets are exposed to nginx, and the media/Janus processes are
reached through Docker's host gateway. No host runtime directory or Docker
socket is mounted into the container.

## Prerequisites

- DNS `A`/`AAAA` records for `api.molitvavoina.ru` and
  `monitoring.molitvavoina.ru` point to this server.
- TCP ports 80 and 443 are reachable from the Internet. Port 80 must remain
  reachable for the HTTP-01 renewal challenge.
- The shared Docker network exists and the sibling Compose projects are joined
  to it. Their current default is `molitva-backend`:

  ```sh
  docker network inspect molitva-backend >/dev/null 2>&1 || docker network create molitva-backend
  ```

## Start

Copy `.env.example` to `.env` only when defaults need to be changed. Setting
`CERTBOT_EMAIL` is recommended, but issuance also works without it.

```sh
docker compose up -d --build
```

On a clean installation nginx first starts with one-day self-signed
placeholders. The `certbot-init` service then obtains dedicated certificates
for the API, monitoring and, when enabled, frontend domains via the shared
webroot. During migration from the former combined SAN certificate, nginx keeps
serving that valid certificate until every dedicated certificate is ready.
Nginx detects replacements and reloads automatically. The `certbot-renew`
service checks twice a day and keeps each certificate renewed.

For a rate-limit-safe test, set `CERTBOT_STAGING=1`. Change it back to `0`,
remove the staging certificate volume, and restart the stack for production.

## Default upstreams

| Service              | Docker upstream  | Public routes                                                                       |
| -------------------- | ---------------- | ----------------------------------------------------------------------------------- |
| Identity             | `identity:3000`  | `/api/v1/auth`, `/api/v1/me`, `/api/v1/dioceses`, identity admin resources, JWKS    |
| Community            | `community:3001` | `/v1`                                                                               |
| Content              | `content:3002`   | catalog/CMS/legal/contact routes under `/api/v1`                                    |
| Prayer               | `prayer:3003`    | sessions/assets/moderation/invitations/reports under `/api/v1`                      |
| Media/SFU            | external         | served directly by `https://media.molitvavoina.ru`                                  |
| Media callback       | `prayer:3003`    | exact path `/internal/v1/media/record`; JSON password is verified by Prayer         |
| Grafana              | `grafana:3000`   | all requests on `monitoring.molitvavoina.ru`                                        |
| Adminer              | `adminer:8080`   | `/db/`, protected by nginx Basic Auth and the database login                         |

## Database administration

Before the first Nginx deployment, create a password file outside Git. The
example production configuration expects `/opt/molitva/secrets/db-admin.htpasswd`.
On Debian or Ubuntu, install `apache2-utils` and generate a bcrypt hash:

```sh
sudo install -d -m 700 /opt/molitva/secrets
sudo htpasswd -cB /opt/molitva/secrets/db-admin.htpasswd dbadmin
sudo chown oleg:oleg /opt/molitva/secrets/db-admin.htpasswd
sudo chmod 600 /opt/molitva/secrets/db-admin.htpasswd
```

Set `DB_ADMIN_HTPASSWD_FILE` to that absolute path in the server's production
environment. After deployment, open `https://api.molitvavoina.ru/db/`, pass
the `dbadmin` prompt, choose a service from the fixed server list, and use its
database credentials:

| Service | Server | Username | Database | Password variable in `.env.prod` |
| --- | --- | --- | --- | --- |
| Identity | `identity-db` | `identity_admin` | `identity` | `IDENTITY_POSTGRES_PASSWORD` |
| Content | `content-db` | `content` | `content` | `CONTENT_POSTGRES_PASSWORD` |
| Community | `community-db` | `community` | `community` | `COMMUNITY_POSTGRES_PASSWORD` |
| Prayer | `prayer-db` | `prayer` | `prayer` | `PRAYER_POSTGRES_PASSWORD` |
| Notifications | `notifications-db` | `notifications` | `notifications` | `NOTIFICATIONS_POSTGRES_PASSWORD` |

Use a different, long password for the nginx prompt; do not reuse a database
password. Rotate it by rerunning `htpasswd` and then recreating the nginx
container so Docker remounts the updated secret:

```sh
docker compose --env-file /opt/molitva/config/.env.prod \
  -f docker-compose.yml -f docker-compose.production.yml \
  up -d --force-recreate nginx
```

## Legacy compatibility hosts

| Public host | Compatibility target |
| --- | --- |
| `molitvavoina.ru` | Nuxt frontend at `frontend:3000` |
| `molitvamira.ru` | redirects to `xn--80aaeb1adqhpdf8b.xn--p1ai` |
| `xn--80aaeb1adqhpdf8b.xn--p1ai` | read-only legacy files plus its dedicated PHP-FPM socket |
| `media.molitvavoina.ru` | host media backend on port `8080`; `/janus` uses `8188` |
| `net.molitvavoina.ru` | host application on port `3004`, with legacy static/PHP handling |
| `test.molitvavoina.ru` | read-only legacy files plus its dedicated PHP-FPM socket |

Each host receives a dedicated Let's Encrypt certificate. The bind mounts and
numeric `www-data` group in `docker-compose.production.yml` are intentionally
specific to the existing production host and are validated before cutover.

## Object storage

| Public bucket prefix                           | Private upstream       | Default upload limit |
| ---------------------------------------------- | ---------------------- | -------------------- |
| `https://api.molitvavoina.ru/identity/...`          | `identity-minio:9000`  | 10 MiB               |
| `https://api.molitvavoina.ru/content/...`           | `content-minio:9000`   | 50 MiB               |
| `https://api.molitvavoina.ru/community-private/...` | `community-minio:9000` | 50 MiB               |
| `https://api.molitvavoina.ru/prayer-assets/...`     | `prayer-minio:9000`    | 10 MiB               |

The visible prefix is not an extra gateway prefix: it is the actual bucket name
included in an S3 path-style URL. Nginx sends the complete path to MinIO without
rewriting it, which keeps the SigV4 signature valid. Set the same public endpoint
for all four services and keep path-style addressing enabled:

```dotenv
IDENTITY_S3_PUBLIC_ENDPOINT=https://api.molitvavoina.ru
IDENTITY_S3_FORCE_PATH_STYLE=true
CONTENT_S3_PUBLIC_ENDPOINT=https://api.molitvavoina.ru
S3_FORCE_PATH_STYLE=true
COMMUNITY_S3_PUBLIC_ENDPOINT=https://api.molitvavoina.ru
COMMUNITY_S3_FORCE_PATH_STYLE=true
PRAYER_S3_PUBLIC_ENDPOINT=https://api.molitvavoina.ru
PRAYER_S3_FORCE_PATH_STYLE=true
```

`IDENTITY_STORAGE_BUCKET`, `CONTENT_STORAGE_BUCKET`,
`COMMUNITY_STORAGE_BUCKET` and `PRAYER_STORAGE_BUCKET` in the gateway must
exactly match the respective service bucket values. Do not put the bucket name
into `*_S3_PUBLIC_ENDPOINT`: the S3 client appends it while signing the request.
Set `STORAGE_CORS_ORIGINS` to the exact browser frontend origin; every MinIO
receives it as `MINIO_API_CORS_ALLOW_ORIGIN` for presigned uploads.

Only the MinIO S3 port is proxied. The console ports are not published by this
gateway. Storage access logs deliberately omit the query string and
authorization header, request buffering and response caching are disabled, and
only `GET`, `HEAD`, `PUT` and CORS `OPTIONS` are accepted.

Every upstream, bucket prefix, domain, published port, image and renewal interval can be
overridden in `.env`; Compose uses the documented default when a variable is
absent. Public access to `/internal`, `/api/v1/internal`, `/metrics` and service
JWKS is blocked at the gateway. The Identity access-token JWKS remains public
at `/.well-known/jwks.json`.

## Frontend routing

Set these values in `.env`:

```dotenv
FRONTEND_DOMAIN=molitvavoina.ru
FRONTEND_UPSTREAM=frontend:3000
```

Deploy the site service before applying the Nginx change. The legacy frontend
continues to run under `LEGACY_SITE_DOMAIN`; switching the primary domain does
not stop or remove its files or PHP-FPM process.

## Operations

```sh
docker compose ps
docker compose logs -f nginx certbot-init certbot-renew
docker compose exec nginx nginx -t
docker compose run --rm --entrypoint certbot certbot-renew certificates
```

The three legacy PHP-FPM sockets are bind-mounted as individual files. When
PHP-FPM reloads, it replaces those socket inodes, while an already running
container remains attached to the old ones and starts returning `502`. Install
the supplied systemd path unit on a production host so nginx is recreated as
soon as FastPanel replaces any legacy socket:

```sh
sudo install -m 0755 scripts/rebind-legacy-fpm-sockets.sh \
  /usr/local/sbin/molitva-rebind-legacy-fpm-sockets
sudo install -m 0644 ops/molitva-legacy-fpm-rebind.service \
  ops/molitva-legacy-fpm-rebind.path /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now molitva-legacy-fpm-rebind.path
```

The rebind script resolves `/opt/molitva/repositories/nginx`, so it follows the
current release symlink after every deployment. It validates that all three
sockets are live before recreating only the nginx service.

Certificate state is stored in the `letsencrypt` named volume. Do not remove
that volume during ordinary upgrades.
