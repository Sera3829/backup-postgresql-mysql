# Guide de démarrage rapide — Backup MySQL & PostgreSQL

> Ce guide accompagne les scripts `mysql_setup.sh` et `postgresql_setup.sh`.  
> Suis les étapes dans l'ordre : de l'installation à la validation complète.  
> Pour le guide complet (installation manuelle, restauration, troubleshooting), voir [`backup_postgresql_mysql_guide.md`](backup_postgresql_mysql_guide.md).

---

## Table des matières

1. [Ce que font les scripts](#1-ce-que-font-les-scripts)
2. [Installer et configurer rclone (Google Drive)](#2-installer-et-configurer-rclone-google-drive)
3. [Créer une base de données de test](#3-créer-une-base-de-données-de-test)
4. [Lancer le script de setup](#4-lancer-le-script-de-setup)
5. [Vérifier que tout fonctionne](#5-vérifier-que-tout-fonctionne)
6. [Commandes utiles](#6-commandes-utiles)

---

## 1. Ce que font les scripts

`mysql_setup.sh` et `postgresql_setup.sh` installent et configurent automatiquement :

- Les outils DB si besoin (`mysql-server`, `postgresql`)
- L'authentification (`.my.cnf` pour MySQL, mot de passe pour PostgreSQL)
- Les dossiers de backup dans `/var/backups/`
- Le script de backup dans `/opt/`
- Les tâches cron pour l'automatisation
- Un backup de test à la fin

---

## 2. Installer et configurer rclone (Google Drive)

> ⚠️ Cette étape est **obligatoire** si tu veux l'upload automatique vers Google Drive.  
> Si tu veux uniquement du backup local, laisse `GOOGLE_EMAIL` vide dans le script et passe à l'étape 3.

### 2.1 Installer rclone

```bash
curl https://rclone.org/install.sh | sudo bash
rclone version
```

### 2.2 Configurer Google Drive

Exécute en tant que ton user normal (pas root) :

```bash
rclone config
```

Suis les étapes :

```
n → New remote
nom → gdrive
14 → Google Drive (le numéro peut varier, cherche "Google Drive")
 → Client ID : laisser vide (Entrée)
 → Client Secret : laisser vide (Entrée)
1 → Full access
 → Root folder : laisser vide
 → Service Account : laisser vide
n → pas de config avancée
y → Use web browser to authenticate
```

Un lien s'ouvre dans le navigateur. Connecte-toi à Google et autorise rclone.

### 2.3 Copier la config dans `/etc/rclone`

Obligatoire : le cron tourne sous `postgres` / `root` et ne peut pas lire le dossier home de ton user.

```bash
sudo mkdir -p /etc/rclone
sudo cp ~/.config/rclone/rclone.conf /etc/rclone/rclone.conf
sudo chmod 644 /etc/rclone/rclone.conf
```

### 2.4 Tester la connexion

```bash
rclone --config /etc/rclone/rclone.conf ls gdrive:
```

Si c'est vide, c'est normal : Drive est accessible, il n'y a juste pas encore de fichiers à la racine.

---

## 3. Créer une base de données de test

### MySQL

```bash
sudo mysql << 'EOF'
CREATE DATABASE ma_boutique;
USE ma_boutique;

CREATE TABLE produits (
  id INT AUTO_INCREMENT PRIMARY KEY,
  nom VARCHAR(100),
  prix DECIMAL(10,2),
  stock INT
);

INSERT INTO produits (nom, prix, stock) VALUES
  ('Bière Castel', 500, 100),
  ('Coca Cola', 350, 200),
  ('Eau minérale', 200, 500);

SELECT * FROM produits;
EOF
```

### PostgreSQL

```bash
sudo -u postgres psql << 'EOF'
CREATE DATABASE ma_boutique;
\c ma_boutique

CREATE TABLE produits (
  id SERIAL PRIMARY KEY,
  nom VARCHAR(100),
  prix DECIMAL(10,2),
  stock INT
);

INSERT INTO produits (nom, prix, stock) VALUES
  ('Bière Castel', 500, 100),
  ('Coca Cola', 350, 200),
  ('Eau minérale', 200, 500);

SELECT * FROM produits;
EOF
```

Tu dois voir les 3 lignes s'afficher à la fin.

---

## 4. Lancer le script de setup

### 4.1 Copier le script sur le serveur

Télécharge-le depuis ce repo ou copie-colle son contenu dans `/opt/` :

```bash
# MySQL
sudo nano /opt/mysql_setup.sh

# PostgreSQL
sudo nano /opt/postgresql_setup.sh
```

Colle le contenu, puis `Ctrl+O → Entrée → Ctrl+X`.

### 4.2 Remplir la configuration

Édite le bloc config en haut du script :

```bash
sudo nano /opt/mysql_setup.sh
# ou
sudo nano /opt/postgresql_setup.sh
```

```bash
DB_NAME="ma_boutique"           # nom de ta DB
DB_USER="root"                  # root pour MySQL, postgres pour PostgreSQL
DB_PASS="tonmotdepasse"         # mot de passe du user DB

RETENTION_DAILY="7"             # garder 7 jours de backups quotidiens
RETENTION_WEEKLY="30"           # garder 30 jours de backups hebdomadaires

CRON_HOUR_DAILY="2"             # 2 = 2h du matin
CRON_MIN_DAILY="0"
CRON_HOUR_WEEKLY="3"
CRON_MIN_WEEKLY="0"

GOOGLE_EMAIL="toi@gmail.com"    # laisser vide si pas de Google Drive
RCLONE_REMOTE="gdrive"          # nom du remote rclone
LINUX_USER="seraphino"          # ton user Linux
```

### 4.3 Lancer le script

```bash
# MySQL
sudo bash /opt/mysql_setup.sh

# PostgreSQL
sudo bash /opt/postgresql_setup.sh
```

Le script affiche un résumé et demande confirmation avant d'installer quoi que ce soit.

### 4.4 Réinitialiser le script si besoin

```bash
sudo tee /opt/mysql_setup.sh < /dev/null
# ou
sudo tee /opt/postgresql_setup.sh < /dev/null
```

Puis recolle le contenu avec `nano`.

---

## 5. Vérifier que tout fonctionne

### 5.1 Vérifier les dumps locaux

```bash
# MySQL
ls -lh /var/backups/mysql/daily/
ls -lh /var/backups/mysql/weekly/

# PostgreSQL
ls -lh /var/backups/postgresql/daily/
ls -lh /var/backups/postgresql/weekly/
```

### 5.2 Vérifier les logs

```bash
# MySQL
cat /var/backups/mysql/backup.log

# PostgreSQL
cat /var/backups/postgresql/backup.log
```

### 5.3 Vérifier les règles cron

```bash
# PostgreSQL
sudo crontab -u postgres -l

# MySQL
sudo crontab -u root -l
```

### 5.4 Vérifier les dumps sur Google Drive

```bash
# MySQL
rclone --config /etc/rclone/rclone.conf ls gdrive:backups/mysql/daily/

# PostgreSQL
rclone --config /etc/rclone/rclone.conf ls gdrive:backups/postgresql/daily/
```

### 5.5 Tester la restauration

```bash
# MySQL — vider et restaurer
sudo mysql -e "DELETE FROM ma_boutique.produits;"
sudo mysql -e "SELECT * FROM ma_boutique.produits;"     # doit être vide
gunzip -c /var/backups/mysql/daily/ma_boutique_*.sql.gz | sudo mysql ma_boutique
sudo mysql -e "SELECT * FROM ma_boutique.produits;"     # doit avoir les 3 lignes

# PostgreSQL — vider et restaurer
sudo -u postgres psql -d ma_boutique -c "DELETE FROM produits;"
sudo -u postgres psql -d ma_boutique -c "SELECT * FROM produits;"  # doit être vide
sudo -u postgres pg_restore -d ma_boutique -c /var/backups/postgresql/daily/ma_boutique_*.dump
sudo -u postgres psql -d ma_boutique -c "SELECT * FROM produits;"  # doit avoir les 3 lignes
```

---

## 6. Commandes utiles

### Lancer un backup à la demande

```bash
# MySQL
sudo DB_NAME=ma_boutique BACKUP_DIR=/var/backups/mysql/daily /opt/backup_mysql.sh

# PostgreSQL
sudo -u postgres DB_NAME=ma_boutique BACKUP_DIR=/var/backups/postgresql/daily /opt/backup_pg.sh
```

### Tester le cron sans attendre

```bash
# Voir l'heure actuelle
date +"%H:%M"

# Exemple : ajouter un cron temporaire dans 2 minutes (11:32 → 34 11)
# MySQL
(
  sudo crontab -u root -l 2>/dev/null
  echo "34 11 * * * DB_NAME=ma_boutique BACKUP_DIR=/var/backups/mysql/daily /opt/backup_mysql.sh >> /var/backups/mysql/cron.log 2>&1"
) | sudo crontab -u root -

# Attendre 2 minutes puis vérifier
cat /var/backups/mysql/cron.log | tail -20

# Supprimer le cron temporaire
sudo crontab -u root -l | grep -v "34 11" | sudo crontab -u root -
```

### Uploader manuellement vers Google Drive

```bash
# MySQL
rclone --config /etc/rclone/rclone.conf copy /var/backups/mysql/daily/ gdrive:backups/mysql/daily/ --exclude "*.log" -v

# PostgreSQL
rclone --config /etc/rclone/rclone.conf copy /var/backups/postgresql/daily/ gdrive:backups/postgresql/daily/ --exclude "*.log" -v
```

### Réinitialiser le cron

```bash
sudo crontab -u postgres -r   # PostgreSQL
sudo crontab -u root -r       # MySQL
```

---

*Pour aller plus loin, consulte le guide complet [`backup_postgresql_mysql_guide.md`](backup_postgresql_mysql_guide.md).*
