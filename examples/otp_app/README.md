# Example OTP app

Minimal Erlang/OTP application embedding `erlang_notifier`.

## Using the Current Local Repository (Recommended for Development)

By default, `rebar.config` references `{erlang_notifier, "0.2.1"}` from Hex. To test against the **current local repository** implementation instead of an older published Hex release, create a Rebar3 `_checkouts` symlink:

```bash
cd examples/otp_app
mkdir -p _checkouts
ln -s ../../.. _checkouts/erlang_notifier
```

*(Alternatively, replace `{erlang_notifier, "0.2.1"}` in `rebar.config` with `{erlang_notifier, {git, "file:///path/to/erlang-notifier", {branch, "main"}}}`.)*

## Configure

```bash
cp config/sys.config.example config/sys.config
```

Edit `config/sys.config` with your `http_port`, `api_key`, and FCM/APNs credentials (it is git-ignored). Any OS environment variable that is set overrides the corresponding `sys.config` value.

## Run

```bash
cd examples/otp_app
rebar3 shell
```

Send a notification from the Erlang shell:

```erlang
otp_app_example:send_notification(<<"fcm-device-token">>, <<"Hello">>, <<"From OTP app">>).
```

If credentials are not configured, `erlang_notifier` still boots and returns `not_configured` instead of crashing.
