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

**grindvince_DeBleed micro batterie (mono)** : retire la repisse des micros de proximité. Pour chaque item sélectionné, le script garde uniquement l'élément capté par le micro (kick, snare, toms, charley, ride, crash, cymbales) et l'ajoute comme **nouvelle prise** du même item. La prise d'origine reste disponible (touche `T`). Une fenêtre à boutons permet de choisir, pour chaque piste, l'élément et le **rendu** :

- **DeBleed** : l'élément isolé par l'IA, seul ;
- **Hybride** : graves et médiums de l'IA + aigus d'origine, ouverts seulement sur les coups (garde le clic du kick et l'attaque des toms) ;
- **Porte** : le son d'origine sur tout le spectre, ouvert et fermé par l'élément isolé ; la porte suit la queue de chaque coup, les résonances sont conservées.
- **Spike** : une piste « <piste> - Spike » est créée sous la piste, avec une impulsion par coup (départ précis, dynamique conservée). Elle n'est pas envoyée au master mais sur les entrées 3/4 de la piste : il suffit de régler la porte (Drum Gate 2…) ou le déclencheur (Trigger 2…) sur son entrée sidechain externe. Un passe-haut est appliqué avant la détection (200 Hz sur les fûts, 1 kHz sur les cymbales) : le corps grave ne « bave » plus d'un coup à l'autre, les roulements et les doubles grosses caisses sont détectés coup par coup. Réglages modifiables dans `GATE_PARAMS` (`spike_hp_hz`, `spike_win_ms`) de `DeBleed/DeBleed_core.lua`.

Les choix sont mémorisés dans chaque piste du projet ; les réglages de la porte par élément sont en tête de `DeBleed/DeBleed_core.lua` (`GATE_PARAMS`).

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

### Drums / grindvince_Drum Rebuilder (batterie MIDI reconstruite depuis ta bibliothèque de grooves)

Reconstruit une piste MIDI de batterie en piochant dans ta bibliothèque de fichiers MIDI (grooves Toontrack ou compatibles). Chaque mesure de ta piste est comparée, élément par élément (grosse caisse, caisse claire, ghost notes, charleston fermé / ouvert, ride, crashs, toms), aux mesures de la bibliothèque ; les plus proches sont recollées en gardant le **jeu humain** des fichiers : micro-timing, vélocités, ghost notes, ouvertures de charleston (CC4). Il faut l'extension **ReaImGui** ; js_ReaScriptAPI est optionnel (sélecteur de dossier).

**Utilisation**
1. Choisis le dossier racine de ta bibliothèque, puis **Indexer / mettre à jour**. L'index est mis en cache dans `Data/grindvince_DrumRebuilder` : ensuite, seuls les fichiers nouveaux ou modifiés sont relus.
2. Sélectionne un ou plusieurs items MIDI de batterie, puis **Reconstruire**. Le résultat arrive dans une **nouvelle prise** de l'item (touche `T` pour comparer avec l'original), ou sur une nouvelle piste.
3. **Régénérer** : autre version (nouvelle graine), qui remplace la dernière prise reconstruite au lieu d'en ajouter une.

**Réglages**
- **Grooves complets** : chaque mesure vient d'un seul fichier, tous les éléments joués ensemble (le plus réaliste). **Par éléments** : peaux et cymbales (ou 3 / 4 couches) cherchées séparément.
- **Granularité** : mesure entière, demi-mesure, ou auto (mesure entière quand la bibliothèque a un équivalent proche, sinon deux demi-mesures : pratique pour un fill sur les temps 3-4).
- **Cohérence** : favorise la mesure suivante du même fichier, pour que le groove continue comme chez un vrai batteur. **Variation** et **graine** : part d'aléatoire entre candidats proches.
- **Garder de ta piste** grosse caisse, caisse claire, toms ou cymbales (par exemple une grosse caisse calée sur les riffs) ; les coups gardés peuvent prendre le placement et la vélocité du groove choisi.
- **Éviter les vélocités plates** (coché par défaut) : les grooves dont la grosse caisse et la caisse claire sont presque toutes à la même vélocité (repérés à l'indexation) ne sont pris que si rien d'approchant n'existe ailleurs.
- **Retirer les coups en trop** : ne garde des grooves que les coups qui existent aussi dans ta piste, au même endroit et dans la même famille. Tu obtiens ton rythme, joué avec le placement et les nuances du batteur de la bibliothèque. Familles au choix (GC, CC, toms, charley / ride, crashs), ghost notes du groove gardées ou non. Pour les cymbales, un coup du groove est gardé là où ta piste a une cymbale, quelle qu'elle soit (main droite sur une ride ou une crash au lieu du charley). Une famille absente de toute ta piste n'est pas touchée. Les grooves qui contiennent tous tes coups sont alors privilégiés.
- **Bibliothèques utilisées** : la liste des packs de ta bibliothèque (un par dossier de premier niveau, par exemple chaque EZX / SDX / pack MIDI Toontrack), avec leur nombre de grooves, à cocher ou décocher au moment de la reconstruction. Recherche, « Tout cocher », « Tout décocher », « Inverser » ; le choix est mémorisé et le nombre de grooves utilisables s'affiche. Pas besoin de réindexer. La colonne **Vélocités** indique la part de grooves programmés à vélocité quasi fixe dans chaque pack (par exemple EZX Drumkit From Hell).
- **Mots-clés** (facultatif, sous la liste) : affinent encore dans les packs cochés, d'après le chemin des fichiers. Un mot = ne garder que les chemins qui le contiennent ; `-mot` = exclure. Exemples : `-fill` (pas de fills), `verse, chorus` (couplets et refrains seulement).
- Reconstruction limitée à la sélection temporelle, fills reconnus (dossiers « Fill », toms), tempo des fichiers pris en compte. Métriques : 4/4, 3/4, 12/8, 7/8... (jusqu'à 10 noires et demie par mesure).
- Un élément absent de toute ta piste (par exemple aucune cymbale programmée) est ignoré dans la comparaison : c'est la bibliothèque qui le fournit.

**Mapping des notes.** La table `NOTE_MAP` en haut du script suit le mapping Toontrack (charleston 11-26, 42/44/46, 60-63, 119-124 ; rimshots de toms 75/80/82 ; cymbales supplémentaires des EZX/SDX 27-32, 86, 115, 116...). Les réglages avancés listent les notes trouvées dans ta bibliothèque et signalent celles qui ne sont pas classées ; l'index se reconstruit tout seul si tu modifies la table.

Pas d'IA, pas de moteur à installer.

### AI / grindvince_AI (génération, audio vers MIDI, mastering)

Un paquet, trois actions, un moteur commun. Il faut l'extension **ReaImGui** (ReaPack → Browse packages → « ReaImGui »).
Installe aussi l'effet **grindvince_Mastering Chain** (même catégorie AI) pour l'assistant mastering.

**Moteur.** Au premier lancement, une action propose d'installer le moteur dans `Data/grindvince_AI` (dossier de ressources de REAPER), sur le même principe que DeBleed : Python privé via uv, PyTorch (CPU ou GPU NVIDIA), [audio-separator](https://github.com/nomadkaraoke/python-audio-separator) (Demucs htdemucs_ft, DrumSep), [Matchering](https://github.com/sergree/matchering), FFmpeg. Environ 1,5 Go en version processeur, 4 à 5 Go en version GPU. Rien n'est installé dans Windows : pour tout désinstaller, supprimer `Data/grindvince_AI`. Réglages (CPU ↔ GPU, réparer, arrêter le serveur ACE-Step) : lancer Audio vers MIDI ou l'Assistant mastering **sans item sélectionné**, ou le bouton « Moteur... » de la fenêtre ACE-Step.

**grindvince_ACE-Step** : [ACE-Step 1.5](https://github.com/ace-step/ACE-Step-1.5) (licence MIT) piloté depuis REAPER. Installation séparée au premier lancement : il faut une carte NVIDIA et environ 15 Go (PyTorch CUDA et modèles), plus 5 Go pour le modèle « base » téléchargé à la première utilisation d'Ajouter / Compléter / Extraire. Le serveur ACE-Step tourne en arrière-plan sur `127.0.0.1:8001` ; « Arrêter le serveur ACE-Step » libère la carte graphique.
- **Morceau** : style, paroles ou instrumental, durée (ou celle de la sélection temporelle), tempo du projet, tonalité. Nouvelle piste ; le départ est calé sur le premier temps et le premier temps fort tombe au curseur.
- **Boucle** : 1 à 16 mesures exactes au tempo du projet, raccord sans clic (fondu à puissance constante), source en boucle, hauteur conservée.
- **Repeindre** : refait le passage de la sélection temporelle d'un item ; le reste est conservé à l'échantillon près. Nouvelle prise de l'item.
- **Reprise** : reprise de l'item dans le style décrit, fidélité réglable. Nouvelle prise.
- **Ajouter une piste**, **Compléter**, **Extraire** : génère un instrument par-dessus l'item (par exemple une basse sur une batterie), ajoute plusieurs instruments, ou isole un instrument. Nouvelle piste alignée sur l'item.
- 1 à 4 prises par demande (touche `T` pour passer de l'une à l'autre), graine réglable.

**grindvince_Audio vers MIDI** : pour l'item audio sélectionné (morceau complet séparé avec Demucs, ou batterie, basse, chant seuls) :
- tempo et premier temps fort → marqueur de tempo (la mesure commence au premier temps fort) ; boutons x2 et /2 si le tempo trouvé est la moitié ou le double ; en metal rapide, donner le tempo approximatif évite la moitié ;
- tonalité → marqueur, accords → régions nommées (« Em », « C », « D5 »...) ;
- basse et mélodie du chant → MIDI (hauteur par YIN) ; batterie → MIDI General MIDI canal 10 avec DrumSep (kick, caisse claire, toms regroupés par hauteur, charleston, ride, crash) ;
- quantification réglable au moment de créer (grille, force). Les résultats sont affichés avant d'être ajoutés.

**grindvince_Assistant mastering** : sélectionne le mix (un item rendu) et, au besoin, un second item : le morceau de référence (ou un fichier). Mesures : loudness intégrée, LRA, true peak, RMS, facteur de crête, corrélation, largeur du grave, équilibre en 8 bandes comparé à un profil de genre ou à la référence. Propositions à cocher, appliquées au JSFX **grindvince_Mastering Chain** (EQ, EQ dynamique, exciter, compresseur, largeur et grave mono, limiteur true peak) ; silence de début et de fin retiré de l'item. **Matchering** : mastering par référence, ajouté en nouvelle prise. Il n'y a pas de profil metal : pour du metal, compare à une référence.

**Licences.** Ces scripts sont sous **GPL-3.0** (`LICENSE-GPL-3.0.txt`) : ils reprennent des algorithmes et du code d'[AI Music Studio](https://github.com/pierrecinema/ai-music-studio) v1.0.3 (pierrecinema, GPL-3.0) : grille de tempo, tonalité, accords, nettoyage des notes, boucles, calage du départ, mesures et règles du mastering, chaîne de mastering. ACE-Step 1.5 : MIT, usage commercial des morceaux générés autorisé par ses auteurs. Demucs : MIT. Matchering : GPL-3.0. DrumSep : pas de licence publiée, à considérer comme non commercial (voir DeBleed). MusicGen n'est pas utilisé (poids non commerciaux).

### AI / grindvince_Mastering Chain (effet JSFX)

Chaîne de mastering portée d'AI Music Studio : EQ 7 filtres → compresseur glue → largeur stéréo et grave mono → EQ dynamique → exciter → limiteur true peak (anticipation 5 ms, détection 0,5 dB sous le plafond). Réglée automatiquement par l'Assistant mastering, ou à la main. Latence fixe compensée par REAPER.

### MIDI / grindvince_Musiciens (batteur, bassiste, guitariste)

Ajoute trois pistes MIDI qui jouent une grille d'accords : texte (`Em | C D | Am - | B5`) ou régions d'accords du projet (celles d'Audio vers MIDI). Sur la sélection temporelle ou au curseur, au tempo et à la mesure du projet.
- Batterie : skank beat, beat thrash, double pédale en croches ou doubles croches, galop, blast beat, breakdown demi-tempo, heavy rock, plus les styles d'AI Music Studio (rock, pop, funk, hip-hop, drum & bass, ballade) ; breaks toutes les 4 ou 8 mesures.
- Basse : suit la grosse caisse (unisson metal), croches, doubles croches, galop, notes longues, fondamentale et quinte, octaves, walking, funk.
- Guitare : power chords en croches ou doubles croches (palm mute), galop, suit la grosse caisse, accords tenus, et les styles d'AI Music Studio ; note la plus grave réglable (standard, drop D, drop C...).
- Intensité, humanisation, swing, graine (« Nouvelle version »). Notes General MIDI sur le canal 10 pour la batterie. Pas d'IA, pas de moteur. GPL-3.0 (portage de `band.ts` d'AI Music Studio).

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
