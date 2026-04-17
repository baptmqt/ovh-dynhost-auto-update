# 🌐 OVH DynHost Updater

Un script Bash léger pour mettre à jour automatiquement votre IP publique sur **OVH DynHost** — sans dépendances tierces, avec rotation de logs et installation en une commande.

---

## ✨ Fonctionnalités

- 🔧 **Assistant de configuration interactif** (`--setup`)
- 📦 **Installation automatique des dépendances** via `apt` (`curl`, `dnsutils`, `cron`)
- ⏰ **Deux tâches cron auto-installées** :
  - Au démarrage du système (avec 10s de délai réseau)
  - Toutes les X minutes (configurable)
- 🔁 **Rotation automatique des logs** — taille max configurable, 0 octet écrit si l'IP ne change pas
- 🔄 **Fallback DNS** : `dig` → `nslookup` → `host`
- 🔍 **Fallback IP publique** : 4 services redondants
- 🗑️ **Désinstallation propre** (`--uninstall`)

---

## 📋 Prérequis

- Linux Debian / Ubuntu (ou dérivé avec `apt`)
- Bash 4+
- Accès root (pour `apt` et le cron root)
- Un enregistrement **DynHost** configuré dans votre espace client OVH

> Les dépendances manquantes (`curl`, `dnsutils`, `cron`) sont installées automatiquement lors du `--setup`.

---

## 🚀 Installation

```bash
# 1. Télécharger le script
curl -O https://raw.githubusercontent.com/baptmqt/ovh-dynhost-auto-update/main/ovh_dynhost_update.sh

# 2. Le rendre exécutable
chmod +x ovh_dynhost_update.sh

# 3. Lancer l'assistant de configuration (en root)
sudo ./ovh_dynhost_update.sh --setup
```

Le setup vous demande :

| Paramètre | Exemple | Description |
|---|---|---|
| Identifiant DynHost | `mon-domaine.fr-login` | Créé dans l'espace client OVH |
| Mot de passe DynHost | `••••••••` | Associé à l'identifiant |
| Nom d'hôte | `home.mon-domaine.fr` | L'enregistrement DynHost cible |
| Intervalle (min) | `5` | Fréquence de vérification |
| Taille max log (Ko) | `512` | Avant rotation automatique |

> **Où créer un identifiant DynHost ?**  
> Espace client OVH → Web Cloud → Domaines → votre domaine → **DynHost** → Gérer les accès DynHost → Ajouter un identifiant

---

## 🎮 Utilisation

```bash
# Vérification normale (utilisé par le cron)
./ovh_dynhost_update.sh

# Mode verbeux — affiche tous les détails
./ovh_dynhost_update.sh --verbose

# Forcer la mise à jour même si l'IP n'a pas changé
./ovh_dynhost_update.sh --force

# Relancer l'assistant de configuration
./ovh_dynhost_update.sh --setup

# Désinstaller (supprime le cron + optionnellement la config)
./ovh_dynhost_update.sh --uninstall
```

---

## ⚙️ Fonctionnement

```
Au démarrage système
       │
       └─ @reboot + sleep 10s ──► ovh_dynhost_update.sh
                                        │
Toutes les X minutes                    ▼
       │                      Récupère l'IP publique
       └─ cron ──────────────► (4 services en fallback)
                                        │
                               Compare avec le cache
                                        │
                          ┌─── IP inchangée ───► rien (0 octet de log)
                          │
                          └─── IP changée ──────► Appel API OVH
                                                       │
                                               ┌── good ──► log succès
                                               └── erreur ─► log erreur
```

---

## 📁 Fichiers créés

| Fichier | Description |
|---|---|
| `/root/.config/ovh-dynhost/config` | Configuration (chmod 600) |
| `/root/.config/ovh-dynhost/dynhost.log` | Journal des événements |
| `/root/.config/ovh-dynhost/dynhost.log.1` | Ancien log après rotation |
| `/root/.config/ovh-dynhost/last_ip` | Cache de la dernière IP envoyée |

---

## 📊 Gestion des logs

Le log **ne s'écrit que lors d'un changement d'IP ou d'une erreur**. En fonctionnement normal (IP stable), aucun octet n'est écrit — le fichier ne grossit pas.

Quand la taille dépasse le seuil configuré, une rotation automatique a lieu :
- `dynhost.log` → `dynhost.log.1`
- Un nouveau `dynhost.log` repart de zéro

Taille disque maximale : **2× `LOG_MAX_KB`** (log actuel + 1 rotation).

Exemple de log lors d'un changement :
```
2026-04-17 15:32:01 [INFO] === Changement d'IP détecté : cache=89.2.1.10 dns=89.2.1.10 → nouveau=14.55.28.89 ===
2026-04-17 15:32:01 [INFO] IP publique via https://api4.ipify.org : 14.55.28.89
2026-04-17 15:32:02 [INFO] Envoi vers OVH : https://www.ovh.com/nic/update?...
2026-04-17 15:32:02 [INFO] Réponse OVH : 'good 14.55.28.89'
2026-04-17 15:32:02 [SUCCESS] IP mise à jour avec succès → 14.55.28.89
```

---

## 🔍 Réponses OVH gérées

| Réponse | Signification |
|---|---|
| `good` | IP mise à jour avec succès |
| `nochg` | IP déjà à jour côté OVH |
| `nohost` | Nom d'hôte DynHost introuvable |
| `badauth` | Identifiants incorrects |
| `badagent` | Agent non autorisé |
| `abuse` | Compte bloqué pour abus |

---

## 🛡️ Sécurité

- La configuration est stockée avec les droits `600` (lisible uniquement par root)
- Le répertoire de configuration a les droits `700`
- Le mot de passe ne transite que via HTTPS vers l'API OVH

---

## 📜 Licence

MIT — libre d'utilisation, modification et distribution.
