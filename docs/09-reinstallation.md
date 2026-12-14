# Réinstallation complète

> **DESTRUCTIF.** Les deux méthodes suppriment les conteneurs, volumes, bases
> de données, fichiers Nextcloud, dépôts Forgejo, mondes Minecraft et données
> Mailcow. Sauvegardez ce que vous voulez conserver avant.

## Réinitialisation du VPS (recommandé)

C'est la méthode la plus simple : réinstaller l'OS, restaurer `.env` et la
clé DKIM, lancer `install.sh`, puis démarrer les stacks voulues avec
`make up-service`. Aucun `down-clean`, aucune suppression de réseau.

### Avant le reset (ancien serveur)

```sh
cd /opt/docker-server

# Exporte la clé DKIM dans /opt/docker-server/backups/dkim/altherneum.fr.pem
# et met .env à jour : MAIL_DKIM_PRIVATE_KEY_FILE, MAIL_CREATE_KEYS=no,
# MAIL_DKIM_SELECTOR.
sudo make mail-dkim-export
```

> **Où est le fichier ?** Sur le VPS, sur l'hôte — pas dans un conteneur ni
> dans un volume Docker : `/opt/docker-server/backups/dkim/altherneum.fr.pem`
> (`backups/` est un dossier du dépôt, ignoré par Git). Mailcow en garde une
> copie dans le Redis du conteneur `redis-mailcow` ; `make mail-dkim-export`
> lit cette copie et l'écrit sur l'hôte, puis `make mail-setup` la réimporte.

Copier hors du VPS :

- `.env` : `/opt/docker-server/.env` (après l'export, pour qu'il contienne le
  chemin de la clé DKIM) ;
- la clé privée DKIM :
  `/opt/docker-server/backups/dkim/altherneum.fr.pem` ;
- la clé SSH **publique** utilisée par `install.sh` (la privée reste sur ton
  poste).

> Le TXT DNS DKIM ne change pas : la clé exportée est celle qui y correspond
> déjà.

### Après le reset

```sh
# 1. Cloner le dépôt
sudo git clone https://github.com/Altherneum/docker-server.git /opt/docker-server
cd /opt/docker-server

# 2. Restaurer .env AVANT install.sh (secrets et htpasswd conservés)
sudo cp /root/docker-server.env /opt/docker-server/.env
sudo chmod 600 .env

# 3. Restaurer la clé DKIM au chemin indiqué dans .env
# Chemin complet sur l'hôte : /opt/docker-server/backups/dkim/altherneum.fr.pem
# (le .env peut contenir le chemin relatif backups/dkim/altherneum.fr.pem)
sudo mkdir -p /opt/docker-server/backups/dkim
sudo cp /root/altherneum.fr.pem /opt/docker-server/backups/dkim/altherneum.fr.pem
sudo chmod 600 /opt/docker-server/backups/dkim/altherneum.fr.pem
grep '^MAIL_DKIM_PRIVATE_KEY_FILE=' .env

# 4. Clé SSH publique, puis installation de l'hôte
sudo ./install.sh --pubkey-file /tmp/id_ed25519.pub

# 5. Démarrer les stacks voulues (liste complète ci-dessous)
sudo make up-service SERVICE=traefik
sudo make up-service SERVICE=...
```

Notes :

- `install.sh` exécute `make init` : il est idempotent, ne remplace jamais les
  valeurs non vides de `.env` et régénère les htpasswd à partir de tes secrets.
- Il ne démarre pas les conteneurs : c'est `make up-service` qui le fait.
- Le réseau proxy est créé en IPv6 par `make init` / `make ensure-networks`.
- La clé SSH privée reste sur ton poste ; seul le `.pub` est copié.
- Si l'IP du VPS change, mettre à jour les enregistrements `A`/`AAAA`, le
  `PTR` et, si besoin, `MAILCOW_HOSTNAME` dans `.env`.

## Sans réinitialisation du VPS

### 1. Sauvegardes et clé DKIM

```sh
cd /opt/docker-server

# Clé DKIM actuelle -> /opt/docker-server/backups/dkim/altherneum.fr.pem
# (fichier de l'hôte ; Mailcow la garde aussi dans le Redis de redis-mailcow)
# Met aussi à jour .env (fichier de clé, MAIL_CREATE_KEYS=no, sélecteur).
sudo make mail-dkim-export

sudo cp .env /root/docker-server.env.bak
sudo cp -a backups /root/docker-server-backups.bak
```

> `make mail-dkim-export` nécessite Mailcow démarré : faites-le **avant**
> l'arrêt.

Si vous voulez conserver les données applicatives (pas seulement la clé
DKIM), lancez aussi `sudo make backup` : les dumps et volumes seront dans
`backups/`, réutilisables avec `make restore` après la réinstallation.

### 2. Supprimer Mailcow

```sh
MAILCOW_DIR=$(sed -n 's/^MAILCOW_DIR=//p' /opt/docker-server/.env | tail -n1)
MAILCOW_DIR=${MAILCOW_DIR:-/opt/mailcow-dockerized}

sudo make mail-down
cd "$MAILCOW_DIR"
sudo docker compose -f docker-compose.yml -f docker-compose.override.yml down -v --remove-orphans
cd /
sudo rm -rf "$MAILCOW_DIR"
```

### 3. Supprimer les services du dépôt

```sh
cd /opt/docker-server
sudo CONFIRM=yes make down-clean

# Code du site PHP (recloné au prochain up-service)
sudo rm -rf stacks/web/php-site/src

# Réseaux externes (à adapter à vos noms : altherneum_*)
sudo docker network rm altherneum_proxy altherneum_db_admin altherneum_minecraft_internal
```

Vérifier qu'il ne reste aucun conteneur attaché :

```sh
docker ps -a
docker network ls
```

### 4. Reconstruire les images

```sh
cd /opt/docker-server
sudo make check-env
sudo make ensure-auth
sudo make ensure-networks
sudo make build
```

## Réinstaller service par service

```sh
sudo make up-service SERVICE=traefik

sudo make up-service SERVICE=db-php
sudo make up-service SERVICE=db-azuriom
sudo make up-service SERVICE=db-nextcloud
sudo make up-service SERVICE=db-forgejo

sudo make up-service SERVICE=php-site
sudo make up-service SERVICE=azuriom
sudo make up-service SERVICE=keeweb
sudo make up-service SERVICE=meme
sudo make up-service SERVICE=phpmyadmin
sudo make up-service SERVICE=nextcloud
sudo make up-service SERVICE=forgejo

sudo make up-service SERVICE=code-server
sudo make up-service SERVICE=dockhand
sudo make up-service SERVICE=uptime-kuma

sudo make up-service SERVICE=fail2ban
sudo make up-service SERVICE=bot

sudo make up-service SERVICE=mc-plugins
sudo make up-service SERVICE=velocity
for s in mc-hub mc-survie mc-creatif mc-anarchie mc-rpg mc-skyblock mc-opprison mc-test; do
    sudo make up-service SERVICE=$s
done

sudo make up-service SERVICE=mailcow
```

Notes :

- `make up-service` construit le service si nécessaire et démarre ses
  dépendances Compose (`db-*`, `nextcloud-cron`, `nextcloud-redis`,
  `mc-plugins`, `uptime-kuma-docker-proxy`).
- `php-site` clone `stacks/web/php-site/src` automatiquement.
- `forgejo` crée l'admin, vérifie le runner et importe les dépôts GitHub.
- `nextcloud` démarre aussi `nextcloud-cron`.
- `uptime-kuma` active Trust Proxy, crée l'admin et synchronise les moniteurs.
- `dockhand` configure l'environnement Docker local et les notifications.
- `mc-plugins` est un conteneur one-shot : il s'arrête après le téléchargement,
  c'est normal.
- `mailcow` lance `mail-setup` (installation, override, démarrage, DKIM,
  boîtes, vérification).

## Mailcow et clé DKIM

`make mail-dkim-export` a écrit dans `.env` :

```dotenv
# Chemin relatif au dépôt ; fichier complet sur l'hôte :
# /opt/docker-server/backups/dkim/altherneum.fr.pem
MAIL_DKIM_PRIVATE_KEY_FILE=backups/dkim/altherneum.fr.pem
MAIL_CREATE_KEYS=no
MAIL_DKIM_SELECTOR=<sélecteur>
```

Le fichier vit sur l'hôte du VPS, dans le dossier `backups/` du dépôt
(`/opt/docker-server/backups/dkim/altherneum.fr.pem`) : ni dans un conteneur,
ni dans un volume Docker. Mailcow en reçoit une copie dans le Redis de
`redis-mailcow` au moment de l'import.

Donc `make up-service SERVICE=mailcow` (ou `make mail-setup`) importe la clé
existante au lieu d'en générer une nouvelle. Le TXT DNS reste valable.

Vérifier après l'installation :

```sh
sudo make mail-dkim
sudo make mail-check
dig +short TXT <sélecteur>._domainkey.<domaine>
```

Le TXT affiché par `mail-dkim` doit être identique à celui du DNS.

### IPv6 Mailcow

Sur une installation neuve, `mail-install.sh` active IPv6 automatiquement si
l'hôte possède une IPv6 globale (`IPV6_BOOL=true`). Le réseau Mailcow est
créé en IPv6 et les clients SMTP/IMAP IPv6 ne passent plus par
`docker-proxy`. Vérifier :

```sh
docker network inspect mailcowdockerized_mailcow-network \
    --format 'EnableIPv6={{.EnableIPv6}}'
```

## Vérifications finales

```sh
sudo make ps

# Réseau proxy IPv6
docker network inspect altherneum_proxy --format '{{.EnableIPv6}}'

# IP réelle dans Traefik et dans les applications
docker exec traefik tail -n 1 /var/log/traefik/access.log
docker logs azuriom --tail 3
docker logs keeweb --tail 3
docker logs meme --tail 3
docker logs phpmyadmin --tail 3
docker logs nextcloud --tail 3
docker logs forgejo --tail 3

# Uptime Kuma (idempotent)
sudo make uptime-kuma-trust-proxy
```

Attendu : `true` pour IPv6, et les vraies adresses clientes dans les logs.
