#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 POULIDOR Audit & Développement (Valérian Poulidor)

# test_install_sh.sh — régression install.sh : runner CI en opt-in, guidance
# de fin d'installation vraie.
#
# Plan « installation sans friction » (phase 1, 26/11/2026). Constats VM :
#   - sans --no-runner, l'install cherchait un PAT GitHub (prompt interactif)
#     pour un runner dont un utilisateur du parc public n'a que faire ;
#   - « Prochaines étapes » annonçait « ./hubctl → Apps → Ajouter une
#     application » (menu inexistant) et un assistant IA que rien n'installe.
#
# install.sh est un script sudo linéaire : ses morceaux à tester vivent dans
# scripts/lib/install-lib.sh (sourcé par le script et par ce test).
# shellcheck disable=SC1090
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LIB="$ROOT/scripts/lib/install-lib.sh"

fail() { echo "❌ FAIL: $*" >&2; exit 1; }
pass() { echo "✅ $*"; }

[ -f "$LIB" ] || fail "$LIB absent — install.sh doit sourcer sa lib de fonctions testables"

TMP="$(mktemp -d /tmp/install-sh-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

# ── 1. Parsing : le runner CI est en opt-in ─────────────────────────────────
( source "$LIB"; install_parse_args;        [ "$RUNNER" = false ] ) || fail "défaut : RUNNER doit être false"
( source "$LIB"; install_parse_args --runner; [ "$RUNNER" = true ]  ) || fail "--runner → RUNNER=true"
( source "$LIB"; install_parse_args --no-runner; [ "$RUNNER" = false ] ) || fail "--no-runner (compat) → RUNNER=false"
( source "$LIB"; install_parse_args --force; [ "$FORCE" = true ] && [ "$RUNNER" = false ] ) || fail "--force n'installe pas le runner"
usage="$(source "$LIB"; install_parse_args --help)"
grep -q -- "--runner" <<<"$usage" || fail "l'aide doit documenter --runner"
if ( source "$LIB"; install_parse_args --bogus ) >/dev/null 2>&1; then
    fail "argument inconnu → doit sortir en erreur"
fi
pass "parsing : runner en opt-in, --no-runner accepté, --help à jour"

# ── 2. Sans --runner : aucune résolution d'origin, aucun prompt ────────────
mkdir -p "$TMP/bin"
cat > "$TMP/bin/git" <<'EOF'
#!/usr/bin/env bash
echo "git appelé" >> "$GIT_MARKER"
exit 99
EOF
chmod +x "$TMP/bin/git"
out="$(GIT_MARKER="$TMP/marker" PATH="$TMP/bin:$PATH" \
       bash -c "source '$LIB'; REAL_USER=test; RUNNER=false; phase_runner_ci" </dev/null)"
grep -q "non demandé" <<<"$out" || fail "sans --runner : message « non demandé » attendu — obtenu : $out"
[ ! -e "$TMP/marker" ] || fail "sans --runner : git ne doit pas être appelé (aucune résolution d'origin)"
pass "sans --runner : rien n'est tenté, un seul message"

# ── 3. Avec --runner : origin résolu, installation tentée avec les bons args ─
out="$(bash -c "
    source '$LIB'
    REAL_USER=test; RUNNER=true
    git() { echo 'git@github.com:acme/mon-parc.git'; }
    resolve_hub_github_pat() { echo pat-test; }
    install_github_runner() { echo \"runner:\$1:\$2:\$3:\$4\" >> '$TMP/calls'; }
    phase_runner_ci" </dev/null)"
grep -q "runner:acme:mon-parc:pat-test:test" "$TMP/calls" 2>/dev/null \
    || fail "--runner : install_github_runner doit être appelé avec owner/name/pat/user — obtenu : $(cat "$TMP/calls" 2>/dev/null)"
pass "--runner : résolution d'origin + installation avec owner/name/pat/user"

# ── 4. Avec --runner mais origin introuvable : avertissement, rien d'installé ─
out="$(bash -c "
    source '$LIB'
    REAL_USER=test; RUNNER=true
    git() { return 1; }
    install_github_runner() { touch '$TMP/called'; }
    phase_runner_ci" </dev/null)"
[ ! -e "$TMP/called" ] || fail "origin introuvable → aucune installation"
grep -q "origin introuvable" <<<"$out" || fail "origin introuvable → avertissement attendu — obtenu : $out"
pass "--runner sans origin : avertissement, rien d'installé"

# ── 5. Guidance de fin : vraie à la date de livraison ──────────────────────
out="$(bash -c "source '$LIB'; HOST_IP=192.0.2.10; API_PORT=8000; print_next_steps")"
grep -q "https://192.0.2.10" <<<"$out"         || fail "guidance : URL du Hub attendue"
grep -q "mot de passe admin" <<<"$out"         || fail "guidance : changement du mot de passe admin attendu"
grep -q "192.0.2.10:8000/api/pki/ca.crt" <<<"$out" || fail "guidance : URL de téléchargement de la CA attendue — obtenu : $out"
grep -q "Ajouter une application" <<<"$out"    && fail "guidance : ne doit plus annoncer un menu hubctl inexistant"
grep -q "demande à l'IA" <<<"$out"             && fail "guidance : ne doit plus annoncer l'assistant IA (rien ne l'installe)"
grep -q "app install <url-git-du-depot>" <<<"$out" || fail "guidance : la commande d'installation d'une app doit etre annoncee — obtenu : $out"
pass "guidance : URL, mot de passe, CA, installation d'une app — ni menu inexistant ni assistant IA"

# ── 6. Services hôtes : rendu + installation idempotente (phase 3c) ──────────
# hubctl-update n'était installé par personne (uniquement « commandes à lancer
# à la main » par hubctl init) : le cockpit Admin du Hub restait sur « Relance
# automatique suspendue / état inconnu ». L'installeur pose maintenant les deux
# unités par la même fonction.
SVC="$TMP/svc"
mkdir -p "$SVC/root/hubctl_src/packaging" "$SVC/etc" "$SVC/bin"
printf '[Service]\nUser=@REAL_USER@\nWorkingDirectory=@PARC_ROOT@\n' \
    > "$SVC/root/hubctl_src/packaging/hubctl-test.service"
cat > "$SVC/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$SYSTEMCTL_LOG"
if [ "$1" = "is-active" ]; then
    [ -f "$ACTIVE_FILE" ] && exit 0 || exit 3
fi
exit 0
EOF
chmod +x "$SVC/bin/systemctl"
: > "$SVC/systemctl.log"
svc() {  # svc : un appel à install_host_service sur la fixture (passerelle docker0 indéterminable)
    # docker0_gateway est simulée : le vrai Docker du poste ne doit pas influencer le test.
    PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
        bash -c "source '$LIB'; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service test"
}
out="$(svc)" || fail "install_host_service : premier appel doit réussir — $out"
unit="$SVC/etc/hubctl-test.service"
[ -f "$unit" ] || fail "l'unit rendue doit être posée dans SYSTEMD_UNIT_DIR — $out"
grep -q '^User=test$' "$unit" && grep -q "^WorkingDirectory=$SVC/root$" "$unit" \
    || fail "l'unit doit être rendue (plus de @REAL_USER@/@PARC_ROOT@) : $(cat "$unit")"
grep -q '@' "$unit" && fail "un placeholder subsiste dans l'unit rendue : $(cat "$unit")"
grep -q "installé et activé" <<<"$out" || fail "premier appel : « installé et activé » attendu — $out"
grep -q "systemctl daemon-reload" "$SVC/systemctl.log" || fail "daemon-reload attendu après pose de l'unit"
pass "service hôte : unit rendue sans placeholder, posée, daemon-reload, activée"

: > "$SVC/systemctl.log"
out="$(svc)" || fail "deuxième appel : doit réussir — $out"
grep -q "déjà à jour" <<<"$out" || fail "deuxième appel : « déjà à jour » attendu — $out"
grep -q "daemon-reload" "$SVC/systemctl.log" && fail "deuxième appel sans changement : pas de daemon-reload"
grep -q "enable --now hubctl-test.service" "$SVC/systemctl.log" || fail "deuxième appel : enable --now (idempotent) attendu"
pass "service hôte : relance sans changement = pas de daemon-reload"

printf '[Service]\nUser=@REAL_USER@\nWorkingDirectory=@PARC_ROOT@\nExecStart=/bin/true\n' \
    > "$SVC/root/hubctl_src/packaging/hubctl-test.service"
: > "$SVC/systemctl.log"
out="$(svc)" || fail "gabarit modifié : doit réussir — $out"
grep -q "daemon-reload" "$SVC/systemctl.log" || fail "gabarit modifié : daemon-reload attendu"
grep -q "^ExecStart=/bin/true$" "$unit" || fail "gabarit modifié : l'unit posée doit être le nouveau rendu"
pass "service hôte : gabarit modifié = unit reposée + daemon-reload"

mv "$SVC/root/hubctl_src/packaging/hubctl-test.service" "$SVC/root/hubctl_src/packaging/hubctl-test.service.off"
if out="$(svc)"; then fail "gabarit absent : doit échouer sans être fatal"; fi
grep -q "Gabarit d'unit introuvable" <<<"$out" || fail "gabarit absent : avertissement attendu — $out"
pass "service hôte : gabarit absent → avertissement, échec propre"

# @DOCKER_GATEWAY@ (passerelle docker0) : l'installeur la calcule LUI-MÊME et rend
# le gabarit. Verdict VM 26/11 : l'unit rendue en cache par hubctl init
# (.rendered/) était périmée après une montée de version → « déjà à jour » alors
# que l'unit posée était l'ancienne. Le cache n'est plus qu'un repli.
mv "$SVC/root/hubctl_src/packaging/hubctl-test.service.off" "$SVC/root/hubctl_src/packaging/hubctl-test.service"
printf '[Service]\nUser=@REAL_USER@\nWorkingDirectory=@PARC_ROOT@\nExecStart=/x --host @DOCKER_GATEWAY@\n' \
    > "$SVC/root/hubctl_src/packaging/hubctl-test.service"
rm -f "$unit"; rm -rf "$SVC/root/hubctl_src/packaging/.rendered"
if out="$(svc)"; then fail "passerelle docker0 indéterminable et pas de repli : doit refuser"; fi
grep -q "Passerelle docker0 indéterminable" <<<"$out" || fail "passerelle inconnue : refus explicite attendu — $out"
[ ! -e "$unit" ] || fail "passerelle inconnue : aucune unit ne doit être posée"
pass "service hôte : @DOCKER_GATEWAY@ sans passerelle ni repli → refus, rien posé"

svc_gw() {  # comme svc, avec une passerelle docker0 simulée (blancs volontaires)
    PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
        bash -c "source '$LIB'; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { echo ' $1 '; }; install_host_service test"
}
out="$(svc_gw 172.17.0.1)" || fail "passerelle connue : doit réussir — $out"
grep -q -- '--host 172.17.0.1$' "$unit" || fail "la passerelle docker0 doit être substituée (blancs retirés) : $(cat "$unit")"
grep -q '^User=test$' "$unit" || fail "l'unit doit être rendue depuis le gabarit : $(cat "$unit")"
pass "service hôte : @DOCKER_GATEWAY@ calculé par l'installeur, gabarit rendu ici"

mkdir -p "$SVC/root/hubctl_src/packaging/.rendered"
printf '[Service]\nUser=cache-perime\nExecStart=/x --host 10.9.9.1\n' \
    > "$SVC/root/hubctl_src/packaging/.rendered/hubctl-test.service"
: > "$SVC/systemctl.log"
out="$(svc_gw 172.17.0.1)" || fail "cache présent : doit réussir — $out"
grep -q "cache-perime" "$unit" && fail "un cache .rendered/ périmé ne doit pas être posé : $(cat "$unit")"
grep -q -- '--host 172.17.0.1$' "$unit" || fail "le gabarit doit l'emporter sur le cache : $(cat "$unit")"
pass "service hôte : un cache .rendered/ périmé ne prime pas sur le gabarit"

rm -f "$unit"
out="$(PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
    bash -c "source '$LIB'; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service test")" \
    || fail "sans passerelle mais avec le rendu hubctl : doit réussir — $out"
grep -q '^User=cache-perime$' "$unit" || fail "le rendu de hubctl doit servir de repli : $(cat "$unit")"
pass "service hôte : sans passerelle calculable, repli sur l'unit rendue par hubctl init"

# ── 7. Mode --check : parsing et aide (tâche 6, plan moteur L1) ─────────────
# Le moteur (hubctl) appelle `install.sh --check` en simple utilisateur à
# l'étape Préparer : une ligne JSON des étapes hôte qu'une installation à
# jour exigerait (spec §9). Aucun root, aucune écriture.
( source "$LIB"; install_parse_args --check; [ "$CHECK" = true ] ) || fail "--check → CHECK=true"
( source "$LIB"; install_parse_args; [ "$CHECK" = false ] ) || fail "défaut : CHECK doit être false"
usage="$(source "$LIB"; install_parse_args --help)"
grep -q -- "--check" <<<"$usage" || fail "l'aide doit documenter --check"
grep -q "Sans root" <<<"$usage" || fail "l'aide --check doit dire « Sans root »"
pass "--check : parsing (CHECK, défaut false), aide documentée"

# ── 8. install_check : fixture hôte factice ─────────────────────────────────
# Stubs dans PATH : dpkg-query (MISSING_PKGS), docker (FAKE_COMPOSE_VERSION),
# id (FAKE_GROUPS) ; python3 est le vrai. daemon.json piloté par DAEMON_JSON
# (défaut : /etc/docker/daemon.json) — sinon le résultat dépendrait de la
# machine qui lance les tests.
CHK="$TMP/chk"
mkdir -p "$CHK/bin" "$CHK/etc" "$CHK/root/hubctl_src/packaging"
cat > "$CHK/bin/dpkg-query" <<'EOF'
#!/usr/bin/env bash
pkg=""
for a in "$@"; do pkg="$a"; done
if [ -n "${MISSING_PKGS:-}" ] && printf '%s\n' ${MISSING_PKGS} | grep -qx -- "$pkg"; then
    echo "deinstall ok config-files"
else
    echo "install ok installed"
fi
EOF
cat > "$CHK/bin/docker" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "compose" ] && [ "${2:-}" = "version" ]; then
    printf '%s\n' "${FAKE_COMPOSE_VERSION:-5.10.0}"
    exit 0
fi
exit 0
EOF
cat > "$CHK/bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    -nG) printf '%s\n' "${FAKE_GROUPS:-test docker}" ;;
    -un) printf '%s\n' "${FAKE_USER:-test}" ;;
    *)   /usr/bin/id "$@" 2>/dev/null || true ;;
esac
EOF
chmod +x "$CHK/bin/dpkg-query" "$CHK/bin/docker" "$CHK/bin/id"
printf '%s' '{"default-address-pools": [{"base": "172.16.0.0/12", "size": 24}, {"base": "10.200.0.0/14", "size": 24}]}' > "$CHK/daemon.json.ok"
printf '%s' '{"default-address-pools": [{"base": "172.16.0.0/12", "size": 24}]}' > "$CHK/daemon.json.ko"
chk() {  # un appel install_check sur la fixture (env : MISSING_PKGS, FAKE_COMPOSE_VERSION, FAKE_GROUPS, DAEMON_JSON)
    PATH="$CHK/bin:$PATH" SYSTEMD_UNIT_DIR="$CHK/etc" DAEMON_JSON="${DAEMON_JSON:-$CHK/daemon.json.ok}" \
        bash -c "source '$LIB'; ROOT_DIR='$CHK/root'; REAL_USER=test; install_check"
}

# 8a. JSON valide sur UNE ligne ; un paquet manquant → exactement package:git
out="$(MISSING_PKGS=git chk)"
python3 -m json.tool <<<"$out" >/dev/null || fail "install_check doit imprimer un JSON valide — obtenu : $out"
[ "$(wc -l <<<"$out")" -eq 1 ] || fail "install_check : UNE seule ligne attendue — obtenu : $out"
python3 - "$out" <<'PY' || fail "un paquet manquant doit donner une étape host package:git"
import json, sys; d = json.loads(sys.argv[1]); assert [s["id"] for s in d["host_steps"]] == ["package:git"], d
PY
pass "install_check : JSON valide sur une ligne ; git manquant → exactement package:git"

# 8b. Tout est à jour → host_steps: []
out="$(chk)"
python3 - "$out" <<'PY' || fail "tout à jour → host_steps doit être vide"
import json, sys; d = json.loads(sys.argv[1]); assert d["host_steps"] == [], d
PY
pass "install_check : tout à jour → host_steps: []"

# 8c. daemon.json absent → rien dans host_steps, une entrée dans info ;
#     pools incomplets → daemon_pools_present échoue (→ étape daemon_json)
out="$(DAEMON_JSON="$CHK/daemon.json.absente" chk)"
python3 - "$out" <<'PY' || fail "daemon.json absent → host_steps vide + une info"
import json, sys; d = json.loads(sys.argv[1])
assert d["host_steps"] == [], d
assert len(d["info"]) == 1 and "daemon.json" in d["info"][0], d
PY
( DAEMON_JSON="$CHK/daemon.json.ok" bash -c "source '$LIB'; daemon_pools_present" ) \
    || fail "pools présents → daemon_pools_present doit réussir"
if DAEMON_JSON="$CHK/daemon.json.ko" bash -c "source '$LIB'; daemon_pools_present" 2>/dev/null; then
    fail "pools incomplets → daemon_pools_present doit échouer"
fi
pass "daemon.json : absent → info seulement ; pools incomplets → étape hôte"

# 8d. Unité dérivante → exactement unit:hubctl-update.service ; render_unit
#     imprime l'unit seule (stdout pur, l'aide au diagnostic passe ailleurs)
printf '[Service]\nExecStart=/bin/true\n' > "$CHK/root/hubctl_src/packaging/hubctl-update.service"
printf '[Service]\nExecStart=/bin/old\n' > "$CHK/etc/hubctl-update.service"
out="$(chk)"
python3 - "$out" <<'PY' || fail "unité dérivante → exactement unit:hubctl-update.service"
import json, sys; d = json.loads(sys.argv[1]); assert [s["id"] for s in d["host_steps"]] == ["unit:hubctl-update.service"], d
PY
out="$(bash -c "source '$LIB'; ROOT_DIR='$CHK/root'; REAL_USER=test; render_unit hubctl-update.service")"
[ "$out" = "[Service]"$'\n'"ExecStart=/bin/true" ] || fail "render_unit doit imprimer l'unit rendue seule — obtenu : $out"
pass "install_check : unité dérivante → exactement unit:hubctl-update.service (render_unit pur)"

# 8e. Compose sous le plancher → exactement compose:docker-compose
printf '[Service]\nExecStart=/bin/true\n' > "$CHK/etc/hubctl-update.service"   # unit alignée
out="$(FAKE_COMPOSE_VERSION=5.6.0 chk)"
python3 - "$out" <<'PY' || fail "compose 5.6.0 → exactement compose:docker-compose"
import json, sys; d = json.loads(sys.argv[1]); assert [s["id"] for s in d["host_steps"]] == ["compose:docker-compose"], d
PY
pass "install_check : compose 5.6.0 < plancher → compose:docker-compose"

# 8f. Utilisateur hors du groupe docker → group:docker
out="$(FAKE_GROUPS="test adm" chk)"
python3 - "$out" <<'PY' || fail "hors groupe docker → étape group:docker"
import json, sys; d = json.loads(sys.argv[1]); assert [s["id"] for s in d["host_steps"]] == ["group:docker"], d
PY
pass "install_check : utilisateur hors groupe docker → group:docker"

# 8g. install.sh --check réel, en utilisateur simple : exit 0, JSON valide,
#     jamais de sudo (lecture seule sur la vraie machine)
out="$(bash "$ROOT/install.sh" --check </dev/null 2>&1)" && rc=0 || rc=$?
[ "$rc" -eq 0 ] || fail "install.sh --check doit sortir 0 en utilisateur simple — rc=$rc : $out"
printf '%s\n' "$out" | tail -n1 > "$TMP/check.json"
python3 -m json.tool "$TMP/check.json" >/dev/null || fail "install.sh --check : dernière ligne JSON invalide — $out"
grep -q "host_steps" "$TMP/check.json" || fail "install.sh --check : JSON sans host_steps — $out"
if grep -q "nécessite sudo" <<<"$out"; then fail "install.sh --check ne doit pas réclamer sudo — $out"; fi
pass "install.sh --check réel : exit 0, JSON valide, sans jamais réclamer sudo"

# 8h. Listes de paquets et plancher compose : fonctions de la lib, unique
#     source de vérité — install.sh n'a plus de liste en dur
base="$(bash -c "source '$LIB'; install_packages_base")"
[ "$base" = "$(printf 'curl\nca-certificates\ngnupg')" ] || fail "install_packages_base inattendu — $base"
repo="$(bash -c "source '$LIB'; install_packages_docker_repo")"
grep -qx "docker-ce" <<<"$repo" && grep -qx "docker-compose-plugin" <<<"$repo" \
    || fail "install_packages_docker_repo : docker-ce + docker-compose-plugin attendus — $repo"
distro="$(bash -c "source '$LIB'; install_packages_docker_distro")"
grep -qx "docker.io" <<<"$distro" && grep -qx "docker-compose-v2" <<<"$distro" \
    || fail "install_packages_docker_distro : docker.io + docker-compose-v2 attendus — $distro"
common="$(bash -c "source '$LIB'; install_packages_common")"
for p in python3 python3-venv python3-pip git make openssl curl iproute2 rsync gh nodejs npm; do
    grep -qx "$p" <<<"$common" || fail "install_packages_common : $p attendu — $common"
done
if grep -qE '^(PACKAGES|PACKAGES_BASE)=\(' "$ROOT/install.sh"; then
    fail "install.sh ne doit plus définir de liste de paquets en dur (source : la lib)"
fi
if grep -q '^version_ge()' "$ROOT/install.sh"; then
    fail "version_ge doit vivre dans la lib (unique source de vérité)"
fi
grep -q "read -r -a PACKAGES" "$ROOT/install.sh" || fail "install.sh doit consommer les listes par read -r -a"
( source "$LIB"; compose_meets_floor 5.7.0 && compose_meets_floor v5.10.0 \
    && ! compose_meets_floor 5.6.0 && [ "$COMPOSE_FLOOR" = "5.7.0" ] ) \
    || fail "plancher compose : compose_meets_floor + COMPOSE_FLOOR=5.7.0 attendus dans la lib"
pass "listes de paquets + plancher compose : fonctions de la lib, consommées par read -r -a"

# ── install_host_service avec extension .timer (réparation) ─────────────────
# La détection `--check` scanne TOUS les gabarits (dont repair.service et
# repair.timer) : le remède unique `sudo ./install.sh` doit donc pouvoir les
# poser, sinon une étape hôte détectée ne peut jamais être levée.
printf '[Unit]\nDescription=t\n[Timer]\nOnCalendar=@REPAIR_ONCALENDAR@\nUnit=hubctl-repair.service\n[Install]\nWantedBy=timers.target\n' \
    > "$SVC/root/hubctl_src/packaging/hubctl-repair.timer"
: > "$SVC/systemctl.log"
out="$(PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
    bash -c "source '$LIB'; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service repair.timer")" \
    || fail "install_host_service repair.timer : doit réussir — $out"
tunit="$SVC/etc/hubctl-repair.timer"
[ -f "$tunit" ] || fail "le timer rendu doit être posé — $out"
grep -q '^OnCalendar=\*-\*-\* 04:30:00$' "$tunit" || fail "OnCalendar par défaut attendu (04:30) : $(cat "$tunit")"
grep -q "enable --now hubctl-repair.timer" "$SVC/systemctl.log" || fail "enable --now du timer attendu"
pass "timer : install_host_service repair.timer = rendu + enable --now (OnCalendar par défaut)"

: > "$SVC/systemctl.log"
out="$(REPAIR_TIMER_ONELINER='*-*-* 05:45:00' PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
    bash -c "source '$LIB'; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service repair.timer")" \
    || fail "timer surchargé : doit réussir — $out"
grep -q '^OnCalendar=\*-\*-\* 05:45:00$' "$tunit" || fail "OnCalendar surchargé attendu : $(cat "$tunit")"
pass "timer : @REPAIR_ONCALENDAR@ surchargé via REPAIR_TIMER_ONELINER"

# ── Service one-shot (réparation) : activé SANS démarrage, jamais fatal ────
# Constat labo 07/12 : `enable --now` sur hubctl-repair.service attend la fin
# du premier cycle de réparation et propage son code de sortie (1 = remède en
# attente de validation) → install.sh mourait en silence sous set -e.
printf '[Unit]\nDescription=r\n[Service]\nType=oneshot\nExecStart=/bin/true\n[Install]\nWantedBy=multi-user.target\n' \
    > "$SVC/root/hubctl_src/packaging/hubctl-repair.service"
: > "$SVC/systemctl.log"
out="$(PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
    bash -c "source '$LIB'; set -e; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service repair --no-start")" \
    || fail "install_host_service repair --no-start : doit réussir — $out"
[ -f "$SVC/etc/hubctl-repair.service" ] || fail "le service de réparation doit être posé — $out"
grep -q "systemctl enable hubctl-repair.service$" "$SVC/systemctl.log" || fail "enable (sans --now) attendu pour le one-shot : $(cat "$SVC/systemctl.log")"
grep -q -- "--now hubctl-repair.service" "$SVC/systemctl.log" && fail "un service one-shot piloté par timer ne doit pas être démarré par l'installeur"
grep -q "activé sans démarrage" <<<"$out" || fail "message « activé sans démarrage » attendu — $out"
pass "one-shot : activé sans démarrage (jamais de cycle de réparation dans install.sh)"

# Une activation qui échoue ne doit JAMAIS tuer install.sh (contrat « jamais fatal »).
# Stub dédié : enable échoue ; restauré juste après (les cas suivants réutilisent le stub normal).
cat > "$SVC/bin/systemctl.refus" <<'STUBREFUS'
#!/usr/bin/env bash
echo "systemctl $*" >> "$SYSTEMCTL_LOG"
if [ "$1" = "enable" ]; then echo "Unit not found" >&2; exit 1; fi
if [ "$1" = "is-active" ]; then exit 3; fi
exit 0
STUBREFUS
chmod +x "$SVC/bin/systemctl.refus"
cp "$SVC/bin/systemctl" "$SVC/bin/systemctl.normal"
cp "$SVC/bin/systemctl.refus" "$SVC/bin/systemctl"
: > "$SVC/systemctl.log"
out="$(PATH="$SVC/bin:$PATH" SYSTEMCTL_LOG="$SVC/systemctl.log" SYSTEMD_UNIT_DIR="$SVC/etc" \
    bash -c "source '$LIB'; set -e; ROOT_DIR='$SVC/root'; REAL_USER=test; docker0_gateway() { return 1; }; install_host_service test; echo SURVIVANT")" \
    || fail "un enable en échec ne doit pas arrêter l'appelant (set -e) — $out"
cp "$SVC/bin/systemctl.normal" "$SVC/bin/systemctl"
grep -q "SURVIVANT" <<<"$out" || fail "l'appelant doit survivre à un enable en échec — $out"
grep -q "Activation de hubctl-test.service impossible" <<<"$out" || fail "un avertissement explicite est attendu — $out"
pass "unité hôte : activation en échec → avertissement, install.sh continue"

# ── install.sh pose les QUATRE unités hôtes ────────────────────────────────
# (atelier, update, repair, repair.timer) : le remède `sudo ./install.sh`
# doit couvrir l'univers complet de la détection --check.
grep -q "install_host_service repair --no-start$" install.sh || fail "install.sh doit poser hubctl-repair.service sans le démarrer"
grep -q "install_host_service repair.timer" install.sh || fail "install.sh doit poser hubctl-repair.timer"
pass "install.sh : pose les quatre unités hôtes (atelier, update, repair, repair.timer)"

echo ""
echo "✅ test_install_sh.sh : 27 cas OK"
