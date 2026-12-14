#!/bin/sh
# =============================================================================
# Active « Trust Proxy » dans Uptime Kuma sans passer par l'interface.
# Appelé automatiquement par `make up` et `make up-service SERVICE=uptime-kuma`.
#
# Uptime Kuma stocke ce réglage en base (SQLite), pas en variable
# d'environnement. Le serveur relit la valeur à chaud (cache de 60 s) mais
# redémarrer le conteneur garantit une prise en compte immédiate.
# Le module `node:sqlite` est intégré à Node (image Uptime Kuma) : aucune
# bibliothèque externe n'est installée ou importée par ce script.
# Idempotent : ne redémarre que si la valeur change.
# =============================================================================
set -eu

cd "$(dirname "$0")/.."
CONTAINER=uptime-kuma

if ! docker inspect "$CONTAINER" >/dev/null 2>&1; then
    echo "→ Uptime Kuma absent : trust proxy ignoré"
    exit 0
fi

# Attend que la base SQLite existe (créée au premier démarrage).
i=0
while [ "$i" -lt 60 ]; do
    if docker exec "$CONTAINER" test -f /app/data/kuma.db >/dev/null 2>&1; then
        break
    fi
    i=$((i + 1))
    sleep 2
done

if ! docker exec "$CONTAINER" test -f /app/data/kuma.db >/dev/null 2>&1; then
    echo "! Uptime Kuma : /app/data/kuma.db introuvable." >&2
    echo "  Base MariaDB ou conteneur non initialisé : régler Trust Proxy dans l'UI." >&2
    exit 0
fi

set +e
docker exec -i "$CONTAINER" node --no-warnings - <<'NODE'
// Module SQLite intégré à Node (node:sqlite) : aucune dépendance externe.
const { DatabaseSync } = require("node:sqlite");
const db = new DatabaseSync("/app/data/kuma.db");
db.exec("PRAGMA busy_timeout = 5000;");

try {
    const row = db.prepare("SELECT value FROM setting WHERE key = 'trustProxy'").get();
    const current = row ? String(row.value) : "";

    if (current === "true") {
        console.log("déjà actif");
        db.close();
        process.exit(10);
    }

    db.exec(
        "INSERT INTO setting (key, value, type) VALUES ('trustProxy', 'true', 'general') " +
        "ON CONFLICT(key) DO UPDATE SET value = 'true', type = 'general'"
    );
    console.log("activé");
    db.close();
    process.exit(20);
} catch (e) {
    console.error(e.message);
    try {
        db.close();
    } catch (closeError) {
        // La connexion est peut-être déjà fermée.
    }
    process.exit(1);
}
NODE
rc=$?
set -e

case "$rc" in
    10)
        echo "→ Uptime Kuma : trust proxy déjà actif"
        ;;
    20)
        docker restart "$CONTAINER" >/dev/null
        echo "→ Uptime Kuma : trust proxy activé (conteneur redémarré)"
        ;;
    *)
        echo "! Uptime Kuma : impossible de régler trust proxy (voir ci-dessus)" >&2
        ;;
esac
