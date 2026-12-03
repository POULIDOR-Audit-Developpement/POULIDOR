#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 POULIDOR Audit & Développement (Valérian Poulidor)

# create_app.sh — unique point d'entrée documenté pour créer une app du parc :
# une commande, les deux backends.
#
#   bash scripts/create_app.sh <slug> [--backend python|rust] [--name "Nom affiché"] [--tool] [--no-init]
#
# - backend python (défaut) : copie le template HUBapp_TEMPLATE_base dans
#   APPS/<slug> (sans .git ni artefacts locaux : .worktrees, __pycache__,
#   .pytest_cache, node_modules, dist), lance son INITIALISE.py en mode auto,
#   zéro question (--yes --force-slug <slug> ; type business, --tool pour un
#   outil interne), puis ajoute les overrides de chemin dans .env — après,
#   car INITIALISE réécrit .env depuis .env.example. Si INITIALISE échoue
#   (code ≠ 0 ou script non auto-supprimé) : retour arrière, le dossier
#   APPS/<slug> est supprimé et le code de sortie est propagé. Post-condition :
#   hub-app.yaml doit déclarer `type: business` (`tool` avec --tool) — sinon
#   retour arrière, exit 1 (template ≥ 2.41.0 requis).
#   --no-init : copie + overrides .env sans lancer INITIALISE.py (options
#   avancées --profile / --interactive, lancées ensuite à la main).
# - backend rust : délègue au générateur v2 (HUBsocle/INITIALISE.py), qui crée
#   lui-même l'app (git init + commit 0.1.0, ports détectés libres) — via exec,
#   donc le code de sortie du générateur est propagé tel quel.
#
# Tout refus (usage, slug, option, garde-fou) survient avant tout effet de bord :
# rien n'est jamais avalé en silence.
#
# Test : scripts/tests/test_create_app.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
TEMPLATE_DIR="$ROOT_DIR/HUBapp_TEMPLATE_base"
APPS_DIR="$ROOT_DIR/APPS"

usage() {
  cat <<EOF
Usage: $0 <slug> [--backend python|rust] [--name "Nom affiché"] [--tool] [--no-init]

Slug (les deux backends, contrat Hub) : ^[a-z][a-z0-9-]*[a-z0-9]\$, 3 caractères min
  (lettre minuscule, puis a-z 0-9 - ; pas de souligné). Ex. mon-app, factures.
  --name "Nom affiché" : nom affiché de l'app ; défaut = le slug humanisé
  (ex. mon-app → Mon App) ; ni guillemet double, ni antislash, ni saut de ligne.

Backend python (défaut) : copie le template HUBapp_TEMPLATE_base dans APPS/<slug>
  (sans .git ni artefacts locaux), puis lance son INITIALISE.py en mode auto,
  zéro question (type business, ports alloués par le Hub au make sync-env) et
  ajoute les overrides de chemin dans .env. Si INITIALISE échoue, le dossier
  APPS/<slug> est supprimé (retour arrière) et le code de sortie est propagé.
  --tool    : outil interne (type tool du certificat Hub) au lieu de business.
  --no-init : copie le template + overrides .env SANS lancer INITIALISE.py
              (options avancées, à lancer ensuite à la main dans APPS/<slug> :
              python3 INITIALISE.py --profile fiche.json --yes | --interactive).
              INITIALISE réécrira .env : ré-ajouter les 2 lignes HUB_STACK_DIR /
              HUB_MCP_SRC après, si besoin.

Backend rust : génère l'app par le générateur v2 (HUBsocle/INITIALISE.py)
  (git init + commit 0.1.0, ports détectés libres).
  --tool et --no-init : refusés (Python uniquement).
EOF
  exit "${1:-1}"
}

# --name fourni sans valeur valable : absente, vide, commençant par -, ou
# contenant un guillemet double, un antislash ou un saut de ligne (ils cassent
# les fichiers où le nom est injecté : .env, hub-app.yaml, compose). Jamais avalé
# en silence — message + usage, exit 1, avant tout effet de bord.
check_name_value() { # check_name_value <valeur reçue>
  case "$1" in
    ''|-*)
      echo "❌ --name doit être suivi d'un nom affiché non vide, ne commençant pas par - (reçu : '$1')."
      usage
      ;;
    *$'"'*|*$'\\'*|*$'\n'*)
      echo "❌ --name ne doit contenir ni guillemet double, ni antislash, ni saut de ligne (reçu : '$1')."
      usage
      ;;
  esac
}

# Nom affiché par défaut d'un slug : mon-app → Mon App
humanize_slug() {
  local out="" word words=()
  read -ra words <<< "${1//-/ }"
  for word in "${words[@]}"; do
    out+=" ${word^}"
  done
  echo "${out# }"
}

# Overrides de chemin : le Makefile est un niveau plus profond que celui du
# parc. À ajouter APRÈS le succès d'INITIALISE (il réécrit .env depuis
# .env.example).
append_env_overrides() { # append_env_overrides <dossier app>
  cat >> "$1/.env" <<'EOF'

# --- APPS/ path overrides (car le Makefile est un niveau plus profond) ---
HUB_STACK_DIR=../..
HUB_MCP_SRC=../../hub-mcp/hub_mcp
EOF
}

# Overrides impossibles à ajouter (.env non modifiable) : l'app est créée et
# valide, on la conserve — mais l'échec est explicite, jamais une erreur bash
# brute, et la marche à suivre est donnée.
add_env_overrides() { # add_env_overrides
  if ! append_env_overrides "$APP_DIR"; then
    echo ""
    echo "❌ App créée mais overrides .env non ajoutés — ajoutez manuellement HUB_STACK_DIR=../.. et HUB_MCP_SRC=../../hub-mcp/hub_mcp au .env :"
    echo "   $APP_DIR/.env"
    exit 1
  fi
}

# Échec après la copie d'une app Python : retour arrière. Uniquement le dossier
# que ce script vient de créer (jamais autre chose) — la relance est possible.
rollback() { # rollback <code de sortie> <ligne de motif>…
  local code="$1"
  shift
  echo ""
  echo "❌ $1"
  shift
  for line in "$@"; do echo "   $line"; done
  echo "   — retour arrière : APPS/$APP_NAME est supprimé."
  # La commande telle que fournie (--name, --tool…), prête à rejouer.
  printf '   Corrigez la cause ci-dessus puis relancez : bash scripts/create_app.sh'
  printf ' %q' "${ORIG_ARGS[@]}"
  echo ""
  rm -rf "$APP_DIR"
  exit "$code"
}

# ── Arguments ────────────────────────────────────────────────────────────────
ORIG_ARGS=("$@")    # commande telle que fournie, pour l'indice de relance
BACKEND="python"
DISPLAY_NAME=""
NAME_SET=0          # --name fourni, à distinguer de sa valeur ("" ≠ absent)
TOOL=""             # --tool : outil interne (type tool)
NO_INIT=""          # --no-init : ne pas lancer INITIALISE.py
POSITIONALS=()

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage 0
      ;;
    --backend)
      [ $# -ge 2 ] || usage
      BACKEND="$2"
      shift 2
      ;;
    --backend=*)
      BACKEND="${1#--backend=}"
      shift
      ;;
    --name)
      NAME_SET=1
      [ $# -ge 2 ] || check_name_value ""
      check_name_value "$2"
      DISPLAY_NAME="$2"
      shift 2
      ;;
    --name=*)
      NAME_SET=1
      check_name_value "${1#--name=}"
      DISPLAY_NAME="${1#--name=}"
      shift
      ;;
    --tool)
      TOOL=1
      shift
      ;;
    --no-init)
      NO_INIT=1
      shift
      ;;
    -*)
      echo "❌ Option inconnue: $1"
      usage
      ;;
    *)
      POSITIONALS+=("$1")
      shift
      ;;
  esac
done

case "$BACKEND" in
  python|rust) ;;
  *)
    echo "❌ Backend inconnu: '$BACKEND' (attendu : python ou rust)"
    usage
    ;;
esac

# Exactement un argument positionnel : le slug.
[ "${#POSITIONALS[@]}" -eq 1 ] || usage
APP_NAME="${POSITIONALS[0]}"

# ── Slug : une seule règle pour les deux chemins, conforme au contrat Hub ────
# [[ =~ ]] compare la chaîne entière : un saut de ligne ne matche pas (alors
# que `echo "$slug" | grep` ne voyait que la 1ʳᵉ ligne). Lettres énumérées, pas
# de plage a-z : les plages dépendent de la locale (sous fr_FR.UTF-8, [a-z]
# accepte « é »).
SLUG_RE='^[abcdefghijklmnopqrstuvwxyz][abcdefghijklmnopqrstuvwxyz0123456789-]*[abcdefghijklmnopqrstuvwxyz0123456789]$'
if ! [[ "$APP_NAME" =~ $SLUG_RE ]] || [ "${#APP_NAME}" -lt 3 ]; then
  echo "❌ slug invalide : '$APP_NAME'"
  echo "   lettre minuscule, puis a-z 0-9 -, 3 caractères min (contrat Hub)"
  exit 1
fi

# ── Options réservées au backend Python ─────────────────────────────────────
# Le générateur v2 (Rust) crée l'app complète : rien à initialiser ensuite,
# --tool et --no-init n'y ont pas de sens. Jamais avalés en silence.
if [ "$BACKEND" = "rust" ]; then
  if [ -n "$TOOL" ]; then
    echo "❌ --tool est réservé au backend Python (refusé avec --backend rust)."
    usage
  fi
  if [ -n "$NO_INIT" ]; then
    echo "❌ --no-init est réservé au backend Python (refusé avec --backend rust : le générateur v2 crée l'app complète)."
    usage
  fi
fi
# Sans INITIALISE.py, --tool ne serait jamais transmis.
if [ -n "$TOOL" ] && [ -n "$NO_INIT" ]; then
  echo "❌ --tool et --no-init sont incompatibles : --no-init ne lance pas INITIALISE.py, --tool ne serait jamais transmis."
  usage
fi

# Pas de --name : nom affiché par défaut = slug humanisé (les deux chemins).
# (Une valeur vide a déjà été refusée à l'analyse des arguments : jamais
# remplacée en silence.)
if [ "$NAME_SET" -eq 0 ]; then
  DISPLAY_NAME="$(humanize_slug "$APP_NAME")"
fi

# ── Validation commune : avant tout effet de bord ────────────────────────────
if [ -d "$APPS_DIR/$APP_NAME" ]; then
  echo "❌ L'application '$APP_NAME' existe deja dans APPS/"
  exit 1
fi

# ── Backend Rust : générateur v2 (HUBsocle/INITIALISE.py) ────────────────────
if [ "$BACKEND" = "rust" ]; then
  if [ ! -f "$ROOT_DIR/HUBsocle/INITIALISE.py" ]; then
    echo "❌ Générateur v2 introuvable: $ROOT_DIR/HUBsocle/INITIALISE.py"
    echo "   Lancez d'abord : git submodule update --init HUBsocle"
    exit 1
  fi

  if ! command -v python3 &> /dev/null; then
    echo "❌ python3 est requis pour le générateur v2 (backend Rust)."
    exit 1
  fi

  mkdir -p "$APPS_DIR"

  # exec : le générateur remplace ce shell, son code de sortie est propagé.
  exec python3 "$ROOT_DIR/HUBsocle/INITIALISE.py" \
    --slug "$APP_NAME" --name "$DISPLAY_NAME" --backend rust \
    --target "$APPS_DIR/$APP_NAME"
fi

# ── Backend Python (défaut) : copie du template + INITIALISE ─────────────────
APP_DIR="$APPS_DIR/$APP_NAME"

if [ ! -d "$TEMPLATE_DIR" ]; then
  echo "❌ Template introuvable: $TEMPLATE_DIR"
  exit 1
fi

# Garde-fou : le submodule template doit être initialisé (pas un dossier vide)
if [ ! -f "$TEMPLATE_DIR/Makefile" ] || [ ! -d "$TEMPLATE_DIR/backend" ]; then
  echo "❌ Le template n'est pas initialisé."
  echo "   Lancez d'abord : git submodule update --init HUBapp_TEMPLATE_base"
  exit 1
fi

# Garde-fou : le INITIALISE du template doit être là — un template déjà
# « consommé » (script auto-supprimé) ne livre pas une app prête.
if [ ! -f "$TEMPLATE_DIR/ACTIONS/PYTHON/INITIALISE.py" ]; then
  echo "❌ Template non initialisé : $TEMPLATE_DIR/ACTIONS/PYTHON/INITIALISE.py introuvable."
  echo "   Lancez d'abord : git submodule update --init --force HUBapp_TEMPLATE_base"
  exit 1
fi

if ! command -v python3 &> /dev/null; then
  echo "❌ python3 est requis (lancement de INITIALISE.py)."
  exit 1
fi

mkdir -p "$APPS_DIR"

# Copie du template SANS son .git (sinon l'app hérite du dépôt template) ni
# les artefacts locaux du poste de développement. rsync si dispo, sinon
# cp -r + nettoyage.
if command -v rsync &> /dev/null; then
  rsync -a \
    --exclude '.git' --exclude '.worktrees' --exclude '__pycache__' \
    --exclude '.pytest_cache' --exclude 'node_modules' --exclude 'dist' \
    "$TEMPLATE_DIR/" "$APP_DIR/"
else
  cp -r "$TEMPLATE_DIR" "$APP_DIR"
  find "$APP_DIR" \
    \( -name '.git' -o -name '.worktrees' -o -name '__pycache__' \
       -o -name '.pytest_cache' -o -name 'node_modules' -o -name 'dist' \) \
    -prune -exec rm -rf {} +
fi

# ── --no-init : porte de sortie vers --profile / --interactive ──────────────
if [ -n "$NO_INIT" ]; then
  add_env_overrides
  echo ""
  echo "✅ Application '$APP_NAME' creee dans APPS/$APP_NAME/"
  echo "   ➜ cd APPS/$APP_NAME && python INITIALISE.py"
  echo "   ⚠ INITIALISE réécrira .env : ré-ajouter les 2 lignes HUB_STACK_DIR / HUB_MCP_SRC après, si besoin."
  exit 0
fi

# ── INITIALISE en mode auto, zéro question ──────────────────────────────────
# --yes : sans lui, stdin fermé ⇒ INITIALISE « annule » avec code 0. Le succès
# se vérifie donc aussi sur l'état : en cas de succès il s'auto-supprime
# (lui-même + lanceurs), sinon il est toujours là.
INIT_RC=0
# shellcheck disable=SC2086  # ${TOOL:+--tool} : zéro ou un mot, voulu
( cd "$APP_DIR" && python3 INITIALISE.py "$DISPLAY_NAME" --yes --force-slug "$APP_NAME" ${TOOL:+--tool} ) \
  || INIT_RC=$?

if [ "$INIT_RC" -ne 0 ] || [ -e "$APP_DIR/INITIALISE.py" ] \
  || [ -e "$APP_DIR/ACTIONS/PYTHON/INITIALISE.py" ]; then
  if [ "$INIT_RC" -eq 0 ]; then
    INIT_RC=1   # annulé sans code d'erreur
  fi
  rollback "$INIT_RC" "INITIALISE a échoué (code $INIT_RC)."
fi

# ── Post-condition : certificat Hub cohérent avec les options ────────────────
# Le mode auto d'un template ancien (< 2.41.0) livre `type: tool` : l'app
# métier serait enregistrée au Hub comme outil interne. Jamais en silence.
# Tolérante à l'indentation et aux guillemets autour de la valeur.
EXPECTED_TYPE="business"
if [ -n "$TOOL" ]; then
  EXPECTED_TYPE="tool"
fi
TYPE_RE="^[[:space:]]*type:[[:space:]]*[\"']?(${EXPECTED_TYPE})[\"']?[[:space:]]*$"
if ! grep -qEq "$TYPE_RE" "$APP_DIR/hub-app.yaml"; then
  OBTAINED="$(awk '/^[[:space:]]*type:/{sub(/^[[:space:]]*/, ""); print; exit}' "$APP_DIR/hub-app.yaml" 2>/dev/null || true)"
  rollback 1 \
    "Certificat incohérent avec les options — template ≥ 2.41.0 requis (git submodule update --init HUBapp_TEMPLATE_base)." \
    "hub-app.yaml : « ${OBTAINED:-absent} » obtenu, « type: $EXPECTED_TYPE » attendu."
fi

add_env_overrides

echo ""
echo "✅ Application '$APP_NAME' creee dans APPS/$APP_NAME/"
echo "   ➜ cd APPS/$APP_NAME && make sync-env && make up"
