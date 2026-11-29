# Scripts REAPER de grindvince

Dépôt [ReaPack](https://reapack.com) de mes scripts pour REAPER.

Tous les scripts et effets de ce dépôt commencent par **`grindvince_`** : tape `grindvince` dans la liste des actions ou dans la liste des effets pour les retrouver tous.

## Installation via ReaPack

1. Si ReaPack n'est pas encore installé : télécharge-le sur [reapack.com](https://reapack.com), mets le fichier dans le dossier `UserPlugins` de REAPER et redémarre REAPER.
2. Dans REAPER : **Extensions → ReaPack → Import repositories…** et colle cette adresse :

   ```
   https://github.com/grindvince/reaper-scripts/raw/main/index.xml
   ```

3. **Extensions → ReaPack → Browse packages…**, cherche le script, clic droit → **Install**, puis **Apply**.

Les mises à jour arrivent ensuite par **Extensions → ReaPack → Synchronize packages**.

> **Mise à jour depuis DeBleed 4.0 ou Lead/Rythmique Splitter 1.0** : les fichiers ont été renommés avec le préfixe `grindvince_`. Dans **Browse packages**, désinstalle d'abord les anciens paquets (marqués obsolètes) et clique sur **Apply**, puis installe les nouveaux : les deux versions de DeBleed partagent le même fichier `DeBleed_core.lua`, ReaPack refuserait de les installer en même temps. Les raccourcis ou boutons de barre d'outils liés aux anciennes actions sont à réattribuer. Les réglages de DeBleed et son moteur sont conservés.

## Scripts

### Drums / DeBleed (micros de batterie et overheads)

Séparation IA de la batterie avec le modèle **DrumSep**. Le paquet installe deux actions :

**grindvince_DeBleed micro batterie (mono)** : retire la repisse des micros de proximité. Pour chaque item sélectionné, le script garde uniquement l'élément capté par le micro (kick, snare, toms, charley, ride, crash, cymbales) et l'ajoute comme **nouvelle prise** du même item. La prise d'origine reste disponible (touche `T`). L'élément est mémorisé dans chaque piste du projet.

**grindvince_DeBleed overheads** : sépare un overhead, un room ou tout micro d'ensemble. Pour chaque item sélectionné, des pistes enfants **Kick, Snare, Toms, Cymbales et Reste** sont créées sous la piste, qui devient un dossier (ses effets s'appliquent à la somme). L'item d'origine est rendu muet. Tous les faders à 0 dB redonnent exactement l'original : la piste **Reste** contient l'ambiance et ce que le modèle n'a pas classé. Si l'action est relancée sur le même item, les résultats s'ajoutent en nouvelles prises dans les pistes existantes.

Dans les deux cas :
- source mono → fichiers mono, source stéréo → fichiers stéréo
- même fréquence d'échantillonnage que le fichier d'origine, alignement vérifié à l'échantillon près
- même résolution que le projet (format « Appliquer les FX / Coller » ou d'enregistrement)
- volume, polarité, panoramique et effets de la prise d'origine reportés
- tous les items sont traités en un seul passage ; qualité réglable (rapide / normal / max)

**Moteur.** Au premier lancement, le script propose d'installer son moteur de séparation dans `Data/DeBleed` (dossier de ressources de REAPER) : Python privé, PyTorch, [audio-separator](https://github.com/nomadkaraoke/python-audio-separator), FFmpeg et le modèle. Aucune installation de Python n'est nécessaire. Version processeur (environ 1,5 Go) ou GPU NVIDIA (environ 4 à 5 Go). Pour changer de version ou réparer : lancer une des actions **sans aucun item sélectionné**. Pour désinstaller : supprimer `Data/DeBleed`.

**Licence du modèle.** Le modèle DrumSep (MDX23C, aufr33 & jarredou) n'a pas de licence formellement publiée par ses auteurs ; par prudence, considère-le comme réservé à un usage non commercial. Il n'est pas inclus dans ce dépôt : il est téléchargé lors de l'installation du moteur.

Windows 10/11 et macOS.

### Guitars / Lead-Rythmique Splitter (effet JSFX)

Sépare un stem de guitares stéréo en deux : ce qui est **au centre** (en général le solo) et ce qui est **sur les côtés** (en général les rythmiques doublées gauche/droite). C'est un M/S fait bande de fréquence par bande de fréquence : le masque compare, dans chaque bande, l'énergie centrale et l'énergie latérale lissées dans le temps. **Lead + Rythmique = signal d'origine.**

Après installation, l'effet apparaît dans la liste des effets sous **JS: grindvince_Lead/Rythmique Splitter**. Pas de moteur à installer, pas d'IA.

**Utilisation**
- à placer sur le **stem guitares** (par exemple le stem « Other » d'une séparation), pas sur le mix complet : batterie, basse et voix, centrées, partiraient dans le lead ;
- **Sortie** : « Lead seul », « Rythmique seule », ou les deux (lead sur 1/2, rythmique sur 3/4). Le plus simple : dupliquer la piste, une en lead, l'autre en rythmique ;
- pour figer le résultat : clic droit sur l'item → *Apply track/take FX to items as new take*.

**Réglages**
- **Position du lead** : à décaler si le solo n'est pas pile au centre ;
- **Seuil / Dureté** : plus haut = lead plus propre mais plus maigre ; plus bas = lead plus plein avec des restes de rythmique ;
- **Lissage** : 40 à 60 ms en général ;
- **Coupure basse du lead** : à monter (150-250 Hz) si les palm mutes bavent dans le lead ;
- **Taille FFT** : 4096 par défaut ; 8192 sépare un peu mieux mais adoucit les attaques.

**Limites** : la réverb ou le delay stéréo du solo part dans la rythmique ; une rythmique centrée, ou un solo doublé gauche/droite, sont mal classés. Latence égale à la taille FFT (93 ms à 44,1 kHz en 4096), compensée par REAPER.
