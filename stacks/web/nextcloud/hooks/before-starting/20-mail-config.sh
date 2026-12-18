#!/bin/sh
# Configure l'envoi SMTP de Nextcloud depuis les variables du .env.
# Appliqué à chaque démarrage pour respecter NEXTCLOUD_MAIL_ENABLED.
set -eu

OCC="php /var/www/html/occ"

# Nextcloud attend une partie locale dans mail_from_address et le domaine dans
# mail_domain : séparer l'adresse complète (cloud@domaine) ou accepter une
# partie locale seule avec NEXTCLOUD_MAIL_DOMAIN.
mail_from_raw="${NEXTCLOUD_MAIL_FROM_ADDRESS:-}"
mail_from_local="${mail_from_raw%%@*}"
mail_from_domain="${NEXTCLOUD_MAIL_DOMAIN:-}"

case "$mail_from_raw" in
    *@*@*)
        mail_from_local=""
        mail_from_domain=""
        ;;
    *@*)
        mail_from_local="${mail_from_raw%%@*}"
        mail_from_domain="${mail_from_raw#*@}"
        ;;
esac

if [ "${NEXTCLOUD_MAIL_ENABLED:-false}" != "true" ] \
    || [ -z "${NEXTCLOUD_MAIL_HOST:-}" ] \
    || [ -z "$mail_from_local" ] \
    || [ -z "$mail_from_domain" ]; then
    for key in \
        mail_smtpmode mail_smtphost mail_smtpport mail_smtpsecure \
        mail_smtpauth mail_smtpauthtype mail_smtpname mail_smtppassword \
        mail_from_address mail_domain
    do
        $OCC config:system:delete "$key" >/dev/null 2>&1 || true
    done
    exit 0
fi

$OCC config:system:set mail_smtpmode --value=smtp >/dev/null
$OCC config:system:set mail_smtphost --value="$NEXTCLOUD_MAIL_HOST" >/dev/null
$OCC config:system:set mail_smtpport --value="${NEXTCLOUD_MAIL_PORT:-587}" --type=integer >/dev/null
$OCC config:system:set mail_smtpsecure --value="${NEXTCLOUD_MAIL_SECURE:-tls}" >/dev/null
$OCC config:system:set mail_smtpauth --value=true --type=boolean >/dev/null
$OCC config:system:set mail_smtpauthtype --value=LOGIN >/dev/null
$OCC config:system:set mail_smtpname --value="${NEXTCLOUD_MAIL_USERNAME:-}" >/dev/null
$OCC config:system:set mail_smtppassword --value="${NEXTCLOUD_MAIL_PASSWORD:-}" >/dev/null
$OCC config:system:set mail_from_address --value="$mail_from_local" >/dev/null
$OCC config:system:set mail_domain --value="$mail_from_domain" >/dev/null
