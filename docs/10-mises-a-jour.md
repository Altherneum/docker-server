# Mises à jour par stack

Tutoriel rapide pour mettre à jour chaque stack du dépôt. Les commandes se
lancent depuis la racine du dépôt :

```sh
cd /opt/docker-server
```

## Règles de base

Mettre à jour le dépôt Git ne met à jour ni les images ni les conteneurs :

```sh
sudo git pull --rebase
```

`.env` n'est jamais écrasé par `git pull`. Pour repérer les nouvelles variables
d'exemple :

```sh
comm -23 <(grep -o '^[A-Z0-9_]*=' .env.example | sort -u) \
         <(grep -o '^[A-Z0-9_]*=' .env | sort -u)
```

Sauvegardez avant une mise à jour qui applique des migrations
(Forgejo, Nextcloud, Azuriom, MariaDB, PostgreSQL) :

```sh
sudo make backup
```

### Commandes utiles

| Commande | Effet |
|---|---|
| `sudo make up` | Démarre toute l'infrastructure, **sans reconstruire** les images |
| `sudo make down` / `sudo make stop SERVICE=nom` | Arrête sans supprimer |
| `sudo make up-service SERVICE=nom` | Reconstruit l'image si besoin, recrée le conteneur et applique `.env` |
| `sudo make rebuild-service SERVICE=nom` | Reconstruit sans cache avec `--pull`, puis recrée le conteneur |
| `sudo make restart-service SERVICE=nom` | Redémarre le conteneur existant (ni image, ni `.env`) |
| `sudo make base` | Reconstruit les images de base (`php-apache`, `mariadb`, `postgres`, `paper`) |
| `sudo make php-base` / `mariadb-base` / `postgres-base` / `paper-base` | Reconstruit une seule image de base |
| `sudo make build` | Reconstruit les images de base et toutes les stacks (échoue si un registre externe est indisponible) |
| `sudo make ensure-traefik` | Reconstruit et recrée Traefik |
| `sudo make traefik-reload` | Redémarre Traefik sans rebuild |

Pour une image officielle tirée d'un registre, après avoir changé sa version :

```sh
sudo docker compose --env-file .env pull SERVICE
sudo make up-service SERVICE=nom
```

> `make up` et `make down`/`up` ne suffisent jamais pour une mise à jour
> d'image : un conteneur déjà créé garde son ancienne image tant qu'il n'est pas
> recréé.

### Vue d'ensemble

| Stack | Services | Version / source | Commande principale |
|---|---|---|---|
| `proxy` | `traefik` | `traefik:3.7.16` dans `stacks/proxy/Dockerfile` et `compose.yaml` | modifier les tags puis `sudo make up-service SERVICE=traefik` |
| `web/php-site` | `php-site`, `db-php` | code monté dans `src`, image `php-apache`, MariaDB 11.8 | `sudo make php-site-src` ; `sudo make php-base` puis `up-service` |
| `web/azuriom` | `azuriom`, `db-azuriom` | `AZURIOM_VERSION` dans `.env`, `php-apache`, MariaDB 11.8 | `sudo make backup` puis `sudo make up-service SERVICE=azuriom` |
| `web/keeweb` | `keeweb` | `1.18.7` dans `stacks/web/keeweb/compose.yaml` et `Dockerfile` | modifier la version puis `sudo make up-service SERVICE=keeweb` |
| `web/nextcloud` | `nextcloud`, `nextcloud-cron`, `nextcloud-redis`, `db-nextcloud` | `NEXTCLOUD_VERSION`, `NEXTCLOUD_REDIS_VERSION` dans `.env`, MariaDB 11.8 | `sudo make backup` puis `sudo make up-service SERVICE=nextcloud` |
| `web/phpmyadmin` | `phpmyadmin` | `phpmyadmin:5.2.3` dans `stacks/web/phpmyadmin/compose.yaml` et `Dockerfile` | modifier les tags puis `sudo make rebuild-service SERVICE=phpmyadmin` |
| `web/meme` | `meme` | contenu dans `stacks/web/meme/public/`, `httpd` dans `Dockerfile` | `sudo make up-service SERVICE=meme` |
| `forgejo` | `forgejo`, `forgejo-runner`, `db-forgejo` | `FORGEJO_VERSION`, `FORGEJO_RUNNER_VERSION` dans `.env`, PostgreSQL 18 | `sudo make backup` puis `sudo make up-service SERVICE=forgejo` |
| `code-server` | `code-server` | `FROM codercom/code-server` non épinglé, `CODE_SERVER_VERSION` pour le tag local | `sudo make rebuild-service SERVICE=code-server` |
| `dockhand` | `dockhand` | `DOCKHAND_VERSION` dans `.env` | changer la version, `pull`, puis `sudo make up-service SERVICE=dockhand` |
| `uptime-kuma` | `uptime-kuma`, `uptime-kuma-docker-proxy` | `UPTIME_KUMA_VERSION`, `UPTIME_KUMA_DOCKER_PROXY_VERSION` dans `.env` | `sudo make backup` puis `sudo make up-service SERVICE=uptime-kuma` |
| `minecraft` | `mc-plugins`, `velocity`, `mc-*` | versions plugins et Paper dans `.env` / `Dockerfile`, Velocity dans `Dockerfile` | `sudo make up-service SERVICE=mc-plugins`, puis recréer/redémarrer les serveurs |
| `discord` | `bot` | `BOT_URL` dans `.env`, image Java dans `Dockerfile` | `sudo make rebuild-service SERVICE=bot` |
| `fail2ban` | `fail2ban` | `alpine:3.24` et paquets dans `stacks/fail2ban/Dockerfile` | `sudo make rebuild-service SERVICE=fail2ban` |
| `mail` | Mailcow (stack externe) | script officiel `update.sh` dans `$MAILCOW_DIR` | `sudo ./update.sh` puis `sudo make mail-check` |
| Images de base | `php-apache`, `mariadb`, `postgres`, `paper` | `images/*/Dockerfile` et `stacks/minecraft/paper/Dockerfile` | `sudo make base` puis recréer les services concernés |

## proxy (Traefik)

**Version :** `traefik:3.7.16`, en dur dans deux fichiers à garder alignés :

- `stacks/proxy/Dockerfile` (`FROM traefik:3.7.16`)
- `stacks/proxy/compose.yaml` (`image: traefik:3.7.16`)

**Mettre à jour Traefik :**

```sh
sudo make backup
# modifier les deux tags vers la même nouvelle version
sudo make up-service SERVICE=traefik
sudo make ps-service SERVICE=traefik
```

Si Docker réutilise une couche en cache :

```sh
sudo make rebuild-service SERVICE=traefik
```

**Autres changements :**

```sh
# modification des templates, de l'entrypoint ou du Dockerfile
sudo make ensure-traefik

# modification d'un mot de passe / .htpasswd uniquement
sudo make init
sudo make traefik-reload
```

À savoir :

- Arrêter Traefik rend tous les sites HTTPS inaccessibles : évitez de le faire
  en pleine utilisation
- Le volume `traefik-acme` contient les certificats, `traefik-logs` est partagé
  avec fail2ban
- Si Traefik et Velocity changent ensemble (PROXY protocol), recréez-les
  ensemble : `sudo docker compose --env-file .env up -d --build traefik velocity`
- Retour arrière : remettre l'ancien tag dans les deux fichiers et relancer
  `sudo make up-service SERVICE=traefik`

## web/php-site

Cette stack a trois mises à jour distinctes.

### Code du site

Le code est monté depuis `stacks/web/php-site/src` :

```sh
sudo make php-site-src
```

Aucun rebuild ni redémarrage n'est nécessaire : `/api/deploy` fait le même
`git pull`. Après une modification de `.env` concernant le site :

```sh
sudo make php-site-env
sudo make up-service SERVICE=php-site
```

`up-service SERVICE=php-site` relance aussi `php-site-src`.

### Image PHP/Apache et mise à jour de PHP

`php-site` est construit depuis `php-apache:latest` :

```sh
sudo make backup
sudo make php-base
sudo make up-service SERVICE=php-site
```

Si le conteneur utilise encore l'ancienne image :

```sh
sudo make rebuild-service SERVICE=php-site
```

Vérification :

```sh
docker exec php-site php -v
```

Voir aussi [Images de base](#images-de-base) pour la procédure PHP commune à
`php-site` et `azuriom`.

### Base de données `db-php`

MariaDB 11.8 est construite par `images/mariadb` :

```sh
sudo make backup
sudo make mariadb-base
sudo make rebuild-service SERVICE=db-php
```

> Ne jamais passer MariaDB d'une version majeure à l'autre sans migration et
> sauvegarde : voir [Bases de données](services/databases.md).

## web/azuriom

### Application Azuriom, plugin Shop et thème Prism

Versions dans `.env` :

```dotenv
AZURIOM_VERSION=1.2.13
AZURIOM_SHOP_VERSION=1.2.26
AZURIOM_PRISM_VERSION=1.1.0
```

Procédure :

```sh
sudo make backup
# modifier les versions dans .env
sudo make up-service SERVICE=azuriom
```

L'entrypoint applique les migrations (`php artisan migrate --force`). Pour
réappliquer les données de démonstration après une mise à jour (non
destructif pour les comptes) :

```sh
sudo CONFIRM=yes make azuriom-seed
```

Si le build réutilise l'ancien cache ou si les extensions ne sont pas
resynchronisées :

```sh
sudo make rebuild-service SERVICE=azuriom
```

### Image PHP/Apache

```sh
sudo make backup
sudo make php-base
sudo make up-service SERVICE=azuriom
```

Vérification :

```sh
docker exec azuriom php -v
```

### Base de données `db-azuriom`

```sh
sudo make backup
sudo make mariadb-base
sudo make rebuild-service SERVICE=db-azuriom
```

Sauvegarde obligatoire avant une mise à jour majeure de MariaDB.

## web/keeweb

**Version :** `1.18.7` en dur dans :

- `stacks/web/keeweb/compose.yaml` (`KEEWEB_VERSION` et `image: keeweb:1.18.7`)
- `stacks/web/keeweb/Dockerfile` (`ARG KEEWEB_VERSION=1.18.7`)

**Mettre à jour KeeWeb :**

```sh
sudo make backup
# modifier la version dans compose.yaml (et le défaut du Dockerfile)
sudo make up-service SERVICE=keeweb
```

Si besoin :

```sh
sudo make rebuild-service SERVICE=keeweb
```

**Mettre à jour Apache :** modifier `FROM httpd:...` dans
`stacks/web/keeweb/Dockerfile`, puis :

```sh
sudo make rebuild-service SERVICE=keeweb
```

**Configuration :** après un changement de domaine dans `.env` ou de template
`config.json`, recréer le conteneur :

```sh
sudo make up-service SERVICE=keeweb
```

Le volume `keeweb-webdav` contient les fichiers `.kdbx` : sauvegardez-le avant
toute manipulation.

## web/nextcloud

### Nextcloud et PHP

Versions dans `.env` :

```dotenv
NEXTCLOUD_VERSION=35
NEXTCLOUD_REDIS_VERSION=8-alpine
```

Nextcloud ne peut monter que d'**une version majeure à la fois** (par exemple
34 → 35, jamais 33 → 35). Le PHP est embarqué dans l'image officielle
Nextcloud : mettre à jour Nextcloud met aussi à jour PHP.

```sh
# sauvegarde cohérente : arrêter Nextcloud et son cron avant l'archive
sudo make stop SERVICE=nextcloud
sudo make stop SERVICE=nextcloud-cron
sudo make backup
# modifier NEXTCLOUD_VERSION dans .env (une seule majeure)
sudo make up-service SERVICE=nextcloud
sudo make ps-service SERVICE=nextcloud
```

`up-service SERVICE=nextcloud` recrée aussi `nextcloud-cron` avec la même
version. Vérifier :

```sh
docker exec nextcloud php -v
docker exec -u www-data nextcloud php occ status
```

Ne jamais revenir à une version majeure inférieure : Nextcloud refuse de
démarrer après migration des données.

### Redis

```sh
# modifier NEXTCLOUD_REDIS_VERSION dans .env
sudo docker compose --env-file .env pull nextcloud-redis
sudo make up-service SERVICE=nextcloud-redis
```

Redis ne contient que cache et sessions : une reconnexion des utilisateurs peut
être nécessaire, mais aucune sauvegarde n'est indispensable.

### Base de données `db-nextcloud`

```sh
sudo make stop SERVICE=nextcloud
sudo make stop SERVICE=nextcloud-cron
sudo make backup
sudo make mariadb-base
sudo make rebuild-service SERVICE=db-nextcloud
sudo make up-service SERVICE=nextcloud
```

### Réglages `.env`

Après un changement de `NEXTCLOUD_PHP_*`, `NEXTCLOUD_MAIL_*` ou autre variable
de la stack :

```sh
sudo make up-service SERVICE=nextcloud
```

## web/phpmyadmin

**Version :** `phpmyadmin:5.2.3`, en dur dans :

- `stacks/web/phpmyadmin/compose.yaml` (`image: phpmyadmin:5.2.3`)
- `stacks/web/phpmyadmin/Dockerfile` (`FROM phpmyadmin:5.2.3`)

Le PHP est embarqué dans l'image officielle phpMyAdmin.

**Mettre à jour phpMyAdmin :**

```sh
# modifier le tag dans compose.yaml et dans le Dockerfile
sudo make up-service SERVICE=phpmyadmin
```

Pour forcer le téléchargement de la nouvelle image de base :

```sh
sudo make rebuild-service SERVICE=phpmyadmin
```

Vérification :

```sh
docker exec phpmyadmin php -v
sudo make logs-service SERVICE=phpmyadmin
```

Aucun volume ni aucune donnée propre : une mise à jour ne touche pas les bases.
Un simple changement de `.env` (`PMA_*`) se fait avec
`sudo make up-service SERVICE=phpmyadmin`.

## web/meme

**Contenu :** `stacks/web/meme/public/index.html`.

```sh
# après modification du contenu
sudo make up-service SERVICE=meme
```

**Image Apache :** `FROM httpd:2.4.69-alpine3.24` dans
`stacks/web/meme/Dockerfile`. Après modification du tag :

```sh
sudo make rebuild-service SERVICE=meme
```

Aucune variable de version dans `.env`, aucun volume : rien à sauvegarder.

## forgejo

### Forgejo

Version dans `.env` :

```dotenv
FORGEJO_VERSION=16.0.6
FORGEJO_REGISTRY=data.forgejo.org
```

Procédure :

```sh
sudo make backup
# modifier FORGEJO_VERSION dans .env
sudo make up-service SERVICE=forgejo
```

L'image applique ses migrations au démarrage. La commande vérifie aussi le
compte admin, le runner Actions et le miroir GitHub. En cas d'erreur TLS de
registre, garder `FORGEJO_REGISTRY=data.forgejo.org` (voir
[Codeberg et make build](06-depannage.md#codeberg-et-make-build)).

### Runner Forgejo Actions

Version dans `.env` :

```dotenv
FORGEJO_RUNNER_VERSION=13.2.1
```

```sh
sudo make up-service SERVICE=forgejo-runner
# ou, pour reconstruire Forgejo et le runner ensemble :
sudo make up-service SERVICE=forgejo
```

Vérification :

```sh
sudo make forgejo-runner
sudo make logs-service SERVICE=forgejo-runner
```

### Base de données `db-forgejo`

PostgreSQL 18 est construit par `images/postgres` :

```sh
sudo make stop SERVICE=forgejo
sudo make backup
sudo make postgres-base
sudo make rebuild-service SERVICE=db-forgejo
sudo make up-service SERVICE=forgejo
```

> Une version majeure de PostgreSQL ne se met pas à jour en changeant l'image :
> sauvegardez puis suivez la documentation officielle de migration.

## code-server

**Image de base :** `stacks/code-server/Dockerfile` utilise
`FROM codercom/code-server` sans tag : ce n'est pas `CODE_SERVER_VERSION` qui
choisit la version amont. `CODE_SERVER_VERSION` dans `.env` ne sert qu'à taguer
l'image locale (`code-server:${CODE_SERVER_VERSION}`).

**Mettre à jour code-server (image amont) :**

```sh
sudo make backup
# optionnel : changer CODE_SERVER_VERSION dans .env pour tracer la version locale
sudo make rebuild-service SERVICE=code-server
```

`rebuild-service` utilise `--pull --no-cache` et récupère donc la dernière image
officielle `codercom/code-server`.

Vérification :

```sh
docker exec code-server code-server --version
```

**Extensions :** modifier `stacks/code-server/extensions.txt`, puis :

```sh
sudo make up-service SERVICE=code-server
```

Un volume `code-server-data` existant est complété par l'entrypoint au
démarrage ; un volume neuf reçoit toutes les extensions à sa création.

**Variables `.env` (mot de passe, thème, profil Git, clone GitHub) :**

```sh
sudo make up-service SERVICE=code-server
```

`restart-service` ne réapplique pas les variables d'environnement : utilisez
`up-service` après une modification dans `.env`.

Les volumes `code-server-workspace` (projets) et `code-server-data` (réglages,
extensions) sont sauvegardés par `make backup`.

## dockhand

**Version :** `DOCKHAND_VERSION` dans `.env` (les tags ont le préfixe `v`, par
exemple `v1.0.57`).

```sh
sudo make stop SERVICE=dockhand
sudo make backup
# modifier DOCKHAND_VERSION dans .env
sudo docker compose --env-file .env pull dockhand
sudo make up-service SERVICE=dockhand
```

Vérification :

```sh
sudo make ps-service SERVICE=dockhand
sudo make logs-service SERVICE=dockhand
```

À savoir :

- `up-service SERVICE=dockhand` relance aussi la configuration locale et les
  notifications (`dockhand-local-env.sh`, `dockhand-notifications.sh`)
- Ne jamais changer `DOCKHAND_ENCRYPTION_KEY` après le premier démarrage : les
  identifiants stockés deviendraient illisibles
- Pour une sauvegarde SQLite parfaitement cohérente, arrêter Dockhand avant
  `make backup` (voir ci-dessus)

## uptime-kuma

**Versions dans `.env` :**

```dotenv
UPTIME_KUMA_VERSION=2.5.10
UPTIME_KUMA_DOCKER_PROXY_VERSION=v0.5.0
```

```sh
sudo make stop SERVICE=uptime-kuma
sudo make backup
# modifier UPTIME_KUMA_VERSION (et éventuellement le proxy) dans .env
sudo docker compose --env-file .env pull uptime-kuma uptime-kuma-docker-proxy
sudo make up-service SERVICE=uptime-kuma
```

Si la version du proxy Docker change aussi, le recréer explicitement :

```sh
sudo make up-service SERVICE=uptime-kuma-docker-proxy
sudo make up-service SERVICE=uptime-kuma
```

Vérification :

```sh
sudo make ps-service SERVICE=uptime-kuma
sudo make logs-service SERVICE=uptime-kuma
```

`up-service SERVICE=uptime-kuma` relance les scripts idempotents de création du
compte admin, Trust Proxy et synchronisation des moniteurs Docker. Le proxy
Docker n'a pas de volume et ne stocke rien.

## minecraft

### Plugins et plugin maison

Versions dans `.env` :

```dotenv
PLUGIN_VERSION=85
VIAVERSION_VERSION=5.12.3
VIABACKWARDS_VERSION=5.12.3
WORLDEDIT_VERSION=7.4.6
WORLDEDIT_OPAQUE=...
GEYSER_VERSION=2.12.1
FLOODGATE_VERSION=2.2.5
```

```sh
sudo make backup
# modifier les versions dans .env
sudo make up-service SERVICE=mc-plugins
```

`mc-plugins` est un conteneur d'initialisation : il télécharge les JAR puis
s'arrête, c'est normal. **Ne jamais utiliser `restart-service SERVICE=mc-plugins`**
(il garde l'ancienne valeur de `PLUGIN_VERSION`).

Ensuite, redémarrer les serveurs Paper pour qu'ils recopient les nouveaux JAR
depuis le volume partagé :

```sh
for s in mc-hub mc-survie mc-creatif mc-anarchie mc-rpg mc-skyblock mc-opprison mc-test; do
    sudo make restart-service SERVICE="$s"
done
```

Pour les plugins Velocity (Geyser/Floodgate) : redémarrer aussi `velocity` :

```sh
sudo make restart-service SERVICE=velocity
```

Si un `.env` de serveur change (mémoire, CPU, tokens Discord, limite), utiliser
`up-service` à la place de `restart-service` pour recréer le conteneur avec les
nouvelles variables.

### Paper

La version Paper est fixée dans `stacks/minecraft/paper/Dockerfile` :

```dockerfile
ARG PAPER_VERSION=1.21.11
ARG PAPER_BUILD=132
```

Elle est aussi passée aux conteneurs par `.env` (`PAPER_VERSION`,
`PAPER_BUILD`) et le tag `paper:1.21.11` apparaît dans les cibles `paper-base`
et `ensure-base` du `Makefile` : garder ces valeurs cohérentes lors d'un
changement de version.

```sh
sudo make backup
# modifier PAPER_VERSION / PAPER_BUILD dans le Dockerfile, .env et le Makefile
sudo make paper-base
for s in mc-hub mc-survie mc-creatif mc-anarchie mc-rpg mc-skyblock mc-opprison mc-test; do
    sudo make up-service SERVICE="$s"
done
```

**Changement de carte (`stacks/minecraft/paper/maps`) :**

```sh
sudo make backup
sudo make paper-base
sudo make up-service SERVICE=mc-hub
```

> Attention : quand le checksum d'une carte change, l'entrypoint remplace le
> monde correspondant dans le volume du serveur. Sauvegardez les mondes avant.

**Image Java de Paper :** modifier `FROM eclipse-temurin:...` dans
`stacks/minecraft/paper/Dockerfile`, puis :

```sh
sudo make paper-base
sudo make up-service SERVICE=mc-hub
```

Les mondes restent dans les volumes `mc-*-data`.

### Velocity

La version de Velocity est fixée dans
`stacks/minecraft/velocity/Dockerfile` :

```dockerfile
ARG VELOCITY_VERSION=4.3.0
ARG VELOCITY_BUILD=44
```

Ce n'est pas une variable `.env`.

```sh
# modifier VELOCITY_VERSION / VELOCITY_BUILD dans le Dockerfile
sudo make up-service SERVICE=velocity
```

Pour l'image Java de Velocity, modifier son `FROM eclipse-temurin:...` puis
faire la même commande. Le volume `mc-velocity-data` est conservé.

### Resource pack

Après un changement de `AZURIOM_RESOURCE_PACK_URL` dans `.env` ou du contenu
du pack, recréer/redémarrer les serveurs Paper pour qu'ils retéléchargent le
fichier et recalculent son SHA-1 :

```sh
sudo make up-service SERVICE=mc-hub
```

(ou `restart-service` si seule l'URL a changé et que le conteneur la relit au
démarrage ; `up-service` reste la méthode sûre pour appliquer `.env`).

## discord (bot)

**Source du bot :** `BOT_URL` dans `.env`.

```sh
sudo make backup
# modifier BOT_URL dans .env (ou publier un nouveau contenu derrière la même URL)
sudo make rebuild-service SERVICE=bot
```

Le rebuild sans cache est nécessaire car Docker ne détecte pas un nouveau
contenu derrière une URL inchangée.

**Mise à jour de Java :** modifier `FROM eclipse-temurin:21-jre-alpine` dans
`stacks/discord/Dockerfile`, puis :

```sh
sudo make rebuild-service SERVICE=bot
```

**Variables `.env` (`DISCORD_BOT_TOKEN`, `DISCORD_BOT_NAME`) :**

```sh
sudo make up-service SERVICE=bot
```

Vérification :

```sh
sudo make logs-service SERVICE=bot
```

## fail2ban

**Version :** pas de variable de version. `stacks/fail2ban/Dockerfile` utilise
`FROM alpine:3.24` et installe `fail2ban` et ses dépendances avec `apk` (donc
les derniers paquets disponibles du dépôt Alpine 3.24).

**Mettre à jour fail2ban et Alpine :**

```sh
sudo make rebuild-service SERVICE=fail2ban
```

`rebuild-service` reconstruit avec `--pull --no-cache` : les paquets sont
réinstallés à jour. Pour changer de version d'Alpine, modifier aussi le `FROM`.

**Modification des filtres, jails ou actions (`stacks/fail2ban/`) :**

```sh
sudo make up-service SERVICE=fail2ban
```

Vérification :

```sh
docker exec fail2ban fail2ban-client status
sudo make logs-service SERVICE=fail2ban
```

Le volume `fail2ban-data` est conservé. Les variables `.env` (mail, SSH,
seuils) s'appliquent avec `sudo make up-service SERVICE=fail2ban`.

## mail (Mailcow)

Mailcow est une stack **séparée** avec son propre script de mise à jour. Elle
n'est pas gérée par `make up-service SERVICE=mailcow` pour les mises à jour
(cette cible installe/configure la stack) et `make backup` ne sauvegarde pas
Mailcow.

```sh
cd /opt/docker-server
MAILCOW_DIR=$(sed -n 's/^MAILCOW_DIR=//p' .env | tail -n1)
cd "${MAILCOW_DIR:-/opt/mailcow-dockerized}"
sudo ./update.sh
cd /opt/docker-server
sudo make mail-check
```

`update.sh` sauvegarde Mailcow avant de tirer les nouvelles images. Après la
mise à jour, vérifier aussi le timer de certificat :

```sh
systemctl list-timers mail-cert-sync.timer
sudo make mail-cert-sync
```

En cas de souci de routage Traefik après une mise à jour, réappliquer
l'intégration (non destructif) :

```sh
sudo make mail-integrate
sudo make mail-check
```

Les clés DKIM restent dans Redis et le volume Mailcow ; le domaine et les
boîtes ne sont pas modifiés par `update.sh`. Voir
[Mailcow](services/mailcow.md) pour la sauvegarde et la restauration.

## Images de base

Les images de base sont construites localement et utilisées par plusieurs
services. Reconstruire une image de base ne met **pas** à jour les conteneurs
déjà créés : il faut recréer chaque service qui l'utilise.

```sh
sudo make backup
sudo make base
```

Ou cible par cible :

| Image de base | Commande de rebuild | Services à recréer ensuite |
|---|---|---|
| `php-apache:latest` | `sudo make php-base` | `php-site`, `azuriom` |
| `mariadb:11.8` | `sudo make mariadb-base` | `db-php`, `db-azuriom`, `db-nextcloud` |
| `postgres:18` | `sudo make postgres-base` | `db-forgejo` |
| `paper:1.21.11` | `sudo make paper-base` | `mc-hub`, `mc-survie`, `mc-creatif`, `mc-anarchie`, `mc-rpg`, `mc-skyblock`, `mc-opprison`, `mc-test` |

### PHP (`php-apache`)

`images/php-apache/Dockerfile` utilise `FROM alpine:3.24` et des paquets
virtuels `php`, `php-apache2`, `php-*` : ils suivent la version PHP par défaut
du dépôt Alpine de cette release (`php-base` construit avec `--pull --no-cache`).

```sh
sudo make php-base
sudo make up-service SERVICE=php-site
sudo make up-service SERVICE=azuriom
```

Vérification :

```sh
docker exec php-site php -v
docker exec azuriom php -v
```

> `nextcloud` et `phpmyadmin` embarquent leur propre PHP dans leurs images
> officielles : leur mise à jour se fait via leur version d'image (voir leurs
> sections), pas via `php-base`. Pour changer de version majeure de PHP sur
> `php-site`/`azuriom`, il peut être nécessaire de changer le `FROM alpine:...`
> d'`images/php-apache/Dockerfile` vers une release Alpine qui fournit cette
> version.

### MariaDB

```sh
sudo make backup
sudo make mariadb-base
sudo make rebuild-service SERVICE=db-php
sudo make rebuild-service SERVICE=db-azuriom
sudo make rebuild-service SERVICE=db-nextcloud
```

Une version majeure (`mariadb:11.8` → suivante) demande une migration des
données : ne pas la faire sans sauvegarde et sans suivre la documentation
MariaDB.

### PostgreSQL

```sh
sudo make backup
sudo make postgres-base
sudo make rebuild-service SERVICE=db-forgejo
```

Une version majeure de PostgreSQL demande une procédure de migration dédiée
(`pg_upgrade` ou dump/restore) : ne pas changer le tag à la légère.

### Image Paper

Voir [Paper](#paper) dans la section Minecraft. Les cartes de départ et
l'entrypoint sont embarqués dans l'image `paper` : après
`sudo make paper-base`, recréer chaque serveur Paper avec `up-service`.

## Vérifier et revenir en arrière

Après une mise à jour :

```sh
sudo make ps
sudo make logs-service SERVICE=nom
```

Quelques vérifications utiles :

```sh
docker exec php-site php -v
docker exec azuriom php -v
docker exec nextcloud php -v
docker exec phpmyadmin php -v
docker exec traefik traefik version
docker exec forgejo forgejo --version
docker exec code-server code-server --version
```

En cas de régression :

1. remettre l'ancienne version dans `.env`, `compose.yaml` ou le `Dockerfile`
   (ou `git checkout -- <fichier>` si c'est un changement du dépôt) ;
2. relancer `sudo make up-service SERVICE=nom` ou
   `sudo make rebuild-service SERVICE=nom` ;
3. si une migration de données a eu lieu (Nextcloud, Forgejo, MariaDB,
   PostgreSQL), restaurer la sauvegarde correspondante avec
   `sudo make restore BACKUP=backups/AAAA-MM-JJ_HHMMSS` après avoir arrêté les
   services concernés.
