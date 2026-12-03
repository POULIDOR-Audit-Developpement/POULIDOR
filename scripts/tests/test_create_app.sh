#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 POULIDOR Audit & Développement (Valérian Poulidor)

# test_create_app.sh — scripts/create_app.sh : UN point d'entrée, deux chemins.
#
#   bash scripts/create_app.sh <slug> [--backend python|rust] [--name "Nom affiché"]
#
# - backend python (défaut) : copie du template HUBapp_TEMPLATE_base dans
#   APPS/<slug> + append .env — chemin STRICTEMENT inchangé (cas 1).
# - backend rust : exec du générateur v2 (HUBsocle/INITIALISE.py) — argv exact
#   (cas 2, 3, 9), code de sortie propagé (cas 8).
# - usage / validation commune avant tout effet de bord (cas 4 à 7, 10).
#
# Les 10 cas du plan (Track M, tâche M1) :
#   1 <slug> seul → chemin Python       2 --backend rust <slug> → argv exact
#   3 --name "Mon App" transmis         4 --backend go → exit 1
#   5 sans argument → exit 1            6 APPS/<slug> existant → exit 1 (2 chemins)
#   7 bad_slug --backend rust → exit 1  8 failme --backend rust → exit 7 propagé
#   9 --backend=rust = cas 2           10 --help → usage, exit 0
# Compléments (interfaces du plan que les 10 cas ne couvrent pas) :
#   1bis --backend python explicite · 2bis nom par défaut humanisé (mon-app → Mon App)
#   11 --name sans --backend rust (jamais avalé)
#   12 option inconnue · 13 zéro/deux positionnels · 14 garde-fous du chemin Rust
# Revue de branche (M3) — une option fournie n'est jamais avalée :
#   18 --name "" (python) · 19 --name vide (rust, --name=) · 20 --name sans valeur
#   21 --backend vide / --backend= / sans valeur
#
# Lancement : bash scripts/tests/test_create_app.sh
# Fixture : faux méta-repo en dossier temporaire (<TMP>/meta) avec le script
# sous test copié dans scripts/, un template réduit au marquage près et, à la
# place du générateur v2, un stub Python qui trace ses argv (un par ligne dans
# <TMP>/argv.txt), crée le dossier --target et sort 0 (7 si le slug vaut
# `failme`).
set -euo pipefail

SCRIPT_UNDER_TEST="$(cd "$(dirname "$0")/.." && pwd)/create_app.sh"

TMP="$(mktemp -d /tmp/create-app-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "❌ FAIL: $*" >&2; exit 1; }
pass() { echo "✅ $*"; }

# ── Fixture ──────────────────────────────────────────────────────────────────
META="$TMP/meta"
APPS="$META/APPS"

mkdir -p "$META/scripts" "$META/HUBapp_TEMPLATE_base/backend" "$META/HUBsocle"
cp "$SCRIPT_UNDER_TEST" "$META/scripts/create_app.sh"
echo "# MAKEFILE-TEMPLATE" > "$META/HUBapp_TEMPLATE_base/Makefile"
echo "# MAIN-TEMPLATE" > "$META/HUBapp_TEMPLATE_base/backend/main.py"
printf 'APP_NAME=__TEMPLATE__\n' > "$META/HUBapp_TEMPLATE_base/.env"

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

# Chaque cas repart d'un APPS/ absent et d'une trace de stub absente.
reset() { rm -rf "$APPS" "$TMP/argv.txt"; }

# run <args…> : exécute le script depuis la racine du faux méta-repo.
# RC = code de sortie, OUT = sortie cumulée (stdout + stderr).
run() {
  set +e
  OUT="$(cd "$META" && bash scripts/create_app.sh "$@" 2>&1)"
  RC=$?
  set -e
}

# Affiche un échec avec le code obtenu et la sortie du script.
fail_rc() { # fail_rc <attendu>
  fail "$DESC : exit $RC, attendu $1."$'\n'"--- sortie du script ---"$'\n'"$OUT"
}

# expect_usage : la sortie est bien l'usage.
expect_usage() { grep -q '^Usage: ' <<< "$OUT" || fail "$DESC : usage non affiché."$'\n'"$OUT"; }

# expect_no_side_effect : ni APPS/<slug> ni appel du générateur v2.
expect_no_side_effect() { # expect_no_side_effect <slug>
  [ ! -e "$APPS/$1" ] || fail "$DESC : APPS/$1 créé malgré l'erreur."
  [ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré l'erreur."
}

# expect_stub_argv : le stub a été appelé avec exactement ces argv.
expect_stub_argv() { # expect_stub_argv <args…>
  local expected="" a
  for a in "$@"; do expected+="$a"$'\n'; done
  [ -f "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) non appelé."$'\n'"$OUT"
  [ "$(cat "$TMP/argv.txt")" = "${expected%$'\n'}" ] \
    || fail "$DESC : argv du générateur v2 inattendu.
   attendu : $*
   obtenu  : $(tr '\n' ' ' < "$TMP/argv.txt")"
}

# ── Cas 1 : slug seul → chemin Python, strictement inchangé ─────────────────
DESC="cas 1 : <slug> seul → chemin Python"
reset
run foo
[ "$RC" -eq 0 ] || fail_rc 0
[ -f "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile absent."
grep -q '^# MAKEFILE-TEMPLATE$' "$APPS/foo/Makefile" || fail "$DESC : Makefile copié sans le contenu du template."
[ -f "$APPS/foo/backend/main.py" ] || fail "$DESC : APPS/foo/backend/main.py absent."
grep -q '^HUB_STACK_DIR=\.\./\.\.$' "$APPS/foo/.env" || fail "$DESC : .env sans HUB_STACK_DIR=../.."
grep -q '^HUB_MCP_SRC=\.\./\.\./hub-mcp/hub_mcp$' "$APPS/foo/.env" || fail "$DESC : .env sans HUB_MCP_SRC=../../hub-mcp/hub_mcp"
grep -q '^APP_NAME=__TEMPLATE__$' "$APPS/foo/.env" || fail "$DESC : .env — contenu du template non conservé avant l'append."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé à tort."
grep -q 'cd APPS/foo && python INITIALISE.py' <<< "$OUT" || fail "$DESC : message final absent."$'\n'"$OUT"
pass "cas 1 — <slug> seul : template copié + append .env (HUB_STACK_DIR=../..), message final, générateur v2 non appelé"

# ── Cas 2 : --backend rust → générateur v2, argv exact ──────────────────────
DESC="cas 2 : --backend rust <slug>"
reset
run --backend rust foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug foo --name Foo --backend rust --target "$APPS/foo"
[ -d "$APPS/foo" ] || fail "$DESC : cible --target non créée (le stub la crée : exec non atteint ?)."
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile présent — le template Python a été copié à tort."
pass "cas 2 — --backend rust : exec du générateur v2 (--slug foo --name Foo --backend rust --target APPS/foo), template non copié"

# ── Cas 3 : --name explicite ─────────────────────────────────────────────────
DESC="cas 3 : --backend rust --name \"Mon App\" <slug>"
reset
run --backend rust --name "Mon App" foo
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug foo --name "Mon App" --backend rust --target "$APPS/foo"
[ ! -e "$APPS/foo/Makefile" ] || fail "$DESC : APPS/foo/Makefile présent — le template Python a été copié à tort."
pass "cas 3 — --name \"Mon App\" : transmis tel quel au générateur v2"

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
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré l'erreur."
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
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré l'erreur."
pass "cas 6a — APPS/foo existant, chemin Python : exit 1, app existante intacte"

DESC="cas 6b : APPS/foo existant, chemin Rust"
run --backend rust foo
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "existe deja dans APPS/" <<< "$OUT" || fail "$DESC : message « existe deja » absent."$'\n'"$OUT"
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré l'erreur."
pass "cas 6b — APPS/foo existant, chemin Rust : exit 1, générateur v2 non appelé"

# ── Cas 7 : slug invalide pour Rust (underscore) ─────────────────────────────
DESC="cas 7 : bad_slug --backend rust"
reset
run bad_slug --backend rust
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "slug invalide pour un backend Rust" <<< "$OUT" || fail "$DESC : message « slug invalide pour un backend Rust » absent."$'\n'"$OUT"
expect_no_side_effect bad_slug
pass "cas 7 — bad_slug --backend rust : exit 1, générateur v2 non appelé"

# Le même underscore reste valide côté Python (regex inchangée).
DESC="cas 7 : bad_slug (chemin Python)"
run bad_slug
[ "$RC" -eq 0 ] || fail_rc 0
[ -f "$APPS/bad_slug/Makefile" ] || fail "$DESC : APPS/bad_slug/Makefile absent — regex slug Python modifiée ?"
# … et la regex Python rejette toujours une majuscule.
DESC="cas 7 : BadSlug (chemin Python)"
reset
run BadSlug
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "Nom invalide" <<< "$OUT" || fail "$DESC : message « Nom invalide » absent."$'\n'"$OUT"
expect_no_side_effect BadSlug
pass "cas 7 — complément : regex slug Python inchangée (underscore accepté, majuscule rejetée)"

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
[ ! -e "$APPS" ] || fail "$DESC : APPS/ créé malgré --help."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé malgré --help."
DESC="cas 10 : -h"
run -h
[ "$RC" -eq 0 ] || fail_rc 0
expect_usage
pass "cas 10 — --help / -h : usage, exit 0"

# ── Compléments : interfaces du plan que les 10 cas ne couvrent pas ──────────

# 1bis : forme explicite --backend python = même chemin que <slug> seul.
DESC="cas 1bis : --backend python <slug> → chemin Python"
reset
run --backend python bar
[ "$RC" -eq 0 ] || fail_rc 0
[ -f "$APPS/bar/Makefile" ] || fail "$DESC : APPS/bar/Makefile absent."
grep -q '^HUB_STACK_DIR=\.\./\.\.$' "$APPS/bar/.env" || fail "$DESC : .env sans HUB_STACK_DIR=../.."
[ ! -e "$TMP/argv.txt" ] || fail "$DESC : générateur v2 (stub) appelé à tort."
pass "cas 1bis — --backend python explicite : même chemin que <slug> seul"

# 2bis : nom par défaut = slug humanisé (plan : mon-app → Mon App).
DESC="cas 2bis : --backend rust mon-app (nom par défaut humanisé)"
reset
run --backend rust mon-app
[ "$RC" -eq 0 ] || fail_rc 0
expect_stub_argv --slug mon-app --name "Mon App" --backend rust --target "$APPS/mon-app"
pass "cas 2bis — sans --name : nom affiché = slug humanisé (mon-app → Mon App)"

# ── Cas 11 : --name est réservé au backend Rust ──────────────────────────────
# Le chemin Python ne consomme pas --name (le nom se saisit dans INITIALISE.py) :
# jamais d'option avalée en silence.
DESC="cas 11 : --name \"Mon App\" <slug> (backend Python)"
reset
run --name "Mon App" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
pass "cas 11 — --name sans --backend rust : usage, exit 1 (pas d'option avalée)"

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
expect_no_side_effect foo
expect_no_side_effect bar
pass "cas 13 — zéro ou deux positionnels : usage, exit 1"

# ── Cas 14 : garde-fous du chemin Rust ───────────────────────────────────────
# HUBsocle/INITIALISE.py absent (sous-module non initialisé) → exit 1, explicite.
DESC="cas 14a : --backend rust sans générateur v2"
reset
mv "$META/HUBsocle/INITIALISE.py" "$TMP/INITIALISE.py.bak"
run --backend rust foo
mv "$TMP/INITIALISE.py.bak" "$META/HUBsocle/INITIALISE.py"
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "HUBsocle/INITIALISE.py" <<< "$OUT" || fail "$DESC : le message ne nomme pas HUBsocle/INITIALISE.py."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14a — --backend rust sans HUBsocle/INITIALISE.py : exit 1, message explicite, rien d'autre"

# python3 introuvable (PATH réduit aux seuls outils que le script atteint avant
# ce garde-fou) → exit 1, explicite, avant mkdir/exec.
DESC="cas 14b : --backend rust sans python3 dans PATH"
reset
mkdir -p "$TMP/bin-sans-python3"
for tool in grep dirname; do
  ln -s "$(command -v "$tool")" "$TMP/bin-sans-python3/$tool"
done
set +e
OUT="$(cd "$META" && PATH="$TMP/bin-sans-python3" "$BASH" scripts/create_app.sh --backend rust foo 2>&1)"
RC=$?
set -e
[ "$RC" -eq 1 ] || fail_rc 1
grep -q "python3" <<< "$OUT" || fail "$DESC : le message ne nomme pas python3."$'\n'"$OUT"
expect_no_side_effect foo
pass "cas 14b — --backend rust sans python3 : exit 1, message explicite, rien d'autre"

# ── Cas 18-21 (revue M3) : option fournie sans valeur valable ────────────────
# Anti-objectif « rien n'est avalé en silence » : une option fournie est
# distinguée de sa valeur (--name "" ≠ option absente) et refusée avant tout
# effet de bord — ni copie de template, ni appel au générateur v2.

# expect_name_error : refus explicite (le message d'erreur lui-même nomme --name,
# pas seulement la ligne d'usage).
expect_name_error() { grep -q '^❌ .*--name' <<< "$OUT" || fail "$DESC : pas de message d'erreur nommant --name."$'\n'"$OUT"; }

# Cas 18 : --name vide, chemin Python (défaut) — était avalé en silence.
DESC="cas 18 : --name \"\" foo (backend Python)"
reset
run --name "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
pass "cas 18 — --name \"\" sans --backend rust : usage, exit 1, aucun APPS/foo créé"

# Cas 19 : --name vide, chemin Rust — était remplacé par le slug humanisé.
DESC="cas 19 : --backend rust --name \"\" foo"
reset
run --backend rust --name "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
# Forme --name=valeur : même règle.
DESC="cas 19 : --backend rust --name= foo"
run --backend rust --name= foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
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
expect_no_side_effect foo
DESC="cas 20 : --backend rust --name -x foo (valeur commençant par -)"
run --backend rust --name -x foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
DESC="cas 20 : --backend rust --name=-x foo"
run --backend rust --name=-x foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_name_error
expect_no_side_effect foo
pass "cas 20 — --name sans valeur ou suivi d'une option : usage, exit 1, aucun effet de bord"

# Cas 21 : --backend sans valeur ou vide (comportement déjà en place, à couvrir).
DESC="cas 21 : --backend \"\" foo"
reset
run --backend "" foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
DESC="cas 21 : --backend= foo"
run --backend= foo
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
DESC="cas 21 : foo --backend (--backend en dernier argument)"
run foo --backend
[ "$RC" -eq 1 ] || fail_rc 1
expect_usage
expect_no_side_effect foo
pass "cas 21 — --backend vide, --backend= ou sans valeur : usage, exit 1, aucun effet de bord"

echo ""
echo "🎉 Tous les tests passent."
