#!/bin/bash
# Zabbix Alertscript — Firebase FCM v1 direct (curl + openssl)
#
# Dependencies: bash, curl, openssl, jq
#
# Deploy:
#   cp zabbixmonitor.sh /usr/lib/zabbix/alertscripts/fcm-notify.sh
#   chmod +x /usr/lib/zabbix/alertscripts/fcm-notify.sh
#   cp zabbixmonitor.cfg /usr/lib/zabbix/alertscripts/zabbixmonitor.cfg
#   # edit zabbixmonitor.cfg: set SA_KEY_FILE to the serviceAccountKey.json path
#
# Configure in Zabbix UI:
#   Administration -> Media types -> Create media type
#     Type:        Script
#     Script name: fcm-notify.sh
#     Parameters:
#       1. {ALERT.SENDTO}        <- FCM token from user media "Send to"
#       2. {ALERT.SUBJECT}
#       3. {ALERT.MESSAGE}
#       4. {EVENT.SEVERITY.NUM}  (or {EVENT.SEVERITY} for Zabbix 6)
#
# For each user:
#   User settings -> Media -> Add -> Type = <this media type> -> Send to = <FCM token>

set -euo pipefail

. "$(dirname "$0")/zabbixmonitor.cfg"

# Defaults for optional config variables
: "${COLOR_HIGH:=#FF0000}"
: "${COLOR_LOW:=#4F9CF9}"
: "${SEVERITY_COLOR_THRESHOLD:=5}"
: "${DEFAULT_SUBJECT:=Zabbix Alert}"
: "${ANDROID_PRIORITY:=high}"
: "${TOKEN_CACHE_DIR:=/tmp}"
: "${DEBUG:=0}"

dbg() { [[ "$DEBUG" -eq 1 ]] && echo "[DEBUG] $*" >&2 || true; }

# Config validation
[[ -z "${SA_KEY_FILE:-}" ]] && { echo "SA_KEY_FILE not set in zabbixmonitor.cfg" >&2; exit 1; }
[[ -f "$SA_KEY_FILE" ]]     || { echo "SA_KEY_FILE not found: $SA_KEY_FILE" >&2; exit 1; }

FCM_TOKEN="$1"
SUBJECT="$2"
MESSAGE="$3"
SEVERITY="${4:-0}"

# Severity normalisation
sev_text_to_num() {
    case "${1,,}" in
        "not classified") echo 0 ;;
        "information")    echo 1 ;;
        "warning")        echo 2 ;;
        "average")        echo 3 ;;
        "high")           echo 4 ;;
        "disaster")       echo 5 ;;
        *)                echo 0 ;;
    esac
}
if ! [[ "$SEVERITY" =~ ^[0-9]+$ ]]; then
    SEVERITY=$(sev_text_to_num "$SEVERITY")
fi

COLOR=$([[ "$SEVERITY" -ge "$SEVERITY_COLOR_THRESHOLD" ]] && echo "$COLOR_HIGH" || echo "$COLOR_LOW")
dbg "severity=$SEVERITY threshold=$SEVERITY_COLOR_THRESHOLD color=$COLOR"

# Load service account key
PROJECT_ID=$(jq -r .project_id   "$SA_KEY_FILE")
CLIENT_EMAIL=$(jq -r .client_email "$SA_KEY_FILE")

# Write private key to a 0600 temp file for openssl (jq -r decodes \n sequences)
TMPKEY=$(mktemp)
chmod 600 "$TMPKEY"
trap 'rm -f "$TMPKEY"' EXIT
jq -r .private_key "$SA_KEY_FILE" > "$TMPKEY"

b64url() { base64 -w0 | tr '+/' '-_' | tr -d '='; }

# OAuth2 token (file-cached per service account)
_CACHE_SLUG=$(printf '%s' "$CLIENT_EMAIL" | md5sum | cut -d' ' -f1)
_TOKEN_FILE="${TOKEN_CACHE_DIR}/.zbx_fcm_${_CACHE_SLUG}.token"
_EXPIRY_FILE="${TOKEN_CACHE_DIR}/.zbx_fcm_${_CACHE_SLUG}.exp"

_fetch_token() {
    local now exp hdr claim data sig jwt response
    now=$(date +%s)
    exp=$((now + 3600))

    hdr=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)
    claim=$(printf '{"iss":"%s","scope":"https://www.googleapis.com/auth/firebase.messaging","aud":"https://oauth2.googleapis.com/token","iat":%d,"exp":%d}' \
        "$CLIENT_EMAIL" "$now" "$exp" | b64url)
    data="${hdr}.${claim}"
    sig=$(printf '%s' "$data" | openssl dgst -sha256 -sign "$TMPKEY" -binary | b64url)
    jwt="${data}.${sig}"

    response=$(curl -sf -X POST https://oauth2.googleapis.com/token \
        -H 'Content-Type: application/x-www-form-urlencoded' \
        -d "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=${jwt}")

    printf '%s' "$response" | jq -r .access_token > "$_TOKEN_FILE"
    printf '%d' "$((now + $(printf '%s' "$response" | jq -r .expires_in) - 60))" > "$_EXPIRY_FILE"
    jq -r .access_token <<< "$response"
}

_get_token() {
    if [[ -f "$_TOKEN_FILE" && -f "$_EXPIRY_FILE" ]]; then
        if [[ $(date +%s) -lt $(cat "$_EXPIRY_FILE") ]]; then
            dbg "using cached OAuth2 token"
            cat "$_TOKEN_FILE"
            return
        fi
    fi
    dbg "fetching new OAuth2 token"
    _fetch_token
}

# Build FCM message
FCM_BODY=$(jq -n \
    --arg token          "$FCM_TOKEN" \
    --arg title          "${SUBJECT:-$DEFAULT_SUBJECT}" \
    --arg body           "${MESSAGE:-}" \
    --arg color          "$COLOR" \
    --arg channelId      "${CHANNEL_ID:-zabbix_alerts}" \
    --arg androidPriority "$ANDROID_PRIORITY" \
    '{
        message: {
            token: $token,
            notification: { title: $title, body: $body },
            android: {
                priority: $androidPriority,
                notification: { channelId: $channelId, color: $color }
            },
            apns: {
                headers: { "apns-priority": "10", "apns-push-type": "alert" }
            }
        }
    }')

# Send
ACCESS_TOKEN=$(_get_token)
dbg "sending FCM message to project $PROJECT_ID"

HTTP_RESPONSE=$(curl -s -w "\n%{http_code}" \
    -X POST "https://fcm.googleapis.com/v1/projects/${PROJECT_ID}/messages:send" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}" \
    -H 'Content-Type: application/json' \
    -d "$FCM_BODY")

HTTP_STATUS=$(tail -n1 <<< "$HTTP_RESPONSE")
HTTP_BODY=$(head -n -1 <<< "$HTTP_RESPONSE")

if [[ "$HTTP_STATUS" -lt 200 || "$HTTP_STATUS" -ge 300 ]]; then
    echo "FCM API returned HTTP $HTTP_STATUS: $HTTP_BODY" >&2
    exit 1
fi
dbg "FCM send OK (HTTP $HTTP_STATUS)"
