#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 POULIDOR Audit & Développement (Valérian Poulidor)

# create_app.sh — unique point d'entrée documenté pour créer une app du parc.
#
#   bash scripts/create_app.sh <slug> [--backend python|rust] [--name "Nom affiché"]
#
# - backend python (défaut) : copie le template HUBapp_TEMPLATE_base dans
#   APPS/<slug> (sans .git) + overrides de chemin dans .env ; l'app est ensuite
#   personnalisée par `cd APPS/<slug> && python INITIALISE.py`.
# - backend rust : délègue au générateur v2 (HUBsocle/INITIALISE.py), qui crée
#   lui-même l'app (git init + commit 0.1.0, ports détectés libres) — via exec,
#   donc le code de sortie du générateur est propagé tel quel.
#
# Test : scripts/tests/test_create_app.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(dirname "$SCRIPT_DIR")"
TEMPLATE_DIR="$ROOT_DIR/HUBapp_TEMPLATE_base"
APPS_DIR="$ROOT_DIR/APPS"

usage() {
  cat <<EOF
Usage: $0 <slug> [--backend python|rust] [--name "Nom affiché"]

Backend python (défaut) : copie le template HUBapp_TEMPLATE_base dans APPS/<slug>.
  Le nom doit commencer par une lettre minuscule, contenir uniquement
  des caracteres a-z, 0-9, - ou _.
  Puis : cd APPS/<slug> && python INITIALISE.py

Backend rust : génère l'app par le générateur v2 (HUBsocle/INITIALISE.py)
  (git init + commit 0.1.0, ports détectés libres).
  Slug : lettres minuscules, chiffres, tirets (pas de _).
  --name "Nom affiché" : réservé à ce backend, valeur non vide obligatoire ;
  défaut = le slug humanisé (ex. mon-app → Mon App).
EOF
  exit "${1:-1}"
}

# --name fourni sans valeur valable (absente, vide ou commençant par -) :
# jamais avalé en silence — message + usage, exit 1, avant tout effet de bord.
reject_name() { # reject_name <valeur reçue>
  echo "❌ --name doit être suivi d'un nom affiché non vide, ne commençant pas par - (reçu : '$1')."
  usage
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

# ── Arguments ────────────────────────────────────────────────────────────────
BACKEND="python"
DISPLAY_NAME=""
NAME_SET=0          # --name fourni, à distinguer de sa valeur ("" ≠ absent)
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
      [ $# -ge 2 ] || reject_name ""
      case "$2" in
        ''|-*) reject_name "$2" ;;
      esac
      DISPLAY_NAME="$2"
      shift 2
      ;;
    --name=*)
      NAME_SET=1
      case "${1#--name=}" in
        ''|-*) reject_name "${1#--name=}" ;;
      esac
      DISPLAY_NAME="${1#--name=}"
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

# --name n'a de sens que pour le générateur v2 : côté Python, le nom se saisit
# dans INITIALISE.py. « Option fournie » est testé à part de sa valeur.
if [ "$NAME_SET" -eq 1 ] && [ "$BACKEND" != "rust" ]; then
  echo "❌ --name est réservé au backend Rust (--backend rust) : pour le backend Python, le nom se saisit dans INITIALISE.py."
  usage
fi

# ── Validation commune : avant tout effet de bord ────────────────────────────
if [ -d "$APPS_DIR/$APP_NAME" ]; then
  echo "❌ L'application '$APP_NAME' existe deja dans APPS/"
  exit 1
fi

# ── Backend Rust : générateur v2 (HUBsocle/INITIALISE.py) ────────────────────
if [ "$BACKEND" = "rust" ]; then
  # Pas de souligné pour un backend Rust (le générateur v2 n'en accepte pas).
  if ! echo "$APP_NAME" | grep -Eq '^[a-z][a-z0-9-]*$'; then
    echo "❌ slug invalide pour un backend Rust: '$APP_NAME'"
    echo "   Doit commencer par une lettre minuscule et ne contenir que a-z, 0-9 ou -"
    exit 1
  fi

  if [ ! -f "$ROOT_DIR/HUBsocle/INITIALISE.py" ]; then
    echo "❌ Générateur v2 introuvable: $ROOT_DIR/HUBsocle/INITIALISE.py"
    echo "   Lancez d'abord : git submodule update --init HUBsocle"
    exit 1
  fi

  if ! command -v python3 &> /dev/null; then
    echo "❌ python3 est requis pour le générateur v2 (backend Rust)."
    exit 1
  fi

  # Pas de --name : nom affiché par défaut = slug humanisé. (Une valeur vide a
  # déjà été refusée à l'analyse des arguments : jamais remplacée en silence.)
  if [ "$NAME_SET" -eq 0 ]; then
    DISPLAY_NAME="$(humanize_slug "$APP_NAME")"
  fi

  mkdir -p "$APPS_DIR"

  # exec : le générateur remplace ce shell, son code de sortie est propagé.
  exec python3 "$ROOT_DIR/HUBsocle/INITIALISE.py" \
    --slug "$APP_NAME" --name "$DISPLAY_NAME" --backend rust \
    --target "$APPS_DIR/$APP_NAME"
fi

# ── Backend Python (défaut) : copie du template ──────────────────────────────
if ! echo "$APP_NAME" | grep -Eq '^[a-z][a-z0-9_-]*$'; then
  echo "❌ Nom invalide: '$APP_NAME'"
  echo "   Doit commencer par une lettre minuscule et ne contenir que a-z, 0-9, - ou _"
  exit 1
fi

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

mkdir -p "$APPS_DIR"

# Copie du template SANS son .git (sinon l'app hérite du dépôt template).
# On utilise rsync si dispo, sinon cp + nettoyage.
if command -v rsync &> /dev/null; then
  rsync -a --exclude '.git' "$TEMPLATE_DIR/" "$APPS_DIR/$APP_NAME/"
else
  cp -r "$TEMPLATE_DIR" "$APPS_DIR/$APP_NAME"
  rm -rf "$APPS_DIR/$APP_NAME/.git"
fi
# Au cas où des sous-répertoires contiendraient leur propre .git
find "$APPS_DIR/$APP_NAME" -name ".git" -type d -prune -exec rm -rf {} + 2>/dev/null || true

cat >> "$APPS_DIR/$APP_NAME/.env" <<'EOF'

# --- APPS/ path overrides (car le Makefile est un niveau plus profond) ---
HUB_STACK_DIR=../..
HUB_MCP_SRC=../../hub-mcp/hub_mcp
EOF

echo ""
echo "✅ Application '$APP_NAME' creee dans APPS/$APP_NAME/"
echo "   ➜ cd APPS/$APP_NAME && python INITIALISE.py"
