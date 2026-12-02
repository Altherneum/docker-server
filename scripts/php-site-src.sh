#!/bin/sh
# Clone ou met à jour le dépôt du site PHP dans stacks/web/php-site/src,
# puis génère son .env.
# Idempotent : un clone existant est mis à jour (git pull --rebase) et un
# .env existant est conservé.
set -eu

cd "$(dirname "$0")/.."
ENV_FILE=${ENV_FILE:-.env}
SRC="stacks/web/php-site/src"

if [ ! -f "$ENV_FILE" ]; then
    echo "Erreur : $ENV_FILE introuvable. Lancer make init." >&2
    exit 1
fi

get_env() {
    sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1
}

REPO_URL=$(get_env PHP_SITE_REPO_URL)
REPO_URL=${REPO_URL:-https://github.com/Altherneum/website.git}
REPO_REF=$(get_env PHP_SITE_REPO_REF)
REPO_REF=${REPO_REF:-main}

# Met à jour un clone existant. Un dépôt modifié localement, une coupure
# réseau ou un conflit n'empêchent pas le démarrage : un avertissement est
# affiché et le code déjà présent reste utilisé.
#
# Le dépôt peut appartenir à un autre utilisateur (clone fait en root, ou
# fichiers passés à apache par le conteneur) : `-c safe.directory` évite
# l'erreur « detected dubious ownership » sans toucher à la configuration
# Git globale ni aux permissions du dossier.
# Le dépôt est écrit par deux chemins : le conteneur (`/api/deploy`, en
# utilisateur apache) et ce script (lancé en root via sudo). Git crée des
# objets qui appartiennent à l'auteur du dernier fetch : un pull en root rend
# `.git/objects` inscriptible pour root seulement, puis /api/deploy échoue avec
# « insufficient permission for adding an object to repository database ».
#
# Pour n'avoir qu'un seul auteur, les commandes Git passent par le conteneur
# en tant qu'apache dès qu'il tourne. Le clone initial reste sur l'hôte ; le
# conteneur en reprend la propriété à son démarrage (voir entrypoint.sh).
SRC_ABS=$(cd "$SRC" 2>/dev/null && pwd) || SRC_ABS=

container_running() {
    command -v docker >/dev/null 2>&1 || return 1
    if [ "$(docker inspect -f '{{.State.Running}}' php-site 2>/dev/null || printf false)" != "true" ]; then
        return 1
    fi
    docker exec php-site true >/dev/null 2>&1
}

# Répare un dépôt laissé à root par un ancien pull, sans attendre un
# redémarrage du conteneur. `find` s'arrête au premier fichier concerné.
container_fix_ownership() {
    container_running || return 0
    WRONG_OWNER=$(docker exec php-site sh -c \
        'find /var/www/html -xdev -not -user apache -print -quit 2>/dev/null' || true)
    if [ -n "$WRONG_OWNER" ]; then
        echo "→ permissions : fichiers du dépôt remis à apache"
        docker exec php-site chown -R apache:apache /var/www/html || true
    fi
}

if container_running; then
    container_fix_ownership
    git_src() {
        docker exec -u apache -e HOME=/tmp -w /var/www/html php-site \
            git -c safe.directory=/var/www/html "$@"
    }
else
    git_src() {
        git -c safe.directory="$SRC_ABS" -C "$SRC" "$@"
    }
fi

update_src() {
    # Aligne le remote sur PHP_SITE_REPO_URL : après un transfert de dépôt, un
    # clone existant garde l'ancienne adresse et ne tire plus les bons commits.
    CURRENT_ORIGIN=$(git_src remote get-url origin 2>/dev/null || true)
    if [ -z "$CURRENT_ORIGIN" ]; then
        git_src remote add origin "$REPO_URL" \
            || echo "! impossible d'ajouter le remote origin (voir ci-dessus)" >&2
        echo "→ remote origin ajouté : $REPO_URL"
    elif [ "$CURRENT_ORIGIN" != "$REPO_URL" ]; then
        git_src remote set-url origin "$REPO_URL" \
            || echo "! impossible de mettre à jour le remote origin (voir ci-dessus)" >&2
        echo "→ remote origin mis à jour : $CURRENT_ORIGIN → $REPO_URL"
    fi

    if [ -n "$(git_src status --porcelain --untracked-files=no 2>/dev/null)" ]; then
        echo "! modifications locales dans $SRC : mise à jour ignorée" >&2
        echo "  committez ou annulez-les, puis relancez make php-site-src" >&2
        return 0
    fi

    echo "→ mise à jour de $SRC ($REPO_REF)"
    if git_src pull --rebase --quiet; then
        echo "  ✓ $(git_src log -1 --format='%h %s')"
    else
        # Un conflit de rebase laisserait le dépôt dans un état bloquant.
        git_src rebase --abort >/dev/null 2>&1 || true
        echo "! git pull --rebase a échoué : le code existant est conservé" >&2
        echo "  vérifiez l'accès réseau à $REPO_URL, puis relancez make php-site-src" >&2
    fi
}

if [ -d "$SRC/.git" ]; then
    echo "→ site PHP déjà cloné : $SRC"
    update_src
else
    if [ -d "$SRC" ] && [ -n "$(find "$SRC" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
        echo "Erreur : $SRC existe mais n'est pas un dépôt Git." >&2
        echo "  Déplacez ou supprimez ce dossier, puis relancez make php-site-src." >&2
        echo "  Pour le supprimer avec le conteneur : sudo CONFIRM=yes make clean-service SERVICE=php-site" >&2
        exit 1
    fi

    command -v git >/dev/null 2>&1 || {
        echo "Erreur : git est requis pour cloner $REPO_URL." >&2
        exit 1
    }

    echo "→ clonage de $REPO_URL ($REPO_REF) dans $SRC"
    mkdir -p "$(dirname "$SRC")"
    if [ -n "$REPO_REF" ]; then
        git clone --depth 1 --branch "$REPO_REF" "$REPO_URL" "$SRC"
    else
        git clone --depth 1 "$REPO_URL" "$SRC"
    fi
fi

# Un clone neuf appartient à root : le conteneur doit en reprendre la
# propriété avant que /api/deploy ne tente d'écrire dedans.
container_fix_ownership

if [ ! -f "$SRC/public/index.php" ]; then
    echo "Erreur : $SRC/public/index.php absent ; le dépôt cloné n'est pas le site attendu." >&2
    exit 1
fi

chmod -R a+rX "$SRC" 2>/dev/null \
    || echo "! chmod ignoré : $SRC appartient à un autre utilisateur" >&2

# Le site charge ses variables depuis src/.env (hors racine web).
# Le fichier est régénéré uniquement s'il est absent, ou si l'on force :
#   make php-site-env
if [ -f "$SRC/.env" ] && [ "${PHP_SITE_ENV_OVERWRITE:-false}" != "true" ]; then
    echo "→ $SRC/.env existe déjà (conservé ; make php-site-env pour le régénérer)"
    exit 0
fi

DOMAIN_NAME=$(get_env DOMAIN_NAME) || DOMAIN_NAME="localhost"
TLD=$(get_env TLD) || TLD=""
DOMAIN="${DOMAIN_NAME}${TLD}"

# `docker compose` développe les références ${DOMAIN_NAME} / ${DOMAIN} du .env,
# mais `get_env` les lit littéralement. On les développe ici aussi.
expand_env_value() {
    value=$1
    value=$(printf '%s' "$value" | sed \
        -e "s|\${DOMAIN_NAME}|${DOMAIN_NAME}|g" \
        -e "s|\${TLD}|${TLD}|g" \
        -e "s|\${DOMAIN}|${DOMAIN}|g")
    printf '%s' "$value"
}

PHP_DB_NAME=$(get_env PHP_DB_NAME)
PHP_DB_USER=$(get_env PHP_DB_USER)
PHP_DB_PASSWORD=$(get_env PHP_DB_PASSWORD)
WEBSITE_ADMIN_USERNAME=$(get_env WEBSITE_ADMIN_USERNAME)
WEBSITE_ADMIN_USERNAME=$(expand_env_value "$WEBSITE_ADMIN_USERNAME")
WEBSITE_ADMIN_USERNAME=${WEBSITE_ADMIN_USERNAME:-$DOMAIN_NAME}
WEBSITE_ADMIN_PASSWORD=$(get_env WEBSITE_ADMIN_PASSWORD)
WEBSITE_ADMIN_DISCORD_USER_ID=$(get_env WEBSITE_ADMIN_DISCORD_USER_ID)
WEBSITE_DISCORD_CLIENT_ID=$(get_env WEBSITE_DISCORD_CLIENT_ID)
WEBSITE_DISCORD_CLIENT_SECRET=$(get_env WEBSITE_DISCORD_CLIENT_SECRET)
WEBSITE_DISCORD_WEBHOOK_VISIT=$(get_env WEBSITE_DISCORD_WEBHOOK_VISIT)
WEBSITE_DISCORD_WEBHOOK_MEDIA=$(get_env WEBSITE_DISCORD_WEBHOOK_MEDIA)

for pair in \
    "DOMAIN=$DOMAIN" \
    "PHP_DB_NAME=$PHP_DB_NAME" \
    "PHP_DB_USER=$PHP_DB_USER" \
    "PHP_DB_PASSWORD=$PHP_DB_PASSWORD" \
    "WEBSITE_ADMIN_USERNAME=$WEBSITE_ADMIN_USERNAME" \
    "WEBSITE_ADMIN_PASSWORD=$WEBSITE_ADMIN_PASSWORD"
do
    key=${pair%%=*}
    value=${pair#*=}
    if [ -z "$value" ] || [ "$value" = "CHANGE_ME" ]; then
        echo "Erreur : $key manquant ou encore égal à CHANGE_ME dans $ENV_FILE." >&2
        echo "  Lancer make init pour générer les secrets." >&2
        exit 1
    fi
done

REDIRECT_URI=$(get_env WEBSITE_DISCORD_REDIRECT_URI)
REDIRECT_URI=$(expand_env_value "$REDIRECT_URI")
REDIRECT_URI=${REDIRECT_URI:-https://doc.${DOMAIN}/discord/callback}

# Le site (dépôt website) lit des noms sans préfixe WEBSITE_ : on traduit ici.
{
    printf 'FORCE_DB_INIT=true'
    printf '\n'
    printf 'DB_IP="db-php"\n'
    printf 'DB_USER="%s"\n' "$PHP_DB_USER"
    printf 'DB_PASS="%s"\n' "$PHP_DB_PASSWORD"
    printf 'DB_NAME="%s"\n' "$PHP_DB_NAME"
    printf 'ADMIN_USERNAME="%s"\n' "$WEBSITE_ADMIN_USERNAME"
    printf 'ADMIN_PASSWORD="%s"\n' "$WEBSITE_ADMIN_PASSWORD"
    printf 'ADMIN_EMAIL="%s@%s"\n' "$WEBSITE_ADMIN_USERNAME" "$DOMAIN"
    printf 'ADMIN_DISCORD_USER_ID="%s"\n' "$WEBSITE_ADMIN_DISCORD_USER_ID"
    printf 'WEB_DOMAIN="%s"\n' "$DOMAIN"
    printf '\n'
    printf '# OAuth Discord\n'
    printf 'DISCORD_CLIENT_ID="%s"\n' "$WEBSITE_DISCORD_CLIENT_ID"
    printf 'DISCORD_CLIENT_SECRET="%s"\n' "$WEBSITE_DISCORD_CLIENT_SECRET"
    printf 'DISCORD_REDIRECT_URI="%s"\n' "$REDIRECT_URI"
    printf '\n'
    printf '# Webhook Discord des visites (vide = désactivé)\n'
    printf 'DISCORD_WEBHOOK_VISIT="%s"\n' "$WEBSITE_DISCORD_WEBHOOK_VISIT"
    printf '# Webhook Discord des anomalies media (doublons, codes 400) (vide = désactivé)\n'
    printf 'DISCORD_WEBHOOK_MEDIA="%s"\n' "$WEBSITE_DISCORD_WEBHOOK_MEDIA"
} > "$SRC/.env"

echo "→ .env généré pour php-site : $SRC/.env"
