# Site PHP

**Rôle :** site web PHP (dépôt `website`) avec une base MariaDB dédiée.

**Conteneurs :** `php-site`, `db-php`  
**Adresse :** `https://doc.<DOMAIN_NAME><TLD>`  
**Exemple :** `https://doc.supername.fr`

## Mot de passe

| Variable `.env` | Utilisation |
|---|---|
| `WEBSITE_ADMIN_USERNAME` | Identifiant admin du site (par défaut `DOMAIN_NAME`) |
| `WEBSITE_ADMIN_PASSWORD` | Mot de passe admin du site, généré par `make init` |
| `PHP_DB_USER` / `PHP_DB_PASSWORD` | Compte de la base utilisé par le site |
| `PHP_DB_ROOT_PASSWORD` | Compte root MariaDB |

Le site n'utilise pas d'authentification HTTP Basic : il a son propre écran de
connexion. Le compte admin est créé au premier démarrage.

## Variables `.env` utiles

| Variable | Rôle |
|---|---|
| `PHP_DB_NAME` | Nom de la base (par défaut `php_site`) |
| `PHP_DB_USER` | Utilisateur de la base |
| `PHP_DB_PASSWORD` | Mot de passe de l'utilisateur |
| `PHP_DB_ROOT_PASSWORD` | Mot de passe root MariaDB |
| `PHP_SITE_REPO_URL` | Dépôt Git du site |
| `PHP_SITE_REPO_REF` | Branche ou tag à cloner |
| `WEBSITE_ADMIN_USERNAME` | Identifiant admin |
| `WEBSITE_ADMIN_PASSWORD` | Mot de passe admin |
| `WEBSITE_ADMIN_DISCORD_USER_ID` | Identifiant Discord du compte admin (optionnel) |
| `WEBSITE_DISCORD_CLIENT_ID` | OAuth Discord (optionnel) |
| `WEBSITE_DISCORD_CLIENT_SECRET` | OAuth Discord (optionnel) |
| `WEBSITE_DISCORD_REDIRECT_URI` | URL de retour OAuth (optionnel, vide = `https://doc.<DOMAIN>/discord/callback`) |
| `WEBSITE_DISCORD_WEBHOOK_VISIT` | Webhook Discord des visites du site (optionnel, vide = désactivé) |
| `WEBSITE_AUTO_INIT` | Initialise la base au premier démarrage |
| `WEBSITE_GIT_DEPLOY` | Autorise `/api/deploy` à faire `git pull` |

`make php-site-env` traduit ces variables vers les noms lus par le site dans
`src/.env` : `WEBSITE_DISCORD_CLIENT_ID` → `DISCORD_CLIENT_ID`,
`WEBSITE_DISCORD_CLIENT_SECRET` → `DISCORD_CLIENT_SECRET`,
`WEBSITE_DISCORD_REDIRECT_URI` → `DISCORD_REDIRECT_URI`,
`WEBSITE_ADMIN_DISCORD_USER_ID` → `ADMIN_DISCORD_USER_ID`,
`WEBSITE_DISCORD_WEBHOOK_VISIT` → `DISCORD_WEBHOOK_VISIT`.
Le site ne lit pas les variables préfixées `WEBSITE_`.

`WEBSITE_DISCORD_WEBHOOK_VISIT` est transmise au conteneur par
`compose.yaml` sous le nom `DISCORD_WEBHOOK_VISIT`. Après une modification,
recréer le conteneur (un simple `restart` ne réapplique pas les variables
d'environnement) :

```sh
sudo make php-site-env
sudo make up-service SERVICE=php-site
```

## Démarrer / arrêter

```sh
sudo make up-service SERVICE=php-site
sudo make ps-service SERVICE=php-site
sudo make logs-service SERVICE=php-site
sudo make stop SERVICE=php-site
```

La commande démarre aussi `db-php` automatiquement. Pour arrêter la base :

```sh
sudo make stop SERVICE=db-php
```

## Code source

Le site est cloné dans `stacks/web/php-site/src` et mis à jour par la même
commande :

```sh
sudo make php-site-src      # clone si absent, sinon git pull --rebase
sudo make php-site-env      # régénère src/.env depuis .env
```

Le dossier `src` est un dépôt Git monté dans le conteneur. `make backup` ne
l'archive pas : sauvegardez-le séparément ou poussez vos modifications dans Git.

Quand le conteneur tourne, `make php-site-src` exécute Git dans le conteneur en
tant qu'apache : les objets Git restent donc inscriptibles par `/api/deploy`.
Un `git pull` lancé en root dans `src` casse cette propriété ; pour réparer :

```sh
sudo make restart-service SERVICE=php-site   # l'entrypoint remet le dépôt à apache
```

Pour mettre à jour le site, utilisez `/api/deploy` ou :

```sh
cd /opt/docker-server
sudo make php-site-src
```

Le code est monté dans le conteneur (`./src:/var/www/html`) et lu à chaque
requête : aucun rebuild ni redémarrage n'est nécessaire.

Le pull est aussi lancé par `make up` et `make up-service SERVICE=php-site`. Il
est ignoré, avec un avertissement, si le clone contient des modifications
locales : committez ou annulez-les avant de relancer. En cas d'échec réseau, le
code déjà présent reste utilisé et le démarrage n'est pas bloqué.

Le script tolère un dépôt appartenant à un autre utilisateur (clone `root`,
fichiers `apache`) grâce à `git -c safe.directory` : l'erreur
`detected dubious ownership` ne bloque pas `make up`. Voir
[dépannage](../06-depannage.md#detected-dubious-ownership-dépôt-du-site-php).

## Nettoyer

```sh
sudo CONFIRM=yes make clean-service SERVICE=php-site
sudo CONFIRM=yes make clean-service SERVICE=db-php
```

`clean-service php-site` supprime le conteneur **et** le dossier
`stacks/web/php-site/src`, même s'il est monté depuis l'hôte et non déclaré
comme volume Docker. Le code, les uploads et `src/.env` sont donc perdus :

```sh
sudo CONFIRM=yes make clean-service SERVICE=php-site
sudo CONFIRM=yes make down-clean-service SERVICE=php-site
```

C'est la commande à utiliser après un changement de `PHP_SITE_REPO_URL` ou un
transfert de dépôt : le dossier est supprimé, puis `make up-service
SERVICE=php-site` (ou `make php-site-src`) le reclone depuis la nouvelle
adresse. Si seul le dépôt a changé d'URL, `make php-site-src` aligne aussi le
remote `origin` sur `PHP_SITE_REPO_URL` sans rien supprimer.

La suppression de `db-php` efface la base. Le site la recrée au démarrage
suivant si `WEBSITE_AUTO_INIT=true`.

## Sauvegarde

- Base : incluse dans `make backup` (dump `db-php`).
- Fichiers du site : dossier `stacks/web/php-site/src`, à sauvegarder
  séparément.
- Uploads et logs : dans `src`, donc également à sauvegarder séparément.

## Dépannage

- **Erreur de base** : vérifiez `PHP_DB_*` et que `db-php` est `healthy`.
- **Page blanche** : consultez `sudo make logs-service SERVICE=php-site`.
- **Le clone échoue** : vérifiez `PHP_SITE_REPO_URL`, l'accès réseau et Git.
- **Le site ne s'initialise pas** : vérifiez `WEBSITE_AUTO_INIT` et les logs.
