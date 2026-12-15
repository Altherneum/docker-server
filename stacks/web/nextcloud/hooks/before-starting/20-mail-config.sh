#!/bin/sh
# Configure l'envoi SMTP de Nextcloud depuis les variables du .env.
# Appliqué à chaque démarrage pour respecter NEXTCLOUD_MAIL_ENABLED.
set -eu

OCC="php /var/www/html/occ"

if [ "${NEXTCLOUD_MAIL_ENABLED:-false}" != "true" ] \
    || [ -z "${NEXTCLOUD_MAIL_HOST:-}" ] \
    || [ -z "${NEXTCLOUD_MAIL_FROM_ADDRESS:-}" ] \
    || [ -z "${NEXTCLOUD_MAIL_DOMAIN:-}" ]; then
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
$OCC config:system:set mail_from_address --value="$NEXTCLOUD_MAIL_FROM_ADDRESS" >/dev/null
$OCC config:system:set mail_domain --value="$NEXTCLOUD_MAIL_DOMAIN" >/dev/null
