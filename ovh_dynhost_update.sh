#!/usr/bin/env bash
# =============================================================================
# OVH DynHost Updater
# =============================================================================
# Usage :
#   ./ovh_dynhost_update.sh                  → mise à jour normale
#   ./ovh_dynhost_update.sh --setup          → assistant de configuration
#   ./ovh_dynhost_update.sh --force          → force la maj
#   ./ovh_dynhost_update.sh --verbose        → mode verbeux
#   ./ovh_dynhost_update.sh --uninstall      → supprimer cron + config
# =============================================================================

set -uo pipefail

# ─── Couleurs ────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

# ─── Chemins ─────────────────────────────────────────────────────────────────
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
CONFIG_DIR="/root/.config/ovh-dynhost"
CONFIG_FILE="${CONFIG_DIR}/config"
LOG_FILE="${CONFIG_DIR}/dynhost.log"
LOG_FILE_OLD="${CONFIG_DIR}/dynhost.log.1"
IP_CACHE_FILE="${CONFIG_DIR}/last_ip"

# ─── Valeurs par défaut (surchargées par la config) ──────────────────────────
LOG_MAX_KB=512        # taille max du log en Ko avant rotation (défaut : 512 Ko)
LOG_KEEP_ROTATIONS=1  # nombre d'anciens logs conservés

# ─── Options ─────────────────────────────────────────────────────────────────
FORCE=false
VERBOSE=false
SETUP=false
UNINSTALL=false

for arg in "$@"; do
  case "$arg" in
    --force)     FORCE=true ;;
    --verbose)   VERBOSE=true ;;
    --setup)     SETUP=true ;;
    --uninstall) UNINSTALL=true ;;
    --help|-h)
      echo -e "${BOLD}OVH DynHost Updater${NC}"
      echo "  --setup      Assistant de configuration"
      echo "  --force      Forcer la mise à jour"
      echo "  --verbose    Mode verbeux"
      echo "  --uninstall  Supprimer cron + config"
      exit 0
      ;;
  esac
done

# ─── Affichage console (stdout) ───────────────────────────────────────────────
print_line() { echo -e "$*"; }

# ─── Log — stderr pour affichage, fichier pour persistance ───────────────────
# stdout = jamais utilisé ici (évite de polluer les $(...))
log() {
  local level="$1"; shift
  local msg="$*"
  local ts; ts=$(date '+%Y-%m-%d %H:%M:%S')
  mkdir -p "$CONFIG_DIR"

  # Rotation si le log dépasse LOG_MAX_KB
  rotate_log

  echo "${ts} [${level}] ${msg}" >> "$LOG_FILE"

  case "$level" in
    INFO)    if $VERBOSE; then echo -e "${CYAN}[INFO]${NC} ${msg}" >&2; fi ;;
    SUCCESS) echo -e "${GREEN}[✔]${NC} ${msg}" >&2 ;;
    WARN)    echo -e "${YELLOW}[⚠]${NC} ${msg}" >&2 ;;
    ERROR)   echo -e "${RED}[✖]${NC} ${msg}" >&2 ;;
  esac
}

die() { log ERROR "$*"; exit 1; }

# ─── Rotation des logs ────────────────────────────────────────────────────────
rotate_log() {
  [[ ! -f "$LOG_FILE" ]] && return
  local size_kb
  size_kb=$(du -k "$LOG_FILE" 2>/dev/null | cut -f1) || return
  if (( size_kb >= LOG_MAX_KB )); then
    mv -f "$LOG_FILE" "$LOG_FILE_OLD" 2>/dev/null || true
    touch "$LOG_FILE"
    local ts; ts=$(date '+%Y-%m-%d %H:%M:%S')
    echo "${ts} [INFO] Log tourné (${size_kb} Ko ≥ ${LOG_MAX_KB} Ko). Ancien log : ${LOG_FILE_OLD}" >> "$LOG_FILE"
  fi
}

# ─── Vérification et installation des dépendances ───────────────────────────
check_and_install_deps() {
  local missing=()

  print_line "\n${BOLD}Vérification des dépendances...${NC}"

  for item in "curl:curl" "dig:dnsutils" "crontab:cron"; do
    local cmd="${item%%:*}"
    local pkg="${item##*:}"
    if ! command -v "$cmd" &>/dev/null; then
      missing+=("$pkg")
      print_line "  ${YELLOW}[manquant]${NC} ${cmd}  →  paquet : ${pkg}"
    else
      print_line "  ${GREEN}[ok]${NC} ${cmd}"
    fi
  done

  if [[ ${#missing[@]} -eq 0 ]]; then
    print_line "  ${GREEN}[✔] Toutes les dépendances sont présentes.${NC}"
    return 0
  fi

  print_line "\n${YELLOW}Paquets à installer :${NC} ${missing[*]}"

  if ! command -v apt-get &>/dev/null; then
    die "apt-get non disponible. Installez manuellement : ${missing[*]}"
  fi

  print_line "${CYAN}→ Installation via apt...${NC}\n"
  apt-get update -qq
  apt-get install -y -qq "${missing[@]}"

  if [[ " ${missing[*]} " == *" cron "* ]]; then
    systemctl enable cron --quiet 2>/dev/null || true
    systemctl start  cron --quiet 2>/dev/null || true
    print_line "  ${GREEN}[✔] Service cron activé.${NC}"
  fi

  print_line "\n${GREEN}[✔] Dépendances installées.${NC}\n"
}

# ─── Gestion du cron ─────────────────────────────────────────────────────────
install_cron() {
  local interval="$1"
  local CRON_REBOOT="@reboot sleep 10 && ${SCRIPT_PATH} >> ${LOG_FILE} 2>&1"
  local CRON_PERIODIC="*/${interval} * * * * ${SCRIPT_PATH} >> ${LOG_FILE} 2>&1"

  local existing=""
  existing=$(crontab -l 2>/dev/null | grep -v "${SCRIPT_PATH}" | grep -v "^$" || true)

  if [[ -n "$existing" ]]; then
    printf '%s\n%s\n%s\n' "$existing" "$CRON_REBOOT" "$CRON_PERIODIC" | crontab -
  else
    printf '%s\n%s\n' "$CRON_REBOOT" "$CRON_PERIODIC" | crontab -
  fi

  print_line "\n${GREEN}[✔] Tâches cron installées :${NC}"
  print_line "    ${CYAN}@reboot + 10s${NC}        → exécution au démarrage"
  print_line "    ${CYAN}toutes les ${interval} min${NC}   → vérification périodique"
  print_line "\n    Script : ${SCRIPT_PATH}"
  print_line "    Logs   : ${LOG_FILE} (max ${LOG_MAX_KB} Ko, rotation auto)"
}

remove_cron() {
  local tmp=""
  tmp=$(crontab -l 2>/dev/null | grep -v "${SCRIPT_PATH}" | grep -v "^$" || true)
  if [[ -z "$tmp" ]]; then
    crontab -r 2>/dev/null || true
  else
    echo "$tmp" | crontab -
  fi
  print_line "${GREEN}[✔] Entrées cron supprimées.${NC}"
}

# ─── Désinstallation ─────────────────────────────────────────────────────────
run_uninstall() {
  print_line "\n${BOLD}${RED}Désinstallation OVH DynHost Updater${NC}\n"
  remove_cron
  read -rp "Supprimer la config et les logs (${CONFIG_DIR}) ? [o/N] : " CONFIRM
  if [[ "${CONFIRM,,}" == "o" ]]; then
    rm -rf "$CONFIG_DIR"
    print_line "${GREEN}[✔] Config supprimée.${NC}"
  fi
  print_line "\n${GREEN}[✔] Désinstallation terminée.${NC}\n"
  exit 0
}

# ─── Assistant de configuration ──────────────────────────────────────────────
run_setup() {
  print_line "\n${BOLD}${BLUE}╔════════════════════════════════════════════╗${NC}"
  print_line "${BOLD}${BLUE}║     Configuration OVH DynHost Updater      ║${NC}"
  print_line "${BOLD}${BLUE}╚════════════════════════════════════════════╝${NC}\n"

  check_and_install_deps

  print_line "${CYAN}Identifiants DynHost :${NC}"
  print_line "  Espace client OVH → Domaines → DynHost → Gérer les accès → Ajouter"
  print_line ""

  read -rp "Identifiant DynHost (ex: mon-domaine.fr-login) : " OVH_LOGIN
  read -rsp "Mot de passe DynHost : " OVH_PASSWORD; echo ""
  read -rp "Nom d'hôte DynHost   (ex: home.mon-domaine.fr) : " OVH_HOSTNAME

  print_line ""
  read -rp "Intervalle de vérification en minutes [5] : " CHECK_INTERVAL
  CHECK_INTERVAL="${CHECK_INTERVAL:-5}"
  if ! [[ "$CHECK_INTERVAL" =~ ^[1-9][0-9]*$ ]]; then
    print_line "${YELLOW}Valeur invalide → 5 minutes par défaut.${NC}"
    CHECK_INTERVAL=5
  fi

  print_line ""
  read -rp "Taille max du log avant rotation en Ko [512] : " LOG_MAX_KB_INPUT
  LOG_MAX_KB_INPUT="${LOG_MAX_KB_INPUT:-512}"
  if ! [[ "$LOG_MAX_KB_INPUT" =~ ^[1-9][0-9]*$ ]]; then
    print_line "${YELLOW}Valeur invalide → 512 Ko par défaut.${NC}"
    LOG_MAX_KB_INPUT=512
  fi

  mkdir -p "$CONFIG_DIR"
  chmod 700 "$CONFIG_DIR"
  cat > "$CONFIG_FILE" <<EOF
# Configuration OVH DynHost — généré le $(date)
OVH_LOGIN="${OVH_LOGIN}"
OVH_PASSWORD="${OVH_PASSWORD}"
OVH_HOSTNAME="${OVH_HOSTNAME}"
CHECK_INTERVAL="${CHECK_INTERVAL}"
LOG_MAX_KB="${LOG_MAX_KB_INPUT}"
EOF
  chmod 600 "$CONFIG_FILE"
  touch "$LOG_FILE"

  print_line "\n${GREEN}[✔] Configuration sauvegardée :${NC} ${CONFIG_FILE}"
  print_line ""
  print_line "${CYAN}Installation des tâches cron...${NC}"
  install_cron "$CHECK_INTERVAL"

  print_line "\n${BOLD}${GREEN}[✔] Installation terminée !${NC}"
  print_line "\n${CYAN}→ Première mise à jour dans 3 secondes...${NC}\n"
  sleep 3
}

# ─── Chargement de la configuration ──────────────────────────────────────────
load_config() {
  if [[ ! -f "$CONFIG_FILE" ]]; then
    print_line "${YELLOW}Aucune configuration trouvée.${NC}"
    print_line "Lancez : ${BOLD}$0 --setup${NC}"
    exit 1
  fi
  # shellcheck source=/dev/null
  source "$CONFIG_FILE"

  [[ -z "${OVH_LOGIN:-}" ]]    && die "OVH_LOGIN manquant dans la config."
  [[ -z "${OVH_PASSWORD:-}" ]] && die "OVH_PASSWORD manquant dans la config."
  [[ -z "${OVH_HOSTNAME:-}" ]] && die "OVH_HOSTNAME manquant dans la config."

  # Appliquer les valeurs de config optionnelles
  LOG_MAX_KB="${LOG_MAX_KB:-512}"
}

# ─── Détection IP publique — stdout = IP seule, logs → fichier ───────────────
get_public_ip() {
  local ip=""
  local services=(
    "https://api4.ipify.org"
    "https://ipv4.icanhazip.com"
    "https://checkip.amazonaws.com"
    "https://api.my-ip.io/ip"
  )
  for svc in "${services[@]}"; do
    ip=$(curl -sf --max-time 5 "$svc" 2>/dev/null | tr -d '[:space:]') || true
    if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      local ts; ts=$(date '+%Y-%m-%d %H:%M:%S')
      echo "${ts} [INFO] IP publique via ${svc} : ${ip}" >> "$LOG_FILE"
      if $VERBOSE; then echo -e "${CYAN}[INFO]${NC} IP publique via ${svc} : ${ip}" >&2; fi
      echo "$ip"   # stdout = IP seule
      return 0
    fi
  done
  local ts; ts=$(date '+%Y-%m-%d %H:%M:%S')
  echo "${ts} [ERROR] Impossible de récupérer l'IP publique." >> "$LOG_FILE"
  echo -e "${RED}[✖]${NC} Impossible de récupérer l'IP publique." >&2
  exit 1
}

# ─── IP DNS actuelle — stdout = IP seule ─────────────────────────────────────
get_dynhost_ip() {
  local resolved=""
  if command -v dig &>/dev/null; then
    resolved=$(dig +short "$OVH_HOSTNAME" 2>/dev/null \
      | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | tail -n1) || true
  fi
  if [[ -z "$resolved" ]] && command -v nslookup &>/dev/null; then
    resolved=$(nslookup "$OVH_HOSTNAME" 2>/dev/null \
      | awk '/^Address: / { print $2 }' | tail -n1) || true
  fi
  if [[ -z "$resolved" ]] && command -v host &>/dev/null; then
    resolved=$(host "$OVH_HOSTNAME" 2>/dev/null \
      | awk '/has address/ { print $4 }' | tail -n1) || true
  fi
  echo "${resolved:-inconnu}"
}

# ─── Mise à jour DynHost OVH ─────────────────────────────────────────────────
update_dynhost() {
  local ip="$1"
  local url="https://www.ovh.com/nic/update?system=dyndns&hostname=${OVH_HOSTNAME}&myip=${ip}"

  log INFO "Envoi vers OVH : ${url}"
  local response=""
  response=$(curl -sf --max-time 10 \
    -u "${OVH_LOGIN}:${OVH_PASSWORD}" \
    "$url" 2>/dev/null) || true

  log INFO "Réponse OVH : '${response}'"

  case "$response" in
    good*)    log SUCCESS "IP mise à jour avec succès → ${ip}"; echo "$ip" > "$IP_CACHE_FILE" ;;
    nochg*)   log SUCCESS "IP déjà à jour → ${ip}";            echo "$ip" > "$IP_CACHE_FILE" ;;
    nohost)   die "Hôte introuvable. Vérifiez OVH_HOSTNAME : ${OVH_HOSTNAME}" ;;
    badauth)  die "Identifiants incorrects. Vérifiez OVH_LOGIN / OVH_PASSWORD." ;;
    badagent) die "Agent non autorisé par OVH." ;;
    abuse)    die "Compte bloqué. Contactez le support OVH." ;;
    "")       die "Réponse vide d'OVH — vérifiez identifiants et nom d'hôte." ;;
    *)        die "Réponse inattendue d'OVH : '${response}'" ;;
  esac
}

# ─── Programme principal ──────────────────────────────────────────────────────
main() {
  mkdir -p "$CONFIG_DIR"
  touch "$LOG_FILE"

  if $UNINSTALL; then run_uninstall; fi

  if $SETUP; then
    run_setup
  else
    if ! command -v curl &>/dev/null; then
      die "curl manquant. Lancez : $0 --setup"
    fi
  fi

  load_config

  # ── En mode silencieux (cron), on log uniquement les changements et erreurs ──
  # Le démarrage n'est loggé qu'en verbose pour éviter 288 lignes/jour inutiles
  if $VERBOSE; then
    log INFO "=== Démarrage (args: $*) ==="
  fi

  print_line "\n${BOLD}OVH DynHost Updater${NC} — $(date '+%d/%m/%Y %H:%M:%S')"
  print_line "Script      : ${SCRIPT_PATH}"
  print_line "Hôte cible  : ${CYAN}${OVH_HOSTNAME}${NC}"
  print_line "Intervalle  : ${CYAN}${CHECK_INTERVAL:-?} minute(s)${NC}"
  print_line "Logs        : ${LOG_FILE} (max ${LOG_MAX_KB} Ko)\n"

  local CURRENT_IP DNS_IP CACHED_IP
  CURRENT_IP=$(get_public_ip)
  DNS_IP=$(get_dynhost_ip)
  CACHED_IP=$(cat "$IP_CACHE_FILE" 2>/dev/null || echo "")

  print_line "  IP publique actuelle       : ${BOLD}${CURRENT_IP}${NC}"
  print_line "  IP DNS (${OVH_HOSTNAME})   : ${BOLD}${DNS_IP}${NC}"
  if [[ -n "$CACHED_IP" ]]; then
    print_line "  IP en cache (dernière maj) : ${BOLD}${CACHED_IP}${NC}"
  fi
  print_line ""

  # ── IP inchangée : silence total en mode cron ──────────────────────────────
  if [[ "$CURRENT_IP" == "$CACHED_IP" ]] && ! $FORCE; then
    # Pas de log fichier ici : rien à signaler, évite de remplir le log
    print_line "${GREEN}[✔] IP inchangée (${CURRENT_IP}), aucune mise à jour nécessaire.${NC}\n"
    exit 0
  fi

  if [[ "$CURRENT_IP" == "$DNS_IP" ]] && ! $FORCE; then
    # IP DNS déjà bonne mais pas en cache : on met à jour le cache silencieusement
    print_line "${GREEN}[✔] DNS déjà à jour (${CURRENT_IP}).${NC}\n"
    echo "$CURRENT_IP" > "$IP_CACHE_FILE"
    exit 0
  fi

  # ── Changement d'IP détecté : là on log ───────────────────────────────────
  log INFO "=== Changement d'IP détecté : cache=${CACHED_IP:-vide} dns=${DNS_IP} → nouveau=${CURRENT_IP} ==="
  update_dynhost "$CURRENT_IP"
  print_line ""
}

main "$@"
