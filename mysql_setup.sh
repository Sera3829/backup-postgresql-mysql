#!/bin/bash
# ╔══════════════════════════════════════════════════════════════╗
# ║       MYSQL BACKUP SETUP — Configuration & Installation      ║
# ║       Exécuter avec : sudo bash mysql_setup.sh               ║
# ╚══════════════════════════════════════════════════════════════╝

set -euo pipefail

# ══════════════════════════════════════════════════════════════
#  CONFIGURATION — Remplir avant de lancer le script
# ══════════════════════════════════════════════════════════════

DB_NAME=""                  # Nom de la base de données (ex: monapp)
DB_USER=""                  # User MySQL (ex: root)
DB_PASS=""                  # Mot de passe MySQL (ex: monmotdepasse)

RETENTION_DAILY=""          # Rétention daily en jours (laisser vide = pas de daily)
RETENTION_WEEKLY=""         # Rétention weekly en jours (laisser vide = pas de weekly)

CRON_HOUR_DAILY="2"        # Heure du backup quotidien (ex: 2 pour 2h du matin)
CRON_MIN_DAILY="0"         # Minute du backup quotidien (ex: 0 pour xx:00)
CRON_HOUR_WEEKLY="3"       # Heure du backup hebdomadaire (ex: 3 pour 3h du matin)
CRON_MIN_WEEKLY="0"        # Minute du backup hebdomadaire (ex: 0 pour xx:00)

GOOGLE_EMAIL=""             # Email du compte Google Drive (ex: toi@gmail.com)
RCLONE_REMOTE="gdrive"     # Nom du remote rclone (gdrive par défaut)
LINUX_USER=""               # User Linux du serveur (ex: seraphino)

# ══════════════════════════════════════════════════════════════
#  NE PAS MODIFIER EN DESSOUS DE CETTE LIGNE
# ══════════════════════════════════════════════════════════════

# ── Couleurs ──────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()    { echo -e "${GREEN}[✓]${NC} $*"; }
log_warn()    { echo -e "${YELLOW}[!]${NC} $*"; }
log_error()   { echo -e "${RED}[✗]${NC} $*"; }
log_section() { echo -e "\n${BLUE}══ $* ${NC}"; }

# ── Validation de la configuration ────────────────────────────
log_section "Validation de la configuration"

ERRORS=0

if [[ -z "$DB_NAME" ]]; then
  log_error "DB_NAME est vide — remplis le nom de ta base de données"
  ERRORS=$((ERRORS + 1))
fi

if [[ -z "$DB_USER" ]]; then
  log_error "DB_USER est vide — remplis le user MySQL"
  ERRORS=$((ERRORS + 1))
fi

if [[ -z "$DB_PASS" ]]; then
  log_error "DB_PASS est vide — remplis le mot de passe MySQL"
  ERRORS=$((ERRORS + 1))
fi

if [[ -z "$LINUX_USER" ]]; then
  log_error "LINUX_USER est vide — remplis ton user Linux (ex: seraphino)"
  ERRORS=$((ERRORS + 1))
fi

if [[ -z "$RETENTION_DAILY" && -z "$RETENTION_WEEKLY" ]]; then
  log_error "RETENTION_DAILY et RETENTION_WEEKLY sont tous les deux vides — définis au moins un"
  ERRORS=$((ERRORS + 1))
fi

if [[ $ERRORS -gt 0 ]]; then
  echo ""
  log_error "$ERRORS erreur(s) trouvée(s) — corrige la configuration en haut du script et relance"
  exit 1
fi

log_info "Configuration valide"

# ── Résumé avant installation ──────────────────────────────────
echo ""
echo "════════════════════════════════════════════════════"
echo "  RÉSUMÉ DE LA CONFIGURATION"
echo "════════════════════════════════════════════════════"
echo "  DB Name       : $DB_NAME"
echo "  DB User       : $DB_USER"
echo "  DB Pass       : ****"
echo "  Linux User    : $LINUX_USER"
if [[ -n "$RETENTION_DAILY" ]]; then
  echo "  Daily         : chaque jour à ${CRON_HOUR_DAILY}h${CRON_MIN_DAILY} — rétention ${RETENTION_DAILY}j"
else
  echo "  Daily         : désactivé"
fi
if [[ -n "$RETENTION_WEEKLY" ]]; then
  echo "  Weekly        : chaque dimanche à ${CRON_HOUR_WEEKLY}h${CRON_MIN_WEEKLY} — rétention ${RETENTION_WEEKLY}j"
else
  echo "  Weekly        : désactivé"
fi
if [[ -n "$GOOGLE_EMAIL" ]]; then
  echo "  Google Drive  : $GOOGLE_EMAIL (remote: $RCLONE_REMOTE)"
else
  echo "  Google Drive  : non configuré (backup local uniquement)"
fi
echo "════════════════════════════════════════════════════"
echo ""
read -r -p "Confirmer l'installation ? (oui/non) : " CONFIRM
if [[ "$CONFIRM" != "oui" ]]; then
  echo "Annulé."
  exit 0
fi

# ── Vérifier MySQL installé ────────────────────────────────────
log_section "Vérification MySQL"

if ! command -v mysqldump &>/dev/null; then
  log_warn "MySQL non installé — installation en cours..."
  apt update -q && apt install -y mysql-server mysql-client
  systemctl start mysql
  systemctl enable mysql
  log_info "MySQL installé et démarré"
else
  log_info "MySQL déjà installé"
fi

if ! systemctl is-active --quiet mysql; then
  log_warn "MySQL non démarré — démarrage..."
  systemctl start mysql
fi
log_info "MySQL actif"

# ── Fichier auth MySQL ─────────────────────────────────────────
log_section "Configuration auth MySQL"

cat > /root/.my.cnf << EOF
[client]
user=${DB_USER}
password=${DB_PASS}
EOF
chmod 600 /root/.my.cnf
log_info "Fichier /root/.my.cnf créé"

# Tester la connexion
if mysqladmin ping --silent 2>/dev/null; then
  log_info "Connexion MySQL OK"
else
  log_error "Connexion MySQL échouée — vérifie DB_USER et DB_PASS"
  exit 1
fi

# Vérifier que la DB existe
if mysql -e "USE ${DB_NAME};" 2>/dev/null; then
  log_info "Base de données '${DB_NAME}' trouvée"
else
  log_error "Base de données '${DB_NAME}' introuvable"
  log_error "Crée-la avec : sudo mysql -e \"CREATE DATABASE ${DB_NAME};\""
  exit 1
fi

# ── Créer les dossiers ─────────────────────────────────────────
log_section "Création des dossiers"

mkdir -p /var/backups/mysql
[[ -n "$RETENTION_DAILY" ]]  && mkdir -p /var/backups/mysql/daily
[[ -n "$RETENTION_WEEKLY" ]] && mkdir -p /var/backups/mysql/weekly
log_info "Dossiers créés dans /var/backups/mysql/"

# ── Installer le script de backup ─────────────────────────────
log_section "Installation du script de backup"

cat > /opt/backup_mysql.sh << 'EOF'
#!/bin/bash
set -euo pipefail
cd /tmp

DB_NAME="${DB_NAME:-}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/mysql/daily}"
RETENTION_DAYS="${RETENTION_DAYS:-}"

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="$BACKUP_DIR/${DB_NAME}_${TIMESTAMP}.sql.gz"
LOG_FILE="/var/backups/mysql/backup.log"
START_TIME=$SECONDS

log() {
  local level="$1"; shift
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*" | tee -a "$LOG_FILE"
}

cleanup_on_error() {
  log "ERROR" "Backup interrompu — nettoyage..."
  rm -f "$BACKUP_FILE"
  exit 1
}
trap cleanup_on_error ERR

mkdir -p "$BACKUP_DIR"
log "INFO" "════════════════════════════════════════"
log "INFO" "Backup démarré : DB=$DB_NAME | Dir=$BACKUP_DIR"

if ! mysqladmin ping --silent; then
  log "ERROR" "MySQL inaccessible"
  exit 1
fi

AVAIL_MB=$(df -m "$BACKUP_DIR" | awk 'NR==2 {print $4}')
if (( AVAIL_MB < 500 )); then
  log "WARN" "Espace disque faible : ${AVAIL_MB}MB disponibles"
fi

log "INFO" "mysqldump en cours..."
if mysqldump \
  --single-transaction \
  --routines \
  --triggers \
  --events \
  "$DB_NAME" | gzip > "$BACKUP_FILE"; then
  SIZE=$(du -sh "$BACKUP_FILE" | cut -f1)
  DURATION=$(( SECONDS - START_TIME ))
  log "INFO" "✓ Dump réussi : $BACKUP_FILE ($SIZE) en ${DURATION}s"
else
  log "ERROR" "mysqldump a échoué"
  exit 1
fi

if gunzip -t "$BACKUP_FILE" 2>/dev/null; then
  log "INFO" "✓ Intégrité du dump vérifiée"
else
  log "ERROR" "Le dump semble corrompu"
  exit 1
fi

if [[ -n "$RETENTION_DAYS" ]]; then
  DELETED_COUNT=$(find "$BACKUP_DIR" -name "${DB_NAME}_*.sql.gz" -mtime "+$RETENTION_DAYS" -print -delete | wc -l)
  log "INFO" "${DELETED_COUNT} ancien(s) backup(s) supprimé(s)"
fi

find "$BACKUP_DIR" -name "${DB_NAME}_*.sql.gz" -printf "  %f\n" | tee -a "$LOG_FILE"
log "INFO" "════════ Backup terminé avec succès ════"
exit 0
EOF

chmod +x /opt/backup_mysql.sh
log_info "Script installé dans /opt/backup_mysql.sh"

# ── Vérifier rclone ───────────────────────────────────────────
RCLONE_CONF="/etc/rclone/rclone.conf"
USE_GDRIVE=false

if [[ -n "$GOOGLE_EMAIL" ]]; then
  log_section "Vérification rclone / Google Drive"

  if ! command -v rclone &>/dev/null; then
    log_warn "rclone non installé — installation en cours..."
    curl -fsSL https://rclone.org/install.sh | bash
    log_info "rclone installé"
  else
    log_info "rclone déjà installé"
  fi

  if [[ -f "$RCLONE_CONF" ]] && grep -q "\[${RCLONE_REMOTE}\]" "$RCLONE_CONF" 2>/dev/null; then
    log_info "Remote '${RCLONE_REMOTE}' trouvé dans la config rclone"
    USE_GDRIVE=true
  else
    log_warn "Remote '${RCLONE_REMOTE}' non configuré"
    log_warn "Lance : rclone config (en tant que $LINUX_USER, pas root)"
    log_warn "Puis relance ce script pour activer l'upload Google Drive"
  fi
fi

# ── Installer le cron ─────────────────────────────────────────
log_section "Installation du cron"

# Supprimer les anciennes entrées backup_mysql
crontab -u root -l 2>/dev/null | grep -v "backup_mysql.sh" | crontab -u root - || true

CRON_ENTRIES=""

if [[ -n "$RETENTION_DAILY" ]]; then
  if [[ "$USE_GDRIVE" == true ]]; then
    CRON_ENTRIES+="${CRON_MIN_DAILY} ${CRON_HOUR_DAILY} * * * DB_NAME=${DB_NAME} BACKUP_DIR=/var/backups/mysql/daily RETENTION_DAYS=${RETENTION_DAILY} /opt/backup_mysql.sh && rclone --config ${RCLONE_CONF} copy /var/backups/mysql/daily/ ${RCLONE_REMOTE}:backups/mysql/daily/ --exclude '*.log' >> /var/backups/mysql/cron.log 2>&1"
  else
    CRON_ENTRIES+="${CRON_MIN_DAILY} ${CRON_HOUR_DAILY} * * * DB_NAME=${DB_NAME} BACKUP_DIR=/var/backups/mysql/daily RETENTION_DAYS=${RETENTION_DAILY} /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
  fi
  CRON_ENTRIES+=$'\n'
fi

if [[ -n "$RETENTION_WEEKLY" ]]; then
  if [[ "$USE_GDRIVE" == true ]]; then
    CRON_ENTRIES+="${CRON_MIN_WEEKLY} ${CRON_HOUR_WEEKLY} * * 0 DB_NAME=${DB_NAME} BACKUP_DIR=/var/backups/mysql/weekly RETENTION_DAYS=${RETENTION_WEEKLY} /opt/backup_mysql.sh && rclone --config ${RCLONE_CONF} copy /var/backups/mysql/weekly/ ${RCLONE_REMOTE}:backups/mysql/weekly/ --exclude '*.log' >> /var/backups/mysql/cron.log 2>&1"
  else
    CRON_ENTRIES+="${CRON_MIN_WEEKLY} ${CRON_HOUR_WEEKLY} * * 0 DB_NAME=${DB_NAME} BACKUP_DIR=/var/backups/mysql/weekly RETENTION_DAYS=${RETENTION_WEEKLY} /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
  fi
fi

(
  crontab -u root -l 2>/dev/null || true
  echo ""
  echo "# ── Backup MySQL auto-configuré ──────────────────"
  echo "$CRON_ENTRIES"
) | crontab -u root -

log_info "Cron installé"

# ── Test du backup ────────────────────────────────────────────
log_section "Test du backup"

if sudo DB_NAME="$DB_NAME" BACKUP_DIR="/var/backups/mysql/daily" /opt/backup_mysql.sh; then
  log_info "Backup de test réussi"
else
  log_error "Backup de test échoué — vérifie les logs : cat /var/backups/mysql/backup.log"
  exit 1
fi

# ── Résumé final ──────────────────────────────────────────────
echo ""
echo "════════════════════════════════════════════════════"
echo "  INSTALLATION TERMINÉE"
echo "════════════════════════════════════════════════════"
echo ""
crontab -u root -l | grep "backup_mysql"
echo ""
echo "  Logs backup  : cat /var/backups/mysql/backup.log"
echo "  Logs cron    : cat /var/backups/mysql/cron.log"
echo "  Dumps local  : ls -lh /var/backups/mysql/daily/"
if [[ "$USE_GDRIVE" == true ]]; then
  echo "  Dumps Drive  : rclone --config $RCLONE_CONF ls ${RCLONE_REMOTE}:backups/mysql/daily/"
elif [[ -n "$GOOGLE_EMAIL" ]]; then
  echo ""
  echo "  ⚠️  Google Drive non configuré — pour l'activer :"
  echo "     1. su - $LINUX_USER"
  echo "     2. rclone config"
  echo "     3. Créer un remote nommé '${RCLONE_REMOTE}' pour Google Drive"
  echo "     4. Relancer ce script"
fi
echo ""
echo "════════════════════════════════════════════════════"
