---
name: create-hub-app
description: Use when the user wants to create or scaffold a new application on the HUB. Full workflow: collect info (slug, name, type, client profile, backend, ports), run create_app.sh (seul point d'entrée, route par backend), execute INITIALISE.py (backend Python uniquement), allocate ports, first boot with health check, and review backend conventions. Triggers on any request involving "créer une app", "nouvelle application", "scaffold une app", "démarrer une app Hub", or "générer une app depuis le template". Also covers the Rust backend variant (`--backend rust` — routé vers le générateur v2 `HUBsocle/INITIALISE.py`, crate axum avec hub-client embarquée, pour proxy/dataplane/haut débit).
argument-hint: 'App requirements (slug, name, type, client profile path, ports)'
---

# Create Hub App

Workflow complet pour créer/scaffolder une nouvelle application sur le Hub POULIDOR depuis le template canonique `HUBapp_TEMPLATE_base`. Hybride : **autonome** sur les phases mécaniques (scaffold, INITIALISE, make, tests), **collaboratif** sur les choix métier (modèles, routes, intégration spécifique).

**Un seul point d'entrée** : `bash scripts/create_app.sh <slug> [--backend rust] [--name "Nom affiché"]`. Le script route vers le générateur adapté — backend **Python** (défaut) : copie du template puis `INITIALISE.py` (Phases B → C) ; backend **Rust** : générateur v2 `HUBsocle/INITIALISE.py`, qui crée l'app clé en main (Phase B → D, **pas de Phase C**).

## Checklist

| Phase | Étape | Autonomie |
|-------|-------|-----------|
| **A** | Collecter les infos de l'app | Guide le user, propose valeurs |
| **B** | Créer avec `create_app.sh` (route par backend : Python → template, Rust → générateur v2) | Autonome |
| **C** | Initialiser avec `INITIALISE.py` (backend Python uniquement — sauté en Rust) | Autonome |
| **D** | Premier boot et healthcheck | Autonome |
| **E** | Vérifier les conventions backend | Information |
| **F** | Transition vers l'intégration métier | Information |

## Phase A — Collecter les informations

Avant de lancer le moindre script, collecte auprès de l'utilisateur :

1. **Slug** : identifiant unique de l'app (`^[a-z][a-z0-9-]*[a-z0-9]$`, min 3 caractères). Exemples : `mon-app`, `factures`, `exemple-app`.
2. **Nom** : nom lisible (ex: « Facturation », « Gestion documentaire »). Backend Rust : donné dès la création via `--name "Nom affiché"` (défaut = slug humanisé, ex. `mon-app` → « Mon App »).
3. **Description** : courte (1-2 phrases).
4. **Type d'app** (`INITIALISE.py` modes) :
   - `client` (défaut) — app livrée à un client. Supporte `--profile fichier.json` pour la fiche client.
   - `tool` — outil interne, config guidée.
   - `other` — saisie manuelle libre.
   - ⚠️ Le mode **auto** (nom d'app en argument positionnel) force type=`tool`.
5. **Ports** (optionnel, laisser vide = allocation automatique par le Hub) :
   - `API_PORT` : backend FastAPI (ex: 9045).
   - `FRONTEND_PORT` : interface React (ex: 4250).
   - Laisser **vide** en général : le Hub alloue automatiquement.
6. **Profil client** (si mode `client`) : chemin vers un fichier JSON structuré au format `docs/client-profile.example.json` dans le template. Contient `app.slug/name/description`, `client.name`, `license.quote_number/quote_date`, `hub.host/api_port/frontend_port`, `ports.api/frontend`.
7. **Backend** (`--backend` de `create_app.sh`) : `python` (défaut) ou `rust` (slug sans `_` : lettres minuscules, chiffres, tirets). Critères de choix par profil :

   | Profil | Backend |
   |--------|---------|
   | Proxy, dataplane, transfert haut débit, taux de requêtes élevé | **Rust** (`--backend rust`) — mémoire prévisible, CPU maîtrisé, footprint < 100 Mo |
   | CRUD métier, apps à forte intégration socle, vélocité dev prioritaire | **Python** (défaut) — goulot = DB/réseau, accès natif au socle, écosystème de skills existant |
   | Engine externe wrappé (Gotenberg, Nominatim…) | **Python** — pattern historique inchangé |

   En cas de doute : **Python** (défaut). Seuils à réévaluer après quelques mois d'apps Rust en usage réel (spéc « Variante Rust » §9). Détails : `HUBsocle/docs/REFERENCE-APP-FINE.md` §9.

Si le user n'a pas de préférence explicite : proposer type=`other`, ports=auto, backend=`python`.

## Phase B — Créer l'app (`create_app.sh`)

```bash
bash scripts/create_app.sh <slug> [--backend rust] [--name "Nom affiché"]
```

**Un seul point d'entrée, deux chemins** — le script route par backend (défaut : `python`) :

| | Backend Python (défaut) | Backend Rust (`--backend rust`) |
|---|---|---|
| Générateur | Template canonique `HUBapp_TEMPLATE_base` → puis **Phase C** | Générateur v2 `HUBsocle/INITIALISE.py` (via `exec` : code de sortie propagé tel quel) |
| Slug | regex `^[a-z][a-z0-9_-]*$` (`_` accepté) | lettres minuscules, chiffres, tirets — **pas de `_`** |
| Garde-fous | submodule `HUBapp_TEMPLATE_base` initialisé (`Makefile` + `backend/`) | `HUBsocle/INITIALISE.py` présent + `python3` |
| Résultat | copie du template dans `APPS/<slug>` (sans `.git`) + overrides `.env` | app complète : **git init** (branche `main`) + commit **0.1.0**, ports API/frontend **détectés libres dans le pool d'allocation du Hub** (9000-9499 / 4200-4699) et subnet détecté libre, `hub-app.yaml` + `depends.yaml` générés |
| Ensuite | Phase C (`python INITIALISE.py`) | directement Phase D (`make sync-env && make up`) |

Commun aux deux chemins, **avant tout effet de bord** : exactement un argument positionnel (le slug) ; refuse si `APPS/<slug>` existe déjà (exit 1) ; `-h`/`--help` → usage, exit 0 ; toute autre option, backend inconnu ou slug invalide → usage/erreur, exit 1 — **rien n'est jamais avalé en silence**. `--name` n'est accepté qu'avec `--backend rust` (côté Python, le nom se saisit dans `INITIALISE.py`). Test de régression : `scripts/tests/test_create_app.sh`.
`--name` doit être suivi d'une valeur **non vide**, ne commençant pas par `-` : `--name ""`, `--name=` ou `--name` sans valeur → usage, exit 1, **avant tout effet de bord** (jamais avalé côté Python, jamais remplacé par le slug humanisé côté Rust) ; seul un `--name` absent déclenche le nom par défaut.

**Chemin Python (défaut) — ce que fait le script** (`scripts/create_app.sh`) :
- Valide le slug (regex `^[a-z][a-z0-9_-]*$`).
- Refuse si `APPS/<slug>` existe déjà.
- **Garde-fou** : vérifie que le submodule `HUBapp_TEMPLATE_base` est initialisé (`Makefile` + `backend/` présents). Sinon, suggère :
  ```bash
  git submodule update --init HUBapp_TEMPLATE_base
  ```
- Copie le template vers `APPS/<slug>` **sans `.git`** (rsync `--exclude '.git'` ou `cp -r` + suppression).
- Ajoute aux `.env` des overrides de chemin (car le Makefile est un niveau plus profond) :
  ```
  HUB_STACK_DIR=../..
  HUB_MCP_SRC=../../hub-mcp/hub_mcp
  ```

**Chemin Rust (`--backend rust`)** : le script exécute `python3 HUBsocle/INITIALISE.py --slug <slug> --name "<nom>" --backend rust --target APPS/<slug>`. Le générateur v2 crée l'app lui-même (arborescence, crate, manifestes Hub, git init + commit `0.1.0`) ; le backend Python du template n'est **pas** copié (pas de `backend/` FastAPI, pas de wrapper `INITIALISE.*`) — seule l'infra commune est reprise (Makefile, nginx, scripts, `ACTIONS`, `.opencode`). Nom affiché : `--name`, sinon le slug humanisé (`mon-app` → « Mon App »). Détail : sous-section « Backend Rust » de la Phase C.

**Points d'attention :**
- Le script est toujours exécuté depuis la racine du méta-repo.
- Si le submodule n'est pas initialisé, `create_app.sh` échoue avec un message clair — ne pas contourner.
- Le script crée `APPS/` si absent (`mkdir -p`).
- Backend Rust : ne lance **pas** `python INITIALISE.py` dans l'app générée — elle est déjà complète, et le `INITIALISE.py` du template rejette de toute façon `--backend`.

**Mode atelier (dev)** : une app se crée toujours dans `APPS/<slug>`. Le bac à sable est un cycle séparé, créé après coup : `./hubctl atelier <slug>` (ou la vue Santé du Hub) démarre un 2e projet compose `<slug>-ws` avec un clone de la DB, piloté par `APPS/<slug>/.workshop.env`. Voir le skill `app-workshop-mover`.

## Phase C — INITIALISE (backend Python uniquement)

```bash
cd APPS/<slug> && python INITIALISE.py [--profile fichier.json] [--clean|--demo]
```

**Ce script est celui du template : backend Python uniquement.** Toute option hors `--profile`, `-y`/`--yes`, `--interactive`, `--force-slug`, `--clean`, `--demo` et le nom positionnel (ou fichier `.json`) est **rejetée** (exit 1) — jamais avalée en silence. En particulier `--backend rust` (ainsi que `--be`, `--api`, `--frontend`, `--fe`) affiche un message qui oriente vers `bash scripts/create_app.sh <slug> --backend rust` / `HUBsocle/INITIALISE.py` ; `--help` affiche l'usage (exit 0). Une app backend Rust **ne passe pas par ici** : elle est entièrement générée en Phase B (cf. « Backend Rust » ci-dessous).

Le script exécute **12 étapes** séquentielles (`HUBapp_TEMPLATE_base/ACTIONS/PYTHON/INITIALISE.py` — un wrapper racine `INITIALISE.py` délègue via `os.execv`) :

| # | Étape | Fichier cible |
|---|-------|---------------|
| 1 | Création `.env` | `.env` (depuis `.env.example`, `APP_VERSION=0.0.1`) |
| 2 | MAJ `.env.example` | `.env.example` |
| 3 | MAJ `docker-compose.yml` | slug, ports fallback |
| 4 | MAJ `Dockerfile.frontend` | ARGs `VITE_*` |
| 5 | MAJ `frontend/index.html` | titre HTML |
| 6 | MAJ `frontend/package.json` | `name` + `version=0.0.1` |
| 7 | **Personnalisation des tests backend** | `backend/tests/*.py` — `APP_SLUG` conftest + motifs `mon-app`/`Mon Application` ; `EXPECTED_TYPE` du test certificat mappé sur le kind |
| 8 | Réinit `VERSION` | `VERSION` → `0.0.1` |
| 9 | Réinit doc | `CHANGELOG.md` + `README.md` |
| 10 | Nettoyage obsolètes | supprime `frontend/config.js` vestige + `__pycache__` |
| 11 | **Certificat Hub** | `hub-app.yaml` — name/slug/description substitués ; kind `tool` → `spec.type: tool`, sinon `business` |
| 12 | Génération `LICENSE.md` | propriétaire client ou générique |

> **Historique** : les étapes ciblant l'ancienne génération (`backend/config.py`,
> `Header.jsx`, `src/config.js`) ont été retirées en 2.38.0 — depuis 2.35.0
> (app fine sur socle) ces fichiers n'existent plus dans le gabarit, et leur
> absence faisait échouer tout scaffold (exit 1, pas de scripts d'action ni
> de self-destruct) pendant 18 jours. Filet E2E ajouté : `backend/tests/test_initialise_e2e.py`.

**Flags importants :**
- `--profile fichier.json` : lit les infos depuis un profil client JSON (format `HUBapp_TEMPLATE_base/docs/client-profile.example.json`). ⚠️ **Seul ne suffit pas** : le récap `confirm_settings()` attend quand même une confirmation stdin → pour un flux réellement non-interactif (agent), ajouter `--yes`.
- `--yes` / `-y` : saute la confirmation du récapitulatif — indispensable en non-interactif.
- `--force-slug <slug>` : override du slug (utile avec `--profile`).
- `--interactive` : force le mode guidé.
- Mode auto : `python INITIALISE.py <nom>` (nom positionnel) — crée l'app sans questions mais **force type=`tool`**.
- `--clean` (défaut) : nettoie le contenu de démonstration (modèles `Item`/`TestData`, routes `items.py`/`test_data.py`, composants frontend de démo). Produit un squelette minimal prêt à développer.
- `--demo` : garde le contenu de démo pour explorer/exemple.
- ⚠️ `--backend` (quel que soit le backend) : **rejeté** (exit 1) — le backend se choisit à la création, pas ici : `bash scripts/create_app.sh <slug> --backend rust` (cf. sous-section ci-dessous).

### Backend Rust (`--backend rust`) — générateur v2

Une app backend Rust **ne passe pas par le `INITIALISE.py` du template** : les
12 étapes ci-dessus décrivent le backend **Python**. Elle est créée en une
seule commande, en Phase B :

```bash
bash scripts/create_app.sh <slug> --backend rust [--name "Nom affiché"]
```

`create_app.sh` route (`exec`) vers le **générateur v2** —
`HUBsocle/INITIALISE.py` — qui crée l'app lui-même dans `APPS/<slug>` puis
rend la main : **aucune Phase C**, enchaîner directement sur la Phase D
(`make sync-env && make up`). Ce que produit le générateur :

- **Manifestes Hub générés à la racine** (l'app naît visible du catalogue
  « Apps GitHub » du Hub et déployable via l'UI Hub) :
  - `hub-app.yaml` — certificat Hub (schéma `hub.poulidor/v1`) :
    `name`/`slug`/`description`, `spec.type: business`,
    `spec.healthCheck: /api/health`. `metadata.repository` est généré en
    commentaire : le renseigner après création du dépôt GitHub (cross-checké
    par le Hub).
  - `depends.yaml` — dépendances inter-apps (`depends_on: []`), poussé au Hub
    à l'enregistrement ; y déclarer les apps appelées.
- **`.env`** : non généré — créé par `make sync-env` depuis `.env.example`
  (ports, subnet), puis build et démarrage par `make up`. Variables
  spécifiques au backend Rust : `BACKEND_KIND=rust`, `APP_HUB_CLIENT_VERSION`
  (version de la crate embarquée), `APP_SOCLE_TARGET` (version socle visée).
- **Git** : `git init -b main` + commit `0.1.0`. **Ports** : API, frontend
  (+ HTTPS) et subnet détectés libres à la génération (aucun réseau) — les ports
  restent dans le **pool d'allocation du Hub** (API 9000-9499, frontend 4200-4699) :
  `make sync-env` les réconcilie avec le Hub (hors pool ⇒ 409 bloquant).
- **`backend/`** : crate Rust (`main.rs` + routes métier) dépendant de
  `backend/hub-client/` — la crate `hub-client` (contrat Hub, parité stricte
  `hub_socle`) est **embarquée par copie** + `Cargo.lock` committé (build
  reproductible). Squelette de référence : `HUBsocle/rust/app-skeleton`.
- **`Dockerfile.backend`** : multi-stage (`rust:1-slim` builder →
  `bookworm-slim` runtime, binaire strippé) au lieu de
  `FROM poulidor/socle-api` ; contexte de build = racine de l'app,
  `depends.yaml` embarqué dans l'image.
- **Makefile patché** : `make sync-env` appelle d'abord
  `scripts/sync_hub_client.py` (aligne `APP_HUB_CLIENT_VERSION` sur la crate
  embarquée — divergence → première commande en échec avec message
  actionnable, rebuild image requis, la suivante passe) ; `make test` →
  `cargo test` — **toolchain Rust requise sur le poste** (l'image runtime ne
  contient pas de toolchain de test : pas de pytest Docker, pas de couverture
  v1). Référence des tests : les tests miroir de
  `HUBsocle/rust/app-skeleton`.
- **Identique au backend Python** : infra (compose durci, nginx, scripts,
  ACTIONS), frontend React (`@poulidor/hub-socle` + HUBCSS), migrations SQL
  (auto-appliquées, `schema_migrations` partagée), contrat Hub (register,
  JWKS, M2M, outbox, backup format coffre). Limites v1 : pas de `cert_sync`,
  pas de runner de validation canari — cf. `HUBsocle/docs/REFERENCE-APP-FINE.md` §9.
- **Filet de parité** : suite de contrat `HUBsocle/tests/contract/`
  (`make test-contract` dans HUBsocle, `CONTRACT_BASE_URL` +
  `CONTRACT_ADMIN_TOKEN`) ; matrice de compatibilité
  `HUBsocle/rust/CHANGELOG.md`. La mise à jour d'une app Rust passe par
  `sync_hub_client.py` + matrice (pas par `migrate-app-to-socle`).
- Les conventions **Phase E** ci-dessous sont spécifiques au backend Python ;
  une app Rust suit les conventions du workspace `HUBsocle/rust/` (tests
  miroir `app-skeleton`).

Après succès du `INITIALISE.py` (backend Python), `INITIALISE.{py,sh,bat}` est **auto-supprimé** (self-destruct) ainsi que les scripts d'initialisation dans `ACTIONS/`. Les scripts d'action (`START`, `STOP`, `RESTART`, `LOGS`, etc.) sont générés dans `ACTIONS/PYTHON/`, `ACTIONS/LINUX/`, `ACTIONS/WINDOWS/`. Côté générateur v2 (backend Rust), aucun wrapper `INITIALISE.*` ni `MAJ.sh` n'est copié : rien à auto-supprimer — et surtout **ne pas relancer le `INITIALISE.py` du template sur une app v2**.

**Certificat Hub (étape 11)** : l'app générée naît avec un `hub-app.yaml` valide à sa racine (schéma `hub.poulidor/v1`) — c'est lui qui rend l'app **visible dans le catalogue « Apps GitHub » du Hub** (Hub_base ≥ 3.94 ; sans manifeste valide, le repo est masqué et refusé à l'ajout, sauf bypass admin). Après création du dépôt GitHub, renseigner le champ optionnel `metadata.repository` (cross-checké par le Hub). Contrat détaillé : `HUB_base/docs/superpowers/specs/2026-11-16-github-apps-certification-design.md`.

**Environnement opencode embarqué** : l'app scaffoldée est immédiatement un environnement Jellycode autonome — `opencode.json` (`default_agent: jellycode`, plugin `superpowers` pinné, MCP `hub`), `.opencode/agent/jellycode.md` et les **skills app** (`.opencode/skills/`) sont copiés tels quels du template par `create_app.sh`. `INITIALISE.py` ne les modifie pas (aucun conflit). Pour le mettre à jour plus tard : `make sync-hub-tooling` (MCP + plugin) et le skill `migrate-app-template` (skills + persona).

## Phase D — Premier boot

```bash
cd APPS/<slug>
make sync-env        # Crée/complète le .env (depuis .env.example) et alloue les ports via le Hub
make up              # Build + démarrage en mode prod
make health          # Vérifie GET /api/health
```

- **App backend Rust (générateur v2)** : `make sync-env && make up`, puis `make health`. Le `.env` n'existe pas après la génération — c'est `make sync-env` qui le crée depuis `.env.example`. `make dev` est cassé sur les apps v2 (dette connue) : utiliser `make up`.
- **App backend Python (template + INITIALISE)** : idem, ou `make dev` à la place de `make up` pour développer avec hot-reload.

**Étape D.1 — Allocation des ports** (`make sync-env`)
La cible Makefile orchestre plusieurs scripts :
1. `ACTIONS/PYTHON/sync_hub_host.py` — découverte/synchro du `HUB_HOST`.
2. `ACTIONS/PYTHON/allocate_ports.py` (97 lignes) :
   - Si `API_PORT`/`FRONTEND_PORT`/`APP_SUBNET` sont vides dans `.env`, fait `POST http://{HUB_HOST}:{HUB_API_PORT}/api/apps/allocate-ports` avec `{slug, host}`.
   - Écrit dans `.env` les valeurs **reçues du Hub** : `API_PORT`, `FRONTEND_PORT`, `FRONTEND_HTTPS_PORT`, `APP_SUBNET`.
   - Idempotent : même slug+host = mêmes valeurs (skip seulement si `API_PORT`, `FRONTEND_PORT` **et** `APP_SUBNET` sont déjà définis).
3. La cible Makefile calcule ensuite les **dérivés locaux** :
   - `FRONTEND_HTTPS_PORT = FRONTEND_PORT + 1` (si absent — c'est le Makefile qui le recalcule, pas `allocate_ports.py`).
   - `APP_VERSION` depuis `VERSION`.

**Étape D.2 — Démarrage**
```bash
make dev     # docker compose -f docker-compose.yml -f docker-compose.dev.yml up --build -d
             # Rebuild + hot-reload + HMR, logs foreground
make up      # mode prod — bascule HTTPS selon HTTPS_ENABLED :
             #   HTTPS_ENABLED != "false" → generate-ssl.sh + docker-compose.https.yml up -d (défaut flotte)
             #   HTTPS_ENABLED = "false"  → docker compose up -d (HTTP pur)
```
Choix : `make dev` (backend Python) pour développer avec hot-reload, `make up` pour un démarrage en mode prod (seul choix sur une app générée par le v2). (Le bac à sable atelier est un cycle séparé : `./hubctl atelier <slug>`, cf. skill `app-workshop-mover`.)

**Étape D.3 — Healthcheck**
```bash
make health             # UN SEUL curl /api/health (pas de retry intégré) — relancer à la main
                        # tant que le boot n'est pas terminé, ou surveiller `make logs-api`
make logs-api           # Vérifie "Application startup complete"
```

Signatures d'échec au boot (tableau de diagnostic `verify-feature SKILL.md:50-57`) :

| Log fragment | Cause probable | Action |
|--------------|----------------|--------|
| `bind: address already in use` | Collision port | Changer `API_PORT`/`FRONTEND_PORT` dans `.env` |
| `psycopg.OperationalError` | Postgres pas prêt | Vérifier `POSTGRES_*`, `make logs-db` |
| `relation "..." does not exist` | Migration non exécutée | Voir `backend/migrations/` |
| `ImportError` | Dépendance manquante | Ajouter à `backend/requirements.txt`, rebuild |
| Pydantic `ValidationError` | Schéma/modèle mismatch | Réconcilier `models.py` et `schemas.py` |
| `RuntimeError: Hub auth ...` | `HUB_*` env manquant ou Hub injoignable | Vérifier `.env`, `HUB_HOST` |

**Ne pas avancer si le healthcheck échoue.** Le boot doit être 100% propre avant de passer à la suite.

## Phase E — Conventions backend critiques

Rappeler au développeur ces conventions **obligatoires** du template. Sources de vérité (le README ne les documente plus) :

| Règle | Détail | Référence |
|-------|--------|-----------|
| `DateTime(timezone=True)` | Obligatoire côté SQLAlchemy ORM | `backend/models.py` |
| `TIMESTAMPTZ` | Obligatoire dans les migrations SQL | `backend/migrations/001_fix_datetime_timezone.sql` |
| `TZ=UTC` | Obligatoire dans le conteneur Postgres | `docker-compose.yml` |
| `datetime.now(timezone.utc)` | Obligatoire en Python (jamais `datetime.utcnow()`) | `backend/hub_auth.py`, `backend/main.py` |
| SSE `?token=JWT` | Obligatoire — `EventSource` ne supporte pas les headers HTTP | `frontend/src/context/AuthContext.jsx` |
| Refresh proactif | 2 min avant expiration (`expiresIn - 120`, TTL 15 min) | `frontend/src/context/AuthContext.jsx` |
| `ExpiredSignatureError` | Jamais avalé dans `hub_auth` (re-raise) | `backend/hub_auth.py` |

**Migrations SQL** : convention `NNN_description.sql`, exécutées par le runner dans `backend/database.py` (enregistre le préfixe dans `schema_migrations`, savepoint par statement). Documentation : `.github/instructions/migrations-sql.instructions.md`.

## Phase F — Transition vers l'intégration métier

L'app tourne. Pour la suite du développement :

| Besoin | Skill à charger |
|--------|-----------------|
| Faire communiquer deux apps | `hub-m2m-communication` |
| Envoyer des notifications aux utilisateurs | `hub-notifications` |
| Piloter/observer le Hub | `hub-mcp-usage` |
| Créer une page CRUD React | `frontend-crud-page` |
| Vérifier après une modif | `verify-feature` (skill app) |
| Rétrofitter la messagerie sur une app existante | `hub-notifications` (couvre le rétrofit) + `HUBapp_TEMPLATE_base/docs/HUB_MESSAGES.md` |

## Références

| Réf | Chemin |
|-----|--------|
| Template | `HUBapp_TEMPLATE_base/` |
| Version template | `HUBapp_TEMPLATE_base/VERSION` (à lire, ne jamais coder en dur) |
| Script création (seul point d'entrée, route par backend) | `scripts/create_app.sh` · test `scripts/tests/test_create_app.sh` |
| INITIALISE (template — backend Python uniquement) | `HUBapp_TEMPLATE_base/ACTIONS/PYTHON/INITIALISE.py` |
| INITIALISE v2 (backend Rust, apps fines sur socle) | `HUBsocle/INITIALISE.py` |
| Profil client exemple | `HUBapp_TEMPLATE_base/docs/client-profile.example.json` |
| README template | `HUBapp_TEMPLATE_base/README.md` |
| Conventions backend | fichiers sources du tableau Phase E (models, migrations, compose, AuthContext, hub_auth) |
| Messagerie Hub | `HUBapp_TEMPLATE_base/docs/HUB_MESSAGES.md` |
| Migrations SQL | `HUBapp_TEMPLATE_base/.github/instructions/migrations-sql.instructions.md` |
| Variante Rust | `HUBsocle/docs/REFERENCE-APP-FINE.md` (§9) · `HUBsocle/rust/CHANGELOG.md` (matrice de compat) · `HUBsocle/tests/contract/` (suite de contrat) |
| Workshop mover | `.opencode/skills/app-workshop-mover/SKILL.md` |
