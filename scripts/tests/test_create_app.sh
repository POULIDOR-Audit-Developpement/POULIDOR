#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 POULIDOR Audit & Développement (Valérian Poulidor)

# test_create_app.sh — scripts/create_app.sh : UN point d'entrée, deux chemins,
# UNE commande.
#
#   bash scripts/create_app.sh <slug> [--backend python|rust] [--name "Nom affiché"] [--tool] [--no-init]
#
# - backend python (défaut) : copie du template (sans .git ni artefacts locaux)
#   + INITIALISE.py lancé PAR LE SCRIPT en mode auto zéro question (--yes
#   --force-slug), overrides .env ajoutés APRÈS succès (INITIALISE réécrit
#   .env), retour arrière (dossier retiré, code propagé) si INITIALISE échoue
#   (cas 1, 11, 15, 17) ; --no-init = copie sans INITIALISE, ancien message
#   final (cas 16).
# - backend rust : exec du générateur v2 (HUBsocle/INITIALISE.py) — argv exact
#   (cas 2, 3, 9), code de sortie propagé (cas 8), chemin inchangé.
# - slug unifié les deux chemins ; tout refus avant tout effet de bord (cas
#   4 à 7, 10, 12 à 14, 17 à 21).
#
# Plan « Création d'app : Python ou Rust ? » (Track M, tâche M1) :
#   (1) <slug> seul → INITIALISE appelé, .env prêt            → cas 1, 1b, 1ter
#   (2) --name "Mon App" <slug> → exit 0 (ancien cas 11 inversé) → cas 11
#   (3) --tool transmis ; refusé avec rust                    → cas 15
#   (4) bad_slug / ab → exit 1 sans copie (les deux backends)  → cas 7
#   (5) failme → exit 3, APPS/failme absent                    → cas 17a
#   (6) INITIALISE exit 0 sans auto-suppression → exit 1       → cas 17b, 17c
#   (7) PATH sans python3 → exit 1, rien copié (python aussi)  → cas 14c
#   (8) Rust inchangé                                         → cas 2, 3, 8, 9, 2bis, 14a, 14b
#   (9) --no-init → copie sans INITIALISE ; refusé avec rust   → cas 16
# Compléments : 1bis (--backend python explicite) · 2ter (nom humanisé,
#   Python) · 4 backend inconnu · 5 sans argument · 6 APPS/<slug> existant ·
#   10 --help · 12 option inconnue · 13 zéro/deux positionnels · 14d-f garde-fous
#   du chemin Python · 18-21 option fournie sans valeur valable.
# Revue de branche : 22 post-condition sur le certificat Hub (template ancien :
#   `type: tool` livré sans --tool → retour arrière) · 23 slug avec saut de
#   ligne · 24 overrides .env impossibles à ajouter (échec explicite, app
#   conservée) · 17d indice de relance tel que fourni · 25 --name avec
#   caractères spéciaux.
# Contre-revue : 26 --name refusé avec guillemet double, antislash ou saut de
#   ligne · 27 post-condition tolérante à l'indentation et aux guillemets.
#
# Lancement : bash scripts/tests/test_create_app.sh
# Fixture : faux méta-repo en dossier temporaire (<TMP>/meta) avec le script
# sous test copié dans scripts/ ; template réduit (Makefile, backend/main.py,
# .env.example — pas de .env, comme le vrai) doublé d'artefacts locaux (.git,
# .worktrees, __pycache__, .pytest_cache, node_modules, dist) ; à la place du
# générateur v2 et du INITIALISE du template, deux stubs Python qui tracent
# leurs argv (un par ligne) dans <TMP>/argv.txt : le v2 ses seuls arguments,
# INITIALISE le nom du script puis les arguments.
set -euo pipefail

SCRIPT_UNDER_TEST="$(cd "$(dirname "$0")/.." && pwd)/create_app.sh"

TMP="$(mktemp -d /tmp/create-app-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "❌ FAIL: $*" >&2; exit 1; }
pass() { echo "✅ $*"; }

# ── Fixture ──────────────────────────────────────────────────────────────────
META="$TMP/meta"
APPS="$META/APPS"
TEMPLATE="$META/HUBapp_TEMPLATE_base"

mkdir -p "$META/scripts" "$TEMPLATE/backend" "$TEMPLATE/ACTIONS/PYTHON" "$META/HUBsocle"
cp "$SCRIPT_UNDER_TEST" "$META/scripts/create_app.sh"
echo "# MAKEFILE-TEMPLATE" > "$TEMPLATE/Makefile"
echo "# MAIN-TEMPLATE" > "$TEMPLATE/backend/main.py"
# Comme le vrai template : un .env.example, pas de .env (c'est INITIALISE qui
# crée le .env).
printf 'APP_SLUG=mon-app\nAPP_NAME=Mon Application\n' > "$TEMPLATE/.env.example"
# Certificat Hub du template (forme réelle : slug et type indentés de 2 espaces).
cat > "$TEMPLATE/hub-app.yaml" <<'EOF'
apiVersion: hub.poulidor/v1
kind: HubApp
metadata:
  name: Mon Application
  slug: mon-app
  description: Template d'application avec authentification Hub
spec:
  type: business
  healthCheck: /api/health
EOF
# Artefacts locaux du template (jamais suivis par git) : à ne pas copier.
mkdir -p "$TEMPLATE/frontend/node_modules" "$TEMPLATE/frontend/dist" \
  "$TEMPLATE/.worktrees" "$TEMPLATE/__pycache__" "$TEMPLATE/.pytest_cache" "$TEMPLATE/.git"
echo "x" > "$TEMPLATE/frontend/node_modules/x.js"
echo "x" > "$TEMPLATE/frontend/dist/index.html"
echo "x" > "$TEMPLATE/.worktrees/x"
echo "x" > "$TEMPLATE/__pycache__/x.pyc"
echo "x" > "$TEMPLATE/.pytest_cache/x"
echo "gitdir: x" > "$TEMPLATE/.git/config"

# Lanceur racine : même mécanisme que le vrai template (os.execv vers la cible).
cat > "$TEMPLATE/INITIALISE.py" <<'PY'
#!/usr/bin/env python3
import os
import sys
from pathlib import Path

target = Path(__file__).resolve().parent / "ACTIONS" / "PYTHON" / "INITIALISE.py"
os.execv(sys.executable, [sys.executable, str(target), *sys.argv[1:]])
PY
echo "# wrapper .sh" > "$TEMPLATE/INITIALISE.sh"

cat > "$TEMPLATE/ACTIONS/PYTHON/INITIALISE.py" <<'PY'
#!/usr/bin/env python3
# Stub du INITIALISE du template (ACTIONS/PYTHON/INITIALISE.py) — test uniquement.
# 1. trace ses argv dans <TMP>/argv.txt : nom du script puis un argument par
#    ligne (comme invoqué : `python3 INITIALISE.py …`) ;
# 2. réécrit .env depuis .env.example avec APP_SLUG=<--force-slug> (ce que fait
#    create_env_file : un .env existant est remplacé) ;
# 3. s'auto-supprime — lui-même + lanceurs INITIALISE.py / INITIALISE.sh de la
#    racine, comme _self_destruct — sauf variante :
#      <TMP>/stub-sans-auto-suppression        : ne supprime rien, sort 0
#      <TMP>/stub-sans-auto-suppression-racine : laisse le lanceur racine
# 4. sort 0 — ou 3 quand le slug imposé vaut `failme` (propagation du code).
import sys
from pathlib import Path

argv = sys.argv[1:]
here = Path(__file__).resolve()   # <TMP>/meta/APPS/<slug>/ACTIONS/PYTHON/INITIALISE.py
root = here.parents[2]            # racine de l'app
tmp = here.parents[5]             # <TMP>
(tmp / "argv.txt").write_text("".join(a + "\n" for a in [here.name, *argv]), encoding="utf-8")

slug = argv[argv.index("--force-slug") + 1]
content = (root / ".env.example").read_text(encoding="utf-8")
(root / ".env").write_text(content.replace("APP_SLUG=mon-app", f"APP_SLUG={slug}"), encoding="utf-8")

# Certificat Hub (comme update_hub_app_manifest) : slug imposé, type `tool` avec
# --tool (template ≥ 2.41.0), `business` sinon. Variantes :
#   <TMP>/stub-template-ancien  : type `tool` même sans --tool (template < 2.41.0)
#   <TMP>/stub-tool-ignore      : type `business` même avec --tool
#   <TMP>/stub-sans-certificat  : hub-app.yaml supprimé
#   <TMP>/stub-certificat-guillemets : type entre guillemets (« type: "…" »)
#   <TMP>/stub-certificat-indent4    : type indenté de 4 espaces
manifest = root / "hub-app.yaml"
content = manifest.read_text(encoding="utf-8").replace("slug: mon-app", f"slug: {slug}")
if "--tool" in argv:
    kind = "business" if (tmp / "stub-tool-ignore").exists() else "tool"
else:
    kind = "tool" if (tmp / "stub-template-ancien").exists() else "business"
line = f"type: {kind}"
if (tmp / "stub-certificat-guillemets").exists():
    line = f'type: "{kind}"'
content = content.replace("type: business", line)
if (tmp / "stub-certificat-indent4").exists():
    content = content.replace("\n  type: ", "\n    type: ")
manifest.write_text(content, encoding="utf-8")
if (tmp / "stub-sans-certificat").exists():
    manifest.unlink()
#   <TMP>/stub-env-lecture-seule : .env en lecture seule (ajout impossible)
if (tmp / "stub-env-lecture-seule").exists():
    (root / ".env").chmod(0o444)

if not (tmp / "stub-sans-auto-suppression").exists():
    targets = [root / "INITIALISE.sh", here]
    if not (tmp / "stub-sans-auto-suppression-racine").exists():
        targets.insert(0, root / "INITIALISE.py")
    for target in targets:
        target.unlink()
sys.exit(3 if slug == "failme" else 0)
PY

cat > "$META/HUBsocle/INITIALISE.py" <<'PY'
#!/usr/bin/env python3
# Stub du générateur v2 (HUBsocle/INITIALISE.py) — test uniquement.
# Trace ses argv (un par ligne) dans <TMP>/argv.txt, crée le dossier --target,
# sort 0 — ou 7 quand le slug vaut `failme` (propagation du code de sortie).
import sys
from pathlib import Path

argv = sys.argv[1:]
tmp = Path(__file__).resolve().parents[2]          # <TMP>/meta/HUBsocle → <TMP>
(tmp / "argv.txt").write_text("".join(a + "\n" for a in argv), encoding="utf-8")
for i, arg in enumerate(argv):
    if arg == "--target":
        Path(argv[i + 1]).mkdir(parents=True, exist_ok=True)
sys.exit(7 if "--slug" in argv and argv[argv.index("--slug") + 1] == "failme" else 0)
PY

# ── Helpers ──────────────────────────────────────────────────────────────────

# Chaque cas repart d'un APPS/ absent, d'une trace de stub absente et des
# variantes de stub désactivées.
reset() {
  rm -rf "$APPS" "$TMP/argv.txt" "$TMP/stub-sans-auto-suppression" "$TMP/stub-sans-auto-suppression-racine" \
    "$TMP/stub-template-ancien" "$TMP/stub-tool-ignore" "$TMP/stub-sans-certificat" "$TMP/stub-env-lecture-seule" \
    "$TMP/stub-certificat-guillemets" "$TMP/stub-certificat-indent4"
}

# run <args…> : exécute le script depuis la racine du faux méta-repo.
# RC = code de sortie, OUT = sortie cumulée (stdout + stderr).
run() {
  set +e
  OUT="$(cd "$META" && bash scripts/create_app.sh "$@" 2>&1)"
  RC=$?
  set -e
}

# bin_with <dossier> <outil…> : PATH réduit aux seuls outils listés (symlinks).
bin_with() { # bin_with <dossier> <outil…>
  local dir="$1" tool
  shift
  mkdir -p "$dir"
  for tool in "$@"; do ln -sf "$(command -v "$tool")" "$dir/$tool"; done
}

# run_path <dossier> <args…> : comme run, avec PATH réduit à <dossier>.
run_path() { # run_path <dossier> <args…>
  local dir="$1"
  shift
  set +e
  OUT="$(cd "$META" && PATH="$dir" "$BASH" scripts/create_app.sh "$@" 2>&1)"
  RC=$?
  set -e
}

# Affiche un échec avec le code obtenu et la sortie du script.
fail_rc() { # fail_rc <attendu>
  fail "$DESC : exit $RC, attendu $1."$'\n'"--- sortie du script ---"$'\n'"$OUT"
}

# expect_usage : la sortie est bien l'usage.
expect_usage() { grep -q '^Usage: ' <<< "$OUT" || fail "$DESC : usage non affiché."$'\n'"$OUT"; }

# expect_option_error <option> : le message d'erreur lui-même nomme l'option.
expect_option_error() { grep -q "^❌ .*$1" <<< "$OUT" || fail "$DESC : pas de message d'erreur nommant $1."$'\n'"$OUT"; }

# expect_no_side_effect : ni APPS/<slug> ni appel d'un stub (générateur v2 ou
# INITIALISE), ni APPS/ créé.
expect_no_side_effect() { # expect_no_side_effect <slug>
  [ ! -e "$APPS/$1" ] || fail "$DESC : APPS/$1 créé malgré l'erreur."
  [ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub (générateur v2 ou INITIALISE) a été appelé malgré l'erreur."
  [ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré l'erreur."
}

# expect_stub_argv : le stub a été appelé avec exactement ces argv.
expect_stub_argv() { # expect_stub_argv <args…>
  local expected="" a
  for a in "$@"; do expected+="$a"$'\n'; done
  [ -f "$TMP/argv.txt" ] || fail "$DESC : stub non appelé (générateur v2 ou INITIALISE)."$'\n'"$OUT"
  [ "$(cat "$TMP/argv.txt")" = "${expected%$'\n'}" ] \
    || fail "$DESC : argv du stub inattendus.
    attendu : $*
    obtenu  : $(tr '\n' ' ' < "$TMP/argv.txt")"
}

# expect_initialise_argv <args…> : INITIALISE (stub) appelé avec exactement ces
# arguments, dans cet ordre.
expect_initialise_argv() { expect_stub_argv INITIALISE.py "$@"; }

# expect_copied <slug> : le template est copié, contenu conservé.
expect_copied() { # expect_copied <slug>
  [ -f "$APPS/$1/Makefile" ] || fail "$DESC : APPS/$1/Makefile absent."
  grep -q '^# MAKEFILE-TEMPLATE$' "$APPS/$1/Makefile" || fail "$DESC : Makefile copié sans le contenu du template."
  [ -f "$APPS/$1/backend/main.py" ] || fail "$DESC : APPS/$1/backend/main.py absent."
}

# expect_no_artifacts <slug> : ni .git ni artefacts locaux du template.
expect_no_artifacts() { # expect_no_artifacts <slug>
  local rel
  for rel in .git .worktrees __pycache__ .pytest_cache frontend/node_modules frontend/dist; do
    [ ! -e "$APPS/$1/$rel" ] || fail "$DESC : APPS/$1/$rel copié depuis le template (artefact local)."
  done
}

# Les deux INITIALISE.py de l'app : le lanceur racine et la cible.
INITIALISE_FILES=(INITIALISE.py ACTIONS/PYTHON/INITIALISE.py)

expect_initialise_gone() { # expect_initialise_gone <slug>
  local rel
  for rel in "${INITIALISE_FILES[@]}"; do
    [ ! -e "$APPS/$1/$rel" ] || fail "$DESC : APPS/$1/$rel toujours présent — INITIALISE ne s'est pas auto-supprimé."
  done
}

expect_initialise_kept() { # expect_initialise_kept <slug>
  local rel
  for rel in "${INITIALISE_FILES[@]}"; do
    [ -f "$APPS/$1/$rel" ] || fail "$DESC : APPS/$1/$rel absent — INITIALISE ne doit pas être lancé ni supprimé."
  done
}

# count_env <motif ancré> <fichier> : nombre de lignes matchant le motif.
count_env() { grep -c "$1" "$2" || true; }

# expect_env_ready <slug> : .env réécrit par INITIALISE (APP_SLUG=<slug>, une
# seule fois) puis les overrides de chemin, une fois chacun, APRÈS.
expect_env_ready() { # expect_env_ready <slug>
  local env="$APPS/$1/.env" n l_slug l_stack
  [ -f "$env" ] || fail "$DESC : APPS/$1/.env absent."
  n="$(count_env '^APP_SLUG=' "$env")"
  if [ "$n" -ne 1 ] || ! grep -q "^APP_SLUG=$1\$" "$env"; then
    fail "$DESC : .env sans APP_SLUG=$1 unique — INITIALISE n'a pas réécrit .env ?"$'\n'"$(cat "$env")"
  fi
  n="$(count_env '^HUB_STACK_DIR=' "$env")"
  if [ "$n" -ne 1 ] || ! grep -q '^HUB_STACK_DIR=\.\./\.\.$' "$env"; then
    fail "$DESC : HUB_STACK_DIR=../.. attendu une seule fois dans .env ($n trouvé(s) : écrasé par INITIALISE ? doublon ?)."$'\n'"$(cat "$env")"
  fi
  n="$(count_env '^HUB_MCP_SRC=' "$env")"
  if [ "$n" -ne 1 ] || ! grep -q '^HUB_MCP_SRC=\.\./\.\./hub-mcp/hub_mcp$' "$env"; then
    fail "$DESC : HUB_MCP_SRC=../../hub-mcp/hub_mcp attendu une seule fois dans .env ($n trouvé(s))."$'\n'"$(cat "$env")"
  fi
  l_slug="$(awk '/^APP_SLUG=/{print NR; exit}' "$env")"
  l_stack="$(awk '/^HUB_STACK_DIR=/{print NR; exit}' "$env")"
  [ "$l_stack" -gt "$l_slug" ] \
    || fail "$DESC : overrides ajoutés AVANT la réécriture de .env par INITIALISE (APP_SLUG l.$l_slug, HUB_STACK_DIR l.$l_stack)."
}

# expect_env_overrides_only <slug> : .env réduit aux overrides de chemin, une
# fois chacun (chemin --no-init : le template n'a pas de .env).
expect_env_overrides_only() { # expect_env_overrides_only <slug>
  local env="$APPS/$1/.env" n
  [ -f "$env" ] || fail "$DESC : APPS/$1/.env absent."
  n="$(count_env '^HUB_STACK_DIR=\.\./\.\.$' "$env")"
  [ "$n" -eq 1 ] || fail "$DESC : HUB_STACK_DIR=../.. attendu une seule fois dans .env ($n trouvé(s))."$'\n'"$(cat "$env")"
  n="$(count_env '^HUB_MCP_SRC=\.\./\.\./hub-mcp/hub_mcp$' "$env")"
  [ "$n" -eq 1 ] || fail "$DESC : HUB_MCP_SRC=../../hub-mcp/hub_mcp attendu une seule fois dans .env ($n trouvé(s))."$'\n'"$(cat "$env")"
}

# seed_voisine : une app voisine préexistante — le retour arrière ne doit
# jamais toucher à autre chose que APPS/<slug>.
seed_voisine() {
  mkdir -p "$APPS/voisine"
  echo "# MAKEFILE-VOISINE" > "$APPS/voisine/Makefile"
}

# expect_rollback <slug> <motif> : INITIALISE a échoué (motif = fragment du
# message d'échec) → message explicite, dossier retiré, app voisine intacte.
expect_rollback() { # expect_rollback <slug> <motif>
  grep -q "$2" <<< "$OUT" || fail "$DESC : message « $2 » absent."$'\n'"$OUT"
  grep -q "retour arrière" <<< "$OUT" || fail "$DESC : message « retour arrière » absent."$'\n'"$OUT"
  [ ! -e "$APPS/$1" ] || fail "$DESC : APPS/$1 toujours présent — pas de retour arrière (relance impossible)."
  [ -f "$APPS/voisine/Makefile" ] || fail "$DESC : APPS/voisine/Makefile disparu — le retour arrière doit ne toucher que APPS/$1."
}

# expect_certificat <slug> <type> : certificat Hub de l'app livrée — slug imposé
# et type attendu (business, ou tool avec --tool).
expect_certificat() { # expect_certificat <slug> <type>
  local manifest="$APPS/$1/hub-app.yaml"
  [ -f "$manifest" ] || fail "$DESC : APPS/$1/hub-app.yaml absent."
  grep -q "^  slug: $1\$" "$manifest" || fail "$DESC : hub-app.yaml sans « slug: $1 »."$'\n'"$(cat "$manifest")"
  grep -q "^  type: $2\$" "$manifest" || fail "$DESC : hub-app.yaml sans « type: $2 »."$'\n'"$(cat "$manifest")"
}

# ── Cas 1 : <slug> seul → INITIALISE lancé par le script, app prête ─────────
DESC="cas 1 : <slug> seul → chemin Python"
reset
run foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv Foo --yes --force-slug foo
expect_copied foo
expect_no_artifacts foo
expect_initialise_gone foo
expect_env_ready foo
grep -q 'cd APPS/foo && make sync-env && make up' <<< "$OUT" || fail "$DESC : message final « make sync-env && make up » absent."$'\n'"$OUT"
pass "cas 1 — <slug> seul : INITIALISE lancé par le script (--yes --force-slug foo), .env réécrit + overrides une fois chacun, INITIALISE auto-supprimé, artefacts non copiés, message final"

# 1b : les overrides survivent à la réécriture de .env par INITIALISE.
DESC="cas 1b : overrides ajoutés APRÈS la réécriture de .env"
reset
run foo
[ "$RC" -eq 0 ] || fail_rc 0
[ "$(awk '/^APP_SLUG=/{print NR; exit}' "$APPS/foo/.env")" -lt "$(awk '/^HUB_STACK_DIR=/{print NR; exit}' "$APPS/foo/.env")" ] \
  || fail "$DESC : HUB_STACK_DIR précède APP_SLUG dans .env."$'\n'"$(cat "$APPS/foo/.env")"
pass "cas 1b — .env : APP_SLUG=foo (INITIALISE) puis HUB_STACK_DIR / HUB_MCP_SRC (create_app.sh), dans cet ordre"

# 1ter : même chemin sans rsync dans PATH → fallback cp -r + nettoyage.
DESC="cas 1ter : <slug> seul, chemin Python sans rsync (fallback cp -r)"
reset
bin_with "$TMP/bin-sans-rsync" dirname grep mkdir cp find rm cat python3
run_path "$TMP/bin-sans-rsync" foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv Foo --yes --force-slug foo
expect_copied foo
expect_no_artifacts foo
expect_initialise_gone foo
expect_env_ready foo
pass "cas 1ter — sans rsync : fallback cp -r retire .git et les artefacts locaux, même résultat"

# 1bis : forme explicite --backend python = même chemin que <slug> seul.
DESC="cas 1bis : --backend python <slug> → chemin Python"
reset
run --backend python bar
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv Bar --yes --force-slug bar
expect_env_ready bar
pass "cas 1bis — --backend python explicite : même chemin que <slug> seul"

# 2ter : nom par défaut = slug humanisé, côté Python aussi.
DESC="cas 2ter : mon-app (nom par défaut humanisé, chemin Python)"
reset
run mon-app
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv "Mon App" --yes --force-slug mon-app
expect_env_ready mon-app
pass "cas 2ter — sans --name (Python) : nom affiché = slug humanisé (mon-app → Mon App)"

# ── Cas 2 : --backend rust → générateur v2, argv exact ──────────────────────
DESC="cas 2 : --backend rust <slug>"
reset
run --backend rust foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug foo --name Foo --backend rust --target "$APPS/foo"
[ -d "$APPS/foo" ] || fail "$DESC : cible --target non créée (le stub la crée : exec non atteint ?)."
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile présent — le template Python a été copié à tort."
pass "cas 2 — --backend rust : exec du générateur v2 (--slug foo --name Foo --backend rust --target APPS/foo), template non copié"

# ── Cas 3 : --name explicite (Rust) ─────────────────────────────────────────
DESC="cas 3 : --backend rust --name \"Mon App\" <slug>"
reset
run --backend rust --name "Mon App" foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug foo --name "Mon App" --backend rust --target "$APPS/foo"
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile présent — le template Python a été copié à tort."
pass "cas 3 — --backend rust --name \"Mon App\" : transmis tel quel au générateur v2"

# ── Cas 4 : backend inconnu ──────────────────────────────────────────────────
DESC="cas 4 : --backend go <slug>"
reset
run --backend go foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
pass "cas 4 — --backend go : usage, exit 1, aucun effet de bord"

# ── Cas 5 : sans argument ────────────────────────────────────────────────────
DESC="cas 5 : sans argument"
reset
run
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
[ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
pass "cas 5 — sans argument : usage, exit 1"

# ── Cas 6 : app existante (les deux chemins) ─────────────────────────────────
DESC="cas 6a : APPS/foo existant, chemin Python"
reset
mkdir -p "$APPS/foo"
echo "deja-la" > "$APPS/foo/.marque"
run foo
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "existe deja dans APPS/" <<< "$OUT" || fail "$DESC : message « existe deja » absent."$'\n'"$OUT"
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : template copié par-dessus l'app existante."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
pass "cas 6a — APPS/foo existant, chemin Python : exit 1, app existante intacte"

DESC="cas 6b : APPS/foo existant, chemin Rust"
run --backend rust foo
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "existe deja dans APPS/" <<< "$OUT" || fail "$DESC : message « existe deja » absent."$'\n'"$OUT"
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré l'erreur."
pass "cas 6b — APPS/foo existant, chemin Rust : exit 1, générateur v2 non appelé"

# ── Cas 7 : slug invalide — une seule règle, les deux chemins, avant copie ───
# Contrat Hub : ^[a-z][a-z0-9-]*[a-z0-9]$, 3 caractères min (plus de souligné,
# même côté Python).
expect_slug_error() {
  [ "$RC" -eq 1 ] || fail_rc 1
  grep -q "slug invalide" <<< "$OUT" || fail "$DESC : message « slug invalide » absent."$'\n'"$OUT"
  grep -q "3 caractères min" <<< "$OUT" || fail "$DESC : le message ne cite pas la règle (3 caractères min)."$'\n'"$OUT"
  expect_no_side_effect "$1"
}

# ARGS : options de backend du tour courant (rien = Python, défaut).
for backend in python rust; do
  if [ "$backend" = rust ]; then ARGS=(--backend rust); else ARGS=(); fi

  DESC="cas 7 : bad_slug ($backend, souligné)"
  reset
  run bad_slug "${ARGS[@]}"
  expect_slug_error bad_slug

  DESC="cas 7 : ab ($backend, 2 caractères)"
  reset
  run ab "${ARGS[@]}"
  expect_slug_error ab

  DESC="cas 7 : BadSlug ($backend, majuscule)"
  reset
  run BadSlug "${ARGS[@]}"
  expect_slug_error BadSlug

  DESC="cas 7 : ab- ($backend, tiret final)"
  reset
  run ab- "${ARGS[@]}"
  expect_slug_error ab-

  # La plage a-z dépend de la locale : sous fr_FR.UTF-8, [a-z] accepte « é ».
  # Le slug reste soumis au contrat Hub (ASCII), quelle que soit la locale.
  DESC="cas 7 : aabé ($backend, accent, LC_ALL=fr_FR.UTF-8)"
  reset
  set +e
  OUT="$(cd "$META" && LC_ALL=fr_FR.UTF-8 bash scripts/create_app.sh aabé "${ARGS[@]}" 2>&1)"
  RC=$?
  set -e
  expect_slug_error aabé
done
pass "cas 7 — slug invalide (souligné, moins de 3 caractères, majuscule, tiret final, accent) : exit 1, rien copié, aucun stub appelé — python et rust"

# ── Cas 8 : code de sortie du générateur propagé (exec) ──────────────────────
DESC="cas 8 : failme --backend rust"
reset
run failme --backend rust
[ "$RC" -eq 7 ] || fail "$DESC : exit $RC, attendu 7 (exec = propagation du code de sortie du générateur)."$'\n'"$OUT"
expect_stub_argv --slug failme --name Failme --backend rust --target "$APPS/failme"
pass "cas 8 — failme --backend rust : exit 7 propagé par exec"

# ── Cas 9 : forme --backend=rust ─────────────────────────────────────────────
DESC="cas 9 : --backend=rust <slug>"
reset
run --backend=rust foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug foo --name Foo --backend rust --target "$APPS/foo"
[ -d "$APPS/foo" ] || fail "$DESC : cible --target non créée (exec non atteint ?)."
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile présent — le template Python a été copié à tort."
pass "cas 9 — --backend=rust : identique au cas 2"

# ── Cas 10 : --help ──────────────────────────────────────────────────────────
DESC="cas 10 : --help"
reset
run --help
[ "$RC" -eq 0 ] || fail_rc 0
expect_usage
grep -q -- '--backend python|rust' <<< "$OUT" || fail "$DESC : usage sans « --backend python|rust »."$'\n'"$OUT"
grep -q -- '--tool' <<< "$OUT" || fail "$DESC : usage sans « --tool »."$'\n'"$OUT"
grep -q -- '--no-init' <<< "$OUT" || fail "$DESC : usage sans « --no-init »."$'\n'"$OUT"
grep -q -- 'INITIALISE réécrira .env' <<< "$OUT" || fail "$DESC : usage sans l'avertissement « INITIALISE réécrira .env » de --no-init."$'\n'"$OUT"
grep -q 'ni guillemet double' <<< "$OUT" || fail "$DESC : usage sans la règle sur les caractères refusés dans --name."$'\n'"$OUT"
[ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré --help."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré --help."
DESC="cas 10 : -h"
run -h
[ "$RC" -eq 0 ] || fail_rc 0
expect_usage
pass "cas 10 — --help / -h : usage (options documentées), exit 0"

# 2bis : nom par défaut = slug humanisé (plan : mon-app → Mon App), côté Rust.
DESC="cas 2bis : --backend rust mon-app (nom par défaut humanisé)"
reset
run --backend rust mon-app
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug mon-app --name "Mon App" --backend rust --target "$APPS/mon-app"
pass "cas 2bis — sans --name (Rust) : nom affiché = slug humanisé (mon-app → Mon App)"

# ── Cas 11 : --name accepté côté Python (transmis à INITIALISE) ──────────────
# Ancien cas 11 inversé : --name n'est plus réservé au backend Rust.
DESC="cas 11 : --name \"Mon App\" <slug> (backend Python)"
reset
run --name "Mon App" foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv "Mon App" --yes --force-slug foo
expect_env_ready foo
pass "cas 11 — --name \"Mon App\" (backend Python) : exit 0, nom transmis à INITIALISE"

# ── Cas 12 : option inconnue ─────────────────────────────────────────────────
DESC="cas 12 : --nonsense <slug>"
reset
run --nonsense foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
DESC="cas 12 : <slug> --nonsense"
run foo --nonsense
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
pass "cas 12 — option inconnue (avant ou après le slug) : usage, exit 1"

# ── Cas 13 : zéro ou deux positionnels ───────────────────────────────────────
DESC="cas 13 : --backend rust sans slug"
reset
run --backend rust
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé sans slug."
DESC="cas 13 : foo bar (deux positionnels)"
run foo bar
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
[ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
pass "cas 13 — zéro ou deux positionnels : usage, exit 1"

# ── Cas 14 : garde-fous (les deux chemins) ───────────────────────────────────

# HUBsocle/INITIALISE.py absent (sous-module non initialisé) → exit 1, explicite.
DESC="cas 14a : --backend rust sans générateur v2"
reset
mv "$META/HUBsocle/INITIALISE.py" "$TMP/INITIALISE.py.bak"
run --backend rust foo
mv "$TMP/INITIALISE.py.bak" "$META/HUBsocle/INITIALISE.py"
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "HUBsocle/INITIALISE.py" <<< "$OUT" || fail "$DESC : le message ne nomme pas HUBsocle/INITIALISE.py."$'\n'"$OUT"
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
pass "cas 14a — --backend rust sans HUBsocle/INITIALISE.py : exit 1, message explicite, rien d'autre"

# python3 introuvable (PATH réduit aux seuls outils que le script atteint avant
# ce garde-fou) → exit 1, explicite, avant mkdir/exec.
DESC="cas 14b : --backend rust sans python3 dans PATH"
reset
bin_with "$TMP/bin-sans-python3" grep dirname
run_path "$TMP/bin-sans-python3" --backend rust foo
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "python3" <<< "$OUT" || fail "$DESC : le message ne nomme pas python3."$'\n'"$OUT"
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
pass "cas 14b — --backend rust sans python3 : exit 1, message explicite, rien d'autre"

# Même garde-fou côté Python (INITIALISE.py est lancé par le script) : rien
# n'est copié.
DESC="cas 14c : <slug> seul sans python3 dans PATH"
reset
run_path "$TMP/bin-sans-python3" foo
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "python3" <<< "$OUT" || fail "$DESC : le message ne nomme pas python3."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14c — <slug> seul sans python3 : exit 1, message explicite, rien copié"

# Template absent.
DESC="cas 14d : <slug> seul, template introuvable"
reset
mv "$TEMPLATE" "$TMP/template.bak"
run foo
mv "$TMP/template.bak" "$TEMPLATE"
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "Template introuvable" <<< "$OUT" || fail "$DESC : message « Template introuvable » absent."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14d — template introuvable : exit 1, message explicite, rien copié"

# Sous-module présent mais vide (pas de Makefile + backend/).
DESC="cas 14e : <slug> seul, sous-module template non initialisé"
reset
mv "$TEMPLATE/Makefile" "$TMP/Makefile.bak"
run foo
mv "$TMP/Makefile.bak" "$TEMPLATE/Makefile"
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "n'est pas initialisé" <<< "$OUT" || fail "$DESC : message « template n'est pas initialisé » absent."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14e — sous-module template non initialisé : exit 1, message explicite, rien copié"

# Le INITIALISE du template manque (sous-module « consommé ») : sans lui, le
# script ne peut pas livrer une app prête.
DESC="cas 14f : <slug> seul, template sans ACTIONS/PYTHON/INITIALISE.py"
reset
mv "$TEMPLATE/ACTIONS/PYTHON/INITIALISE.py" "$TMP/stub.bak"
run foo
mv "$TMP/stub.bak" "$TEMPLATE/ACTIONS/PYTHON/INITIALISE.py"
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "initialisé" <<< "$OUT" || fail "$DESC : le message ne signale pas un template non initialisé."$'\n'"$OUT"
grep -q "ACTIONS/PYTHON/INITIALISE.py" <<< "$OUT" || fail "$DESC : le message ne nomme pas ACTIONS/PYTHON/INITIALISE.py."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14f — template sans ACTIONS/PYTHON/INITIALISE.py : exit 1, message explicite, rien copié"

# ── Cas 15 : --tool (Python uniquement) ──────────────────────────────────────
DESC="cas 15 : --tool <slug> (backend Python)"
reset
run --tool foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_initialise_argv Foo --yes --force-slug foo --tool
expect_env_ready foo
pass "cas 15 — --tool (Python) : transmis à INITIALISE, app prête"

for opt in --tool --no-init; do
  DESC="cas 15 : --backend rust $opt <slug>"
  reset
  run --backend rust "$opt" foo
  [ "$RC" -eq 1 ] || fail_rc 1
  expect_usage
  expect_option_error "$opt"
  [ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
  [ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
done
pass "cas 15 — --backend rust --tool / --no-init : usage, exit 1, aucun effet de bord (jamais avalés)"

# ── Cas 16 : --no-init (Python uniquement) ───────────────────────────────────
# Porte de sortie vers --profile / --interactive lancés à la main : copie +
# overrides .env, INITIALISE NON lancé, ancien message final conservé.
DESC="cas 16 : --no-init <slug> (backend Python)"
reset
run --no-init foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_copied foo
expect_no_artifacts foo
expect_env_overrides_only foo
expect_initialise_kept foo
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : INITIALISE (stub) appelé malgré --no-init."
grep -q 'cd APPS/foo && python INITIALISE.py' <<< "$OUT" || fail "$DESC : ancien message final absent."$'\n'"$OUT"
grep -q 'INITIALISE réécrira .env' <<< "$OUT" || fail "$DESC : avertissement « INITIALISE réécrira .env » absent du message final."$'\n'"$OUT"
pass "cas 16 — --no-init (Python) : template copié + overrides .env, INITIALISE non lancé et conservé, ancien message final + avertissement (overrides réécrits par INITIALISE)"

# Jamais avalé en silence : --tool ne serait jamais transmis sans INITIALISE.
DESC="cas 16 : --tool --no-init <slug>"
reset
run --tool --no-init foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_option_error "--tool"
expect_option_error "--no-init"
expect_no_side_effect foo
pass "cas 16 — --tool --no-init : usage, exit 1, aucun effet de bord (--tool ne serait jamais transmis)"

# ── Cas 17 : INITIALISE échoue → retour arrière ──────────────────────────────
# 17a : code ≠ 0 → dossier retiré, code propagé, voisines intactes.
DESC="cas 17a : failme (backend Python) — INITIALISE sort 3"
reset
seed_voisine
run failme
[ "$RC" -eq 3 ] || fail "$DESC : exit $RC, attendu 3 (code de INITIALISE propagé)."$'\n'"$OUT"
expect_initialise_argv Failme --yes --force-slug failme
expect_rollback failme "INITIALISE a échoué"
pass "cas 17a — INITIALISE en échec (code 3) : retour arrière (APPS/failme absent, voisine intacte), exit 3 propagé"

# 17b : « annulation » code 0 sans auto-suppression → échec quand même.
DESC="cas 17b : INITIALISE sort 0 sans s'auto-supprimer"
reset
seed_voisine
touch "$TMP/stub-sans-auto-suppression"
run foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (INITIALISE.py toujours présent = échec, même avec code 0)."$'\n'"$OUT"
expect_initialise_argv Foo --yes --force-slug foo
expect_rollback foo "INITIALISE a échoué"
pass "cas 17b — INITIALISE exit 0 sans auto-suppression : retour arrière, exit 1"

# 17c : seule la cible ACTIONS/PYTHON disparaît, le lanceur racine reste.
DESC="cas 17c : INITIALISE sort 0 en laissant le lanceur racine"
reset
seed_voisine
touch "$TMP/stub-sans-auto-suppression-racine"
run foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (INITIALISE.py racine toujours présent)."$'\n'"$OUT"
expect_rollback foo "INITIALISE a échoué"
pass "cas 17c — lanceur INITIALISE.py racine toujours présent après code 0 : retour arrière, exit 1"

# 17d : l'indice de relance rejoue la commande telle que fournie (--name, --tool).
DESC="cas 17d : indice de relance avec --name et --tool"
reset
seed_voisine
run --name "Mon App" --tool failme
[ "$RC" -eq 3 ] || fail "$DESC : exit $RC, attendu 3."$'\n'"$OUT"
expect_rollback failme "INITIALISE a échoué"
# L'indice, extrait tel quel de la sortie, rejoué : même échec, mêmes arguments.
RELANCE="$(grep -E -o 'bash scripts/create_app\.sh .*$' <<< "$OUT" | tail -1)"
[ -n "$RELANCE" ] || fail "$DESC : indice de relance introuvable dans la sortie."$'\n'"$OUT"
rm -f "$TMP/argv.txt"
set +e
OUT2="$(cd "$META" && eval "$RELANCE" 2>&1)"
RC2=$?
set -e
[ "$RC2" -eq 3 ] || fail "$DESC : l'indice rejoué donne exit $RC2, attendu 3 — commande : $RELANCE"$'\n'"$OUT2"
[ -f "$TMP/argv.txt" ] || fail "$DESC : l'indice rejoué n'a pas appelé INITIALISE — commande : $RELANCE"
[ "$(cat "$TMP/argv.txt")" = "$(printf 'INITIALISE.py\nMon App\n--yes\n--force-slug\nfailme\n--tool')" ] \
  || fail "$DESC : l'indice rejoué ne transmet pas --name/--tool — commande : $RELANCE"$'\n'"obtenu : $(tr '\n' ' ' < "$TMP/argv.txt")"
[ ! -e "$APPS/failme" ] || fail "$DESC : APPS/failme présent après l'indice rejoué."
pass "cas 17d — indice de relance : la commande est rejouée telle que fournie (--name et --tool inclus)"

# ── Cas 18-21 : option fournie sans valeur valable ───────────────────────────
# Rien n'est avalé en silence : une option fournie est distinguée de sa valeur
# (--name "" ≠ option absente) et refusée avant tout effet de bord — ni copie
# de template, ni appel à INITIALISE ou au générateur v2.
expect_name_error() { expect_option_error "--name"; }

# Cas 18 : --name vide, chemin Python (défaut).
DESC="cas 18 : --name \"\" foo (backend Python)"
reset
run --name "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
pass "cas 18 — --name \"\" (backend Python) : usage, exit 1, aucun APPS/foo créé"

# Cas 19 : --name vide, les deux chemins — jamais remplacé par le slug humanisé.
DESC="cas 19 : --backend rust --name \"\" foo"
reset
run --backend rust --name "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
# Forme --name=valeur : même règle.
DESC="cas 19 : --backend rust --name= foo"
run --backend rust --name= foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 19 : --name= foo (backend Python)"
run --name= foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
pass "cas 19 — --name vide (forme \"\" ou --name=), python ou rust : usage, exit 1, aucun effet de bord"

# Cas 20 : --name sans valeur (dernier argument), ou suivi d'une option au lieu
# d'un nom.
DESC="cas 20 : foo --name (--name en dernier argument)"
reset
run foo --name
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
DESC="cas 20 : --backend rust foo --name"
run --backend rust foo --name
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 20 : --backend rust --name -x foo (valeur commençant par -)"
run --backend rust --name -x foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 20 : --backend rust --name=-x foo"
run --backend rust --name=-x foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 20 : foo --name --tool (valeur commençant par -)"
run foo --name --tool
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
pass "cas 20 — --name sans valeur ou suivi d'une option : usage, exit 1, aucun effet de bord"

# Cas 21 : --backend sans valeur ou vide.
DESC="cas 21 : --backend \"\" foo"
reset
run --backend "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 21 : --backend= foo"
run --backend= foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
[ ! -e "$APPS/foo" ] || fail "$DESC : APPS/foo créé malgré l'erreur."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
DESC="cas 21 : foo --backend (--backend en dernier argument)"
run foo --backend
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
pass "cas 21 — --backend vide, --backend= ou sans valeur : usage, exit 1, aucun effet de bord"

# ── Cas 22 (revue de branche) : post-condition sur le certificat Hub ──────────
# Le mode auto d'un template ancien (< 2.41.0) livre `type: tool` : une app
# métier enregistrée au Hub comme outil interne est l'anti-objectif. Le
# certificat produit doit refléter la demande — business, sauf --tool — sinon
# retour arrière, jamais une app livrée en silence.

# 22a : template ancien, pas de --tool → type tool obtenu.
DESC="cas 22a : template ancien — type tool livré sans --tool"
reset
seed_voisine
touch "$TMP/stub-template-ancien"
run foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (certificat type tool livré sans --tool)."$'\n'"$OUT"
expect_initialise_argv Foo --yes --force-slug foo
expect_rollback foo "incohérent avec les options"
grep -q "template ≥ 2.41.0 requis" <<< "$OUT" || fail "$DESC : le message ne cite pas « template ≥ 2.41.0 requis »."$'\n'"$OUT"
grep -q "git submodule update --init HUBapp_TEMPLATE_base" <<< "$OUT" || fail "$DESC : le message ne donne pas la commande de mise à jour du template."$'\n'"$OUT"
if grep -q "make sync-env && make up" <<< "$OUT"; then fail "$DESC : message final de succès affiché malgré le certificat incohérent."; fi
pass "cas 22a — template ancien (type tool sans --tool) : message « certificat incohérent — template ≥ 2.41.0 requis », retour arrière, exit 1"

# 22b : --tool demandé, type business obtenu → même refus.
DESC="cas 22b : --tool demandé — type business livré"
reset
seed_voisine
touch "$TMP/stub-tool-ignore"
run --tool foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (type business livré alors que --tool est demandé)."$'\n'"$OUT"
expect_initialise_argv Foo --yes --force-slug foo --tool
expect_rollback foo "incohérent avec les options"
pass "cas 22b — --tool demandé mais type business livré : retour arrière, exit 1"

# 22c : certificat absent de l'app « initialisée » → même refus.
DESC="cas 22c : hub-app.yaml absent après INITIALISE"
reset
seed_voisine
touch "$TMP/stub-sans-certificat"
run foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (app livrée sans certificat Hub)."$'\n'"$OUT"
expect_rollback foo "incohérent avec les options"
pass "cas 22c — hub-app.yaml absent après INITIALISE : retour arrière, exit 1"

# 22d : état livré, template à jour — le certificat reflète la demande.
DESC="cas 22d : certificat livré sans --tool (business)"
reset
run foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_certificat foo business
DESC="cas 22d : certificat livré avec --tool (tool)"
reset
run --tool bar
[ "$RC" -eq 0 ] || fail_rc 0
expect_certificat bar tool
pass "cas 22d — certificat livré : slug imposé, type business (tool avec --tool)"

# ── Cas 23 (revue de branche) : slug avec saut de ligne ──────────────────────
# `echo "$slug" | grep` ne voyait que la 1ʳᵉ ligne : « foo\n » passait la
# validation et créait « APPS/foo\n ». La règle s'applique à la chaîne entière.
for backend in python rust; do
  if [ "$backend" = rust ]; then ARGS=(--backend rust); else ARGS=(); fi
  for slug in $'foo\n' $'foo\nbar'; do
    DESC="cas 23 : slug $(printf '%q' "$slug") ($backend)"
    reset
    run "$slug" "${ARGS[@]}"
    [ "$RC" -eq 1 ] || fail_rc 1
    grep -q "slug invalide" <<< "$OUT" || fail "$DESC : message « slug invalide » absent."$'\n'"$OUT"
    [ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré l'erreur (contenu : $(find "$APPS" -mindepth 1 -printf '%P' | cat -A | tr '\n' ' '))."
    [ ! -e "$TMP/argv.txt" ] || fail "$DESC : un stub a été appelé malgré l'erreur."
  done
done
pass "cas 23 — slug avec saut de ligne (final ou interne) : exit 1, rien créé, aucun stub appelé — python et rust"

# ── Cas 24 (revue de branche) : overrides .env impossibles à ajouter ─────────
# L'app est créée (et initialisée) : elle est valide, on la conserve — mais
# l'échec est explicite, jamais une erreur bash brute.
expect_env_failure() { # expect_env_failure : message explicite, app conservée
  grep -q "overrides .env non ajoutés" <<< "$OUT" || fail "$DESC : message « overrides .env non ajoutés » absent."$'\n'"$OUT"
  grep -q 'HUB_STACK_DIR=\.\./\.\.' <<< "$OUT" || fail "$DESC : le message ne donne pas HUB_STACK_DIR=../.. à ajouter."$'\n'"$OUT"
  grep -q 'HUB_MCP_SRC=\.\./\.\./hub-mcp/hub_mcp' <<< "$OUT" || fail "$DESC : le message ne donne pas HUB_MCP_SRC=../../hub-mcp/hub_mcp à ajouter."$'\n'"$OUT"
  if grep -q "retour arrière" <<< "$OUT"; then fail "$DESC : retour arrière effectué — l'app est valide, elle doit être conservée."; fi
  if grep -q "make sync-env && make up" <<< "$OUT"; then fail "$DESC : message final de succès affiché malgré l'échec."; fi
  [ -f "$APPS/voisine/Makefile" ] || fail "$DESC : APPS/voisine/Makefile disparu."
}

DESC="cas 24a : .env en lecture seule après INITIALISE"
reset
seed_voisine
touch "$TMP/stub-env-lecture-seule"
run foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_copied foo
expect_initialise_gone foo
expect_certificat foo business
expect_env_failure
pass "cas 24a — .env non modifiable après INITIALISE : app valide conservée, message explicite (2 lignes à ajouter), exit 1"

DESC="cas 24b : --no-init, .env du template en lecture seule"
reset
seed_voisine
printf 'APP_NAME=__TEMPLATE__\n' > "$TEMPLATE/.env"
chmod 444 "$TEMPLATE/.env"
run --no-init foo
rm -f "$TEMPLATE/.env"
[ "$RC" -eq 1 ] || fail_rc 1
expect_copied foo
expect_initialise_kept foo
expect_env_failure
pass "cas 24b — --no-init, .env non modifiable : app conservée, message explicite, exit 1"

# ── Cas 25 (revue de branche) : --name avec caractères spéciaux ──────────────
# Transmit intact. Le guillemet double est refusé depuis la contre-revue
# (cas 26) : l'échantillon garde les autres caractères gênants.
DESC="cas 25 : --name avec caractères spéciaux"
reset
# shellcheck disable=SC2016  # single quotes voulues : $x ne doit pas être expansé
run --name 'Gestion : factures $x (lot 2) & divers' foo
[ "$RC" -eq 0 ] || fail_rc 0
# shellcheck disable=SC2016
expect_initialise_argv 'Gestion : factures $x (lot 2) & divers' --yes --force-slug foo
pass "cas 25 — --name avec caractères spéciaux (:, dollar, esperluette, parenthèses) transmis intact à INITIALISE"

# ── Cas 26 (contre-revue) : --name avec caractères refusés ───────────────────
# Guillemet double, antislash, saut de ligne : ils cassent les fichiers où le
# nom est injecté (.env, hub-app.yaml, compose). Refusés avant tout effet de
# bord, sur les deux chemins, dans les deux formes (--name X, --name=X).
expect_name_chars_error() { # expect_name_chars_error <slug>
  [ "$RC" -eq 1 ] || fail_rc 1
  expect_usage
  expect_option_error "--name"
  grep -q "ni guillemet double, ni antislash, ni saut de ligne" <<< "$OUT" \
    || fail "$DESC : le message ne cite pas les caractères refusés."$'\n'"$OUT"
  expect_no_side_effect "$1"
}

DESC="cas 26 : --name 'Mon \"App\"' foo (guillemet double)"
reset
run --name 'Mon "App"' foo
expect_name_chars_error foo

DESC="cas 26 : --name 'Mon \\App' foo (antislash)"
reset
run --name 'Mon \App' foo
expect_name_chars_error foo

# shellcheck disable=SC2016  # single quotes voulues : \n est un vrai saut de ligne ($'…')
DESC="cas 26 : --name \$'Mon\\nApp' foo (saut de ligne)"
reset
run --name $'Mon\nApp' foo
expect_name_chars_error foo

DESC="cas 26 : --name='Mon \\App' foo (forme --name=)"
reset
run --name='Mon \App' foo
expect_name_chars_error foo

DESC="cas 26 : --backend rust --name 'Mon \"App\"' foo (guillemet double)"
reset
run --backend rust --name 'Mon "App"' foo
expect_name_chars_error foo
pass "cas 26 — --name avec guillemet double, antislash ou saut de ligne : usage, exit 1, aucun effet de bord — python (formes --name X et --name=X) et rust"

# ── Cas 27 (contre-revue) : post-condition tolérante ────────────────────────
# Le certificat peut être réécrit avec une autre indentation ou la valeur entre
# guillemets (sérialiseur YAML) : la post-condition ne doit pas refuser une app
# saine — mais toujours un type non demandé.
expect_certificat_line() { # expect_certificat_line <slug> <ligne exacte>
  grep -qxF "$2" "$APPS/$1/hub-app.yaml" \
    || fail "$DESC : la variante du stub n'a pas produit la ligne « $2 » (le cas passerait pour la mauvaise raison)."$'\n'"$(cat "$APPS/$1/hub-app.yaml")"
}

DESC="cas 27a : type: \"business\" (entre guillemets)"
reset
touch "$TMP/stub-certificat-guillemets"
run foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_certificat_line foo '  type: "business"'
expect_env_ready foo
pass "cas 27a — type entre guillemets (« type: \"business\" ») : app livrée, exit 0"

DESC="cas 27b : type indenté de 4 espaces"
reset
touch "$TMP/stub-certificat-indent4"
run foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_certificat_line foo '    type: business'
expect_env_ready foo
pass "cas 27b — type indenté de 4 espaces : app livrée, exit 0"

DESC="cas 27c : type: \"tool\" sans --tool"
reset
seed_voisine
touch "$TMP/stub-template-ancien" "$TMP/stub-certificat-guillemets"
run foo
[ "$RC" -eq 1 ] || fail "$DESC : exit $RC, attendu 1 (type tool, même entre guillemets, sans --tool)."$'\n'"$OUT"
expect_rollback foo "incohérent avec les options"
pass "cas 27c — type: \"tool\" sans --tool (guillemets) : retour arrière, exit 1"

DESC="cas 27d : --tool avec type: \"tool\""
reset
touch "$TMP/stub-certificat-guillemets"
run --tool bar
[ "$RC" -eq 0 ] || fail_rc 0
expect_certificat_line bar '  type: "tool"'
pass "cas 27d --tool avec type entre guillemets : app livrée, exit 0"

echo ""
echo "🎉 Tous les tests passent."
