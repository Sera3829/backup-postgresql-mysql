# Ubuntu DB Backup Toolkit

Scripts Bash + guides pour automatiser les backups **PostgreSQL** et **MySQL** sur Ubuntu, avec upload optionnel vers **Google Drive** via `rclone`.

> Testé sur Ubuntu 22.04 / 24.04 — PostgreSQL 16 — MySQL 8

---

## 🚀 Fonctionnalités

- Backup **complet** de la base (pas incrémental)
- Sauvegarde **quotidienne** et/ou **hebdomadaire**
- Rétention automatique (ex: 7 jours pour daily, 30 jours pour weekly)
- Vérification d'intégrité des dumps (`pg_restore --list`, `gunzip -t`)
- Upload automatique vers **Google Drive** (optionnel)
- Installation en une commande via les scripts `mysql_setup.sh` et `postgresql_setup.sh`
- Logs détaillés dans `/var/backups/postgresql/backup.log` et `/var/backups/mysql/backup.log`

---

## 📁 Structure du repo

```
.
├── README.md                            ← Ce fichier
├── GETTING_STARTED.md                   ← Guide de démarrage rapide
├── backup_postgresql_mysql_guide.md     ← Guide complet détaillé
├── mysql_setup.sh                       ← Script d'installation MySQL
└── postgresql_setup.sh                  ← Script d'installation PostgreSQL
```

---

## ⚡ Démarrage rapide

1. **Lis** [`GETTING_STARTED.md`](GETTING_STARTED.md) pour installer rclone, créer une DB de test et lancer le setup.
2. **Choisis** ton moteur :
   - MySQL → [`mysql_setup.sh`](mysql_setup.sh)
   - PostgreSQL → [`postgresql_setup.sh`](postgresql_setup.sh)
3. **Remplis** le bloc `CONFIGURATION` en haut du script (DB, user, mot de passe, rétention, etc.)
4. **Lance** le script :

```bash
# MySQL
sudo bash mysql_setup.sh

# PostgreSQL
sudo bash postgresql_setup.sh
```

Le script installe tout, configure le cron et fait un backup de test.

---

## 📖 Guides

| Fichier | Contenu |
|---------|---------|
| [`GETTING_STARTED.md`](GETTING_STARTED.md) | Installation rclone, création d'une DB test, exécution du setup, vérifications |
| [`backup_postgresql_mysql_guide.md`](backup_postgresql_mysql_guide.md) | Guide complet : installation, configuration, scripts, cron, restauration, troubleshooting |

---

## ⚙️ Configuration minimale

Avant de lancer un script, remplis ces variables en haut du fichier :

```bash
DB_NAME="ma_boutique"        # nom de la base à sauvegarder
DB_USER="root"               # MySQL: root | PostgreSQL: postgres
DB_PASS="tonmotdepasse"      # mot de passe du user DB
RETENTION_DAILY="7"          # garder 7 dumps quotidiens
RETENTION_WEEKLY="30"        # garder 30 dumps hebdomadaires
GOOGLE_EMAIL="toi@gmail.com" # laisser vide si pas de Google Drive
LINUX_USER="seraphino"       # ton user Linux (pour rclone)
```

---

## 🔒 Sécurité

- Le mot de passe MySQL est stocké dans `/root/.my.cnf` avec les permissions `600`.
- PostgreSQL utilise `PGPASSWORD` en variable d'environnement pendant l'exécution.
- Les scripts ne loguent **jamais** le mot de passe en clair.
- Remplace toujours les mots de passe par défaut avant la mise en production.

---

## 🛠️ Cas d'usage typiques

- Backup automatique d'une base de données Node.js / Symfony / Flutter backend
- Protection contre les erreurs humaines ou les problèmes serveur
- Archivage hebdomadaire + upload cloud
- Restauration rapide sur une base de test avant un déploiement

---

## 📝 Licence

MIT — libre d'utilisation, de modification et de redistribution.

---

*Projet créé et maintenu par [Séraphin](https://github.com/Sera3829).*
