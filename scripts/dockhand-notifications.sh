#!/bin/sh
# =============================================================================
# Configure les canaux de notifications Dockhand depuis .env :
# - Apprise (DOCKHAND_NOTIFICATION_WEBHOOK_URL) ;
# - SMTP natif (DOCKHAND_MAIL_ENABLED et DOCKHAND_MAIL_*).
# Appelé automatiquement par `make up` et `make up-service SERVICE=dockhand`.
# Nécessite DOCKHAND_AUTO_NOTIFICATIONS=true dans .env.
# Idempotent : met à jour les canaux existants puis les attache à l'environnement
# Docker local avec tous les événements actifs.
# =============================================================================
set -eu

cd "$(dirname "$0")/.."
ENV_FILE=${ENV_FILE:-.env}
CONTAINER=${DOCKHAND_CONTAINER:-dockhand}
DATA_DB=${DOCKHAND_DB_PATH:-/app/data/db/dockhand.db}
SOCKET_PATH=/var/run/docker.sock
[ -f "$ENV_FILE" ] || { echo "Erreur : $ENV_FILE introuvable. Lancer make init." >&2; exit 1; }

# Docker Compose résout les variables du .env.
ENV_DUMP=$(docker compose --env-file "$ENV_FILE" config --environment)
get_env() {
    printf '%s\n' "$ENV_DUMP" | sed -n "s/^$1=//p" | tail -n 1
}

AUTO=$(get_env DOCKHAND_AUTO_NOTIFICATIONS)
[ "$AUTO" = "true" ] || exit 0

WEBHOOK_URL=$(get_env DOCKHAND_NOTIFICATION_WEBHOOK_URL)
NOTIFICATION_NAME=$(get_env DOCKHAND_NOTIFICATION_NAME)
[ -n "$NOTIFICATION_NAME" ] || NOTIFICATION_NAME=Dockhand

SMTP_ENABLED=$(get_env DOCKHAND_MAIL_ENABLED)
[ -n "$SMTP_ENABLED" ] || SMTP_ENABLED=true
SMTP_HOST=$(get_env DOCKHAND_MAIL_HOST)
SMTP_PORT=$(get_env DOCKHAND_MAIL_PORT)
[ -n "$SMTP_PORT" ] || SMTP_PORT=587
SMTP_SECURE=$(get_env DOCKHAND_MAIL_SECURE)
[ -n "$SMTP_SECURE" ] || SMTP_SECURE=false
SMTP_USERNAME=$(get_env DOCKHAND_MAIL_USERNAME)
SMTP_PASSWORD=$(get_env DOCKHAND_MAIL_PASSWORD)
SMTP_FROM=$(get_env DOCKHAND_MAIL_FROM)
SMTP_TO=$(get_env DOCKHAND_MAIL_TO)
SMTP_NOTIFICATION_NAME=$(get_env DOCKHAND_MAIL_NOTIFICATION_NAME)
[ -n "$SMTP_NOTIFICATION_NAME" ] || SMTP_NOTIFICATION_NAME="Dockhand Email"

APPRISE_CHANNEL=false
if [ -n "$WEBHOOK_URL" ] && [ "$WEBHOOK_URL" != "CHANGE_ME" ]; then
    APPRISE_CHANNEL=true
fi

SMTP_CHANNEL=false
if [ "$SMTP_ENABLED" = "true" ] \
    && [ -n "$SMTP_HOST" ] \
    && [ -n "$SMTP_USERNAME" ] \
    && [ -n "$SMTP_PASSWORD" ] \
    && [ "$SMTP_PASSWORD" != "CHANGE_ME" ] \
    && [ -n "$SMTP_FROM" ] \
    && [ -n "$SMTP_TO" ]; then
    case "$SMTP_PORT" in
        ''|*[!0-9]*)
            echo "Erreur : DOCKHAND_MAIL_PORT invalide : $SMTP_PORT." >&2
            exit 1
            ;;
    esac
    SMTP_CHANNEL=true
fi

if [ "$APPRISE_CHANNEL" != "true" ] && [ "$SMTP_CHANNEL" != "true" ]; then
    echo "→ notifications Dockhand non configurées : webhook et SMTP vides ou désactivés."
    exit 0
fi

# Types d'événements connus de cette version de Dockhand.
# Les événements d'environnement sont attachés à l'environnement local ;
# les événements système restent attachés au canal de notification.
ENV_EVENT_TYPES="container_started,container_stopped,container_restarted,container_exited,container_unhealthy,container_healthy,container_oom,container_updated,image_pulled,container_scheduled_start,container_scheduled_stop,container_scheduled_failed,auto_update_success,auto_update_failed,auto_update_blocked,updates_detected,newer_version_available,batch_update_success,git_sync_success,git_sync_failed,git_sync_skipped,stack_started,stack_stopped,stack_deployed,stack_deploy_failed,vulnerability_critical,vulnerability_high,vulnerability_any,backup_success,backup_failed,restore_success,restore_failed,environment_offline,environment_online,disk_space_warning,image_prune_success,image_prune_failed"
SYSTEM_EVENT_TYPES="repo_prune_success,repo_prune_failed,repo_check_success,repo_check_failed,repo_verify_success,repo_verify_failed,license_expiring"
ALL_EVENT_TYPES="$ENV_EVENT_TYPES,$SYSTEM_EVENT_TYPES"

json_array() {
    printf '%s' "$1" | sed 's/,/","/g; s/^/["/; s/$/"]/'
}

json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

sql_escape() {
    printf '%s' "$1" | sed "s/'/''/g"
}

# Attend que le conteneur soit démarré.
tries=0
while [ "$tries" -lt 90 ]; do
    if [ "$(docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo false)" = "true" ]; then
        break
    fi
    tries=$((tries + 1))
    sleep 2
done
if [ "$tries" -ge 90 ]; then
    echo "Erreur : le conteneur $CONTAINER n'est pas démarré." >&2
    echo "Vérifier : make ps-service SERVICE=dockhand" >&2
    exit 1
fi

# Attend que l'API réponde (migrations et base SQLite prêtes).
tries=0
while [ "$tries" -lt 90 ]; do
    if docker exec "$CONTAINER" curl -fsS http://127.0.0.1:3000/api/health >/dev/null 2>&1; then
        break
    fi
    tries=$((tries + 1))
    sleep 2
done
if [ "$tries" -ge 90 ]; then
    echo "Erreur : l'API Dockhand ne répond pas après 180 secondes." >&2
    echo "Vérifier : make logs-service SERVICE=dockhand" >&2
    exit 1
fi

# L'environnement Docker local doit exister pour recevoir les événements
# d'environnement. Il est normalement créé par dockhand-local-env.sh.
ENV_ID=
tries=0
while [ "$tries" -lt 30 ]; do
    ENV_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
        "SELECT id FROM environments WHERE connection_type = 'socket' AND socket_path = '$SOCKET_PATH' ORDER BY id LIMIT 1;" \
        2>/dev/null) || ENV_ID=
    [ -n "$ENV_ID" ] && break
    tries=$((tries + 1))
    sleep 2
done
if [ -z "$ENV_ID" ]; then
    echo "Attention : environnement Docker local introuvable ; notifications d'environnement non liées." >&2
    echo "            Vérifier DOCKHAND_AUTO_LOCAL_ENV puis lancer make dockhand-local-env." >&2
    exit 1
fi

api_call() {
    api_method=$1
    api_path=$2
    api_body=$3
    api_result=$(docker exec "$CONTAINER" curl -sS \
        -X "$api_method" "http://127.0.0.1:3000$api_path" \
        -H 'Content-Type: application/json' \
        -d "$api_body" \
        -w '\n%{http_code}' 2>&1) || {
        echo "Erreur : configuration des notifications Dockhand impossible." >&2
        printf '%s\n' "$api_result" >&2
        exit 1
    }
    api_status=$(printf '%s\n' "$api_result" | tail -n 1)
    api_response_body=$(printf '%s\n' "$api_result" | sed '$d')
    case "$api_status" in
        200|201)
            ;;
        401|403)
            echo "Attention : l'authentification Dockhand est déjà active ; notifications non configurées." >&2
            echo "            Configurer le canal manuellement dans Settings > Notifications." >&2
            exit 1
            ;;
        *)
            echo "Erreur : configuration des notifications Dockhand impossible (HTTP $api_status)." >&2
            printf '%s\n' "$api_response_body" >&2
            exit 1
            ;;
    esac
}

link_notification() {
    link_notif_id=$1
    link_count=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
        "SELECT COUNT(*) FROM environment_notifications WHERE environment_id = $ENV_ID AND notification_id = $link_notif_id;" \
        2>/dev/null) || link_count=0
    if [ "$link_count" -gt 0 ]; then
        link_method=PUT
        link_path="/api/environments/$ENV_ID/notifications/$link_notif_id"
        link_body=$(printf '{"enabled":true,"eventTypes":%s}' "$(json_array "$ENV_EVENT_TYPES")")
    else
        link_method=POST
        link_path="/api/environments/$ENV_ID/notifications"
        link_body=$(printf '{"notificationId":%s,"enabled":true,"eventTypes":%s}' \
            "$link_notif_id" "$(json_array "$ENV_EVENT_TYPES")")
    fi
    api_call "$link_method" "$link_path" "$link_body"
}

EVENTS_JSON=$(json_array "$ALL_EVENT_TYPES")

if [ "$APPRISE_CHANNEL" = "true" ]; then
    URL_SQL=$(sql_escape "$WEBHOOK_URL")
    NAME_SQL=$(sql_escape "$NOTIFICATION_NAME")
    NOTIF_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
        "SELECT n.id FROM notification_settings n, json_each(n.config, '$.urls') u WHERE n.type = 'apprise' AND u.value = '$URL_SQL' ORDER BY n.id LIMIT 1;" \
        2>/dev/null) || NOTIF_ID=
    if [ -z "$NOTIF_ID" ]; then
        NOTIF_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
            "SELECT id FROM notification_settings WHERE type = 'apprise' AND name = '$NAME_SQL' ORDER BY id LIMIT 1;" \
            2>/dev/null) || NOTIF_ID=
    fi

    NAME_JSON=$(json_escape "$NOTIFICATION_NAME")
    URL_JSON=$(json_escape "$WEBHOOK_URL")
    if [ -n "$NOTIF_ID" ]; then
        api_call PUT "/api/notifications/$NOTIF_ID" \
            "$(printf '{"name":"%s","enabled":true,"config":{"urls":["%s"]},"eventTypes":%s}' \
                "$NAME_JSON" "$URL_JSON" "$EVENTS_JSON")"
    else
        api_call POST "/api/notifications" \
            "$(printf '{"type":"apprise","name":"%s","enabled":true,"config":{"urls":["%s"]},"eventTypes":%s}' \
                "$NAME_JSON" "$URL_JSON" "$EVENTS_JSON")"
    fi

    if [ -z "$NOTIF_ID" ]; then
        NOTIF_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
            "SELECT n.id FROM notification_settings n, json_each(n.config, '$.urls') u WHERE n.type = 'apprise' AND u.value = '$URL_SQL' ORDER BY n.id LIMIT 1;" \
            2>/dev/null) || NOTIF_ID=
    fi
    if [ -z "$NOTIF_ID" ]; then
        echo "Erreur : le canal de notifications Apprise créé est introuvable." >&2
        exit 1
    fi
    link_notification "$NOTIF_ID"
    echo "→ notifications Dockhand configurées : $NOTIFICATION_NAME, tous les événements actifs"
fi

if [ "$SMTP_CHANNEL" = "true" ]; then
    SMTP_NAME_SQL=$(sql_escape "$SMTP_NOTIFICATION_NAME")
    SMTP_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
        "SELECT id FROM notification_settings WHERE type = 'smtp' AND name = '$SMTP_NAME_SQL' ORDER BY id LIMIT 1;" \
        2>/dev/null) || SMTP_ID=

    case "$SMTP_SECURE" in
        true|1|yes|on) SMTP_SECURE_JSON=true ;;
        *) SMTP_SECURE_JSON=false ;;
    esac

    SMTP_CONFIG=$(printf '{"host":"%s","port":%s,"secure":%s,"username":"%s","password":"%s","from_email":"%s","from_name":"Dockhand","to_emails":["%s"]}' \
        "$(json_escape "$SMTP_HOST")" \
        "$SMTP_PORT" \
        "$SMTP_SECURE_JSON" \
        "$(json_escape "$SMTP_USERNAME")" \
        "$(json_escape "$SMTP_PASSWORD")" \
        "$(json_escape "$SMTP_FROM")" \
        "$(json_escape "$SMTP_TO")")

    SMTP_NAME_JSON=$(json_escape "$SMTP_NOTIFICATION_NAME")
    if [ -n "$SMTP_ID" ]; then
        api_call PUT "/api/notifications/$SMTP_ID" \
            "$(printf '{"name":"%s","enabled":true,"config":%s,"eventTypes":%s}' \
                "$SMTP_NAME_JSON" "$SMTP_CONFIG" "$EVENTS_JSON")"
    else
        api_call POST "/api/notifications" \
            "$(printf '{"type":"smtp","name":"%s","enabled":true,"config":%s,"eventTypes":%s}' \
                "$SMTP_NAME_JSON" "$SMTP_CONFIG" "$EVENTS_JSON")"
    fi

    if [ -z "$SMTP_ID" ]; then
        SMTP_ID=$(docker exec "$CONTAINER" sqlite3 "$DATA_DB" \
            "SELECT id FROM notification_settings WHERE type = 'smtp' AND name = '$SMTP_NAME_SQL' ORDER BY id LIMIT 1;" \
            2>/dev/null) || SMTP_ID=
    fi
    if [ -z "$SMTP_ID" ]; then
        echo "Erreur : le canal de notifications SMTP créé est introuvable." >&2
        exit 1
    fi
    link_notification "$SMTP_ID"
    echo "→ notification SMTP Dockhand configurée : $SMTP_NOTIFICATION_NAME, tous les événements actifs"
fi
