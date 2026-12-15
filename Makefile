SHELL := /bin/sh
COMPOSE := docker compose
MAILCOW_DIR := $(or $(shell sed -n 's/^MAILCOW_DIR=//p' .env 2>/dev/null | tail -n1),/opt/mailcow-dockerized)
SERVICE ?=
CMD ?=
# Échappe les apostrophes pour passer CMD comme un seul argument shell.
CMD_ESC = $(subst ','\'',$(value CMD))
FORGEJO_MIRROR_ARGS ?=

.PHONY: help init check-env ensure-networks ensure-auth ensure-traefik traefik-reload build base php-base mariadb-base postgres-base paper-base ensure-base up down restart ps logs config backup restore \
        php-site-src php-site-env \
        forgejo-admin forgejo-runner forgejo-mirror uptime-kuma-admin uptime-kuma-trust-proxy uptime-kuma-docker-sync dockhand-local-env dockhand-notifications mail-integrate mail-check mail-dkim mail-dkim-export mail-dkim-key mail-mailboxes mail-install mail-setup mail-up mail-down mail-logs mail-cert-sync mail-cert-timer mail-webmail-url clean clean-service down-clean down-clean-service \
        stop restart-service logs-service console cmd up-service up-service-generic rebuild-service down-service \
        ps-service services azuriom-seed

help: ## Affiche cette aide
	@awk 'BEGIN {FS = ":.*##"; printf "\nCommandes disponibles :\n\n"} /^[a-zA-Z0-9_-]+:.*?##/ {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf "\n"

init: ## Génère .env, les mots de passe, les htpasswd et les réseaux Docker
	./scripts/init.sh

check-env: ## Vérifie que .env contient les secrets nécessaires avant make up
	./scripts/check-env.sh

ensure-networks: ## Crée les réseaux Docker externes manquants
	./scripts/ensure-networks.sh

ensure-auth: ## Génère les fichiers htpasswd manquants (idempotent)
	./scripts/ensure-auth.sh

ensure-traefik: ## Reconstruit et recrée Traefik (manuel, après modification des templates)
	$(COMPOSE) build traefik
	$(COMPOSE) up -d traefik

traefik-reload: ## Redémarre Traefik pour recharger les htpasswd (sans rebuild)
	$(COMPOSE) --env-file .env restart traefik

build: base ## Construit les images de base puis celles des stacks
	$(COMPOSE) build

php-site-src: ## Clone ou met à jour le dépôt website dans stacks/web/php-site/src
	./scripts/php-site-src.sh

php-site-env: ## Régénère stacks/web/php-site/src/.env depuis .env
	PHP_SITE_ENV_OVERWRITE=true ./scripts/php-site-src.sh

php-base: ## Construit uniquement l'image de base PHP/Apache
	docker build --pull --no-cache -t php-apache:latest images/php-apache

mariadb-base: ## Construit uniquement l'image de base MariaDB
	docker build --pull -t mariadb:11.8 images/mariadb

postgres-base: ## Construit uniquement l'image de base PostgreSQL
	docker build --pull -t postgres:18 images/postgres

paper-base: ## Construit l'image commune des serveurs Paper
	docker build --pull -t paper:1.21.11 stacks/minecraft/paper

base: php-base mariadb-base postgres-base paper-base ## Construit toutes les images de base

ensure-base: ## Construit les images de base manquantes
	@docker image inspect php-apache:latest >/dev/null 2>&1 || $(MAKE) php-base
	@docker image inspect mariadb:11.8 >/dev/null 2>&1 || $(MAKE) mariadb-base
	@docker image inspect postgres:18 >/dev/null 2>&1 || $(MAKE) postgres-base
	@docker image inspect paper:1.21.11 >/dev/null 2>&1 || $(MAKE) paper-base

up: ensure-auth check-env ensure-networks ensure-base php-site-src ## Démarre toute l'infrastructure
	$(COMPOSE) up -d --remove-orphans
	@./scripts/uptime-kuma-trust-proxy.sh \
		|| echo "Attention : trust proxy Uptime Kuma non configuré (voir les messages ci-dessus)."
	@./scripts/uptime-kuma-admin.sh \
		|| echo "Attention : compte admin Uptime Kuma non créé (voir les messages ci-dessus)."
	@if [ "$$(docker inspect -f '{{.State.Running}}' uptime-kuma 2>/dev/null || echo false)" = "true" ]; then \
		./scripts/uptime-kuma-docker-sync.sh \
			|| echo "Attention : synchronisation Uptime Kuma incomplète (voir les messages ci-dessus)." ; \
	fi
	@./scripts/dockhand-local-env.sh \
		|| echo "Attention : environnement Docker local Dockhand non configuré (voir les messages ci-dessus)."
	@./scripts/dockhand-notifications.sh \
		|| echo "Attention : notifications Dockhand non configurées (voir les messages ci-dessus)."
	@./scripts/forgejo-admin.sh
	@./scripts/forgejo-runner.sh \
		|| echo "Attention : runner Forgejo Actions indisponible (voir les messages ci-dessus)."
	@./scripts/forgejo-github-mirror.sh \
		|| echo "Attention : import GitHub dans Forgejo incomplet (voir les messages ci-dessus)."

down: ## Arrête toute l'infrastructure sans supprimer les conteneurs (volumes conservés)
	$(COMPOSE) stop

restart: ## Redémarre toute l'infrastructure
	$(COMPOSE) restart

ps: ## Liste l'état des conteneurs
	$(COMPOSE) ps

logs: ## Suit les logs de tous les conteneurs
	$(COMPOSE) logs -f --tail=200

config: ## Valide et affiche la configuration Compose fusionnée
	$(COMPOSE) config

backup: ## Sauvegarde les bases et les volumes applicatifs
	./scripts/backup.sh

restore: ## Restaure une sauvegarde : make restore BACKUP=backups/AAAA...
	@test -n "$(BACKUP)" || (echo "Usage : make restore BACKUP=backups/AAAA-MM-JJ_HHMMSS"; exit 1)
	CONFIRM=yes ./scripts/restore.sh "$(BACKUP)"

forgejo-admin: ## Crée le compte admin Forgejo depuis .env (idempotent)
	./scripts/forgejo-admin.sh

forgejo-runner: ## Vérifie que le runner Forgejo Actions est enregistré et en ligne
	./scripts/forgejo-runner.sh

forgejo-mirror: ## Importe les dépôts GitHub dans Forgejo et configure le miroir push
	./scripts/forgejo-github-mirror.sh $(FORGEJO_MIRROR_ARGS)

uptime-kuma-admin: ## Crée le compte admin Uptime Kuma depuis .env (idempotent)
	./scripts/uptime-kuma-admin.sh

uptime-kuma-trust-proxy: ## Active Trust Proxy dans Uptime Kuma (idempotent)
	./scripts/uptime-kuma-trust-proxy.sh

uptime-kuma-docker-sync: ## Synchronise les moniteurs Docker et les notifications Discord et SMTP Uptime Kuma (idempotent)
	./scripts/uptime-kuma-docker-sync.sh

dockhand-local-env: ## Configure l'environnement Docker local de Dockhand (idempotent)
	./scripts/dockhand-local-env.sh

dockhand-notifications: ## Configure les notifications Apprise et SMTP Dockhand depuis .env (idempotent)
	./scripts/dockhand-notifications.sh

azuriom-seed: ## Réapplique les données de démonstration Azuriom (paramètres, rôles, boutique)
	@printf "Cette commande réapplique les données de démonstration Azuriom. Confirmer avec CONFIRM=yes\n"
	@test "$${CONFIRM:-no}" = "yes"
	@docker ps --filter name=^/azuriom$$ --format '{{.Names}}' | grep -qx azuriom \
		|| (echo "Le conteneur azuriom n'est pas démarré."; exit 1)
	docker exec azuriom /usr/local/bin/azuriom-seed

mail-integrate: ## Installe l'override Traefik et prépare mailcow
	./scripts/mail-integrate.sh

mail-check: ## Vérifie que mailcow peut démarrer (réseau, ports, override)
	./scripts/mail-check.sh

mail-cert-sync: ## Copie le certificat Traefik vers mailcow (SMTP/IMAP)
	./scripts/mail-cert-sync.sh

mail-cert-timer: ## Installe le timer systemd de synchro du certificat
	./scripts/mail-cert-timer.sh

mail-webmail-url: ## Rétablit le flux webmail mailcow (UI -> SOGo)
	./scripts/mail-webmail-url.sh

mail-dkim: ## Crée/importe la clé DKIM et affiche le TXT DNS
	./scripts/mail-dkim.sh

mail-dkim-export: ## Exporte la clé DKIM actuelle dans backups/dkim (réinstallation)
	./scripts/mail-dkim-export.sh

mail-dkim-key: ## Pré-génère la clé DKIM avant l'installation de mailcow
	./scripts/mail-dkim-key.sh

mail-mailboxes: ## Crée les boîtes mail par défaut (admin, contact, root, noreply, git, cloud, uptime, dockhand, fail2ban)
	./scripts/mail-mailboxes.sh

mail-install: ## Installe mailcow (clone + configuration) si absent
	./scripts/mail-install.sh

mail-setup: ensure-networks ## Installe, démarre et configure mailcow en une commande
	./scripts/mail-setup.sh

mail-up: ensure-networks mail-install mail-integrate ## Démarre mailcow, certificat et vérification
	cd "$(MAILCOW_DIR)" && docker compose -f docker-compose.yml -f docker-compose.override.yml up -d
	@if [ "$$(id -u)" -eq 0 ]; then \
		./scripts/mail-cert-timer.sh || echo "  timer certificat non installé (voir make mail-cert-timer)" >&2; \
	else \
		echo "  timer certificat : lancez sudo make mail-cert-timer" >&2; \
	fi
	@./scripts/mail-cert-sync.sh || echo "  certificat Traefik non synchronisé (voir make mail-cert-sync)" >&2
	@./scripts/mail-check.sh || echo "  vérification incomplète, voir les erreurs ci-dessus." >&2

mail-down: ## Arrête mailcow
	cd "$(MAILCOW_DIR)" && docker compose -f docker-compose.yml -f docker-compose.override.yml down

mail-logs: ## Suit les logs de mailcow
	cd "$(MAILCOW_DIR)" && docker compose -f docker-compose.yml -f docker-compose.override.yml logs -f --tail=200

clean: ## Supprime tous les conteneurs ET les volumes (DESTRUCTIF)
	@printf "Cette commande supprime toutes les données Docker. Confirmer avec CONFIRM=yes\n"
	@test "$${CONFIRM:-no}" = "yes"
	$(COMPOSE) down -v --remove-orphans

clean-service: ## Supprime un service, ses conteneurs, ses volumes exclusifs et son code monté (DESTRUCTIF)
	@test -n "$(SERVICE)" || (echo "Usage: make clean-service SERVICE=nom"; exit 1)
	@test "$$(echo $(SERVICE) | wc -w)" -eq 1 || (echo "Erreur: clean-service ne cible qu'un seul service"; exit 1)
	@printf "Cette commande supprime le service $(SERVICE) et ses volumes. Confirmer avec CONFIRM=yes\n"
	@test "$${CONFIRM:-no}" = "yes"
	./scripts/clean-service.sh $(SERVICE)

down-clean: ## Arrête puis supprime tous les conteneurs ET volumes (DESTRUCTIF)
	@printf "Cette commande supprime toutes les données Docker. Confirmer avec CONFIRM=yes\n"
	@test "$${CONFIRM:-no}" = "yes"
	$(COMPOSE) stop
	$(COMPOSE) down -v --remove-orphans

down-clean-service: ## Arrête puis supprime un service, ses volumes exclusifs et son code monté (DESTRUCTIF)
	@test -n "$(SERVICE)" || (echo "Usage: make down-clean-service SERVICE=nom"; exit 1)
	@test "$$(echo $(SERVICE) | wc -w)" -eq 1 || (echo "Erreur: down-clean-service ne cible qu'un seul service"; exit 1)
	@printf "Cette commande supprime le service $(SERVICE) et ses volumes. Confirmer avec CONFIRM=yes\n"
	@test "$${CONFIRM:-no}" = "yes"
	$(COMPOSE) --env-file .env stop $(SERVICE)
	./scripts/clean-service.sh $(SERVICE)

# --- Opérations sur un service unique ---
stop: ## Arrête un service (ex: make stop SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make stop SERVICE=nom"; exit 1)
	$(COMPOSE) --env-file .env stop $(SERVICE)

restart-service: ## Redémarre un service (ex: make restart-service SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make restart-service SERVICE=nom"; exit 1)
	@if [ "$(SERVICE)" = "mc-plugins" ]; then \
		echo "Erreur : mc-plugins est un conteneur d'initialisation."; \
		echo "restart-service réutilise l'ancien conteneur et donc l'ancienne"; \
		echo "valeur de PLUGIN_VERSION. Utilisez :"; \
		echo "  sudo make up-service SERVICE=mc-plugins"; \
		exit 1; \
	fi
	@$(COMPOSE) --env-file .env config --services | grep -qx "$(SERVICE)" \
		|| (echo "Erreur : service inconnu '$(SERVICE)'. Voir make services."; exit 1)
	$(COMPOSE) --env-file .env restart $(SERVICE)

logs-service: ## Suit les logs d'un service (ex: make logs-service SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make logs-service SERVICE=nom"; exit 1)
	$(COMPOSE) --env-file .env logs -f --tail=200 $(SERVICE)

console: ## Ouvre la console Minecraft via RCON (ex: make console SERVICE=mc-hub)
	@test -n "$(SERVICE)" || (echo "Usage: make console SERVICE=mc-hub"; exit 1)
	@docker exec -it $(SERVICE) sh -c 'exec rcon-cli --host 127.0.0.1 --port "$${RCON_PORT:-25575}" --password "$$MINECRAFT_RCON_PASSWORD"' || { rc=$$?; [ $$rc -eq 130 ] || exit $$rc; }

cmd: ## Envoie une commande Minecraft via RCON (ex: make cmd SERVICE=mc-hub CMD="op Altherneum")
	@test -n "$(SERVICE)" || (echo "Usage: make cmd SERVICE=mc-hub CMD=\"commande\""; exit 1)
	@test -n '$(CMD_ESC)' || (echo "Usage: make cmd SERVICE=mc-hub CMD=\"commande\""; exit 1)
	@docker exec $(SERVICE) sh -c 'exec rcon-cli --host 127.0.0.1 --port "$${RCON_PORT:-25575}" --password "$$MINECRAFT_RCON_PASSWORD" -- "$$@"' sh '$(CMD_ESC)'

up-service: ## Démarre un service (ex: make up-service SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make up-service SERVICE=nom"; exit 1)
	@./scripts/ensure-auth.sh
	@./scripts/ensure-networks.sh
	@if [ "$(SERVICE)" = "mailcow" ]; then \
		$(MAKE) --no-print-directory mail-setup ; \
	else \
		$(MAKE) --no-print-directory up-service-generic SERVICE="$(SERVICE)" ; \
	fi

# Interne : démarre un service de compose.yaml (mailcow est une stack séparée).
up-service-generic:
	@if [ -n "$(filter $(SERVICE),php-site)" ]; then \
		$(MAKE) php-site-src ; \
	fi
	@if [ -n "$(filter $(SERVICE),php-site azuriom)" ]; then \
		docker image inspect php-apache:latest >/dev/null 2>&1 \
			|| $(MAKE) php-base ; \
	fi
	@if [ -n "$(filter $(SERVICE),php-site azuriom nextcloud nextcloud-cron db-php db-azuriom db-nextcloud)" ]; then \
		docker image inspect mariadb:11.8 >/dev/null 2>&1 \
			|| $(MAKE) mariadb-base ; \
	fi
	@if [ -n "$(filter $(SERVICE),forgejo forgejo-runner db-forgejo)" ]; then \
		docker image inspect postgres:18 >/dev/null 2>&1 \
			|| $(MAKE) postgres-base ; \
	fi
	@if [ -n "$(filter $(SERVICE),mc-hub mc-survie mc-creatif mc-anarchie mc-rpg mc-skyblock mc-opprison mc-test)" ]; then \
		docker image inspect paper:1.21.11 >/dev/null 2>&1 \
			|| $(MAKE) paper-base ; \
	fi
	@if [ "$(SERVICE)" = "forgejo" ]; then \
		$(COMPOSE) --env-file .env up -d --build forgejo forgejo-runner ; \
	elif [ "$(SERVICE)" = "forgejo-runner" ]; then \
		$(COMPOSE) --env-file .env up -d --build forgejo-runner ; \
	elif [ "$(SERVICE)" = "nextcloud" ]; then \
		$(COMPOSE) --env-file .env up -d --build nextcloud nextcloud-cron ; \
	else \
		$(COMPOSE) --env-file .env up -d --build $(SERVICE) ; \
	fi
	@if [ "$(SERVICE)" = "mc-plugins" ]; then \
		echo "→ Attente de la fin du téléchargement des plugins…"; \
		if ! code=$$(timeout 600 docker wait mc-plugins); then \
			echo "Erreur : impossible d'attendre mc-plugins. Voir : docker logs mc-plugins"; \
			echo "Ou augmentez le time out dans le Makefile"; \
			exit 1; \
		fi; \
		if [ "$$code" != "0" ]; then \
			echo "Erreur : mc-plugins a échoué (code $$code). Voir : docker logs mc-plugins"; \
			exit 1; \
		fi; \
		echo "✓ Plugins téléchargés dans le volume mc-plugins"; \
	fi
	@if [ "$(SERVICE)" = "dockhand" ]; then \
		./scripts/dockhand-local-env.sh \
			|| echo "Attention : environnement Docker local Dockhand non configuré (voir les messages ci-dessus)." ; \
		./scripts/dockhand-notifications.sh \
			|| echo "Attention : notifications Dockhand non configurées (voir les messages ci-dessus)." ; \
	fi
	@if [ "$(SERVICE)" = "forgejo" ]; then \
		./scripts/forgejo-admin.sh ; \
		./scripts/forgejo-runner.sh \
			|| echo "Attention : runner Forgejo Actions indisponible (voir les messages ci-dessus)." ; \
		./scripts/forgejo-github-mirror.sh \
			|| echo "Attention : import GitHub dans Forgejo incomplet (voir les messages ci-dessus)." ; \
	elif [ "$(SERVICE)" = "forgejo-runner" ]; then \
		./scripts/forgejo-admin.sh ; \
		./scripts/forgejo-runner.sh \
			|| echo "Attention : runner Forgejo Actions indisponible (voir les messages ci-dessus)." ; \
	elif [ "$(SERVICE)" = "uptime-kuma" ]; then \
		./scripts/uptime-kuma-trust-proxy.sh \
			|| echo "Attention : trust proxy Uptime Kuma non configuré (voir les messages ci-dessus)." ; \
		./scripts/uptime-kuma-admin.sh \
			|| echo "Attention : compte admin Uptime Kuma non créé (voir les messages ci-dessus)." ; \
		if [ "$$(docker inspect -f '{{.State.Running}}' uptime-kuma 2>/dev/null || echo false)" = "true" ]; then \
			./scripts/uptime-kuma-docker-sync.sh \
				|| echo "Attention : synchronisation Uptime Kuma incomplète (voir les messages ci-dessus)." ; \
		fi ; \
	fi
	@if [ "$(SERVICE)" != "uptime-kuma" ] && [ "$$(docker inspect -f '{{.State.Running}}' uptime-kuma 2>/dev/null || echo false)" = "true" ]; then \
		./scripts/uptime-kuma-docker-sync.sh \
			|| echo "Attention : synchronisation Uptime Kuma incomplète (voir les messages ci-dessus)." ; \
	fi

rebuild-service: ## Reconstruit sans cache puis recrée un service (ex: make rebuild-service SERVICE=bot)
	@test -n "$(SERVICE)" || (echo "Usage: make rebuild-service SERVICE=nom"; exit 1)
	@./scripts/ensure-auth.sh
	@./scripts/ensure-networks.sh
	$(COMPOSE) --env-file .env build --no-cache --pull $(SERVICE)
	$(COMPOSE) --env-file .env up -d --force-recreate --no-deps $(SERVICE)

down-service: ## Arrête un service sans supprimer son conteneur (ex: make down-service SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make down-service SERVICE=nom"; exit 1)
	$(COMPOSE) --env-file .env stop $(SERVICE)

ps-service: ## État d'un service (ex: make ps-service SERVICE=azuriom)
	@test -n "$(SERVICE)" || (echo "Usage: make ps-service SERVICE=nom"; exit 1)
	$(COMPOSE) --env-file .env ps $(SERVICE)

# Lister les services disponibles
services: ## Liste tous les noms de services
	$(COMPOSE) --env-file .env config --services
