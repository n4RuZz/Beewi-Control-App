# BeewiControl R2

BeewiControl est une application mobile Flutter permettant de piloter localement les prises connectées Bluetooth Low Energy (BLE) de marque OTIO et BeeWi, sans aucun recours au cloud propriétaire ni création de compte.

Conçue comme une alternative moderne, rapide et 100 % locale à l'application d'origine, elle offre un contrôle complet du relais, de la programmation horaire autonome et de la personnalisation de vos équipements.

✨ Fonctionnalités principales

📡 Connexion & Découverte Bluetooth (BLE)

Scan Bluetooth intégré : Détection automatique des prises compatibles OTIO / BeeWi à proximité.

Saisie manuelle d'adresse MAC : Formatage automatique (XX:XX:XX:XX:XX:XX) et mémorisation locale de vos appareils.

Indicateur d'état en temps réel : Suivi visuel de la connexion (Connectée, Connexion en cours, Hors ligne) et gestion automatique des permissions Android / activation du Bluetooth.

⚡ Contrôle de la prise

Commande ON / OFF instantanée : Allumage et extinction du relais avec lecture automatique de l'état réel dès la connexion.

Gestion du voyant LED : Possibilité d'activer ou de désactiver la LED témoin de la prise (selon modèle).

🕒 Horloge interne & Programmation autonome

Synchronisation de l'horloge : Mise à l'heure exacte de l'horloge interne de la prise à partir de celle du smartphone.

Calendrier hebdomadaire embarqué :

Sélection des jours de la semaine (du lundi au dimanche).

Définition des horaires d'allumage et d'extinction (pas de 10 minutes).

Fonctionnement autonome : Une fois enregistrée, la programmation est stockée directement dans la mémoire de la prise et s'exécute même lorsque votre téléphone est déconnecté ou hors de portée.

Bascule rapide : Passage en un clic entre le Mode horaire (automatique) et le Mode manuel.

🎨 Personnalisation & Interface

Organisation par groupes : Classez vos prises par pièce (Ma maison, Salon, Chambre, Cuisine, Bureau, Garage, Extérieur).

Identité visuelle personnalisable : Choix du nom et de la couleur de la tuile pour chaque prise.

Interface fluide : Design épuré respectant la charte graphique BeewiControl, avec notifications flottantes et tiroir de navigation rapide.

⚠️ Suivi énergétique (Non testé)

Avertissement important : La fonctionnalité de mesure d'énergie (puissance instantanée en W et consommation cumulée en Wh / kWh pour les prises de type SmartMeter V3.2) a été implémentée d'après les spécifications exactes du protocole Bluetooth, mais elle n'a pas pu être testée en conditions réelles, ma prise physique ne disposant pas de capteur de consommation.

Fonctionnement théorique intégré

Décodage des trames de publicité BLE (Advertising) : Lecture des données fabricant (0x0D / bloc 0x0A) contenant la puissance instantanée (instantWh) et l'index cumulé (cumulatedWh).

Mesure sans friction : Les prises BLE cessant de diffuser leurs trames de publicité lorsqu'elles sont connectées, le bouton de mesure met brièvement la connexion en pause (quelques secondes) pour capturer la trame énergétique, puis reconnecte automatiquement la prise.

Les retours, tests et contributions d'utilisateurs possédant une prise compteur compatible sont les bienvenus !

🛠️ Protocole Bluetooth (BLE) utilisé

L'application communique directement en local avec les services et caractéristiques GATT suivants :

Fonction

UUID

Détails techniques

Service principal

a8b3ff00-4834-4051-89d0-3de95cddd318

Service principal OTIO / BeeWi

Relais ON / OFF

a8b3ff04-4834-4051-89d0-3de95cddd318

0x00 (OFF) / 0x01 (ON)

Voyant LED

a8b3ff06-4834-4051-89d0-3de95cddd318

Activation / désactivation de la LED

Horloge locale

a8b3fd02-4834-4051-89d0-3de95cddd318

Chaîne ASCII AAMMJJHHMMSS

Mode de profil

a8b3fe01-4834-4051-89d0-3de95cddd318

0 = Manuel, 2 = Calendrier

Plages horaires

a8b3fe02-4834-4051-89d0-3de95cddd318

Buffer de 58 octets (pas de 10 min + masque jours)

🚀 Installation et compilation

Prérequis

Flutter SDK installé et configuré.

Un appareil physique Android ou iOS (le Bluetooth Low Energy ne fonctionne pas sur émulateur).

Dépendances principales

flutter_blue_plus : Communication Bluetooth Low Energy.

permission_handler : Gestion des autorisations Bluetooth et Localisation.

shared_preferences : Sauvegarde locale de la configuration des prises.

Lancer le projet

# 1. Cloner le dépôt
git clone https://github.com/votre-utilisateur/beewi-control.git
cd beewi-control

# 2. Installer les dépendances
flutter pub get

# 3. Lancer l'application sur un téléphone connecté
flutter run


📱 Permissions requises (Android)

Pour permettre la découverte et la connexion aux prises BLE, l'application nécessite les autorisations suivantes dans android/app/src/main/AndroidManifest.xml :

BLUETOOTH_SCAN

BLUETOOTH_CONNECT

ACCESS_FINE_LOCATION (requis par Android pour le scan BLE)

🏠 Compatibilité Domotique (Home Assistant)

Bien que l'application soit autonome sur smartphone, le protocole BLE utilisé étant 100 % local et non chiffré, ces prises peuvent également être intégrées dans Home Assistant (par exemple via un ESP32 sous ESPHome avec le composant ble_client ou un script Python bleak).

📄 Licence

Ce projet est un développement indépendant destiné à prolonger la durée de vie des équipements OTIO / BeeWi sans dépendance cloud. Il n'est affilié ni à OTIO, ni à BeeWi.
