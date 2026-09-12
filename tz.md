# Техническое задание Nginx: маршрутизация нескольких MinIO на API-домене

Дата: 2026-09-07  
Статус: реализовано; требуется production DNS и выпуск сертификата

## 1. Назначение

Настроить внешний HTTPS-доступ к S3 API отдельных MinIO владельцев файлов, не публикуя административные консоли и внутренние сервисы.

## 2. Внешние storage endpoints

Использовать единственный публичный API-домен `api.molitvavoina.ru`. Разводить
отдельные MinIO по префиксу, совпадающему с фактическим именем bucket:

- `/identity/...` → S3 API `identity-minio`;
- `/content/...` → S3 API `content-minio`;
- `/community-private/...` → S3 API `community-minio`;
- `/prayer-assets/...` → S3 API `prayer-minio`.

Отдельные storage-домены не создавать. TLS-сертификат выпускать только для
`api.molitvavoina.ru` и `monitoring.molitvavoina.ru`. Публичный endpoint S3 во всех
сервисах — `https://api.molitvavoina.ru`; клиенты обязаны использовать path-style.

## 3. Правила proxy

- Проксировать только S3 API port, не MinIO Console port.
- Не добавлять искусственный префикс перед bucket: первый сегмент пути является
  bucket и одновременно ключом выбора нужного MinIO.
- Не переписывать path, query string и `Host`, участвующие в S3 signature.
- Сохранять исходную схему HTTPS через корректные forwarded headers.
- Настроить streaming больших upload/download без полной буферизации, если это совместимо с выбранным методом подписи.
- Задать отдельные body size и timeouts по требованиям каждого сервиса.
- Не добавлять редиректы, меняющие host/path presigned URL.
- Не кэшировать приватные ответы и presigned content на общем proxy.
- CORS настраивать декларативно в конкретном MinIO bucket; Nginx не должен создавать конфликтующие CORS-заголовки.
- Ограничить методы и rate limits так, чтобы presigned `PUT/GET/HEAD` продолжали работать.

## 4. Компоненты без публичного маршрута

Не публиковать через пользовательский Nginx:

- RabbitMQ AMQP;
- RabbitMQ Management UI;
- Notifications internal API;
- MinIO Console каждого экземпляра;
- Prometheus и Loki; Grafana публикуется только через `monitoring.molitvavoina.ru`;
- внутренние JWKS/служебные endpoints, если они не требуются внешнему клиенту.

## 5. Безопасность

- Только TLS в production; HTTP перенаправляется на HTTPS без изменения пути/query.
- Современный набор TLS protocols/ciphers согласно общей политике проекта.
- HSTS включать после проверки всех поддоменов.
- Не логировать полный query string presigned URL; маскировать signature и credentials.
- Не помещать access key из query/header в access log.
- Ограничить административные endpoints сетью/ACL, а не только скрытым URL.
- Добавить security headers там, где они не ломают S3 API.

## 6. Наблюдаемость

Метрики и access logs должны различать четыре bucket-префикса и показывать:

- request rate;
- status codes;
- upstream latency;
- request/response sizes;
- timeout/upstream errors.

Исключить object key и query string из Prometheus labels.

## 7. Проверки и приемка

- Presigned `PUT`, `GET` и `HEAD` работают через каждый bucket-префикс
  домена `api.molitvavoina.ru`.
- URL, сформированный одним сервисом, не маршрутизируется в MinIO другого сервиса.
- Из Интернета недоступны все MinIO Console, RabbitMQ Management и Notifications internal API.
- Nginx не изменяет подписанные host/path/query.
- Большой допустимый upload не буферизуется целиком и не обрывается раньше service limit.
- Недопустимый размер получает контролируемый `413`.
- Access logs не содержат S3 signature, credential и security token.
- Конфигурация проходит `nginx -t` и интеграционные smoke tests.
- README описывает два DNS-имени, сертификат, bucket mapping и процедуру добавления нового storage owner.
