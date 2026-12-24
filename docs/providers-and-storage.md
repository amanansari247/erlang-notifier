# Providers, PostgreSQL & Generic RabbitMQ

## 1. Firebase Cloud Messaging (FCM HTTP v1)

`erlang-notifier` delivers Android, Web, and iOS (via FCM's APNs bridge) notifications using the **FCM HTTP v1 API**.

### Obtaining Credentials from Scratch
1. Open the [Firebase Console](https://console.firebase.google.com/) and select (or create) your project.
2. Go to **Project Settings** -> **Service accounts**.
3. Click **Generate new private key** and download the JSON file.
4. Store it securely on the notifier host (e.g. `./secrets/service-account.json` with `chmod 600`).
5. Extract `project_id` from the JSON (or copy it from **Project Settings** -> **General**).

### Configuration
- `FCM_SERVICE_ACCOUNT_JSON`: Path to the service account JSON file (mandatory for FCM).
- `FCM_PROJECT_ID`: Firebase project ID (optional if present in the JSON; recommended to set explicitly).
- `FCM_POOL_SIZE` (default `20`): Worker pool size (`notifier_fcm_pool`).

### Runtime Behavior
- **OAuth2**: `notifier_fcm_oauth` signs an RS256 JWT using the service account's `private_key` and exchanges it for a Google OAuth2 bearer token, refreshing 60 seconds before expiry (or immediately on `401`).
- **Retries**: Up to 3 attempts with exponential backoff on HTTP `429`, `5xx`, and transport errors.
- **Dead Tokens**: `404 UNREGISTERED` and invalid registration token `400` errors return `{dead, ...}` and automatically delete the token from PostgreSQL when `TOKEN_STORE=postgres`.
- **Missing Credentials**: If `FCM_SERVICE_ACCOUNT_JSON` is unset or unreadable, `GET /health` reports `"fcm":"not_configured"` and FCM sends return `{failed, not_configured, ...}` without crashing the node.

---

## 2. Apple Push Notification Service (APNs VoIP / PushKit)

`erlang-notifier` supports **APNs VoIP (PushKit)** over HTTP/2 (`apns-push-type: voip`). Standard APNs alert and background pushes are **not** supported directly; use FCM's APNs bridge for regular iOS notifications.

### Obtaining Credentials from Scratch
1. In the [Apple Developer Portal](https://developer.apple.com/account/), go to **Certificates, Identifiers & Profiles** -> **Keys**.
2. Create a new key with **Apple Push Notifications service (APNs)** enabled and download the `.p8` file.
3. Record the **Key ID** (10 characters) and your **Team ID** (10 characters, top-right of Developer Portal).
4. Note your iOS app's **Bundle ID** (e.g. `com.example.app`). Do **not** append `.voip`—`erlang-notifier` appends `.voip` automatically for `apns-topic`.

### Configuration
- `APNS_AUTH_KEY_P8`: Path to the `.p8` private key file.
- `APNS_KEY_ID`: 10-character Key ID.
- `APNS_TEAM_ID`: 10-character Team ID.
- `APNS_TOPIC`: Base Bundle ID (e.g. `com.example.app`; `.voip` is appended automatically).
- `APNS_USE_SANDBOX`: `true` for development/sandbox (`api.sandbox.push.apple.com`), `false` for production (`api.push.apple.com`).
- `APNS_POOL_SIZE` (default `20`): Worker pool size (`notifier_apns_pool`).

### Runtime Behavior
- **JWT Caching**: `notifier_apns_auth` mints an ES256 JWT and caches it for 50 minutes (refreshed early on `ExpiredProviderToken`).
- **Retries**: Up to 3 attempts on `429`, `5xx`, and transport errors.
- **Dead Tokens**: HTTP `410` or `BadDeviceToken` returns `{dead, ...}` and deletes the token from PostgreSQL.
- **Android Pairing**: `type: "voip"` events also deliver high-priority data messages to `fcm` targets when present.

---

## 3. PostgreSQL Token Store

Enable persistent token storage with `TOKEN_STORE=postgres` (default is `none`, stateless).

### Configuration
- `TOKEN_STORE=postgres`
- `POSTGRES_HOST` (default `localhost`), `POSTGRES_PORT` (default `5432`)
- `POSTGRES_USER` (default `notifier`), `POSTGRES_PASSWORD` (default `notifier`)
- `POSTGRES_DATABASE` (default `notifier`), `POSTGRES_SSL` (default `false`)
- `POSTGRES_POOL_SIZE` (default `10`)

### Migrations & Schema
On boot, `notifier_migrate` acquires a PostgreSQL transaction-scoped advisory lock (`pg_advisory_xact_lock`) and applies `priv/migrations/001_device_tokens.sql`, creating the `device_tokens` table:
- Enforces **one `user_id` per `(provider, token)`** (re-registering a token for a new user reassigns ownership).
- Replaces older tokens for the same `(user_id, device_id, provider)` when `device_id` is supplied.
- Tracks `last_success` timestamps on successful delivery and deletes tokens on provider dead-token responses (`{dead, ...}`).

---

## 4. Generic RabbitMQ Integration

For generic backend event ingestion (distinct from MongooseIM's `MONGOOSEIM_AMQP_*` consumer), enable the standard AMQP consumer:

```bash
export AMQP_ENABLED=true
export AMQP_HOST=localhost
export AMQP_PORT=5672
export AMQP_USER=guest
export AMQP_PASSWORD=guest
export AMQP_VHOST=/
export AMQP_QUEUE=notifier.events
export AMQP_EXCHANGE=notifier
export AMQP_ROUTING_KEYS='#'
export AMQP_PREFETCH=50
export AMQP_DECLARE=true
```

### Message Format & Ack Semantics
- **Payload**: UTF-8 JSON matching the `notifier_event` schema (`type`, `user_id`/`user_ids`/`tokens`, `notification`, `data`, `priority`, `ttl`, `collapse_key`, `providers`, `exclude_device_ids` — either a single event object or a JSON array of event objects).
- **Acknowledgements**:
  - Valid events are dispatched asynchronously and `basic.ack`-ed. Note: `basic.ack` only confirms that the message was valid and accepted for async dispatch—it does **not** prove physical device delivery.
  - Malformed JSON or invalid event schemas are rejected with `basic.reject` (`requeue=false`), routing to a dead-letter exchange if configured on your broker.
  - If the token store (PostgreSQL) fails while resolving recipients, the message is not acked: it is requeued with `basic.reject` (`requeue=true`) after 5 seconds. For a JSON array body, every event is resolved first and deliveries are enqueued only if all of them resolved, so a retry never duplicates notifications from the same message. A user with no registered tokens is still acked (`no_targets`).
- **Reconnects**: `notifier_amqp_conn` reconnects automatically with exponential backoff.
