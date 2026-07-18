# Guide complet — Backup PostgreSQL & MySQL sur Ubuntu

> Testé sur Ubuntu 22.04 / 24.04 — PostgreSQL 16 — MySQL 8  
> Scripts d'installation disponibles dans ce repo : [`mysql_setup.sh`](mysql_setup.sh) et [`postgresql_setup.sh`](postgresql_setup.sh)  
> Pour un démarrage rapide : [`GETTING_STARTED.md`](GETTING_STARTED.md)

---

## Table des matières

1. [Prérequis](#1-prérequis)
2. [Différences clés PostgreSQL vs MySQL](#2-différences-clés-postgresql-vs-mysql)
3. [Ce que fait ce script](#3-ce-que-fait-ce-script)
4. [PostgreSQL — Installation](#4-postgresql--installation)
5. [PostgreSQL — Configuration initiale](#5-postgresql--configuration-initiale)
6. [PostgreSQL — Script de backup](#6-postgresql--script-de-backup)
7. [PostgreSQL — Automatisation via cron](#7-postgresql--automatisation-via-cron)
8. [PostgreSQL — Restauration](#8-postgresql--restauration)
9. [MySQL — Installation](#9-mysql--installation)
10. [MySQL — Configuration initiale](#10-mysql--configuration-initiale)
11. [MySQL — Script de backup](#11-mysql--script-de-backup)
12. [MySQL — Automatisation via cron](#12-mysql--automatisation-via-cron)
13. [MySQL — Restauration](#13-mysql--restauration)
14. [Export vers Google Drive](#14-export-vers-google-drive)
15. [Visualisation des données](#15-visualisation-des-données)
16. [Commandes utiles au quotidien](#16-commandes-utiles-au-quotidien)
17. [Troubleshooting](#17-troubleshooting)
18. [Aller plus loin — Autres destinations](#18-aller-plus-loin--autres-destinations)

---

## 1. Prérequis

- Un serveur Ubuntu 22.04+ (local, VPS, Oracle Cloud, etc.)
- Accès root ou sudo
- Une base de données PostgreSQL et/ou MySQL existante
- (Optionnel) Un compte Google Drive pour l'upload cloud

---

## 2. Différences clés PostgreSQL vs MySQL

| | PostgreSQL | MySQL |
|---|---|---|
| Commande dump | `pg_dump -Fc` | `mysqldump \| gzip` |
| Format fichier | `.dump` (binaire) | `.sql.gz` (SQL compressé) |
| Restauration parallèle | ✓ `-j 4` | ✗ pas natif |
| Vérif intégrité | `pg_restore --list` | `gunzip -t` |
| Auth sans password | `sudo -u postgres` | fichier `/root/.my.cnf` |
| Ping | `pg_isready` | `mysqladmin ping` |
| User cron | `postgres` | `root` |

---

## 3. Ce que fait ce script

Les dumps sont **complets**, pas incrémentaux. Le timestamp dans le nom de fichier évite d'écraser le précédent.

```
Lundi 2h → dump complet → daily/nom_db_20260623_020000.dump
Mardi 2h → dump complet → daily/nom_db_20260624_020000.dump (lundi toujours là)
...
Dimanche 3h → dump complet → weekly/nom_db_20260628_030000.dump
```

Les deux règles cron utilisent des **dossiers séparés** :

```
/var/backups/postgresql/
├── daily/ ← 7 dumps max (supprimés après 7j)
└── weekly/ ← 4 dumps max (supprimés après 30j)

/var/backups/mysql/
├── daily/ ← 7 dumps max (supprimés après 7j)
└── weekly/ ← 4 dumps max (supprimés après 30j)
```

> ⚠️ Si les deux règles utilisaient le même dossier, la règle quotidienne supprimerait les dumps hebdomadaires après 7j — la rétention 30j serait inutile.

---

# POSTGRESQL

---

## 4. PostgreSQL — Installation

```bash
sudo apt update && sudo apt install -y postgresql postgresql-client

sudo systemctl start postgresql
sudo systemctl enable postgresql

sudo systemctl status postgresql
pg_dump --version
```

---

## 5. PostgreSQL — Configuration initiale

```bash
# Mot de passe postgres
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD 'tonmotdepasse';"

# Créer une DB
sudo -u postgres psql -c "CREATE DATABASE nom_de_ta_db;"

# Créer les dossiers
sudo mkdir -p /var/backups/postgresql/daily
sudo mkdir -p /var/backups/postgresql/weekly
sudo chown -R postgres:postgres /var/backups/postgresql

# Tester la connexion
psql -U postgres -h localhost -W
# \q pour quitter
```

---

## 6. PostgreSQL — Script de backup

### Installation

```bash
sudo tee /opt/backup_pg.sh << 'EOF'
#!/bin/bash
set -euo pipefail
cd /tmp

DB_NAME="${DB_NAME:-myapp}"
DB_USER="${DB_USER:-postgres}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/postgresql/daily}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="$BACKUP_DIR/${DB_NAME}_${TIMESTAMP}.dump"
LOG_FILE="/var/backups/postgresql/backup.log"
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

if ! pg_isready -U "$DB_USER" -q; then
  log "ERROR" "PostgreSQL inaccessible"
  exit 1
fi

AVAIL_MB=$(df -m "$BACKUP_DIR" | awk 'NR==2 {print $4}')
if (( AVAIL_MB < 500 )); then
  log "WARN" "Espace disque faible : ${AVAIL_MB}MB disponibles"
fi

log "INFO" "pg_dump en cours..."
if pg_dump -U "$DB_USER" -Fc -Z 6 -f "$BACKUP_FILE" "$DB_NAME" 2>>"$LOG_FILE"; then
  SIZE=$(du -sh "$BACKUP_FILE" | cut -f1)
  DURATION=$(( SECONDS - START_TIME ))
  log "INFO" "✓ Dump réussi : $BACKUP_FILE ($SIZE) en ${DURATION}s"
else
  log "ERROR" "pg_dump a échoué"
  exit 1
fi

if pg_restore --list "$BACKUP_FILE" &>/dev/null; then
  log "INFO" "✓ Intégrité du dump vérifiée"
else
  log "ERROR" "Le dump semble corrompu"
  exit 1
fi

DELETED_COUNT=$(find "$BACKUP_DIR" -name "${DB_NAME}_*.dump" -mtime "+$RETENTION_DAYS" -print -delete | wc -l)
log "INFO" "${DELETED_COUNT} ancien(s) backup(s) supprimé(s)"
find "$BACKUP_DIR" -name "${DB_NAME}_*.dump" -printf "  %f\n" | tee -a "$LOG_FILE"
log "INFO" "════════ Backup terminé avec succès ════"
exit 0
EOF

sudo chmod +x /opt/backup_pg.sh
echo "Script prêt ✓"
```

### Lancer à la demande

```bash
# Backup quotidien
sudo -u postgres DB_NAME=nom_de_ta_db /opt/backup_pg.sh

# Backup hebdomadaire
sudo -u postgres DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/weekly RETENTION_DAYS=30 /opt/backup_pg.sh
```

---

## 7. PostgreSQL — Automatisation via cron

> ⚠️ **Ordre à respecter impérativement**
>
> Le cron avec rclone ne doit être installé qu'après avoir :
> 1. Installé rclone (section 14)
> 2. Configuré Google Drive avec `rclone config` (section 14)
> 3. Testé la connexion avec `rclone ls gdrive:` (section 14)
>
> Si tu installes le cron avant, le backup local fonctionnera mais l'upload vers Google Drive échouera silencieusement à chaque déclenchement.

### Option A — Cron sans Google Drive (si rclone pas encore configuré)

```bash
(
  echo "# Backup quotidien à 2h — rétention 7j"
  echo "0 2 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/daily /opt/backup_pg.sh >> /var/backups/postgresql/cron.log 2>&1"
  echo ""
  echo "# Backup hebdomadaire dimanche à 3h — rétention 30j"
  echo "0 3 * * 0 DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/weekly RETENTION_DAYS=30 /opt/backup_pg.sh >> /var/backups/postgresql/cron.log 2>&1"
) | sudo crontab -u postgres -
```

### Option B — Cron avec Google Drive (après configuration rclone)

```bash
RCLONE_CONF="/etc/rclone/rclone.conf"

(
  echo "# Backup quotidien à 2h — rétention 7j + upload Google Drive"
  echo "0 2 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/daily /opt/backup_pg.sh && rclone --config $RCLONE_CONF copy /var/backups/postgresql/daily/ gdrive:backups/postgresql/daily/ --exclude '*.log' >> /var/backups/postgresql/cron.log 2>&1"
  echo ""
  echo "# Backup hebdomadaire dimanche à 3h — rétention 30j + upload Google Drive"
  echo "0 3 * * 0 DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/weekly RETENTION_DAYS=30 /opt/backup_pg.sh && rclone --config $RCLONE_CONF copy /var/backups/postgresql/weekly/ gdrive:backups/postgresql/weekly/ --exclude '*.log' >> /var/backups/postgresql/cron.log 2>&1"
) | sudo crontab -u postgres -
```

```bash
# Vérifier les règles installées
sudo crontab -u postgres -l
```

### Tester le cron sans attendre 2h

```bash
# Voir l'heure
date +"%H:%M"

# Ajouter un cron temporaire 2 minutes plus tard (ex: 11:32 → 34 11)
(
  sudo crontab -u postgres -l 2>/dev/null
  echo "34 11 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/postgresql/daily /opt/backup_pg.sh >> /var/backups/postgresql/cron.log 2>&1"
) | sudo crontab -u postgres -

# Attendre 2 minutes puis vérifier
cat /var/backups/postgresql/cron.log

# Supprimer le cron temporaire
sudo crontab -u postgres -l | grep -v "34 11" | sudo crontab -u postgres -
```

### Reset complet cron PostgreSQL

```bash
sudo crontab -u postgres -r
```

---

## 8. PostgreSQL — Restauration

```bash
# Lister les dumps
ls -lh /var/backups/postgresql/daily/
ls -lh /var/backups/postgresql/weekly/

# Restaurer sur la même DB
sudo -u postgres pg_restore -d nom_de_ta_db -c /var/backups/postgresql/daily/nom_db_20260623_103416.dump

# Restaurer sur une DB différente (sans toucher la prod)
sudo -u postgres psql -c "CREATE DATABASE nom_de_ta_db_test;"
sudo -u postgres pg_restore -d nom_de_ta_db_test /var/backups/postgresql/daily/nom_db_20260623_103416.dump

# Restauration complète (drop + recreate + restore)
sudo -u postgres psql -c "DROP DATABASE IF EXISTS nom_de_ta_db;"
sudo -u postgres psql -c "CREATE DATABASE nom_de_ta_db;"
sudo -u postgres pg_restore -d nom_de_ta_db /var/backups/postgresql/daily/nom_db_20260623_103416.dump

# Restaurer depuis Google Drive
RCLONE_CONF="/etc/rclone/rclone.conf"
rclone --config $RCLONE_CONF copy gdrive:backups/postgresql/daily/nom_db_20260623_103416.dump /tmp/
sudo -u postgres pg_restore -d nom_de_ta_db -c /tmp/nom_db_20260623_103416.dump
```

---

# MYSQL

---

## 9. MySQL — Installation

```bash
sudo apt update && sudo apt install -y mysql-server mysql-client

sudo systemctl start mysql
sudo systemctl enable mysql
sudo systemctl status mysql
```

---

## 10. MySQL — Configuration initiale

```bash
# Créer le fichier d'auth sans mot de passe en clair dans les scripts
sudo tee /root/.my.cnf << 'EOF'
[client]
user=root
password=tonmotdepasse
EOF
sudo chmod 600 /root/.my.cnf

# Créer une DB
sudo mysql -e "CREATE DATABASE nom_de_ta_db;"

# Créer les dossiers
sudo mkdir -p /var/backups/mysql/daily
sudo mkdir -p /var/backups/mysql/weekly

# Tester la connexion
sudo mysql -e "SHOW DATABASES;"
```

---

## 11. MySQL — Script de backup

### Installation

```bash
sudo tee /opt/backup_mysql.sh << 'EOF'
#!/bin/bash
set -euo pipefail
cd /tmp

DB_NAME="${DB_NAME:-myapp}"
BACKUP_DIR="${BACKUP_DIR:-/var/backups/mysql/daily}"
RETENTION_DAYS="${RETENTION_DAYS:-7}"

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

DELETED_COUNT=$(find "$BACKUP_DIR" -name "${DB_NAME}_*.sql.gz" -mtime "+$RETENTION_DAYS" -print -delete | wc -l)
log "INFO" "${DELETED_COUNT} ancien(s) backup(s) supprimé(s)"
find "$BACKUP_DIR" -name "${DB_NAME}_*.sql.gz" -printf "  %f\n" | tee -a "$LOG_FILE"
log "INFO" "════════ Backup terminé avec succès ════"
exit 0
EOF

sudo chmod +x /opt/backup_mysql.sh
echo "Script prêt ✓"
```

### Lancer à la demande

```bash
# Backup quotidien
sudo DB_NAME=nom_de_ta_db /opt/backup_mysql.sh

# Backup hebdomadaire
sudo DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/weekly RETENTION_DAYS=30 /opt/backup_mysql.sh
```

---

## 12. MySQL — Automatisation via cron

> ⚠️ **Ordre à respecter impérativement**
>
> Le cron avec rclone ne doit être installé qu'après avoir :
> 1. Installé rclone (section 14)
> 2. Configuré Google Drive avec `rclone config` (section 14)
> 3. Testé la connexion avec `rclone ls gdrive:` (section 14)
>
> Si tu installes le cron avant, le backup local fonctionnera mais l'upload vers Google Drive échouera silencieusement à chaque déclenchement.

> ⚠️ Le cron MySQL tourne en `root` (pas `postgres`) car il lit `/root/.my.cnf`

### Option A — Cron sans Google Drive (si rclone pas encore configuré)

```bash
(
  echo "# Backup MySQL quotidien à 2h — rétention 7j"
  echo "0 2 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/daily /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
  echo ""
  echo "# Backup MySQL hebdomadaire dimanche à 3h — rétention 30j"
  echo "0 3 * * 0 DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/weekly RETENTION_DAYS=30 /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
) | sudo crontab -u root -
```

### Option B — Cron avec Google Drive (après configuration rclone)

```bash
RCLONE_CONF="/etc/rclone/rclone.conf"

(
  echo "# Backup MySQL quotidien à 2h — rétention 7j + upload Google Drive"
  echo "0 2 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/daily /opt/backup_mysql.sh && rclone --config $RCLONE_CONF copy /var/backups/mysql/daily/ gdrive:backups/mysql/daily/ --exclude '*.log' >> /var/backups/mysql/cron.log 2>&1"
  echo ""
  echo "# Backup MySQL hebdomadaire dimanche à 3h — rétention 30j + upload Google Drive"
  echo "0 3 * * 0 DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/weekly RETENTION_DAYS=30 /opt/backup_mysql.sh && rclone --config $RCLONE_CONF copy /var/backups/mysql/weekly/ gdrive:backups/mysql/weekly/ --exclude '*.log' >> /var/backups/mysql/cron.log 2>&1"
) | sudo crontab -u root -
```

```bash
# Vérifier les règles installées
sudo crontab -u root -l
```

### Tester le cron sans attendre

```bash
date +"%H:%M"

(
  sudo crontab -u root -l 2>/dev/null
  echo "34 11 * * * DB_NAME=nom_de_ta_db BACKUP_DIR=/var/backups/mysql/daily /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
) | sudo crontab -u root -

# Attendre 2 minutes
cat /var/backups/mysql/cron.log

# Supprimer le cron temporaire
sudo crontab -u root -l | grep -v "34 11" | sudo crontab -u root -
```

### Reset complet cron MySQL

```bash
sudo crontab -u root -r
```

---

## 13. MySQL — Restauration

```bash
# Lister les dumps
ls -lh /var/backups/mysql/daily/
ls -lh /var/backups/mysql/weekly/

# Restaurer sur la même DB
gunzip -c /var/backups/mysql/daily/nom_db_20260624_085438.sql.gz | sudo mysql nom_de_ta_db

# Restaurer sur une DB différente
sudo mysql -e "CREATE DATABASE nom_de_ta_db_test;"
gunzip -c /var/backups/mysql/daily/nom_db_20260624_085438.sql.gz | sudo mysql nom_de_ta_db_test

# Restauration complète (drop + recreate + restore)
sudo mysql -e "DROP DATABASE IF EXISTS nom_de_ta_db;"
sudo mysql -e "CREATE DATABASE nom_de_ta_db;"
gunzip -c /var/backups/mysql/daily/nom_db_20260624_085438.sql.gz | sudo mysql nom_de_ta_db

# Restaurer depuis Google Drive
RCLONE_CONF="/etc/rclone/rclone.conf"
rclone --config $RCLONE_CONF copy gdrive:backups/mysql/daily/nom_db_20260624_085438.sql.gz /tmp/
gunzip -c /tmp/nom_db_20260624_085438.sql.gz | sudo mysql nom_de_ta_db
```

---

## 14. Export vers Google Drive

### Installation de rclone

```bash
curl https://rclone.org/install.sh | sudo bash
rclone version

# Configurer Google Drive (nécessite un navigateur)
rclone config
# → n (new remote)
# → nom : gdrive
# → type : Google Drive
# → client id / secret : laisser vide (Entrée)
# → scope : 1 (full access)
# → authentification via navigateur
```

### Tester la connexion

```bash
RCLONE_CONF="/etc/rclone/rclone.conf"

rclone --config $RCLONE_CONF ls gdrive:
```

### Upload manuel

```bash
RCLONE_CONF="/etc/rclone/rclone.conf"

# PostgreSQL
rclone --config $RCLONE_CONF copy /var/backups/postgresql/daily/ gdrive:backups/postgresql/daily/ --exclude "*.log" -v

# MySQL
rclone --config $RCLONE_CONF copy /var/backups/mysql/daily/ gdrive:backups/mysql/daily/ --exclude "*.log" -v
```

### Sur un serveur distant sans navigateur (Oracle Cloud)

```bash
# Copier la config depuis ta machine locale vers le serveur
scp ~/.config/rclone/rclone.conf ubuntu@ip-oracle:~/.config/rclone/rclone.conf
```

> Le token Google Drive se renouvelle automatiquement — pas besoin de reconfigurer.

### Problème fréquent — config introuvable en sudo

```bash
# Le cron en sudo cherche la config dans /root/.config/rclone/
# Solution : toujours spécifier --config explicitement
rclone --config /etc/rclone/rclone.conf copy ...
```

---

## 15. Visualisation des données

### PostgreSQL — Terminal

```bash
sudo -u postgres psql -d nom_de_ta_db

\l # lister les DBs
\c nom_de_ta_db # changer de DB
\dt # lister les tables
\d nom_table # décrire une table
\q # quitter

# Requêtes directes
sudo -u postgres psql -d nom_de_ta_db -c "SELECT * FROM ma_table;"
sudo -u postgres psql -d nom_de_ta_db -c "SELECT COUNT(*) FROM ma_table;"
```

### MySQL — Terminal

```bash
sudo mysql -D nom_de_ta_db

SHOW TABLES;
DESCRIBE ma_table;
SELECT * FROM ma_table;
EXIT;

# Requêtes directes
sudo mysql -e "SELECT * FROM nom_de_ta_db.ma_table;"
sudo mysql -e "SELECT COUNT(*) FROM nom_de_ta_db.ma_table;"
```

### pgAdmin (GUI PostgreSQL)

Installer sur Windows/Mac : https://www.pgadmin.org/download/

```
Host : IP_du_serveur
Port : 5432
Username : postgres
Password : tonmotdepasse
```

> Pour autoriser les connexions externes à PostgreSQL :

```bash
sudo -u postgres psql -c "ALTER SYSTEM SET listen_addresses = '*';"
echo "host all all 0.0.0.0/0 md5" | sudo tee -a /etc/postgresql/16/main/pg_hba.conf
sudo systemctl restart postgresql
```

### phpMyAdmin (GUI MySQL)

```bash
sudo apt install -y phpmyadmin
# Accéder via : http://localhost/phpmyadmin
```

---

## 16. Commandes utiles au quotidien

### PostgreSQL

```bash
# Service
sudo systemctl status postgresql
sudo systemctl restart postgresql
sudo systemctl stop postgresql
sudo systemctl start postgresql

# DBs
sudo -u postgres psql -c "\l"
sudo -u postgres psql -c "CREATE DATABASE ma_db;"
sudo -u postgres psql -c "DROP DATABASE ma_db;"
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD 'nouveaumotdepasse';"
sudo -u postgres psql -c "SELECT datname, pg_size_pretty(pg_database_size(datname)) FROM pg_database ORDER BY pg_database_size(datname) DESC;"

# Dumps
ls -lh /var/backups/postgresql/daily/
ls -lh /var/backups/postgresql/weekly/
du -sh /var/backups/postgresql/
find /var/backups/postgresql/daily -name "*.dump" -mtime +7 -delete
find /var/backups/postgresql/weekly -name "*.dump" -mtime +30 -delete
```

### MySQL

```bash
# Service
sudo systemctl status mysql
sudo systemctl restart mysql
sudo systemctl stop mysql
sudo systemctl start mysql

# DBs
sudo mysql -e "SHOW DATABASES;"
sudo mysql -e "CREATE DATABASE ma_db;"
sudo mysql -e "DROP DATABASE ma_db;"
sudo mysql -e "SELECT table_schema, ROUND(SUM(data_length+index_length)/1024/1024,2) AS 'MB' FROM information_schema.tables GROUP BY table_schema;"

# Dumps
ls -lh /var/backups/mysql/daily/
ls -lh /var/backups/mysql/weekly/
du -sh /var/backups/mysql/
find /var/backups/mysql/daily -name "*.sql.gz" -mtime +7 -delete
find /var/backups/mysql/weekly -name "*.sql.gz" -mtime +30 -delete
```

### Google Drive via rclone

```bash
RCLONE_CONF="/etc/rclone/rclone.conf"

rclone --config $RCLONE_CONF ls gdrive:backups/
rclone --config $RCLONE_CONF delete gdrive:backups/mysql/daily/nom_db_20260623.sql.gz
rclone --config $RCLONE_CONF sync /var/backups/mysql/daily/ gdrive:backups/mysql/daily/ --exclude "*.log"
```

---

## 17. Troubleshooting

### PostgreSQL — authentification échouée

```bash
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD 'tonmotdepasse';"
```

### PostgreSQL — inaccessible

```bash
sudo systemctl status postgresql
pg_isready -U postgres
```

### MySQL — inaccessible

```bash
sudo systemctl status mysql
mysqladmin ping
```

### MySQL — accès refusé

```bash
# Vérifier le fichier .my.cnf
sudo cat /root/.my.cnf
sudo chmod 600 /root/.my.cnf
```

### Cron ne se déclenche pas

```bash
sudo systemctl status cron
sudo grep CRON /var/log/syslog | tail -20
sudo crontab -u postgres -l # PostgreSQL
sudo crontab -u root -l     # MySQL
```

### rclone — "didn't find section in config file"

```bash
# Toujours spécifier --config explicitement en sudo
rclone --config /etc/rclone/rclone.conf copy ...
```

### Restauration PostgreSQL — "already exists"

```bash
sudo -u postgres pg_restore -d nom_de_ta_db -c dump.dump
```

### Espace disque plein

```bash
df -h
du -sh /var/backups/postgresql/ /var/backups/mysql/
find /var/backups -name "*.dump" -mtime +7 -delete
find /var/backups -name "*.sql.gz" -mtime +7 -delete
```

---

## 18. Aller plus loin — Autres destinations

### OCI Object Storage (recommandé pour la prod)

Meilleur que Google Drive : pas de quota 15GB, conçu pour du stockage automatisé.

```bash
rclone config
# → type : s3
# → provider : Other
# → credentials depuis la console Oracle Cloud

rclone --config $RCLONE_CONF copy /var/backups/postgresql/daily/ oci:mon-bucket/backups/pg/daily/ --exclude "*.log"
rclone --config $RCLONE_CONF copy /var/backups/mysql/daily/ oci:mon-bucket/backups/mysql/daily/ --exclude "*.log"
```

### Serveur distant via rsync

```bash
rsync -avz /var/backups/postgresql/ user@ip-serveur:/backups/postgresql/
rsync -avz /var/backups/mysql/ user@ip-serveur:/backups/mysql/
```

---

*Guide rédigé suite à une session de mise en place complète et testée — backup, cron, restauration, upload Google Drive validés pour PostgreSQL 16 et MySQL 8 sur Ubuntu 24.04.*
