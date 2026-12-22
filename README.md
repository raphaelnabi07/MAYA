# Maya — Meta Assistante Yeux & Audio

**Maya** est une application iPhone native (SwiftUI + SwiftData, iOS 17+, Swift 5) conçue comme assistante vocale mains libres pour **Ray-Ban Meta Gen 2**, et entièrement utilisable avec **iPhone seul** ou **AirPods**.

> **Pourquoi « Maya » ?**
> Acronyme de **M**eta **A**ssistante **Y**eux & **A**udio : deux syllabes nettes reconnues avec une excellente fiabilité par la reconnaissance vocale Apple (`fr-FR`) et par Siri (« Dis Siri, active Maya »), tout en tolérant les variantes phonétiques (*Maïa*, *Maia*, *Mayah*…).

---

## Fonctionnalités

- **Veille continue automatique dès l'ouverture (v2.2)** : la veille s'active automatiquement dès le lancement de l'application (et reste active en continu), sauf si tu la coupes manuellement via **Veille OFF** ou *« Dis Siri, désactive Maya »*. Elle écoute en français (`fr-FR`, sur l'appareil) et démarre une conversation au mot d'éveil **« Maya »**.
- **Demande directe, mot de fin « point » & sons de retour (v2.1)** :
  - Si ta demande suit « Maya » dans la même phrase (*« Maya, quel temps fait-il ? »*), elle part directement à l'IA après **1,8 s** de silence.
  - Termine ta phrase par **« point »** (*« Maya, quelle heure est-il point »*) pour déclencher le traitement **quasi instantanément** (~0,35 s) sans attendre les 1,8 s.
  - Un **« TUM »** discret confirme la fin de ta demande, suivi d'un léger rythme **« . . . »** pendant que Maya réfléchit ou cherche sur Google.
  - Si tu dis seulement *« Maya »*, elle répond *« Je t'écoute \<prénom\> ? »* puis t'écoute.
  - Sans parole pendant **10 s**, la conversation se ferme **sans bruit** et repasse en veille.
- **Boucle conversationnelle courte, directe & mise en pause** :
  - Maya répond de façon **courte et directe** (1 à 2 phrases orales, sauf si tu demandes des détails).
  - Si la réponse de l'IA ne se termine pas par `?`, Maya demande *« Tu veux répondre ? »* ; si l'IA pose une question (`?`), elle t'écoute directement.
  - Dire **« merci »**, **« merci Maya »**, **« en pause »**, **« stop »**, **« non merci »** ou **« c'est tout »** met Maya en pause avec un léger signal sonore et la replace en veille en attendant ton prochain *« Maya… »*.
  - Dire **« Maya, désactive-toi »** coupe proprement le micro, la session audio et ferme complètement l'application (la veille se réactivera automatiquement à la prochaine ouverture).
- **Interface iOS native Obsidian Voice (v3.0)** :
  - Design épuré, sobre et sans emoji (100 % SF Symbols & typographie iPhone), avec sélecteur de thème **Sombre / Clair / Système** dans les Réglages.
  - Accès rapide en haut à droite vers **Notes & Mémoire**, **Commandes & Usages** (guide complet de tout ce qu'on peut demander à Maya) et **Réglages**.
  - Basculement instantané d'**ElevenLabs** vers ta **voix Apple gratuite** dès que les crédits tombent à zéro.
- **Maya v4.0 — Suite complète Vision, Productivité, Audio & Santé** :
  - **Catégorie dédiée « Repas & Suivi »** : photographie tes repas (*« Maya, analyse ce repas »*), estimation automatique des **calories + Protéines / Glucides / Lipides**, historique groupé par jour avec photo zoomable et bouton **« Copier pour Google Health »**, suivi **Hydratation & Habitudes** et **Parking voiture (photo + GPS)**.
  - **Traducteur en direct dans l'oreille**, **Lecture OCR rapide** (menu, notice, panneau), **Briefing matinal personnalisé**, **Enregistreur de réunion / cours avec résumé automatique dans Notes**, **4 modes vocaux** (*Rapide*, *Coach*, *Étude*, *Discret*), **brouillons WhatsApp & Mail**, **contrôle Musique & Podcasts**, **rappels géolocalisés**, **streaming vocal phrase par phrase**, **Barge-in**, **jauge de consommation Google Cloud**, **mode Hors-ligne de secours**, et **délai de fin de phrase accéléré à 1,15 s** (réglable dès 0,80 s).
- **Mémoire active & Reconnaissance des voix (v3.1)** :
  - **Mémoire sur 4 niveaux** : fil de la conversation en cours, résumé automatique des **8 dernières sessions**, **mémoire longue durée par personne** (*« Retiens que… »*, *« Oublie que… »*, ajout/suppression dans **Notes → Mémoire**), et **recherche dans tout l'historique** (*« De quoi on a parlé la semaine dernière sur… ? »*).
  - **Reconnaissance vocale des personnes 100 % locale sur iPhone** (empreinte acoustique MFCC + F0 via `Accelerate`) : enregistre ta voix et celles de tes proches (4 s) dans **Réglages → Voix connues** pour que Maya identifie qui lui parle (iPhone, AirPods ou Ray-Ban Meta) et adapte ses réponses et sa mémoire.
- **Commandes photo & sauvegarde automatique dans la galerie (v2.2)** :
  - **Prise de photo directe** (*« Maya, prends une photo »*, *« fais une photo »*) : prend la photo (caméra arrière iPhone ou lunettes Ray-Ban Meta), l'enregistre automatiquement dans ta **galerie Photos iPhone** et confirme *« Photo enregistrée dans ta galerie. »*.
  - **Galerie** (*« analyse la dernière photo de ma galerie »*) : lit la dernière image via PhotoKit, la redimensionne à **1280 px max (JPEG)** et l'envoie à l'IA avec ta question.
  - **Caméra en direct avec analyse** (*« qu'est-ce qu'il y a devant moi / en face de moi ? »*) : prend une photo, l'**enregistre aussi dans ta galerie Photos** et l'envoie à Gemini pour l'analyser.
- **Contrôle sur la branche des lunettes** : un tap sur la branche des lunettes (commandes média lecture/pause/suivant/précédent via `MPRemoteCommandCenter`) ou sur le gros bouton micro lance ou coupe instantanément la conversation.
- **Audio & arrière-plan** : `AVAudioSession` en `playAndRecord` (`allowBluetooth`, `allowBluetoothA2DP`, `defaultToSpeaker`) + boucle audio silencieuse pour rester active en arrière-plan.
- **Siri (App Intents)** :
  - *« Dis Siri, active Maya »* : ouvre Maya et lance la veille.
  - *« Dis Siri, désactive Maya »* : coupe micro, veille et session audio **sans ouvrir l'application**.
- **IA, Outils Temps Réel & Voix (v2.1)** :
  - **Gemini sur Vertex AI (Google Cloud)** (`gemini-3.5-flash-lite` par défaut, repli auto 429 vers `gemini-3.5-flash`, authentification JSON Compte de Service OAuth 2.0 native ou clé API) avec **Function Calling agentique (18 outils)** :
    - **Recherche Google en temps réel** (météo, actualités, scores, horaires, prix, lieux)
    - **Localisation GPS & adresse** (`CoreLocation`)
    - **Calendrier Apple** (consulter & créer des rendez-vous) et **Rappels Apple** (consulter & ajouter des tâches)
    - **Carnet de Notes intégré** (dicter, rechercher, supprimer des notes dans l'onglet Notes Maya)
    - **Minuteurs, alertes & vrais réveils Horloge** (notifications locales + déclenchement de Raccourcis iOS)
    - **Données de santé Google Fitbit** (pas, distance, calories, minutes actives, fréquence cardiaque au repos, sommeil profond/paradoxal/léger via OAuth 2.0 PKCE)
    - **Contacts, Appels, SMS, Apple Plans & état batterie iPhone**
  - **Voix Apple françaises** triées par qualité (`Premium` > `Améliorée` > `Standard`), plus **ElevenLabs** optionnel (repli automatique sur Apple) et bouton **Tester la voix**.
  - **Stockage sécurisé** : clés API et jetons Fitbit chiffrés dans le **Keychain iOS**.

---

## Connecter Google Fitbit (100 % gratuit, compatible Sideloadly)

1. Va sur [dev.fitbit.com/apps/new](https://dev.fitbit.com/apps/new) avec ton compte Google Fitbit.
2. Crée une application de type **Personal** avec :
   - **Redirect URL :** `maya://fitbit-auth`
   - **Default Access Type :** `Read-Only`
3. Copie le **OAuth 2.0 Client ID** et colle-le dans **Maya → Réglages → Pouvoirs, Réveils & Google Fitbit**.
4. Clique sur **Connecter mon compte Fitbit** et valide les autorisations (activité, cœur, sommeil). Les jetons se rafraîchissent automatiquement.

## Activer les vrais réveils Horloge Apple (30 secondes)

1. Ouvre l'application **Raccourcis** sur iPhone → crée un raccourci nommé exactement **`Maya Réveil`**.
2. Ajoute une seule action : **Ajouter une alarme** → heure = **Entrée du raccourci**.
3. Désormais, quand tu dis *« Maya, mets un réveil à 7 h 30 »*, Maya crée à la fois une alerte et ton vrai réveil dans l'app Horloge d'iOS !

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

## Configurer ta clé API Vertex AI (Google Cloud — crédits Google AI Pro)

Ton abonnement **Google AI Pro** inclut **10 \$/mois (~9,11 €) de crédits Google Cloud** (en plus du crédit de bienvenue Google Cloud), utilisables directement sur **Vertex AI** sans dépôt prépayé :
1. Dans [Google Cloud Console](https://console.cloud.google.com/), active l'API **Vertex AI** et crée une clé API dans **Gemini Platform → API keys**.
2. Dans **Billing → Budgets & caps**, règle un plafond (**Spend cap**) à ex. `8 € / mois` pour garantir 0 € de dépassement.
3. Dans **Maya → Réglages**, colle ta clé dans **Clé API Vertex AI (Google Cloud)** puis clique sur **Enregistrer**.
4. *(Optionnel)* Si tu veux une voix ElevenLabs, colle ta clé dans **Clé API ElevenLabs (voix, optionnelle)** ; sinon Maya utilise les voix Apple françaises gratuites et illimitées.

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
