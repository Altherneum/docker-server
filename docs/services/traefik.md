# Traefik - proxy et HTTPS

**Rôle :** reçoit tout le trafic web, redirige HTTP vers HTTPS, crée les
certificats Let's Encrypt et envoie chaque adresse vers le bon service.

**Conteneur :** `traefik`  
**Adresse :** `https://traefik.<DOMAIN_NAME><TLD>`  
**Exemple :** `https://traefik.supername.fr`

## Mot de passe

Le tableau de bord est protégé par une authentification HTTP Basic :

| Variable `.env` | Rôle |
|---|---|
| `TRAEFIK_DASHBOARD_USER` | Nom d'utilisateur (par défaut `admin`) |
| `TRAEFIK_DASHBOARD_PASSWORD` | Mot de passe généré par `make init` |

Le fichier `stacks/proxy/auth/dashboard.htpasswd` est généré automatiquement à
partir de ces deux variables. Pour changer le mot de passe : modifiez `.env`,
lancez `sudo make init`, puis redémarrez Traefik.

## Variables `.env` utiles

| Variable | Rôle | Exemple |
|---|---|---|
| `DOMAIN_NAME` | Nom de domaine sans extension | `monprojet` |
| `TLD` | Extension avec le point | `.com` |
| `ACME_EMAIL` | E-mail Let's Encrypt | `admin@monprojet.com` |
| `TRAEFIK_DASHBOARD_HOST` | Adresse du dashboard | `traefik.monprojet.com` |
| `TRAEFIK_DASHBOARD_USER` | Utilisateur du dashboard | `admin` |
| `TRAEFIK_DASHBOARD_PASSWORD` | Mot de passe du dashboard | *(généré)* |
| `TRAEFIK_LOG_LEVEL` | Niveau de logs | `INFO` |
| `TRAEFIK_ACME_CA_SERVER` | Serveur ACME | Let's Encrypt production |
| `PROXY_NETWORK` | Réseau Docker partagé | `monprojet_proxy` |
| `MINECRAFT_PORT` | Port Minecraft Java | `25565` |

## Démarrer / arrêter

```sh
sudo make up-service SERVICE=traefik
sudo make ps-service SERVICE=traefik
sudo make logs-service SERVICE=traefik
sudo make stop SERVICE=traefik
```

> Si Traefik est arrêté, **tous les sites HTTPS deviennent inaccessibles**.

## Nettoyer

```sh
sudo CONFIRM=yes make clean-service SERVICE=traefik
```

Cela supprime le conteneur et le volume `traefik-acme` (les
certificats). Le volume `traefik-logs` est partagé avec fail2ban : il
est conservé. Les certificats seront redemandés au prochain démarrage.
Let's Encrypt limite le nombre de demandes : évitez de nettoyer Traefik sans
raison.

## Ports

| Port | Usage |
|---|---|
| `80/tcp` | HTTP, redirection et validation ACME |
| `443/tcp` | HTTPS |
| `25565/tcp` | Minecraft Java (transmis à Velocity) |

## IP réelle des clients

Traefik transmet l'adresse du client aux applications HTTP
(`X-Forwarded-For`). Pour que cette adresse soit la bonne, deux conditions :

1. **Le réseau proxy doit avoir IPv6.** Sans IPv6, Docker publie l'IPv6 via
   `docker-proxy`, qui ouvre une nouvelle connexion depuis le réseau Docker :
   Traefik voit alors `172.18.0.1` au lieu de l'adresse du client, et toutes
   les applications journalisent une IP locale. `make ensure-networks` crée le
   réseau avec IPv6 (`fd00:1:1::/64`).
2. **L'application doit faire confiance à `X-Forwarded-For`.** C'est déjà le
   cas pour le site PHP, Azuriom (Apache `mod_remoteip`), Nextcloud
   (`TRUSTED_PROXIES`), Forgejo, Dockhand, KeeWeb, Meme et phpMyAdmin.
   Sans cette confiance, l'application journalise `172.18.0.5` (l'IP de
   Traefik), **même pour un client IPv4** : Traefik voit bien la bonne
   adresse, mais l'application l'ignore. Uptime Kuma active Trust Proxy
   automatiquement (`make up`).

Pour Minecraft, le TCP n'a pas d'en-tête HTTP : Traefik et Velocity utilisent
le PROXY protocol v2 (voir [Minecraft](minecraft.md#ip-réelle-des-joueurs)).

`fd00:1:1::/64` est une ULA (`Unique Local Address`, RFC 4193) : l'équivalent
IPv6 d'une plage privée IPv4. Elle n'est jamais routée sur Internet et sert
uniquement au réseau Docker interne.

## Redirections gérées

| Adresse | Destination |
|---|---|
| `<domaine>` et `www.<domaine>` | Discord |
| `githubio`, `githubpage`, `olddoc` | `https://altherneum.github.io` |
| `discord` | Invitation Discord |
| `vocal` | Invitation Discord vocal |
| `github` | GitHub Altherneum |
| `search` | Brave Search |
| `ask`, `ai`, `ia` | Brave Ask |
| `mc`, `play` | `https://minecraft.<domaine>` |

## Dépannage

- **404** : le nom de domaine ne correspond à aucun routeur. Vérifiez `.env`
  et le DNS.
- **502** : le service cible est arrêté ou écoute sur un autre port.
- **Certificat** : vérifiez que le port `80` est ouvert et que le DNS pointe
  vers le serveur.
- **Dashboard inaccessible** : vérifiez `TRAEFIK_DASHBOARD_HOST` et les
  identifiants.

## Logs

### Logs internes

```sh
sudo make logs-service SERVICE=traefik
```

### Logs d'accès (requêtes HTTP)

Les requêtes HTTP (sites, redirections HTTP vers HTTPS) sont écrites en JSON
dans `/var/log/traefik/access.log`, dans le volume `traefik-logs` partagé avec
fail2ban. Comme Traefik écrit l'access log dans un fichier, il n'apparaît pas
dans `sudo make logs-service SERVICE=traefik`

```sh
# Dernières requêtes et nombre de lignes
sudo docker exec fail2ban sh -c 'wc -l /var/log/traefik/access.log; tail -n 20 /var/log/traefik/access.log'

# Suivre les requêtes en direct
sudo docker exec -it fail2ban tail -f /var/log/traefik/access.log

# Alternative sans passer par fail2ban
sudo docker run --rm -v traefik-logs:/logs:ro alpine tail -n 50 /logs/access.log
```

Chaque ligne contient l'adresse cliente (`ClientHost`), l'hôte et le chemin
demandés, la méthode, le statut HTTP (`DownstreamStatus`), la durée, le routeur
et le service. La rotation est assurée par fail2ban : 50 Mo par fichier,
7 fichiers compressés conservés (logrotate)

Le trafic Minecraft TCP (`25565`) n'apparaît pas dans les access logs, qui ne
couvrent que HTTP : voir les logs Velocity avec
`sudo make logs-service SERVICE=velocity`
