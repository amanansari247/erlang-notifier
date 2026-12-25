# erlang-notifier

An Erlang/OTP push notification gateway that accepts events over REST, RabbitMQ, or XMPP (XEP-0114/XEP-0357) and delivers them through **Firebase Cloud Messaging (FCM HTTP v1)** and **Apple Push Notification service (APNs VoIP / PushKit)**.

## Problem Statement

Messaging backends, XMPP servers, and microservices often need a single, fault-tolerant service that:
- Normalizes push events from REST APIs, message queues, and XMPP servers into one delivery pipeline.
- Manages provider authentication (Google OAuth2 RS256 JWTs for FCM, Apple ES256 JWTs for APNs), connection pooling, and retries.
- Optionally persists user-to-device token mappings in PostgreSQL and automatically prunes dead tokens (`UNREGISTERED`, `410`).
- Integrates with **stock MongooseIM 6.13.0** (without modifying MongooseIM source) and **ejabberd** (`mod_push`).

## Supported Providers & Integration Methods

| Category | Supported | Notes |
| :--- | :--- | :--- |
| **Push Providers** | **FCM HTTP v1** (`fcm`), **APNs VoIP / PushKit** (`apns_voip`) | Standard APNs alert/background pushes are **not** supported directly (use FCM's APNs bridge for iOS alerts, or `apns_voip` for CallKit). |
| **REST API** | `POST /v3/notification`, `POST /v3/notification/:device_id`, `POST /v1/tokens`, `DELETE /v1/tokens`, `GET /health`, `GET /metrics`, `/api-docs` | Collection endpoint supports async (`202`) or sync (`?sync=true`, `200`); `:device_id` is sync (`200`). Bearer auth via `API_KEY`. |
| **Generic RabbitMQ** | `AMQP_ENABLED=true` (`AMQP_QUEUE=notifier.events`) | Consumes `notifier_event` JSON objects/arrays from RabbitMQ. |
| **MongooseIM 6.13.0 (Native HTTP)** | `POST /v3/notification/:device_id` (`mod_push_service_mongoosepush`) | Handled by the unified notification handler; FCM `alert` and `data` supported, `service: "apns"` returns HTTP `501` (non-410). |
| **MongooseIM 6.13.0 (Native RabbitMQ)** | `MONGOOSEIM_AMQP_QUEUE` (`mod_event_pusher_rabbit`) | Consumes `chat_msg_recv` and `groupchat_msg_recv`; requires `TOKEN_STORE=postgres`. |
| **ejabberd (XMPP Component)** | `XMPP_COMPONENT_ENABLED=true` (XEP-0114 / XEP-0357) | Connects as an external XMPP push component; see [docs/xmpp-push-component.md](docs/xmpp-push-component.md). |
| **Erlang/OTP Library** | Hex/Rebar3 dependency (`erlang_notifier`) | Embeddable OTP application; see [examples/otp_app/README.md](examples/otp_app/README.md). |

## High-Level Architecture

```text
  REST Clients / MongooseIM HTTP ──▶ Cowboy HTTP (:8080) ──┐
  RabbitMQ (Generic / MongooseIM) ─▶ AMQP Consumers ────────┼─▶ notifier_dispatch ─▶ Worker Pools ─▶ FCM / APNs VoIP
  ejabberd (XEP-0114 / XEP-0357) ──▶ XMPP Component ────────┘          │                                      │
                                                                       ▼                                      ▼
                                                             PostgreSQL (device_tokens) ◀─────── dead-token pruning / mark_success
```

See [docs/architecture.md](docs/architecture.md) for supervision trees, startup order, and detailed sequence diagrams.

## Required Inputs Before You Start

Before installing or starting `erlang-notifier`, gather the inputs required for your chosen integration. **Do not guess** credentials, project IDs, or device tokens.

| Deployment / Integration | Erlang/OTP 28+ & Rebar3 | FCM Service Account + Project ID + Device Token | APNs `.p8` Key + Key/Team ID + Topic | PostgreSQL | RabbitMQ | XMPP Server (MongooseIM 6.13.0 / ejabberd) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **1. Starting the notifier (degraded)** | Mandatory | Optional | Optional | Optional (`TOKEN_STORE=none`) | Optional (`AMQP_ENABLED=false`) | Optional |
| **2. Direct FCM notifications** | Mandatory | Mandatory | Optional | Optional (explicit `tokens`) | Optional | Optional |
| **3. Supported APNs VoIP notifications** | Mandatory | Optional | Mandatory | Optional (explicit `tokens`) | Optional | Optional |
| **4. Persistent token storage (`user_id`)** | Mandatory | Provider-dependent | Provider-dependent | Mandatory (`TOKEN_STORE=postgres`) | Optional | Optional |
| **5. Generic RabbitMQ events** | Mandatory | Provider-dependent | Provider-dependent | Recommended (`user_id` lookup) | Mandatory (`AMQP_ENABLED=true`) | Optional |
| **6. Native MongooseIM HTTP** | Mandatory | Mandatory (FCM) | Not supported (`501`) | Optional (stateless token in URL) | Optional | Mandatory (MongooseIM 6.13.0) |
| **7. Native MongooseIM RabbitMQ** | Mandatory | Mandatory (FCM) | Not supported | Mandatory (`TOKEN_STORE=postgres`) | Mandatory (`MONGOOSEIM_AMQP_QUEUE`) | Mandatory (MongooseIM 6.13.0) |
| **8. ejabberd XMPP Component** | Mandatory | Mandatory (FCM) | Not supported | Optional (stateless) | Optional | Mandatory (ejabberd `mod_push`) |

For detailed instructions on obtaining and validating every prerequisite, see [docs/setup-and-prerequisites.md](docs/setup-and-prerequisites.md).

## Quick Start (Direct FCM via Local Shell)

> **Important:** `erlang-notifier` does **not** automatically load `.env` files when started locally (`rebar3 shell` or release). You must export environment variables into your shell first (Docker Compose loads `.env` via `env_file: .env`).

1. **Verify prerequisites**:
   ```bash
   erl -eval 'io:format("~s~n", [erlang:system_info(otp_release)]), halt().' -noshell   # Expect 28+
   rebar3 version
   ```
2. **Compile**:
   ```bash
   rebar3 compile
   ```
3. **Export Firebase credentials and start**:
   ```bash
   mkdir -p secrets
   # Place your Firebase service account JSON at ./secrets/service-account.json
   export FCM_SERVICE_ACCOUNT_JSON="$PWD/secrets/service-account.json"
   export FCM_PROJECT_ID="$(python3 -c 'import json; print(json.load(open("secrets/service-account.json"))["project_id"])')"
   export HTTP_PORT=8080
   rebar3 shell
   ```
4. **Verify health**:
   ```bash
   curl -i http://localhost:8080/health
   ```
   Expect `HTTP/1.1 200 OK` with `"fcm":"configured"`.

## Configuration Overview

`erlang_notifier` reads all 53 settings from OS environment variables at boot via `notifier_config:load/0`, falling back to `sys.config` (`application:get_env/3`) and built-in defaults. Configuration changes require an application restart.

- **Key feature flags**: `API_ENABLED` (default `true`), `AMQP_ENABLED` (default `false`), `XMPP_COMPONENT_ENABLED` (default `false`).
- **Token store mode**: `TOKEN_STORE=none` (default, stateless) or `TOKEN_STORE=postgres` (runs migrations on boot and enables `/v1/tokens` and `user_id` lookup).
- **Full reference**: See [docs/configuration.md](docs/configuration.md) for all 53 environment variables and ready-to-use deployment profiles.

## Basic Notification Example

Send a synchronous FCM notification using an explicit device registration token (no PostgreSQL required):

```bash
curl -i -X POST 'http://localhost:8080/v3/notification?sync=true' \
  -H 'Content-Type: application/json' \
  -d '{
    "service": "fcm",
    "tokens": [{"token": "YOUR_FCM_DEVICE_TOKEN", "provider": "fcm", "platform": "android"}],
    "alert": {"title": "Hello", "body": "Direct FCM test"},
    "data": {"source": "quickstart"}
  }'
```

Expected response (`200 OK`):
```json
{"id":"...","results":[{"provider":"fcm","status":"ok","token":"YOUR_FCM_DEVICE_TOKEN"}],"success":true}
```

## Detailed Documentation

- [Setup, Prerequisites & Preflight Validation](docs/setup-and-prerequisites.md) — Required inputs, preflight commands, fresh installation, OTP example, and Docker.
- [Configuration Reference](docs/configuration.md) — All 53 environment variables, precedence rules, shell quoting, and deployment profiles.
- [Architecture & Internals](docs/architecture.md) — Supervision tree, boot sequence, event normalization, worker pools, and retry semantics.
- [REST API Reference](docs/rest-api.md) — All HTTP endpoints, schemas, status codes, auth rules, and `curl` examples.
- [Providers, PostgreSQL & Generic RabbitMQ](docs/providers-and-storage.md) — FCM setup, APNs VoIP setup, PostgreSQL migrations/pooling, and generic AMQP.
- [Native MongooseIM 6.13.0 Integration](docs/mongooseim-integration.md) — Native HTTP (`mod_push_service_mongoosepush`) and RabbitMQ (`mod_event_pusher_rabbit`) setup, switching configs, and verified LAN reference.
- [ejabberd XMPP Push Component](docs/xmpp-push-component.md) — XEP-0114 / XEP-0357 external push component setup and testing.
- [Testing, Verification Status & Troubleshooting](docs/operations-testing-troubleshooting.md) — Automated tests, verified vs unverified matrix, and symptom-based troubleshooting.
- [Security Policy](SECURITY.md) — Auth boundaries, secret handling, log redaction, and known security limitations.
- [Setup Using an AI Coding Agent](docs/ai-agent-setup.md) — Reusable prompt and strict execution protocol for AI coding agents.

## Setup Using an AI Coding Agent

You can hand this repository to an AI coding agent with the prompt below. The agent will inspect your environment, ask only for missing credentials/tokens/access, configure services safely with backups, and validate delivery end-to-end.

```text
Read README.md and docs/ai-agent-setup.md. Set up erlang-notifier for <YOUR_INTEGRATION: direct-fcm | postgres | rabbitmq | mongooseim-http | mongooseim-rabbitmq | ejabberd>. Inspect my environment first, run preflight checks, ask me for any missing mandatory inputs (never guess credentials, tokens, or IPs), back up existing configs before editing, start services, and verify notification delivery.
```

See [docs/ai-agent-setup.md](docs/ai-agent-setup.md) for the full agent protocol and human-input checklist.

## Known Limitations

- **APNs**: Only `apns_voip` (PushKit) is supported. Standard APNs alert/background notifications are not implemented directly (use FCM's APNs bridge for iOS alerts); MongooseIM HTTP requests with `service: "apns"` return HTTP `501`.
- **MongooseIM HTTP Auth**: Unmodified MongooseIM 6.13.0 does not send custom `Authorization: Bearer` headers. If `API_KEY` is set on `erlang-notifier`, you must inject the header via a reverse proxy or leave `API_KEY` empty on an isolated private network / mTLS boundary.
- **Simultaneous MongooseIM HTTP + RabbitMQ**: No cross-integration deduplication exists; enabling both for the same chat messages will produce duplicate notifications.
- **No `.env` auto-loading**: Local shell and OTP runs require exporting environment variables before starting the VM.
