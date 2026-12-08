# Local AI Workstation Setup (HP Z2 Mini & HP Z6 Server)

Automated deployment kit and configuration files for multi-station local AI architecture.

## 🧩 Articulation et Rôle de Chaque Script

| Script | Rôle & Périmètre | Mode d'Exécution |
| :--- | :--- | :--- |
| **`setup.sh`** | **Infrastructure Système Root :** Moteur Docker officiel, Google Chrome Stable (SSO Flatfox), Node.js 22 LTS, Snap Lemonade/vLLM, comptes & pare-feu UFW. | `sudo ./setup.sh` |
| **`setup-user.sh`** | **Session Utilisateur Démo :** Profil `LocalAIDemoUser`, OpenCode CLI, `.env` neutre, fix du PATH. | `bash setup-user.sh` |
| **`setup-projects.sh`** | **Gestionnaire de Modules Git (Opt-in) :** Aucun projet installé par défaut ; sélection via `--module <nom>`, `--modules a,b` ou `--all`. | `bash setup-projects.sh --module <nom>` |
| **`scripts/setup-autonomous-AIprojects.sh`** | **Installateur Autonome Widgets/Projets IA (Poste Existant) :** Déploie ou met à jour des modules user-space (`--module widget` V4.3.0 MULTI-ENGINE, extensible aux futurs widgets) sans toucher à Docker, Lemonade, vLLM ni `.env`. | `bash scripts/setup-autonomous-AIprojects.sh --module widget` |
| **`setup-docker-projects.sh`** | **Lancement Conteneurs Docker :** Services `flatfox`, `astra-monitor`, `pirates-bay`. | `bash setup-docker-projects.sh` |
| **`backup-models.sh`** | **Import/Export Modèles LLM USB :** Sauvegarde et réimportation hors-ligne (Pack 32 Go vs 58 Go). | `./backup-models.sh` |
| **`sync-configs.sh`** | **Sauvegarde Configurations IA :** Sauvegarde Hermes (profils lively-tk, perso, amd), Lemonade & OpenCode. | `./sync-configs.sh` |
| **`restore-configs.sh`** | **Restauration Configurations IA :** Restaure l'ensemble des configs Hermes, Lemonade & OpenCode sur la machine. | `./restore-configs.sh` |
| **`setup-from-scratch.sh`** | **Chef d'Orchestre All-In-One :** Exécute la séquence complète (`setup.sh` → `backup-models.sh` → `setup-user.sh` → `setup-projects.sh` → `setup-docker-projects.sh`). | `sudo ./setup-from-scratch.sh` |

---

## 📚 Online Documentation (Accès Direct Sans Obsidian)

Access full, pre-formatted documentation directly online from any web browser or terminal:

1. 📖 **[Guide d'Installation From Scratch](documentation/3-From-Scratch-LocalAI-Setup.md)** : Pas-à-pas complet de A à Z pour nouvelle machine.
2. 📖 **[Kit de Déploiement Automatisé](documentation/1-Automated-Deployment-Kit.md)** : Spécifications complètes des scripts et services systemd.
3. 📖 **[Architecture Multi-Projets Docker & OpenCode](documentation/2-Docker-OpenCode-Multi-Projects-Setup.md)** : Configuration Docker Compose & `AGENTS.md` pour `flatfox`, `astra-monitor`, `pirates-bay`.

---

## 📂 Dépôts GitHub & Projets Déployés

| Projet / Dépôt | URL GitHub | Visibilité | Emplacement Local | Rôle & Description |
| :--- | :--- | :--- | :--- | :--- |
| **`local-ai-workstation-setup`** | [ThomasK2020/local-ai-workstation-setup](https://github.com/ThomasK2020/local-ai-workstation-setup) | **Public** | `~/local-ai-workstation-setup` | Kit de déploiement et scripts d'installation automatisés de la station IA. |
| **`tokenwatcher-topbar`** | [ThomasK2020/tokenwatcher-topbar](https://github.com/ThomasK2020/tokenwatcher-topbar) | **Public** | `~/Projects/tokenwatcher-topbar` | Extension GNOME TopBar pour le suivi VRAM/tokens LLM en temps réel. |
| **`TokenWatcherWidget`** | [ThomasK2020/TokenWatcherWidget](https://github.com/ThomasK2020/TokenWatcherWidget) | **Public** | `~/Projects/TokenWatcherWidget` | Cockpit GTK4/WebKit6 V4.3.0 MULTI-ENGINE (`config/tokenwatcher.yaml`, quotas Cloud & rendement silicium, prod / `--preprod`). |
| **`zurich-rental-flatfox-agent`** | [ThomasK2020/zurich-rental-flatfox-agent](https://github.com/ThomasK2020/zurich-rental-flatfox-agent) | **Privé** | `~/Projects/zurich-rental-flatfox-agent` | Agent de recherche immobilière Flatfox (Docker, Playwright & dashboard). |
| **`TK-Hermes-data`** | [ThomasK2020/TK-Hermes-data](https://github.com/ThomasK2020/TK-Hermes-data) | **Privé** | *(Dépôt distant system/data)* | Sauvegarde chiffrée/partionnée des données système et sessions Hermes. |
| **`pirates_bay_local_coding`** | *N/A (Généré par script)* | **Local** | `~/Projects/pirates_bay_local_coding` | Espace de travail / bac à sable local pour l'exécution d'OpenCode et Docker. |
| **`Check-Node-Troubleshooting`** | *N/A (Local)* | **Local** | `~/LocalAI-Projects/Check-Node-Troubleshooting` | Utilitaires et scripts de diagnostic local. |

---

## Quick Start / Usage

### Option A: All-in-One From Scratch Deployer (Recommandé)

Sur une machine neuve, exécutez la séquence complète en une seule commande :

```bash
# Déploiement From Scratch avec Hermes Agent pré-installé + Profil Démo Vierge
sudo ./setup-from-scratch.sh --with-hermes --reset-demo --usb-import /run/media/$USER/writable/LLM-backups/
```

---

### Option B: Déploiement Modulaire Étape par Étape

#### 1. Infrastructure Système & Docker (Root / sudo)
```bash
sudo ./setup.sh --with-hermes
```

#### 2. Session Utilisateur & OpenCode CLI
```bash
bash setup-user.sh --reset-demo
```

#### 3. Restauration sélective des Projets Git (opt-in — aucun projet installé par défaut)
```bash
# Lister les modules disponibles : bash setup-projects.sh --help
# Installer un ou plusieurs modules nommés :
bash setup-projects.sh --module tokenwatcher-widget --module tokenwatcher-topbar
# Ou restaurer tous les modules :
bash setup-projects.sh --all
```

#### 4. Lancement des Conteneurs Docker Compose
```bash
bash setup-docker-projects.sh
```

#### 5. Import / Export Modèles LLM Hors-Ligne
```bash
# Importation depuis la clé USB
./backup-models.sh import /run/media/$USER/writable/LLM-backups/
```

---

### Option C: Installation Autonome d'un Module / Widget sur Environnement IA Déjà Existant

Sur une station où les moteurs IA (Lemonade, vLLM, Ollama, Open WebUI, Hermes, OpenCode) sont déjà en place, installez ou mettez à jour uniquement un widget applicatif en espace utilisateur (0 action sur Docker, Snap, UFW ou `.env`) :

```bash
# Audit à blanc (vérifie APT, typelibs WebKit-6.0, systemd --user et ports IA actifs sans rien modifier)
bash scripts/setup-autonomous-AIprojects.sh --module widget --dry-run

# Installation / mise à jour autonome de TokenWatcher Cockpit V4.3.0 MULTI-ENGINE (alias: tokenwatcher-widget)
bash scripts/setup-autonomous-AIprojects.sh --module widget

# Exécution directe en une ligne depuis GitHub (sans cloner tout local-ai-workstation-setup)
curl -fsSL https://raw.githubusercontent.com/ThomasK2020/local-ai-workstation-setup/main/scripts/setup-autonomous-AIprojects.sh | bash -s -- --module widget
```

---

## Repository Structure

```text
local-ai-workstation-setup/
├── README.md                           <- Documentation principale
├── documentation/                      <- Documentation Vault Markdown
│   ├── 1-Automated-Deployment-Kit.md
│   ├── 2-Docker-OpenCode-Multi-Projects-Setup.md
│   └── 3-From-Scratch-LocalAI-Setup.md
├── scripts/
│   └── setup-autonomous-AIprojects.sh  <- Installateur autonome multi-widgets (--module widget, etc.)
├── setup-from-scratch.sh               <- Orchestrateur All-in-One
├── setup.sh                            <- Installateur système Root & Docker
├── setup-user.sh                       <- Session utilisateur & profil LocalAIDemoUser
├── setup-projects.sh                   <- Authentification gh & restauration dépôts
├── setup-docker-projects.sh            <- Orchestration Docker Compose
├── backup-models.sh                    <- Export/import hors-ligne des modèles LLM USB
├── download-models.sh                  <- Pré-chargeur de modèles LLM
└── configs/
    ├── systemd/                        <- Fichiers d'unité systemd
    ├── docker/                         <- Configuration daemon.json
    └── hermes/                         <- Configs & skills partagés
```
