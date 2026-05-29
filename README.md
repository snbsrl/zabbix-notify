# Zabbix FCM Alertscript

Sends Firebase Cloud Messaging (FCM v1) push notifications from Zabbix to the [Zabbix Monitor Android app](https://play.google.com/store/apps/details?id=com.snb.zabbixmonitor).

## Prerequisites

- **Server tools:** `bash`, `curl`, `openssl`, `jq`
- **Firebase:** a project with the Cloud Messaging API (v1) enabled
- **Service account:** a Google service account JSON key with the `Firebase Cloud Messaging API Admin` role (or `roles/firebase.cloudMessaging`)

## Deployment

```bash
cp zabbixmonitor.sh  /usr/lib/zabbix/alertscripts/fcm-notify.sh
chmod +x             /usr/lib/zabbix/alertscripts/fcm-notify.sh
cp zabbixmonitor.cfg /usr/lib/zabbix/alertscripts/zabbixmonitor.cfg
```

Edit `/usr/lib/zabbix/alertscripts/zabbixmonitor.cfg` and set at minimum:

```ini
SA_KEY_FILE="/path/to/serviceAccountKey.json"
```

## Zabbix media type configuration

1. Go to **Administration -> Media types -> Create media type**
2. Set **Type** = `Script`
3. Set **Script name** = `fcm-notify.sh`
4. Add the following **Script parameters** (in order):

| # | Value |
|---|-------|
| 1 | `{ALERT.SENDTO}` |
| 2 | `{ALERT.SUBJECT}` |
| 3 | `{ALERT.MESSAGE}` |
| 4 | `{EVENT.SEVERITY.NUM}` (use `{EVENT.SEVERITY}` on Zabbix 6) |

## Per-user setup

1. Open **User settings -> Media -> Add**
2. Select the media type created above
3. Paste the FCM device token into the **Send to** field

The FCM token is shown in the Zabbix Monitor app after installation.

## Android app

Install the companion app from Google Play:

[https://play.google.com/store/apps/details?id=com.snb.zabbixmonitor](https://play.google.com/store/apps/details?id=com.snb.zabbixmonitor)

Before the app can receive notifications you must provide your Firebase project configuration:

1. Open the app and go to **Settings**
2. Paste the contents of your `google-services.json` into the configuration field
3. The app will register with FCM and display your device token, copy it into the Zabbix user media entry above.

`google-services.json` is available in the Firebase console under **Project settings -> Your apps -> Android app -> Download google-services.json**.

## Configuration reference

All settings live in `zabbixmonitor.cfg`.

| Variable | Default | Description |
|---|---|---|
| `SA_KEY_FILE` | *(required)* | Path to the Firebase service account JSON key |
| `CHANNEL_ID` | `zabbix_alerts` | Android notification channel ID |
| `COLOR_HIGH` | `#FF0000` | Notification colour when severity ≥ threshold |
| `COLOR_LOW` | `#4F9CF9` | Notification colour when severity < threshold |
| `SEVERITY_COLOR_THRESHOLD` | `5` | Severity level (numeric) at which `COLOR_HIGH` kicks in |
| `DEFAULT_SUBJECT` | `Zabbix Alert` | Fallback title when `{ALERT.SUBJECT}` is empty |
| `ANDROID_PRIORITY` | `high` | FCM Android delivery priority (`high` or `normal`) |
| `TOKEN_CACHE_DIR` | `/tmp` | Directory for OAuth2 token cache files |
| `DEBUG` | `0` | Set to `1` to log debug output to stderr |

## Troubleshooting

Enable debug mode and run the script manually:

```bash
DEBUG=1 /usr/lib/zabbix/alertscripts/fcm-notify.sh \
    "<FCM_TOKEN>" "Test subject" "Test body" 3
```

On failure the script prints the full FCM API response body to stderr — check the **Zabbix media type log** (Administration -> Media types -> Actions log) for details.
