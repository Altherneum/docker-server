#!/bin/sh
# Envoie une alerte SMTP pour un bannissement Fail2ban.
# Désactivé si FAIL2BAN_MAIL_ENABLED n'est pas true.
set -eu

[ "${FAIL2BAN_MAIL_ENABLED:-false}" = "true" ] || exit 0

jail=${1:-inconnue}
ip=${2:-inconnue}
failures=${3:-?}

host=${FAIL2BAN_MAIL_HOST:-}
port=${FAIL2BAN_MAIL_PORT:-587}
secure=${FAIL2BAN_MAIL_SECURE:-tls}
username=${FAIL2BAN_MAIL_USERNAME:-}
password=${FAIL2BAN_MAIL_PASSWORD:-}
from=${FAIL2BAN_MAIL_FROM:-}
to=${FAIL2BAN_MAIL_TO:-}

[ -n "$host" ] && [ -n "$username" ] && [ -n "$password" ] \
    && [ "$password" != "CHANGE_ME" ] && [ -n "$from" ] && [ -n "$to" ] || exit 0

case "$secure" in
    ssl|smtps)
        scheme=smtps
        tls_opt=""
        ;;
    *)
        scheme=smtp
        tls_opt="--ssl-reqd"
        ;;
esac

message=$(mktemp) || exit 1
trap 'rm -f "$message"' 0

{
    printf 'From: %s\r\n' "$from"
    printf 'To: %s\r\n' "$to"
    printf 'Subject: [Fail2ban] %s : %s banni\r\n' "$jail" "$ip"
    printf 'Date: %s\r\n' "$(LC_ALL=C date -R)"
    printf 'MIME-Version: 1.0\r\n'
    printf 'Content-Type: text/plain; charset=UTF-8\r\n'
    printf '\r\n'
    printf 'IP %s bannie par Fail2ban (jail %s, %s echec(s)).\r\n' "$ip" "$jail" "$failures"
} > "$message"

# shellcheck disable=SC2086
if ! curl -fsS $tls_opt --url "$scheme://$host:$port" \
    --user "$username:$password" \
    --mail-from "$from" \
    --mail-rcpt "$to" \
    --upload-file "$message" >/dev/null; then
    echo "fail2ban-mail : envoi de l'alerte impossible" >&2
fi
exit 0
