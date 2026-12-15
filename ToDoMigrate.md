# Migration et réinstallation complète

> **DESTRUCTIF** : ce document supprime les conteneurs, volumes, bases de
> données, dépôts Forgejo, fichiers Nextcloud, mondes Minecraft et données
> Mailcow
>
> Ordre obligatoire : **exporter la clé DKIM d'abord**, copier les fichiers
> hors du VPS, **puis seulement** supprimer

## 0. Vue d'ensemble

| Étape | Action | Où |
|---|---|---|
| 1 | Exporter la clé DKIM (`make mail-dkim-export`) | Ancien VPS |
| 2 | Copier `.env` + `/opt/docker-server/backups/dkim/altherneum.fr.pem` hors du VPS | Poste local / KeePass |
| 3 | Supprimer les stacks et leurs données | Ancien VPS |
| 4 | Recréer le VPS et préparer la clé SSH | Nouveau VPS |
| 5 | Cloner le dépôt, déposer `.env`, lancer `install.sh` | Nouveau VPS |
| 6 | Re-déposer la clé DKIM au chemin prévu | Nouveau VPS |
| 7 | Relancer les stacks dans l'ordre | Nouveau VPS |
| 8 | Vérifier | Nouveau VPS |

### Emplacement des fichiers

| Fichier | Chemin complet | Où |
|---|---|---|
| Secrets | `/opt/docker-server/.env` | VPS, sur l'hôte (dépôt Git) |
| Clé DKIM privée | `/opt/docker-server/backups/dkim/altherneum.fr.pem` | VPS, sur l'hôte (dossier `backups/` du dépôt, ignoré par Git) |
| Copie DKIM dans Mailcow | hash Redis `DKIM_PRIV_KEYS` du conteneur `redis-mailcow` | Conteneur `redis-mailcow` (donc volume Docker Redis de Mailcow) |

Le `.pem` n'est **ni dans un conteneur ni dans un volume Docker** : c'est un
fichier de l'hôte. `mail-dkim-export` le lit dans Redis et l'écrit sur l'hôte ;
`mail-setup` le relit sur l'hôte et le réimporte dans Redis.

---

## 1. Extraire la clé DKIM de Mailcow

À faire **avant** tout arrêt ou suppression
Mailcow doit tourner : l'export lit la clé privée dans son Redis

```sh
ssh root@<ANCIENNE_IP>
cd /opt/docker-server

# Récupérer les derniers scripts (mail-dkim-export, etc.)
sudo git pull --rebase

# Exporte la clé et met .env à jour
#   MAIL_DKIM_PRIVATE_KEY_FILE=backups/dkim/altherneum.fr.pem
#   (chemin complet sur l'hôte :
#    /opt/docker-server/backups/dkim/altherneum.fr.pem)
#   MAIL_CREATE_KEYS=no
#   MAIL_DKIM_SELECTOR=<sélecteur>
sudo make mail-dkim-export
```

Fichiers produits :

| Fichier | Emplacement | Contenu |
|---|---|---|
| `/opt/docker-server/backups/dkim/altherneum.fr.pem` | VPS, sur l'hôte (dépôt) | Clé privée PEM (chmod 600) |
| `/opt/docker-server/backups/dkim/altherneum.fr.txt` | VPS, sur l'hôte (dépôt) | Enregistrement TXT attendu dans le DNS |
| `/opt/docker-server/.env` | VPS, sur l'hôte (dépôt) | Chemin de la clé, sélecteur, `MAIL_CREATE_KEYS=no` |

Le TXT DNS **ne change pas** : la clé exportée est celle qui correspond déjà à
l'enregistrement publié

### Méthode manuelle (interface Mailcow)

Si le script échoue :

1. ouvrir `https://mail.<domaine>` avec le compte `admin`
2. aller dans **Configuration → Options → DKIM**
3. sélectionner le domaine
4. afficher la **clé privée** et la copier dans le fichier de l'hôte
   `/opt/docker-server/backups/dkim/altherneum.fr.pem`
5. noter le **sélecteur** affiché (souvent `dkim`) pour `MAIL_DKIM_SELECTOR`

La clé doit commencer par `-----BEGIN PRIVATE KEY-----` ou
`-----BEGIN RSA PRIVATE KEY-----`

### Méthode manuelle (Redis Mailcow)

Sans passer par l'interface :

```sh
# Domaine et mot de passe Redis
DOMAIN=$(grep -E '^DOMAIN_NAME=' /opt/docker-server/.env | cut -d= -f2)
TLD=$(grep -E '^TLD=' /opt/docker-server/.env | cut -d= -f2)
DOMAIN="${DOMAIN}${TLD}"

REDISPASS=$(sudo sed -n 's/^REDISPASS=//p' /opt/mailcow-dockerized/mailcow.conf)

# Sélecteur réel du domaine
sudo docker exec redis-mailcow \
  redis-cli -a "$REDISPASS" --no-auth-warning \
  HGET DKIM_SELECTORS "$DOMAIN"

# Clé privée (remplacer dkim par le sélecteur obtenu)
sudo docker exec redis-mailcow \
  redis-cli -a "$REDISPASS" --no-auth-warning \
  HGET DKIM_PRIV_KEYS "dkim.$DOMAIN" \
  | sudo tee /root/"$DOMAIN".pem >/dev/null

sudo chmod 600 /root/"$DOMAIN".pem
```

### Vérifier la clé exportée

```sh
# La clé est un PEM valide (fichier de l'hôte, pas de conteneur)
sudo openssl pkey -in /opt/docker-server/backups/dkim/altherneum.fr.pem \
  -pubout >/dev/null && echo OK

# L'empreinte publique doit correspondre au TXT DNS actuel
sudo openssl pkey -in /opt/docker-server/backups/dkim/altherneum.fr.pem \
  -pubout | sed -e '1d' -e '$d' | tr -d '\n'
dig +short TXT <sélecteur>._domainkey.<domaine>
```

### Copier hors du VPS

```sh
# Depuis le poste local
scp root@<ANCIENNE_IP>:/opt/docker-server/.env ./docker-server.env
scp root@<ANCIENNE_IP>:/opt/docker-server/backups/dkim/altherneum.fr.pem \
  ./altherneum.fr.pem
```

Déposer les deux fichiers dans KeePass (ou tout stockage sûr) : sans le `.pem`,
DKIM casse et les mails partent en spam

---

## 2. Sauvegarder le `.env` (après l'export)

Le `.env` doit être copié **après** `make mail-dkim-export`, car c'est l'export
qui écrit `MAIL_DKIM_PRIVATE_KEY_FILE`, `MAIL_DKIM_SELECTOR` et
`MAIL_CREATE_KEYS=no`

Si la copie KeePass est antérieure à l'export, la compléter avant de continuer :

```dotenv
MAIL_CREATE_KEYS=no
MAIL_DKIM_SELECTOR=dkim
# Relatif au dépôt. Fichier complet sur l'hôte :
# /opt/docker-server/backups/dkim/altherneum.fr.pem
MAIL_DKIM_PRIVATE_KEY_FILE=backups/dkim/altherneum.fr.pem
```

Optionnel, pour conserver les données applicatives (pas seulement DKIM) :

```sh
sudo make backup   # dumps et volumes dans backups/
```

Puis copier `backups/` hors du VPS si une restauration est prévue

---

## 3. Supprimer toutes les stacks et leurs données

### Cas A — Le serveur est supprimé et recréé de zéro

Rien à nettoyer sur le VPS : la suppression du serveur emporte tout
Passer directement à l'étape 4, **après** avoir copié `.env` et le `.pem`

### Cas B — Nettoyage sur place (même VPS)

Mailcow est une stack séparée : `make down-clean` **ne la supprime pas**

```sh
cd /opt/docker-server

# 1. Mailcow : conteneurs + volumes + dossier cloné
sudo make mail-down
MAILCOW_DIR=$(sed -n 's/^MAILCOW_DIR=//p' .env | tail -n1)
MAILCOW_DIR=${MAILCOW_DIR:-/opt/mailcow-dockerized}
cd "$MAILCOW_DIR"
sudo docker compose -f docker-compose.yml -f docker-compose.override.yml \
  down -v --remove-orphans
cd /
sudo rm -rf "$MAILCOW_DIR"

# 2. Toutes les stacks du dépôt : conteneurs + volumes
cd /opt/docker-server
sudo CONFIRM=yes make down-clean

# 3. Code source monté du site PHP (recloné au prochain up-service)
sudo rm -rf stacks/web/php-site/src

# 4. Réseaux externes (adapter le préfixe : ici altherneum_*)
sudo docker network rm altherneum_proxy altherneum_db_admin \
  altherneum_minecraft_internal 2>/dev/null || true

# 5. Restes : images, build cache, volumes et réseaux orphelins
sudo docker system prune -a --volumes -f
```

Vérifier qu'il ne reste rien :

```sh
docker ps -a
docker volume ls
docker network ls
```

Le dossier `/opt/docker-server` peut ensuite être supprimé si le dépôt est
recloné :

```sh
cd /
sudo rm -rf /opt/docker-server
```

---

## 4. Nouveau VPS : préparer l'accès

L'empreinte SSH de l'hôte a changé :

```sh
# Depuis le poste local
ssh-keygen -R <NOUVELLE_IP>

# Copier seulement la clé PUBLIQUE (la privée reste sur le poste)
scp ~/.ssh/id_rsa.pub root@<NOUVELLE_IP>:/tmp/id_rsa.pub
```

> Ne pas fermer le terminal d'installation avant d'avoir testé la connexion
> par clé sur le nouveau port SSH

---

## 5. Cloner le dépôt et installer

```sh
ssh root@<NOUVELLE_IP>

sudo apt update && sudo apt install -y git
sudo git clone https://github.com/Altherneum/docker-server.git /opt/docker-server
cd /opt/docker-server
```

Déposer le `.env` venu de KeePass **avant** `install.sh` :

```sh
sudo cp /root/docker-server.env /opt/docker-server/.env
sudo chmod 600 .env
```

Vérifier les valeurs critiques :

```sh
grep -E '^(DOMAIN_NAME|TLD|MAIL_ENABLED|MAIL_CREATE_KEYS|MAIL_DKIM_SELECTOR|MAIL_DKIM_PRIVATE_KEY_FILE)=' .env
```

Puis installer l'hôte (idempotent, ne démarre aucun conteneur) :

```sh
sudo ./install.sh --pubkey-file /tmp/id_rsa.pub

# install.sh tourne en root : rendre le dépôt à l'utilisateur admin
sudo chown -R admin:admin /opt/docker-server
```

`install.sh` installe Docker, exécute `make init` (secrets manquants,
htpasswd, réseaux) et sécurise l'hôte (compte `admin`, SSH, UFW, mises à jour)

Contrôles :

```sh
sudo make check-env
sudo make ensure-networks
```

DNS **avant** Traefik : `A`/`AAAA` vers la nouvelle IP, `PTR`, et le
`CNAME *` existant. Sans cela, Let's Encrypt (HTTP-01) échoue

---

## 6. Re-déposer la clé DKIM Mailcow

La clé doit être au chemin exact indiqué par `MAIL_DKIM_PRIVATE_KEY_FILE`.
Fichier complet sur l'hôte (pas dans un conteneur, pas dans un volume Docker) :

```text
/opt/docker-server/backups/dkim/altherneum.fr.pem
```

Le `.env` peut contenir le chemin relatif `backups/dkim/altherneum.fr.pem`.

```sh
cd /opt/docker-server

# MAIL_DKIM_PRIVATE_KEY_FILE=backups/dkim/altherneum.fr.pem
sudo mkdir -p /opt/docker-server/backups/dkim
sudo cp /root/altherneum.fr.pem /opt/docker-server/backups/dkim/altherneum.fr.pem
sudo chmod 600 /opt/docker-server/backups/dkim/altherneum.fr.pem
sudo chown -R admin:admin /opt/docker-server/backups/dkim

# Vérifier que le chemin correspond bien
grep '^MAIL_DKIM_PRIVATE_KEY_FILE=' .env
ls -l /opt/docker-server/backups/dkim/altherneum.fr.pem
```

Points importants :

- `MAIL_CREATE_KEYS=no` : la clé fournie est importée, pas régénérée
- `MAIL_DKIM_SELECTOR` doit être le sélecteur de l'ancien serveur (sinon le
  TXT DNS ne correspond plus)
- ne jamais laisser Mailcow générer une nouvelle clé « en silence » :
  le TXT DNS resterait l'ancien et DKIM échouerait
- l'import réel se fait au démarrage de Mailcow (`make mail-setup`)

---

## 7. Relancer les stacks dans l'ordre

Toujours depuis `/opt/docker-server`, avec `sudo`

### 7.1 Traefik d'abord

Sans lui, aucun domaine ne répond et `mail-cert-sync` n'a pas de certificat

```sh
sudo make up-service SERVICE=traefik
```

### 7.2 Mailcow

Importe la clé DKIM, crée les boîtes, vérifie réseau et ports

```sh
sudo make up-service SERVICE=mailcow
```

### 7.3 Forgejo et code-server

```sh
sudo make up-service SERVICE=forgejo
sudo make up-service SERVICE=code-server
```

`forgejo` crée l'admin, le runner Actions et importe les dépôts GitHub

### 7.4 Serveurs Minecraft

`mc-plugins` est un conteneur one-shot : il télécharge les plugins puis
s'arrête (code 0 attendu)

```sh
sudo make up-service SERVICE=mc-plugins

sudo make up-service SERVICE=mc-survie
sudo make up-service SERVICE=mc-skyblock
sudo make up-service SERVICE=mc-hub
sudo make up-service SERVICE=velocity
```

Autres serveurs possibles : `mc-creatif`, `mc-anarchie`, `mc-rpg`,
`mc-opprison`, `mc-test`

### 7.5 Bot Discord

```sh
sudo make up-service SERVICE=bot
```

### 7.6 Site PHP, KeeWeb, Dockhand, Meme

```sh
sudo make up-service SERVICE=php-site
sudo make up-service SERVICE=keeweb
sudo make up-service SERVICE=dockhand
sudo make up-service SERVICE=meme
```

`php-site` clone automatiquement `stacks/web/php-site/src`

### 7.7 Uptime Kuma et fail2ban

```sh
sudo make up-service SERVICE=uptime-kuma
sudo make up-service SERVICE=fail2ban
```

`uptime-kuma` active Trust Proxy, crée l'admin et synchronise les moniteurs
`fail2ban` lit les logs de Traefik (démarrer Traefik avant)

### 7.8 Azuriom et Nextcloud

```sh
sudo make up-service SERVICE=azuriom
sudo make up-service SERVICE=nextcloud
```

`nextcloud` démarre aussi `nextcloud-cron` et `nextcloud-redis` via Compose
`azuriom` démarre aussi `db-azuriom` via Compose

### Récapitulatif des commandes

```sh
cd /opt/docker-server

sudo make up-service SERVICE=traefik

sudo make up-service SERVICE=mailcow
sudo make up-service SERVICE=forgejo
sudo make up-service SERVICE=code-server

sudo make up-service SERVICE=mc-plugins
sudo make up-service SERVICE=mc-survie
sudo make up-service SERVICE=mc-skyblock
sudo make up-service SERVICE=mc-hub
sudo make up-service SERVICE=velocity

sudo make up-service SERVICE=bot
sudo make up-service SERVICE=php-site
sudo make up-service SERVICE=keeweb
sudo make up-service SERVICE=dockhand
sudo make up-service SERVICE=meme
sudo make up-service SERVICE=uptime-kuma
sudo make up-service SERVICE=fail2ban
sudo make up-service SERVICE=azuriom
sudo make up-service SERVICE=nextcloud
```

> `make up-service` construit l'image du service si nécessaire et démarre ses
> dépendances Compose (`db-*`, `nextcloud-*`, `uptime-kuma-docker-proxy`)

---

## 8. Vérifications finales

```sh
# Conteneurs
sudo make ps

# Clé DKIM identique au DNS
sudo make mail-dkim
sudo make mail-check
dig +short TXT <sélecteur>._domainkey.<domaine>

# HTTPS
curl -I https://traefik.<domaine>
curl -I https://mail.<domaine>
curl -I https://git.<domaine>

# Minecraft
sudo make logs-service SERVICE=velocity
sudo make logs-service SERVICE=mc-hub

# Logs rapides
for c in traefik mailcow azuriom keeweb meme forgejo nextcloud uptime-kuma; do
  docker ps --filter "name=$c" --format '{{.Names}} : {{.Status}}'
done
```

Attendu :

- tous les conteneurs voulus en `Up`
- `mc-plugins` en `Exited (0)` est normal
- le TXT affiché par `make mail-dkim` est **identique** à celui du DNS
- les certificats Traefik sont émis (plus de certificat auto-signé)

---

## 9. Pièges à éviter

| Piège | Conséquence | Solution |
|---|---|---|
| Supprimer avant d'exporter la DKIM | Clé perdue, mails en spam | `make mail-dkim-export` **avant** toute suppression |
| `.env` KeePass antérieur à l'export | `MAIL_DKIM_PRIVATE_KEY_FILE` absent | Compléter les 3 variables DKIM |
| `.pem` absent du chemin indiqué | `mail-setup` échoue | Déposer le fichier au chemin exact |
| `MAIL_CREATE_KEYS=yes` | Nouvelle clé, TXT DNS invalide | Garder `no` |
| Mauvais `MAIL_DKIM_SELECTOR` | TXT DNS introuvable | Reprendre le sélecteur de l'export |
| DNS non propagé avant Traefik | ACME HTTP-01 échoue | Mettre à jour `A`/`AAAA` et `PTR` d'abord |
| Mailcow oublié au wipe | Conteneurs/volumes restants | `mail-down` + `compose down -v` + `rm -rf` |
| `mc-plugins` redémarré | Ancienne `PLUGIN_VERSION` | `make up-service SERVICE=mc-plugins` |
| Ancien réseau proxy | Conflit de sous-réseau | `make ensure-networks` (ou `make init`) |
