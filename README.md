# Maya — Meta Assistante Yeux & Audio

**Maya** est une application iPhone native (SwiftUI + SwiftData, iOS 17+, Swift 5) conçue comme assistante vocale mains libres pour **Ray-Ban Meta Gen 2**, et entièrement utilisable avec **iPhone seul** ou **AirPods**.

> **Pourquoi « Maya » ?**
> Acronyme de **M**eta **A**ssistante **Y**eux & **A**udio : deux syllabes nettes reconnues avec une excellente fiabilité par la reconnaissance vocale Apple (`fr-FR`) et par Siri (« Dis Siri, active Maya »), tout en tolérant les variantes phonétiques (*Maïa*, *Maia*, *Mayah*…).

---

## Fonctionnalités

- **Veille continue sur l'appareil** : écoute en français (`fr-FR`, reconnaissance locale Apple lorsque disponible) et démarre une conversation uniquement à l'écoute du mot d'éveil **« Maya »**.
- **Demande directe ou relance vocale** :
  - Si ta demande suit « Maya » dans la même phrase (*« Maya, quel temps fait-il ? »*), elle part directement à l'IA après **1,8 s** de silence.
  - Si tu dis seulement *« Maya »*, elle répond *« Je t'écoute \<prénom\> ? »* puis t'écoute.
  - Sans parole pendant **10 s**, la conversation se ferme **sans bruit** et repasse en veille.
- **Boucle conversationnelle naturelle** :
  - Si la réponse de l'IA ne se termine pas par `?`, Maya demande *« Tu veux répondre ? »*.
  - Si l'IA pose une question (`?`), Maya t'écoute directement.
  - Dire **« stop »**, **« non merci »** ou **« c'est tout »** ferme immédiatement la conversation.
- **Commandes photo** :
  - **Galerie** (*« analyse la dernière photo de ma galerie »*) : lit la dernière image via PhotoKit, la redimensionne à **1280 px max (JPEG)** et l'envoie à l'IA avec ta question.
  - **Caméra en direct** (*« qu'est-ce qu'il y a devant moi / en face de moi ? »*) : prend une photo via la **caméra arrière de l'iPhone** (par défaut, appli au premier plan) ou via la **caméra des lunettes Ray-Ban Meta** (variante `project-glasses.yml` avec le SDK Meta Wearables DAT).
- **Contrôle sur la branche des lunettes** : un tap sur la branche des lunettes (commandes média lecture/pause/suivant/précédent via `MPRemoteCommandCenter`) ou sur le gros bouton micro lance ou coupe instantanément la conversation.
- **Audio & arrière-plan** : `AVAudioSession` en `playAndRecord` (`allowBluetooth`, `allowBluetoothA2DP`, `defaultToSpeaker`) + boucle audio silencieuse pour rester active en arrière-plan.
- **Siri (App Intents)** :
  - *« Dis Siri, active Maya »* : ouvre Maya et lance la veille.
  - *« Dis Siri, désactive Maya »* : coupe micro, veille et session audio **sans ouvrir l'application**.
- **IA & Voix** :
  - **Gemini (Google AI Studio)** par défaut (`gemini-flash-latest`), modèle configurable + **repli automatique sur erreur 429** vers un modèle de secours (`gemini-2.5-flash-lite`) pour maximiser les requêtes journalières.
  - **Claude (Anthropic)** en option dans les Réglages.
  - **Voix Apple françaises** triées par qualité (`Premium` > `Améliorée` > `Standard`), plus **ElevenLabs** optionnel (liste chargée via l'API, repli automatique sur Apple) et bouton **Tester la voix**.
  - **Stockage sécurisé** : toutes les clés API sont chiffrées dans le **Keychain iOS** (jamais dans le dépôt).

---

## Installation depuis Windows (100 % gratuit, sans Mac)

### 1. Compiler `Maya.ipa` avec GitHub Actions
1. Ouvre l'onglet **Actions** de ce dépôt GitHub.
2. À chaque `push` sur `main` (ou via **Run workflow**), GitHub Actions exécute sur un runner macOS :
   - génération du projet avec **XcodeGen** (`project.yml`),
   - exécution de toute la suite de tests unitaires **`MayaTests`** sur simulateur iOS,
   - compilation Release `iphoneos` non signée (`CODE_SIGNING_ALLOWED=NO`),
   - création et mise en ligne de l'artefact **`Maya-ipa`**.
3. Clique sur le run vert → section **Artifacts** → télécharge **`Maya-ipa`** et décompresse le fichier `Maya.ipa`.

### 2. Installer sur iPhone avec Sideloadly (Windows)
1. Télécharge et installe **iTunes (version site Apple, pas Microsoft Store)**, **iCloud** et **[Sideloadly](https://sideloadly.io/)** sur Windows.
2. Branche ton iPhone en USB et fais confiance à l'ordinateur.
3. Ouvre **Sideloadly**, glisse `Maya.ipa`, saisis ton **Apple ID gratuit** et clique sur **Start**.
4. Sur l'iPhone : **Réglages → Général → VPN et gestion de l'appareil** → fais confiance à ton profil développeur.
5. Active le **Mode Développeur** si demandé (**Réglages → Confidentialité et sécurité → Mode Développeur**).
6. *Note Apple ID gratuit :* la signature est valable **7 jours** (Sideloadly peut rafraîchir automatiquement en Wi-Fi si laissé ouvert sur ton PC).

---

## Obtenir une clé API Gemini (gratuit ou avec Google AI Pro)

### Option A — 100 % gratuit (Google AI Studio Free Tier)
1. Va sur [Google AI Studio](https://aistudio.google.com/apikey).
2. Connecte-toi avec ton compte Google et clique sur **Create API key**.
3. Copie la clé (`AIza…`) et colle-la dans **Maya → Réglages → Clé API Gemini**, puis clique sur **Enregistrer**.
4. Tu peux consulter tes limites journalières en temps réel sur `aistudio.google.com/rate-limit`. Laisse l'option **Repli auto sur quota atteint (429)** activée dans Maya pour basculer automatiquement sur `gemini-2.5-flash-lite` si le modèle principal atteint sa limite.

### Option B — Utiliser tes crédits Google AI Pro **sans dépôt prépayé** via Vertex AI (recommandé)
Ton abonnement **Google AI Pro** inclut **10 \$/mois (~9,11 €) de crédits Google Cloud** (en plus du crédit de bienvenue Google Cloud). Contrairement au portefeuille prépayé de Google AI Studio, **Vertex AI** déduit directement tes requêtes de ces crédits sans avancer 5 € :
1. Dans [Google Cloud Console](https://console.cloud.google.com/), active l'API **Vertex AI** et crée une clé API dans **Gemini Platform → API keys**.
2. Dans **Billing → Budgets & caps**, règle un plafond (**Spend cap**) à ex. `8 € / mois` pour garantir 0 € de dépassement.
3. Dans **Maya → Réglages**, choisis le fournisseur **Gemini (Vertex AI — Google Cloud)** (modèle par défaut `gemini-2.5-flash-lite`) et enregistre ta clé dans **Clé API Vertex AI (Google Cloud)**.

---

## Configurer les raccourcis Siri

Les raccourcis App Intents sont enregistrés automatiquement au premier lancement de Maya :
- **« Dis Siri, active Maya »** → ouvre l'application et active la veille.
- **« Dis Siri, désactive Maya »** → coupe le micro, la veille et la session audio en arrière-plan sans ouvrir l'application.

Tu peux aussi les vérifier ou les épingler dans l'app **Raccourcis** d'Apple (section **Maya**).

---

## Variante optionnelle avec SDK caméra Meta Ray-Ban (`project-glasses.yml`)

Le dépôt contient deux spécifications XcodeGen :
- `project.yml` *(par défaut)* : sans SDK externe, compile partout ; l'audio et le tap sur la branche des lunettes fonctionnent via Bluetooth, et la commande *« devant moi »* utilise la caméra arrière de l'iPhone.
- `project-glasses.yml` : inclut le package Swift `meta-wearables-dat-ios` (`MWDATCore` + `MWDATCamera`) ; tout le code spécifique est isolé derrière `#if canImport(MWDATCore)`.

Pour compiler la variante lunettes dans GitHub Actions : onglet **Actions → Build & Test Maya iOS → Run workflow → variant: `glasses`**.

---

## Limites matérielles et iOS connues

- **Impossible de remplacer « Hey Meta »** : le mot d'éveil matériel intégré aux lunettes Ray-Ban Meta ne peut pas être modifié par une application tierce.
- **Impossible de personnaliser le triple tap** sur la branche des lunettes (iOS n'expose que les commandes média standard via `MPRemoteCommandCenter`).
- **Impossible de fermer l'application de force sur iOS** : *« Désactive Maya »* coupe complètement l'écoute, la veille et la session audio, mais ne tue pas le processus (règle stricte d'Apple).
