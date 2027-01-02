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

> **Nouveaux noms depuis le 31/12/2026.** ReaPack traite un fichier renommé comme un nouveau paquet : les anciens apparaissent comme obsolètes. À faire une fois, dans cet ordre :
>
> 1. **Synchronize packages**, puis dans **Browse packages** désinstalle les anciens paquets et clique sur **Apply**. À faire avant d'installer les nouveaux : l'ancien et le nouveau DeBleed partagent le fichier `DeBleed_core.lua`, ReaPack refuserait de les installer ensemble.
> 2. Redémarre REAPER (l'ancienne version de la prise active en couleur tourne encore en arrière-plan).
> 3. Installe les nouveaux paquets, puis **Apply**.
> 4. Lance une fois l'action `grindvince_take_active_color_install` pour remettre son démarrage automatique.
> 5. Réattribue tes raccourcis et tes boutons de barre d'outils.
>
> | Ancien nom | Nouveau nom |
> |---|---|
> | grindvince_DeBleed micro batterie (mono) | `grindvince_audio_drum_debleed_mics` |
> | grindvince_DeBleed overheads | `grindvince_audio_drum_debleed_overheads` |
> | grindvince_Drum Quantizer | `grindvince_auto_beat_detective` |
> | grindvince_Drum Rebuilder, grindvince_midi_drum_rebuilder | `grindvince_midi_drum_humanizer` |
> | grindvince_Take active en couleur | `grindvince_take_active_color` |
> | grindvince_Take active en couleur - Installer | `grindvince_take_active_color_install` |
> | grindvince_Take active en couleur - Desinstaller | `grindvince_take_active_color_uninstall` |
> | grindvince_Palette degrades | `grindvince_track_color_gradients` |
> | grindvince_Lead/Rythmique Splitter (effet) | `grindvince_guitar_lead_rhythm_splitter` |
> | grindvince_Blind A/B Tester (effet) | `grindvince_mix_blind_ab_tester` |
>
> Les réglages, le moteur de DeBleed et l'index de la bibliothèque de grooves sont conservés. Pour les deux effets, seul le nom affiché change : ils se mettent à jour normalement et les projets qui les utilisent les retrouvent.

> **Paquets retirés le 04/12/2026** : `grindvince_ACE-Step.lua` (ACE-Step, Audio vers MIDI, Assistant mastering), `grindvince_Mastering Chain.jsfx` et `grindvince_Musiciens.lua` ne font plus partie du dépôt. Si tu les avais installés : dans **Browse packages**, désinstalle-les (ils apparaissent comme obsolètes), puis clique sur **Apply**. Leur moteur ne se désinstalle pas avec eux : supprime à la main le dossier `Data/grindvince_AI` du dossier de ressources de REAPER (**Options → Show REAPER resource path**).

## Scripts

### Drums / grindvince_audio_drum_debleed (micros de batterie et overheads)

Séparation IA de la batterie avec le modèle **DrumSep**. Le paquet installe deux actions :

**grindvince_audio_drum_debleed_mics** : retire la repisse des micros de proximité. Pour chaque item sélectionné, le script garde uniquement l'élément capté par le micro (kick, snare, toms, charley, ride, crash, cymbales) et l'ajoute comme **nouvelle prise** du même item. La prise d'origine reste disponible (touche `T`). Une fenêtre à boutons permet de choisir, pour chaque piste, l'élément, le **rendu** (nouvelle prise ; recliquer sur le rendu actif le désactive) et les **options** Spike et MIDI, indépendantes du rendu et cumulables (par exemple : aucun rendu, seulement Spike et MIDI). Rendus :

- **DeBleed** : l'élément isolé par l'IA, seul ;
- **Hybride** : graves et médiums de l'IA + aigus d'origine, ouverts seulement tant que l'élément isolé a lui-même des aigus (clic du kick, attaque des toms, timbre de la caisse claire) ;
- **Porte** : le son d'origine sur tout le spectre, porté en sidechain par l'élément isolé. Elle ne garde que le signal utile : elle se ferme dès que la queue passe sous la repisse que l'IA a laissée (seuil automatique, mesuré sur chaque piste) ou dès qu'elle est couverte par la repisse présente sur le micro à ce moment-là. Le résumé de fin indique le seuil retenu. Réglages dans `GATE_PARAMS` : `mask_db` (plus bas = queues plus courtes), `margin_db` (plus haut = porte plus serrée).

Options :

- **Spike** (option, combinable avec tous les rendus) : une piste « <piste> - Spike » est créée sous la piste, avec une impulsion par coup (départ précis, dynamique conservée). Elle n'est pas envoyée au master mais sur les entrées 3/4 de la piste : il suffit de régler la porte (Drum Gate 2…) ou le déclencheur (Trigger 2…) sur son entrée sidechain externe. Un passe-haut est appliqué avant la détection (200 Hz sur les fûts, 1 kHz sur les cymbales) : le corps grave ne « bave » plus d'un coup à l'autre, les roulements et les doubles grosses caisses sont détectés coup par coup. Sur le kick, la caisse claire et les toms, chaque coup doit aussi apporter d'un coup de l'énergie dans les aigus (attaque de la baguette ou de la batte) : les remontées de la résonance dans les queues (modes du fût qui battent, piste IA qui pompe) ne sont plus prises pour des coups. Le seuil de ce saut s'adapte à chaque piste : le script mesure les sauts de tous les candidats et se place entre les remontées de la queue et les vrais coups ; juste après un coup, là où tombent les doubles détections, il demande un saut plus net. Si les aigus ne marquent pas les coups (micro sous la caisse claire, où le timbre frise en continu), l'attaque est jugée sur l'énergie de toute la caisse, et les coups faibles qui tombent avec un coup de grosse caisse ou de tom du même micro (timbre qui frise par sympathie) sont ignorés. Sur un micro de tom, les coups du tom voisin, qui arrivent par la repisse, sont ignorés. Réglages modifiables dans `GATE_PARAMS` (`spike_hp_hz`, `spike_win_ms`, `spike_conf_hz`, `spike_conf_db`, `spike_weak_db`, `spike_floor_db`) de `DeBleed/DeBleed_core.lua`.
- **MIDI** (option, combinable avec tous les rendus) : une piste « <piste> - MIDI » est créée sous la piste, avec une note par coup sur le canal 10, détectée sur l'élément isolé (même détecteur que le Spike). La vélocité suit la force du coup selon la courbe standard des samplers : rejouée dans EZdrummer, Superior Drummer, Addictive Drums…, la dynamique enregistrée est conservée. La note General MIDI est proposée selon l'élément (kick 36, caisse claire 38, toms 48/45/43/41 d'après le numéro dans le nom de la piste ou « floor », charley 42, ride 51, crash 49) et se change dans le menu de la colonne « Note » ; elle est mémorisée dans la piste. Les notes sont courtes (quadruple croche), comme des impacts, et l'item s'ouvre directement en losanges (mode batterie) dans l'éditeur MIDI ; le nom de la note (« Grosse caisse »…) est donné à la piste. Relancer le traitement sur le même item remplace ses notes.

Les choix sont mémorisés dans chaque piste du projet ; les réglages de la porte par élément sont en tête de `DeBleed/DeBleed_core.lua` (`GATE_PARAMS`).

**grindvince_audio_drum_debleed_overheads** : sépare un overhead, un room ou tout micro d'ensemble. Pour chaque item sélectionné, des pistes enfants **Kick, Snare, Toms, Cymbales et Reste** sont créées sous la piste, qui devient un dossier (ses effets s'appliquent à la somme). L'item d'origine est rendu muet. Tous les faders à 0 dB redonnent exactement l'original : la piste **Reste** contient l'ambiance et ce que le modèle n'a pas classé. Si l'action est relancée sur le même item, les résultats s'ajoutent en nouvelles prises dans les pistes existantes.

Dans les deux cas :
- source mono → fichiers mono, source stéréo → fichiers stéréo
- même fréquence d'échantillonnage que le fichier d'origine, alignement vérifié à l'échantillon près
- même résolution que le projet (format « Appliquer les FX / Coller » ou d'enregistrement)
- volume, polarité, panoramique et effets de la prise d'origine reportés
- tous les items sont traités en un seul passage ; qualité réglable (rapide / normal / max)
- **modèle** au choix, pour tout le lot (la fenêtre s'ouvre toujours sur DrumSep 5 stems, premier bouton) :
  - **DrumSep 5 stems (jarredou)**, par défaut : MDX23C, kick, snare, toms, charley, cymbales. Nettement plus propre sur les fûts, avec beaucoup moins de perte d'aigus (test DrumSep, SDR en dB : kick 16,7 contre 14,5 ; caisse claire 11,5 contre 9,8 ; toms 12,3 contre 10,6). Ride et crash sortent ensemble : un micro réglé en Ride ou Crash reçoit la piste cymbales. Son auteur ne le diffuse plus : il est téléchargé à l'installation du moteur (ou au premier usage, 438 Mo) depuis une copie publique et n'est accepté que si son empreinte SHA-256 est exactement celle publiée par deux dépôts indépendants (`1f8e636f…`) ;
  - **DrumSep 6 stems (aufr33 & jarredou)** : MDX23C, kick, snare, toms, charley, ride, crash séparés. Les prises et fichiers obtenus avec lui portent la mention « 6 pistes », pour comparer sur le même item ;
  - **HTRoFormer (Sucial)**, à l'essai : architecture hybride (BS-RoFormer sur le spectre + petit réseau sur la forme d'onde), kick, snare, charley, toms, cymbales et « autre » (non utilisé ; dans la piste Reste des overheads). Aucun score publié : à juger à l'oreille. Ride et crash sortent ensemble, comme avec le 5 stems. Téléchargé au premier usage (747 Mo) depuis une version figée du [dépôt de l'auteur](https://huggingface.co/Sucial/drumsep-ht-roformer) ; poids et code ne sont acceptés que si leurs empreintes sont exactement les bonnes (SHA-256 `23e34eaf…` pour les poids). Prises et fichiers marqués « HTRoFormer ».

**Moteur.** Au premier lancement, le script propose d'installer son moteur de séparation dans `Data/DeBleed` (dossier de ressources de REAPER) : Python privé, PyTorch, [audio-separator](https://github.com/nomadkaraoke/python-audio-separator), FFmpeg et les deux modèles. Aucune installation de Python n'est nécessaire. Version processeur (environ 2 Go) ou GPU NVIDIA (environ 4,5 à 5,5 Go). Pour changer de version ou réparer : lancer une des actions **sans aucun item sélectionné**. Pour désinstaller : supprimer `Data/DeBleed`.

**Licence des modèles.** Les modèles DrumSep (MDX23C, aufr33 & jarredou ; 5 pistes de jarredou) n'ont pas de licence formellement publiée par leurs auteurs ; par prudence, considère-les comme réservés à un usage non commercial. Ils ne sont pas inclus dans ce dépôt : ils sont téléchargés lors de l'installation du moteur (le 5 stems au plus tard à son premier usage). HTRoFormer n'a pas de licence publiée et son auteur le réserve explicitement à un usage non commercial ; il n'est téléchargé que si on le choisit.

Windows 10/11 et macOS.

### Drums / grindvince_auto_beat_detective (caler une batterie multipiste, sans time-stretch)

Cale une batterie multipiste sur la grille du projet en déplaçant des tranches (principe de Beat Detective). Rien n'est étiré : la vitesse de lecture ne change jamais, et toutes les pistes sont découpées aux mêmes endroits et déplacées du même nombre d'échantillons, donc la phase entre les micros est conservée.

**Utilisation**
1. Le tempo du projet doit être celui du clic (morceau joué sans clic : voir plus bas). Sélectionne les items (ou les pistes) de **toute** la batterie, overheads et room compris, et lance l'action.
2. Vérifie les pistes de **détection** : kick, caisse claire dessus et toms sont proposés d'après leur nom, les autres suivent. Un clic sur le bouton change la source : *Audio*, *MIDI* (si DeBleed a créé une piste « <piste> - MIDI ») ou *Suit*. Le **seuil** écarte les coups faibles ; le nombre de coups détectés s'affiche au bout de la ligne.
3. Choisis le **passage** dans REAPER (voir plus bas), puis la grille, puis **Caler**.

Changer un réglage et recliquer sur **Caler** refait le passage à partir de la prise d'origine. **Restaurer** la remet sur ce passage, items recollés compris. Chaque action s'annule d'un seul Ctrl+Z.

**Passage par passage.** La fenêtre reste ouverte et suit ta sélection ; le passage traité est écrit en haut.
- **Items sélectionnés** : seuls leurs coups sont traités. Avant le premier calage, coupe la batterie aux barres voulues (touche `S`) et sélectionne la partie ; ensuite, un rectangle de sélection sur les tranches suffit. Un item sur **une seule piste** suffit aussi : toute la batterie est découpée aux mêmes endroits.
- **Sélection temporelle** : sans item sélectionné, elle délimite le passage à elle seule ; avec des items, seule la partie commune est traitée.
- **Tout sélectionner** prend toute la batterie. Plusieurs passages séparés peuvent être traités d'un coup.
- Les passages voisins ne bougent pas. Un coup joué un peu avant la barre appartient bien à la mesure qui commence.
- Chaque passage garde **ses réglages** (grille, force, tolérance, seuils...) dans le projet : resélectionne-le, ils reviennent dans la fenêtre. Choisis donc d'abord le passage, puis les réglages. Si la sélection mélange plusieurs réglages, un avertissement orange s'affiche : « Caler » les remplacerait tous.
- **Prendre les pistes** change les pistes de la batterie. Le projet s'en souvient après le premier calage.

**Morceau joué sans clic.** Le script trouve le tempo moyen et ramène la batterie sur une **grille régulière**, à tempo unique :
1. Sélectionne les items d'**un seul morceau, en entier** (ou fais une sélection temporelle autour), puis **Détecter le tempo**. Une grille à tempo fixe est posée dans REAPER ; rien ne bouge encore. La fenêtre indique le tempo moyen, la plage jouée et la dérive à rattraper.
2. Choisis la grille, puis **Caler**. Chaque coup va sur son vrai temps, même si le batteur s'en est écarté de plusieurs secondes : le script sait sur quel temps il se trouve, il ne cherche pas la ligne la plus proche. Le premier et le dernier coup gardent leur place.
3. Vérifie au métronome. Ces points relèvent d'un choix musical et se corrigent d'un clic, sans recaler :
   - tempo double ou moitié : **÷ 2**, **× 2** (le script s'en souvient pour les morceaux suivants), ou **Ternaire** ;
   - premier temps décalé : place le curseur d'édition sur un premier temps, puis **1er temps au curseur** ;
   - mesure : **Mesure 4/4** fait défiler de 2/4 à 7/4.

**Tempo : 187.34** permet d'en taper un autre (187 par exemple, ou rien pour revenir à la moyenne), puis de recaler. Le script refuse si le morceau rallongé recouvrait le suivant. Une fois le morceau calé, des passages peuvent être repris avec d'autres réglages, comme d'habitude. Pour revenir à la prise d'origine, sélectionne le morceau entier puis **Restaurer**.

**Seule la batterie est ramenée à tempo fixe.** Les guitares, la basse et la voix enregistrées en même temps ne suivent pas : la fenêtre indique combien de pistes sont concernées. Si tu veux les garder, éteins **Grille régulière** : c'est alors la grille de REAPER qui suit le batteur (un repère par temps, par mesure, toutes les 2 ou 4 mesures), et « Caler » ne fait que de petites corrections.

La détection elle-même ne déplace rien : ni l'audio, ni le MIDI, ni les marqueurs, ni la grille des autres morceaux du projet. Un seul Ctrl+Z l'annule. Dans un passage sans batterie, le tempo est supposé régulier. Si un morceau change vraiment de tempo, traite chaque partie séparément avec une sélection temporelle, sinon tout est ramené à une seule moyenne. Les changements de signature en cours de morceau restent à poser à la main.

**Réglages** (clic droit sur un curseur : valeur par défaut)
- **Force** : 100 % = pile sur la grille ; moins = une partie du placement du batteur est conservée.
- **Tolérance** : un coup déjà à moins de X ms de la grille n'est pas touché.
- **Écart max** : un coup qui s'écarte du jeu du moment de plus de ce pourcentage d'une case est jugé douteux ; il suit le coup précédent au lieu d'être calé au hasard.
- **Humaniser** : écarts au hasard autour de la grille ; **Autre hasard** en tire d'autres. **Placement** : tout le kit devant (-) ou au fond (+) du temps.
- **Fondu** : longueur des fondus enchaînés. **Marge** : temps laissé intact avant chaque attaque ; le fondu finit toujours avant.

**Suivi du batteur.** Un coup n'est pas envoyé sur la ligne la plus proche : le script suit l'avance ou le retard du batteur au fil du morceau, et en déduit la ligne visée. À 220 BPM une double croche fait 68 ms, une avance de 40 ms suffit sinon à caler la moitié des coups au mauvais endroit. L'avance ou le retard moyen du passage s'affiche dans la fenêtre. Sur un passage très court, le script s'appuie aussi sur les coups voisins et sur ceux déjà calés dans la minute autour.

**Raccords.** Quand un coup est retardé, le trou est comblé avec la fin de résonance qui précède ce coup, jamais en prolongeant la tranche d'avant : l'attaque d'origine s'entendrait une deuxième fois.

**À vérifier à l'oreille.** Des marqueurs « DQ? » signalent les coups douteux, ceux qui sont trop serrés pour bouger autant qu'il faudrait, et ceux où deux fûts frappés ensemble sont écartés de plus de 15 ms (la découpe déplace tout le kit : elle ne peut pas les resserrer). Les tranches d'un même coup sont groupées et leur point d'accroche est sur l'attaque : déplacée à la main, une tranche s'aimante sur le coup. Une retouche est conservée tant que son passage n'est pas recalé.

**Pistes MIDI de DeBleed** : leurs notes suivent le calage, pour que les déclencheurs restent sur les coups. Les pistes « <piste> - Spike » sont prises aussi.

**Limites** : pas d'items avec stretch markers, enveloppe de prise ou verrou (le script le signale) ; en double grosse caisse très rapide, un coup noyé dans la résonance du précédent peut échapper à la détection. Traite un morceau à la fois plutôt qu'un album entier : chaque coup crée une tranche par piste. Au-delà de 20 000 items, le script demande confirmation. Une fois le résultat validé, un glue par piste remplace les tranches par un seul fichier (la restauration n'est alors plus possible).

Réglages avancés en tête du script. Pas d'extension requise.

### Drums / grindvince_midi_drum_humanizer (batterie MIDI reconstruite depuis ta bibliothèque de grooves)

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

### Guitars / grindvince_guitar_lead_rhythm_splitter (effet JSFX)

Sépare un stem de guitares stéréo en deux : ce qui est **au centre** (en général le solo) et ce qui est **sur les côtés** (en général les rythmiques doublées gauche/droite). C'est un M/S fait bande de fréquence par bande de fréquence : le masque compare, dans chaque bande, l'énergie centrale et l'énergie latérale lissées dans le temps. **Lead + Rythmique = signal d'origine.**

Après installation, l'effet apparaît dans la liste des effets sous **JS: grindvince_guitar_lead_rhythm_splitter**. Pas de moteur à installer, pas d'IA.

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

### Mixing / grindvince_mix_blind_ab_tester (effet JSFX)

Test à l'aveugle entre plusieurs versions d'une même piste, jusqu'à 8 : par exemple trois émulations de 1176 sur trois copies de la même piste. Tu notes ce que tu entends sans savoir de quelle version il s'agit, puis tu obtiens un classement.

Après installation, l'effet apparaît dans la liste des effets sous **JS: grindvince_mix_blind_ab_tester**. Pas de moteur à installer, pas d'IA. REAPER 6.74 ou plus récent.

**Mise en place**
- duplique la piste, un traitement différent sur chaque copie, et mets l'effet **en dernier** dans la chaîne FX de chaque copie ;
- toutes les instances communiquent entre elles : **ouvre n'importe laquelle**, elle sert de télécommande. Pas de piste auxiliaire, pas de routage, les copies vont au master normalement ;
- pendant le test, chaque instance se coupe elle-même sauf celle tirée au sort : aucun mute ni solo ne s'allume dans REAPER.

**Utilisation**
1. **Préparation** : lance la lecture. Chaque source s'affiche avec son numéro de piste et son niveau (LUFS intégré, porte à -70), avant et après le réglage **Gain** de l'instance. **Égaliser les niveaux** aligne toutes les sources sur la plus faible (jamais de gain positif) et l'écart restant s'affiche. **Mesure à zéro** relance la mesure. Clic sur une ligne : écouter cette source seule (re-clic : toutes).
2. **Test** : trois boutons **Bien / Moyen / Nul**. Après chaque note, une source est tirée au hasard (parfois la même) et remplace la précédente en **fondu enchaîné de 40 ms**. La bascule est calée sur la position de lecture : toutes les pistes changent au même instant, sans trou ni superposition. Double-clic ignoré, dernière note annulable.
3. **Résultats** : classement par note moyenne sur 10, avec le détail Bien / Moyen / Nul et le nombre d'écoutes de chaque source. Clic sur une ligne pour réécouter la source.

**À savoir**
- pendant le test : aucun solo ni mute REAPER sur les pistes testées, faders et pan identiques (ils agissent après l'effet) ;
- pendant le test, ne regarde pas les vu-mètres des pistes (mixer, panneau des pistes) : la piste coupée y apparaît silencieuse. Ceux de la fenêtre de l'effet sont masqués ;
- hors test, l'effet laisse tout passer : si les copies ne sont pas muettes, tu entends leur somme ;
- pistes stéréo (canaux 1/2) ;
- si le numéro de piste affiché est décalé d'un cran, mets `TRACK_OFFSET = 0` en tête du code (bouton **Edit** de l'effet).

### Takes / grindvince_take_active_color (prise active bien visible)

Dans les items qui contiennent plusieurs prises, la **prise active** prend la couleur de la piste et toutes les autres passent en **gris**, prises vides comprises : on voit d'un coup d'œil ce qui sera joué. (Une prise vide n'a pas de couleur propre et affiche celle de l'item : l'item passe donc en gris tant qu'il contient une prise vide.) Tout se met à jour en direct : changement de prise active, nouvelle passe d'enregistrement, split, couleur de piste modifiée, changement d'onglet de projet. Si la piste n'a pas de couleur, la prise active garde la sienne.

Le paquet installe trois actions :

- **grindvince_take_active_color** : le script lui-même, qui tourne en arrière-plan. L'action marche comme un interrupteur pour la session en cours : relancée, elle l'arrête. Sur un bouton de barre d'outils, le bouton s'allume quand le script tourne.
- **grindvince_take_active_color_install** : lance le script tout de suite et à chaque démarrage de REAPER. L'action ajoute quelques lignes, entre deux repères, à la fin de `Scripts/__startup.lua` (dossier de ressources de REAPER) ; le reste du fichier n'est pas touché.
- **grindvince_take_active_color_uninstall** : arrête le script, retire le démarrage automatique et rend à chaque prise sa couleur d'origine dans tous les projets ouverts (annulable avec Ctrl+Z). Pour un autre projet : l'ouvrir et relancer l'action. Les fichiers se suppriment ensuite avec ReaPack (**Browse packages** → clic droit → **Uninstall**).

La couleur d'origine de chaque prise (et de chaque item grisé) est gardée dans le projet : rien n'est perdu, elle revient quand la prise redevient active, quand l'item n'a plus de prise vide ou n'a plus qu'une prise. La première fois qu'un projet est ouvert avec le script actif, REAPER le considère comme modifié (les couleurs ont changé) et propose de l'enregistrer.

Réglages en tête du script : `GREY_RGB` (gris des prises inactives) et `ACTIVE_MODE` (`"track"` : couleur de la piste ; `"original"` : la prise active garde sa propre couleur).

Pas d'extension requise.

### Tracks / grindvince_track_color_gradients (couleurs de pistes en dégradé par famille)

Une petite fenêtre avec un bouton par famille d'instruments (batterie, basse, guitares, chants, effets, synthés), à la couleur centrale de son dégradé ; une bande en bas de chaque bouton montre le dégradé complet.

- **Clic** : les pistes sélectionnées prennent le dégradé de la famille, du début à la fin, dans l'ordre du projet (même calcul que l'action SWS *Set selected tracks to color gradient*, sans devoir changer les couleurs de dégradé de SWS à chaque famille). Annulable avec Ctrl+Z.
- **Clic droit sur un bouton** : choisir la couleur de début, puis celle de fin. Les couleurs sont mémorisées d'une session à l'autre.
- **Clic droit sur la barre du bas** : ancrer la fenêtre dans un docker de REAPER ou la détacher (position mémorisée).
- **Échap** : fermer. Sur un bouton de barre d'outils, le bouton s'allume tant que la fenêtre est ouverte.

Couleurs par défaut (teintes pures, une seule composante RVB varie dans chaque dégradé, donc pas de teinte terne au milieu) :

| Famille | Début | Fin |
|---|---|---|
| Batterie | `#FF0080` | `#FF00FF` |
| Basse | `#00FF99` | `#00FFE5` |
| Guitares | `#00E5FF` | `#0099FF` |
| Chants | `#6600FF` | `#BF00FF` |
| Effets | `#80E5FF` | `#80CAFF` |
| Synthés | `#EEFF00` | `#BFFF00` |

Pas d'extension requise.
