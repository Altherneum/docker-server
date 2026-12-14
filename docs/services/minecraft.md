# Minecraft

**Rôle :** serveur Minecraft Java et Bedrock avec un proxy Velocity et huit
serveurs Paper.

**Conteneurs :**

- `velocity` : point d'entrée des joueurs ;
- `mc-plugins` : télécharge les plugins puis s'arrête ;
- `mc-hub`, `mc-survie`, `mc-creatif`, `mc-anarchie`, `mc-rpg`, `mc-skyblock`,
  `mc-opprison`, `mc-test` : serveurs de jeu.

## Stockage

| Chemin | Contenu | Volume |
|---|---|---|
| `/data` | Monde, `server.properties`, `plugins/`, `config/`, caches et logs du serveur | `mc-<serveur>-data` (un par serveur) |
| `/data/plugins/plugin` | Configuration propre au plugin (par serveur) | `mc-<serveur>-data` |
| `/plugin/DataFolder` | Données partagées du plugin : `players/`, `islands/`, `structures/`, argent, grades, tags… | `mc-plugin-data` (partagé) |
| `/opt/plugins` | JAR des plugins téléchargés (lecture seule) | `mc-plugins` (partagé) |
| `/data` (Velocity) | Configuration et plugins de Velocity | `mc-velocity-data` |

Les mondes ne sont jamais dans le volume partagé : chaque serveur garde son
propre volume. Seules les données du plugin qui doivent être communes (argent,
grades, tags, îles) sont dans `mc-plugin-data`.

## Adresses

| Usage | Adresse |
|---|---|
| Java | `mc.<DOMAIN_NAME><TLD>:25565` |
| Bedrock | `mc.<DOMAIN_NAME><TLD>` port `19132` |
| Accès direct à un serveur | `<serveur>.<domaine>:25565` |

Exemple avec `supername.fr` :

```text
mc.supername.fr:25565          (Java)
mc.supername.fr:19132          (Bedrock)
survie.supername.fr:25565      (accès direct)
```

## IP réelle des joueurs

Traefik termine le TCP sur `25565` : sans mécanisme dédié, Velocity voit
l'adresse du conteneur Traefik (`172.18.0.x`) au lieu de celle du joueur.

Le dépôt active le **PROXY protocol v2** :

- Traefik envoie l'en-tête via le `serversTransport` `proxy-protocol-v2@file`,
  déclaré dans `stacks/proxy/templates/dynamic/dynamic.yml.template` ;
- Velocity l'accepte avec `haproxy-protocol = true`.

Après modification, recréez les deux conteneurs **ensemble** (sinon les
connexions Java échouent entre les deux redémarrages) :

```sh
sudo docker compose --env-file .env up -d --build traefik velocity
```

Vérification : les logs Velocity et Paper affichent l'adresse du joueur
(`enable-player-address-logging = true`). Le transfert moderne de Velocity
propage aussi cette adresse aux serveurs Paper.

Le trafic Bedrock (Geyser, ports `19132` et `19133`) arrive directement au
conteneur `velocity` : il n'est pas concerné par Traefik. Comme le réseau proxy
Docker possède une adresse IPv6, Docker redirige ces ports publiés vers
l'adresse IPv6 du conteneur. Geyser écoute donc sur `::` (double pile
IPv4/IPv6, `stacks/minecraft/velocity/config/geyser.yml.template`) : avec
`0.0.0.0`, les joueurs Bedrock en IPv6 étaient refusés. `::` est l'adresse
IPv6 non spécifiée : elle écoute sur toutes les interfaces des deux familles,
ce qui conserve aussi l'IP réelle des joueurs IPv4.

## Mots de passe

Les joueurs n'ont pas de mot de passe à saisir dans le jeu.

| Variable `.env` | Utilisation |
|---|---|
| `VELOCITY_SECRET` | Secret interne entre Velocity et Paper |
| `MINECRAFT_RCON_PASSWORD` | Administration RCON interne |

Ces secrets sont générés par `make init`. Ils ne doivent pas être partagés avec
les joueurs.

## Variables `.env` utiles

| Variable | Rôle |
|---|---|
| `MINECRAFT_PORT` | Port Java exposé par Traefik (`25565`) |
| `MINECRAFT_LEVEL_NAME` | Nom du monde par défaut |
| `MINECRAFT_MAX_PLAYERS` | Nombre maximum de joueurs |
| `MINECRAFT_MEMORY_*` | Tas Java (`-Xmx`) de chaque serveur Paper |
| `MINECRAFT_MEM_LIMIT_*` | Limite RAM Docker de chaque serveur Paper |
| `MINECRAFT_CPUS_*` | Nombre de cœurs CPU maximum par serveur Paper |
| `VELOCITY_MEMORY` | Tas Java (`-Xmx`) du proxy |
| `VELOCITY_MEM_LIMIT` | Limite RAM Docker du proxy |
| `VELOCITY_CPUS` | Nombre de cœurs CPU maximum du proxy |
| `VELOCITY_SECRET` | Secret Velocity / Paper |
| `VELOCITY_ONLINE_MODE` | `true` premium, `false` hors-ligne |
| `VELOCITY_MOTD` | Message affiché dans la liste des serveurs (`\n` pour un saut de ligne) |
| `MINECRAFT_RCON_PASSWORD` | Mot de passe RCON |
| `MINECRAFT_RCON_PORT` | Port RCON utilisé par Paper et Azuriom (`25575`) |
| `MINECRAFT_DISCORD_TOKEN_*` | Jeton du bot Discord de chaque serveur (un bot par serveur) |

Les variables `MINECRAFT_DISCORD_TOKEN_HUB`, `MINECRAFT_DISCORD_TOKEN_SURVIE`,
`MINECRAFT_DISCORD_TOKEN_CREATIF`, `MINECRAFT_DISCORD_TOKEN_ANARCHIE`,
`MINECRAFT_DISCORD_TOKEN_RPG`, `MINECRAFT_DISCORD_TOKEN_SKYBLOCK`,
`MINECRAFT_DISCORD_TOKEN_OPPRISON` et `MINECRAFT_DISCORD_TOKEN_TEST` sont
transmises au plugin via `DISCORD_BOT_TOKEN`. Laisser une valeur vide désactive
le bot de ce serveur.

Les variables `MINECRAFT_MEMORY_HUB`, `MINECRAFT_MEMORY_SURVIE`,
`MINECRAFT_MEMORY_CREATIF`, `MINECRAFT_MEMORY_ANARCHIE`,
`MINECRAFT_MEMORY_RPG`, `MINECRAFT_MEMORY_SKYBLOCK`,
`MINECRAFT_MEMORY_OPPRISON` et `MINECRAFT_MEMORY_TEST` règlent le tas Java de
chaque serveur, pas la limite du conteneur (voir la section suivante).

## Limites CPU et RAM

Deux réglages distincts coexistent et ne doivent pas être confondus :

| Réglage | Variables | Effet |
|---|---|---|
| Tas Java | `MINECRAFT_MEMORY_*`, `VELOCITY_MEMORY` | `-Xms`/`-Xmx` passés à la JVM |
| Limite RAM | `MINECRAFT_MEM_LIMIT_*`, `VELOCITY_MEM_LIMIT` | `mem_limit` Docker : plafond du conteneur |
| Limite CPU | `MINECRAFT_CPUS_*`, `VELOCITY_CPUS` | `cpus` Docker : nombre de cœurs maximum |

La limite Docker doit rester **au-dessus** du tas Java : métaspace, code cache,
threads, buffers réseau et I/O direct s'ajoutent au tas. Repère : `1G` de tas →
`1536M` de conteneur, `512M` de tas → `1G`. Si `-Xmx` atteint la limite du
conteneur, le noyau tue le processus (OOM) et l'entrypoint affiche un
avertissement au démarrage.

| Serveur | Limite RAM | CPU |
|---|---|---|
| `mc-hub`, `mc-survie`, `mc-creatif`, `mc-anarchie`, `mc-rpg`, `mc-skyblock`, `mc-opprison` | `MINECRAFT_MEM_LIMIT_*=1536M` | `MINECRAFT_CPUS_*=2` |
| `mc-test` | `MINECRAFT_MEM_LIMIT_TEST=1G` | `MINECRAFT_CPUS_TEST=1` |
| `velocity` | `VELOCITY_MEM_LIMIT=1G` | `VELOCITY_CPUS=1` |

`memswap_limit` est fixé à la même valeur que `mem_limit` : les serveurs ne
touchent pas au swap de l'hôte. `mc-plugins`, conteneur d'initialisation
éphémère, reste sans limite.

Modifier une valeur puis recréer le conteneur (une limite ne s'applique qu'à la
recréation, pas à un simple `restart`) :

```sh
sudo make down-service SERVICE=mc-survie
sudo make up-service SERVICE=mc-survie
```

Vérifier les valeurs réellement appliquées :

```sh
docker inspect -f '{{.Name}} RAM={{.HostConfig.Memory}} NanoCPUs={{.HostConfig.NanoCpus}}' mc-survie velocity
```

## Démarrer

Pour tout démarrer :

```sh
sudo make up
```

Ou service par service :

```sh
sudo make up-service SERVICE=velocity
sudo make up-service SERVICE=mc-hub
sudo make up-service SERVICE=mc-survie
sudo make up-service SERVICE=mc-creatif
sudo make up-service SERVICE=mc-anarchie
sudo make up-service SERVICE=mc-rpg
sudo make up-service SERVICE=mc-skyblock
sudo make up-service SERVICE=mc-opprison
sudo make up-service SERVICE=mc-test
```

`mc-plugins` démarre automatiquement avant les autres. Il s'arrête une fois les
plugins téléchargés : c'est normal.

## Arrêter

```sh
sudo make stop SERVICE=velocity
sudo make stop SERVICE=mc-hub
sudo make stop SERVICE=mc-survie
sudo make stop SERVICE=mc-creatif
sudo make stop SERVICE=mc-anarchie
sudo make stop SERVICE=mc-rpg
sudo make stop SERVICE=mc-skyblock
sudo make stop SERVICE=mc-opprison
sudo make stop SERVICE=mc-test
```

## Console et commandes

Le terminal proposé par Dockhand ouvre par défaut un **shell dans le conteneur**
(`sh`, `ash`…), pas la console du serveur Minecraft. Une commande comme `op`
tapée directement dans ce shell est donc interprétée par Alpine et échoue.

La méthode fiable est **RCON** : chaque serveur Paper a RCON activé
(`enable-rcon=true`) sur le port `${RCON_PORT}` de son conteneur.
L'image Paper embarque `rcon-cli`, donc aucun port n'est publié sur l'hôte.

### Console interactive (recommandé)

Depuis l'hôte :

```sh
sudo make console SERVICE=mc-hub
```

Ou directement :

```sh
sudo docker exec -it mc-hub sh -c \
  'exec rcon-cli --host 127.0.0.1 --port "$RCON_PORT" --password "$MINECRAFT_RCON_PASSWORD"'
```

Taper les commandes sans le `/` (`op Altherneum`, `say Bonjour`,
`whitelist add Altherneum`), puis Entrée. `exit` ferme la console RCON.
`Ctrl+C` interrompt seulement `rcon-cli`, **pas le serveur**.

### Une seule commande

```sh
sudo make cmd SERVICE=mc-hub CMD="op Altherneum"
```

Ou directement :

```sh
sudo docker exec mc-hub sh -c \
  'rcon-cli --host 127.0.0.1 --port "$RCON_PORT" --password "$MINECRAFT_RCON_PASSWORD" -- "op Altherneum"'
```

### Depuis Dockhand

1. Ouvrir Dockhand, puis `Shell` dans la barre latérale (ou le bouton
   `Terminal` d'un conteneur) ;
2. sélectionner le serveur, par exemple `mc-hub` ;
3. laisser le mode **`Shell (exec)`** (et non « Se rattacher au processus ») ;
4. lancer la console RCON :

```sh
rcon-cli --host 127.0.0.1 --port "$RCON_PORT" --password "$MINECRAFT_RCON_PASSWORD"
```

Le shell `exec` accepte la saisie ; c'est le mode à utiliser. `Ctrl+C` y
interrompt `rcon-cli` sans toucher au serveur.

### Pourquoi pas `docker attach` ?

`docker attach` et le mode « Se rattacher au processus » dépendent du TTY et de
JLine. Selon le terminal (navigateur, Dockhand, SSH), la saisie peut rester
invisible et `Ctrl+P` `Ctrl+Q` peut ne pas détacher. `Ctrl+C`, lui, envoie un
signal au serveur et peut l'arrêter.

Ces réglages restent en place pour les cas où l'attache fonctionne :

```yaml
stdin_open: true
tty: true
```

Ils sont dans `stacks/minecraft/compose.yaml` (ancre `x-paper`), et
`entrypoint.sh` ne désactive plus JLine (`-Dterminal.jline=false` supprimé).
Après modification, il faut **recréer** les conteneurs :

```sh
sudo make up-service SERVICE=mc-hub
```

Remplacer `mc-hub` par le serveur voulu (`mc-survie`, `mc-creatif`,
`mc-anarchie`, `mc-rpg`, `mc-skyblock`, `mc-opprison`, `mc-test`).

### Différence entre les commandes

| Commande | Effet |
|---|---|
| `sudo make console SERVICE=mc-hub` | console Minecraft interactive via RCON |
| `sudo make cmd SERVICE=mc-hub CMD="..."` | une commande Minecraft via RCON |
| `sudo docker attach mc-hub` | attach direct (dépend du terminal, voir ci-dessus) |
| `sudo docker exec -it mc-hub sh` | shell Linux **dans** le conteneur |
| `sudo make logs-service SERVICE=mc-hub` | logs uniquement, sans saisie |

RCON reste interne au réseau Docker (`MINECRAFT_RCON_PORT`, `25575`) et n'est
pas publié sur l'hôte : `make console` et `make cmd` passent par `docker exec`,
donc rien n'est exposé.

## Nettoyer

```sh
sudo CONFIRM=yes make clean-service SERVICE=mc-hub
```

Chaque serveur a son propre volume de monde. `clean-service` supprime ce volume
et donc le monde du serveur. Les volumes `mc-plugins` et `mc-plugin-data` sont
partagés : ils sont conservés.

Pour supprimer aussi Velocity :

```sh
sudo CONFIRM=yes make clean-service SERVICE=velocity
```

## Premium et hors-ligne

| Mode | `VELOCITY_ONLINE_MODE` | Azuriom |
|---|---|---|
| Premium Microsoft | `true` | `AZURIOM_GAME=mc-online` |
| Comptes locaux | `false` | `AZURIOM_GAME=mc-offline` |

Les deux valeurs doivent être cohérentes. En mode premium, le joueur doit
posséder Minecraft Java.

## Mondes initiaux (maps)

Les cartes de départ sont livrées avec l'image Paper, dans
`stacks/minecraft/paper/maps/<Carte>/Spawn.zip`. Au premier démarrage d'un
serveur, l'entrypoint extrait la carte dans son volume `/data` ; les démarrages
suivants conservent le monde et les modifications des joueurs.

| Serveur | Carte utilisée |
|---|---|
| `mc-hub` | `Hub` |
| `mc-survie` | `Survie` |
| `mc-anarchie` | `Survie` |
| `mc-test` | `Survie` |
| `mc-skyblock` | `SkyBlock` |
| `mc-opprison` | `OPPrison` |
| `mc-creatif` | génération vanilla |
| `mc-rpg` | génération vanilla |

Les cartes contiennent un monde nommé `Spawn`. `MINECRAFT_LEVEL_NAME` doit donc
rester `Spawn` pour qu'elles soient utilisées.

L'extraction n'a lieu que si le monde est absent ou si le fichier de carte a
changé depuis la dernière installation. Après une mise à jour du dépôt qui
modifie une carte, reconstruisez l'image et redémarrez le serveur concerné :

```sh
sudo make paper-base
sudo make up-service SERVICE=mc-hub
```

Le monde est alors réinstallé depuis l'archive : les modifications locales de
ce monde sont remplacées. Pour repartir d'une carte propre sans mise à jour :

```sh
sudo CONFIRM=yes make clean-service SERVICE=mc-hub
sudo make up-service SERVICE=mc-hub
```

## Resource pack

Le pack est envoyé aux joueurs Java par chaque serveur Paper. L'URL vient de
`AZURIOM_RESOURCE_PACK_URL` (dans `.env`) et doit pointer directement vers un
`resourcePack.zip` :

```dotenv
AZURIOM_RESOURCE_PACK_URL=https://github.com/Altherneum/resourcePack/releases/latest/download/resourcePack.zip
```

Au démarrage, Paper télécharge le pack dans son cache (`/data/cache`) pour
calculer son SHA-1 et l'inscrit dans `server.properties` avec l'URL. Le hash
permet aux clients de vérifier le fichier ; il n'est pas fourni par GitHub.

Le pack n'a pas besoin d'Azuriom pour fonctionner : l'URL GitHub est publique.
Si vous préférez servir le pack depuis Azuriom, pointez l'URL vers
`https://minecraft.<DOMAIN_NAME><TLD>/storage/zip/resourcePack.zip` ; Azuriom le
télécharge alors dans son volume et l'expose via `/storage`. Dans ce cas,
démarrez Azuriom avant les serveurs Paper pour que le hash puisse être calculé
au premier démarrage.

Pour appliquer une nouvelle version du pack, redémarrez les serveurs Paper :
ils retéléchargent le fichier et mettent à jour le SHA-1.

## Plugins

`mc-plugins` télécharge notamment :

- le plugin ;
- ViaVersion et ViaBackwards ;
- WorldEdit (serveur créatif uniquement) ;
- Geyser et Floodgate pour Bedrock.

Les plugins sont copiés dans un volume partagé. Pour les mettre à jour,
relancez `mc-plugins`, puis redémarrez les serveurs Paper (voir
[Rebuild du plugin et redémarrage](#rebuild-du-plugin-et-redémarrage)) :

```sh
sudo make up-service SERVICE=mc-plugins
```

## Rebuild du plugin et redémarrage

Le plugin maison n'est pas construit par ce dépôt : il est publié par
[Altherneum/plugin](https://github.com/Altherneum/plugin) et téléchargé par
`mc-plugins`.

En résumé, après avoir changé `PLUGIN_VERSION` dans `.env` :

```sh
sudo make up-service SERVICE=mc-plugins
sudo make up-service SERVICE=mc-hub
sudo make up-service SERVICE=mc-skyblock
```

`up-service` recrée les conteneurs avec le nouveau `.env`. Ne pas utiliser
`restart-service` pour `mc-plugins` : il garde l'ancienne version.

### 1. Publier une nouvelle version du plugin

Pousser sur `main` déclenche la CI Maven : elle compile
`target/plugin-1.0-fat.jar` et crée la release `v.<numéro>` avec ce fichier.
Le numéro de release est le numéro de build GitHub Actions.

Pour compiler localement :

```sh
cd ~/repo/plugin
mvn -B package -Dbuild.version=81
# jar : target/plugin-1.0-fat.jar
```

Pour tester avant la production :

```sh
./scripts/test-local.sh --server hub
```

### 2. Mettre à jour la version dans `.env`

```dotenv
PLUGIN_VERSION=81
```

`PLUGIN_VERSION` doit correspondre au tag `v.<numéro>` de la release.

### 3. Télécharger le plugin dans le volume partagé

```sh
sudo make up-service SERVICE=mc-plugins
```

`mc-plugins` est un conteneur d'initialisation : il s'arrête après le
téléchargement, c'est normal. Cette commande reconstruit aussi l'image
`mc-plugins` si `stacks/minecraft/plugins/Dockerfile` ou `fetch-plugins.sh` a
changé.

> **Ne pas utiliser `restart-service SERVICE=mc-plugins`** : cette commande
> redémarre le conteneur existant avec l'ancienne valeur de `PLUGIN_VERSION`.
> Le nouveau numéro dans `.env` n'est pris en compte que par `up-service`, qui
> recrée le conteneur. `make restart-service SERVICE=mc-plugins` est refusé
> avec un message explicite.

> **Cache** : le plugin maison est toujours retéléchargé, même si la release
> porte le même numéro. Les plugins officiels (ViaVersion, Geyser…) gardent
> leur cache `*.jar.tmp`.

### 4. Redémarrer les serveurs Paper

Chaque serveur recopie les JAR de `/opt/plugins/paper` vers
`/data/plugins/` **au démarrage**. Il faut donc redémarrer le serveur, pas
seulement `mc-plugins`.

`up-service SERVICE=mc-plugins` attend la fin du téléchargement et échoue si
`mc-plugins` sort en erreur. En cas d'échec, lire `docker logs mc-plugins` :
le plus souvent la release `v.<PLUGIN_VERSION>` n'existe pas ou le numéro ne
correspond pas au numéro de build GitHub Actions.

Un seul serveur :

```sh
sudo make up-service SERVICE=mc-hub
```

Tous les serveurs Paper :

```sh
for s in mc-hub mc-survie mc-creatif mc-anarchie mc-rpg mc-skyblock mc-opprison mc-test; do
    sudo make up-service SERVICE=$s
done
```

`up-service` recrée le conteneur et applique aussi les changements de
`compose.yaml` ou de `.env`. `restart-service` suffit si seul le JAR change et
que le conteneur existe déjà :

```sh
sudo make restart-service SERVICE=mc-hub
```

### 5. Vérifier

```sh
docker exec mc-hub ls -l /data/plugins/Plugin-*.jar
```

En jeu, le tab affiche `Plugin : <version> (<date>)` : si la date ne change
pas, le JAR n'a pas été remplacé.

### Si l'image Paper change

Pour un changement de `Dockerfile`, d'`entrypoint.sh`, de configuration ou de
carte :

```sh
sudo make paper-base
sudo make up-service SERVICE=mc-hub
```

`make up-service` reconstruit l'image Paper si nécessaire et recrée le
conteneur. Les mondes restent dans les volumes `mc-*-data`.

## Données partagées du plugin

Les huit serveurs Paper partagent le volume `mc-plugin-data`, monté sur
`/plugin/DataFolder`. Le plugin maison y stocke les données communes : argent,
grades, tags, données d'îles, etc.

Le plugin calcule son dossier de données depuis `/data/plugins/plugin` (trois
niveaux au-dessus), soit `/DataFolder`. L'entrypoint crée donc le lien
`/DataFolder` → `/plugin/DataFolder`.

Chaque serveur déduit son type de la variable `SERVER_NAME` (`hub`, `survie`,
`creatif`, etc.). Il n'y a donc plus de fichier `serverTypeFile.yml` ni de ports
internes différents. Le fichier `serverTypeFile.yml` d'une ancienne installation
est ignoré et peut être supprimé du volume. Le serveur `test` est traité comme
`Survie`, l'enum du plugin n'ayant pas de type `Test`.

Chaque serveur Paper reçoit aussi son propre jeton Discord via
`DISCORD_BOT_TOKEN`, alimenté par `MINECRAFT_DISCORD_TOKEN_<SERVEUR>`. Chaque
serveur a donc son propre bot. L'ancien fichier `tokens.yml` n'est plus utilisé.

Pour repartir des données de l'ancienne installation, copier son
`Serveurs/DataFolder` dans le volume avant le premier démarrage :

```sh
docker run --rm \
    -v mc-plugin-data:/target \
    -v /chemin/vers/Serveurs/DataFolder:/source:ro \
    alpine:3.24 sh -c 'mkdir -p /target && cp -a /source/. /target/'
```

> Les anciens fichiers `serverTypeFile.yml` et `tokens.yml` peuvent être
> supprimés du volume : ils ne sont plus lus par le plugin.

Après une modification de l'entrypoint, reconstruire l'image Paper puis
redémarrer les serveurs :

```sh
sudo make paper-base
sudo make up
```

Après une nouvelle release du plugin, relancer le téléchargement puis redémarrer
les serveurs :

```sh
sudo make up-service SERVICE=mc-plugins
sudo make up
```

Le tab en jeu affiche `Plugin : <version> (<date de compilation>)` : si la date
ne correspond pas à la release, le jar n'a pas été remplacé.

Les structures du plugin (`Island.yml`, `spawn_*.yml`, `mine.yml`) sont
versionnées dans ce dépôt (`stacks/minecraft/paper/structures/`) et copiées par
`mc-plugins` dans le volume `mc-plugin-data` (uniquement si elles sont
absentes, pour ne jamais écraser une structure retouchée en jeu) :

```sh
docker exec mc-skyblock ls -la /DataFolder/structures/
```

Le téléchargement se fait depuis `raw.githubusercontent.com` sur la branche
`main` : les structures doivent donc être **poussées** avant de lancer
`mc-plugins`. En cas d'échec, les serveurs démarrent quand même et le plugin
indique les fichiers manquants dans la console
(`Structure Island introuvable : /DataFolder/structures/Island.yml`).

## Performances

La configuration Paper livrée est réglée pour un VPS de **6 vCPU** avec 3 à 4
serveurs Paper en parallèle (velocity + hub, puis skyblock et survie).

| Réglage | Valeur | Pourquoi |
|---|---|---|
| `chunk-system.worker-threads` | `2` | 2 threads de génération par serveur : avec 3 serveurs actifs, les threads de chunks ne prennent pas toute la machine et les threads principaux restent réactifs |
| `chunk-system.io-threads` | `2` | lecture/écriture des chunks, largement suffisant sur disque local |
| `chunk-loading-basic.player-max-chunk-generate-rate` | `25.0` | une création d'île ou une arrivée ne peut pas monopoliser la génération de chunks au détriment des autres joueurs |

À éviter : augmenter `worker-threads` pour « aller plus vite ». Les threads de
chunks sont gourmands en CPU ; au-delà de 2 par serveur sur ce VPS, les threads
principaux sont affamés et le serveur paraît bloqué (tick spikes, watchdog).

Côté mémoire, avec ~8 Go disponibles pour Minecraft, `MINECRAFT_MEMORY_HUB=1G`
suffit, et `MINECRAFT_MEMORY_SKYBLOCK` / `MINECRAFT_MEMORY_SURVIE` peuvent être
montés à `2G` pour limiter les pauses GC quand beaucoup d'îles sont chargées.

> `paper-global.yml` n'est copié dans `/data/config/` qu'au **premier**
> démarrage d'un serveur. Sur une installation existante, reporter les valeurs
> dans `/data/config/paper-global.yml` (ou supprimer ce fichier puis redémarrer
> pour repartir de la version de l'image).

## Tester le plugin en local

Le dépôt du plugin fournit un script qui compile le plugin et lance un serveur
Paper hors-ligne dans Docker, sans toucher à la production :

- Script : <https://github.com/Altherneum/plugin/blob/main/scripts/test-local.sh>
- Dépôt : <https://github.com/Altherneum/plugin>

```sh
git clone https://github.com/Altherneum/plugin
cd plugin
./scripts/test-local.sh
```

Le script réutilise la configuration et les cartes de ce dépôt
(`stacks/minecraft/paper/config/paper-global.yml` et
`maps/<Carte>/Spawn.zip`) s'il les trouve dans `~/repo/docker-server` ; sinon il
démarre avec la configuration Paper par défaut et un monde superflat
(`DOCKER_SERVER_DIR=/chemin/vers/docker-server` pour forcer le chemin).

Le type de serveur se choisit avec `--server` (`hub`, `skyblock`, `survie`,
`creatif`, `anarchie`, `rpg`, `opprison`, `test`) :

```sh
./scripts/test-local.sh --server hub
./scripts/test-local.sh --server survie --port 25566
```

Le script installe la carte et les structures correspondantes (spawn_SB,
spawn_Survie, spawn_OPPrison, mine, Island) depuis ce dépôt et
`~/repo/server/Serveurs/DataFolder`. Le type est transmis au plugin par
`SERVER_NAME` : le port ne sert qu'à se connecter.

Le domaine affiché par le plugin (tab, boss bar, MOTD) vient de `DOMAIN_NAME` +
`TLD` ; en local le script utilise `localhost` sans TLD (aucun `.test`), et
`DOMAIN_NAME=example TLD=.test ./scripts/test-local.sh` permet de simuler un
domaine.

Prérequis sur la machine de dev : Docker, Maven + JDK 21, Python 3, curl,
unzip. Détails, options et déroulé du test : voir le README du dépôt plugin.

## Sauvegarde

`make backup` archive les mondes des serveurs Paper, les données partagées du
plugin (`mc-plugin-data`) et la configuration de Velocity. Le volume des
plugins (`mc-plugins`) n'est pas sauvegardé : il peut être retéléchargé.
