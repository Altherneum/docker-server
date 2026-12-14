#!/bin/sh
# =============================================================================
# mail-dkim-export.sh - exporte la clé DKIM actuelle de mailcow vers un PEM
# réutilisable, afin de la conserver lors d'une réinstallation.
#
# La clé est lue dans le Redis du conteneur redis-mailcow (DKIM_PRIV_KEYS),
# écrite sur l'hôte dans backups/dkim/<domaine>.pem (chemin complet :
# /opt/docker-server/backups/dkim/altherneum.fr.pem), puis .env est mis à
# jour :
#   MAIL_DKIM_PRIVATE_KEY_FILE=backups/dkim/<domaine>.pem
#   MAIL_CREATE_KEYS=no
#   MAIL_DKIM_SELECTOR=<sélecteur actuel>
#
# Le TXT DNS ne change pas : la clé conservée est celle qui correspond déjà
# à l'enregistrement DKIM publié.
#
# Usage : ./scripts/mail-dkim-export.sh
# =============================================================================
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
MAIL_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)

. "$SCRIPT_DIR/mail-lib.sh"
mail_load_env "$MAIL_ROOT"

trap 'mail_chown_user "$ENV_FILE"' 0

[ -d "$MAILCOW_DIR" ] || mail_die "mailcow n'est pas installé dans $MAILCOW_DIR."
[ -f "$MAILCOW_CONF" ] || mail_die "$MAILCOW_CONF introuvable."
command -v docker >/dev/null 2>&1 || mail_die "docker est requis."
command -v openssl >/dev/null 2>&1 || mail_die "openssl est requis."

domain=$DOMAIN
mail_domain_valid "$domain" || mail_die "DOMAIN invalide : $domain (renseignez DOMAIN_NAME et TLD dans .env)"

REDISPASS=$(mailcow_get REDISPASS)
[ -n "$REDISPASS" ] || mail_die "REDISPASS introuvable dans mailcow.conf."
mailcow_service_running redis-mailcow || mail_die "redis-mailcow ne tourne pas : lancez mailcow avant d'exporter la clé."
mail_redis_cmd PING >/dev/null 2>&1 || mail_die "Redis mailcow refuse la connexion (REDISPASS incorrect ?)."

selector=$(mail_redis_cmd HGET DKIM_SELECTORS "$domain" 2>/dev/null | tr -d '\r' || true)
[ -n "$selector" ] || selector=$(env_get MAIL_DKIM_SELECTOR)
[ -n "$selector" ] || selector=dkim

private=$(mail_redis_cmd HGET DKIM_PRIV_KEYS "$selector.$domain" 2>/dev/null | tr -d '\r' || true)
[ -n "$private" ] || mail_die "aucune clé DKIM privée dans Redis pour $selector.$domain."

key_dir="$BACKUP_DIR/dkim"
mkdir -p "$key_dir"
chmod 700 "$key_dir"
key_file="$key_dir/$domain.pem"

# Conserve l'ancien export s'il existe (réexports successifs).
if [ -f "$key_file" ]; then
    cp "$key_file" "$key_file.bak.$(date +%Y%m%d-%H%M%S)"
    chmod 600 "$key_file".bak.* 2>/dev/null || true
fi

printf '%s\n' "$private" > "$key_file"
chmod 600 "$key_file"

openssl pkey -in "$key_file" -pubout >/dev/null 2>&1 \
    || mail_die "la clé exportée n'est pas un PEM valide : $key_file"

pub_b64=$(openssl pkey -in "$key_file" -pubout 2>/dev/null | sed -e '1d' -e '$d' | tr -d '\r\n')
[ -n "$pub_b64" ] || mail_die "clé publique vide pour $key_file."

txt_value="v=DKIM1;k=rsa;t=s;s=email;p=$pub_b64"
chunked=$(printf '%s' "$txt_value" | awk '{
    s = $0
    out = ""
    while (length(s) > 0) {
        out = out (out == "" ? "" : " ") "\"" substr(s, 1, 255) "\""
        s = substr(s, 256)
    }
    print out
}')

txt_file="$key_dir/$domain.txt"
{
    printf '# Clé DKIM exportée depuis mailcow pour %s\n' "$domain"
    printf '# Sélecteur : %s\n' "$selector"
    printf '# Privée    : %s\n' "$key_file"
    printf '%s._domainkey.%s. IN TXT %s\n' "$selector" "$domain" "$chunked"
} > "$txt_file"
chmod 644 "$txt_file"

env_set MAIL_CREATE_KEYS no
env_set MAIL_DKIM_SELECTOR "$selector"
# Chemin relatif quand la clé est dans backups/ du dépôt : le .env reste
# valable après un clone sur un autre chemin (réinstallation du VPS).
case "$key_file" in
    "$MAIL_ROOT"/*) env_set MAIL_DKIM_PRIVATE_KEY_FILE "${key_file#"$MAIL_ROOT"/}" ;;
    *) env_set MAIL_DKIM_PRIVATE_KEY_FILE "$key_file" ;;
esac

printf '\n[%s] clé DKIM exportée\n' "$domain"
printf '  Sélecteur : %s\n' "$selector"
printf '  Privée    : %s (600)\n' "$key_file"
printf '  TXT       : %s\n' "$txt_file"
printf '  .env      : MAIL_DKIM_PRIVATE_KEY_FILE, MAIL_CREATE_KEYS=no, MAIL_DKIM_SELECTOR\n'
printf '\nAprès réinstallation : sudo make mail-setup importera cette clé.\n'
printf 'Le TXT DNS ne change pas.\n'

mail_chown_user "$key_dir"
mail_chown_user "$ENV_FILE"
