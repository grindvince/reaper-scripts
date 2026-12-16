-- @description grindvince_DeBleed : micros de batterie et overheads (séparation IA)
-- @version 4.17
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v4.17 : DrumSep 5 stems (jarredou) devient le modèle par défaut : la fenêtre s'ouvre toujours sur lui ;
--           boutons nommés d'après les modèles (DrumSep 5 stems / DrumSep 6 stems) ; la mention dans les noms
--           de prises et fichiers passe au 6 stems (« 6 pistes »). Le 5 stems est téléchargé dès
--           l'installation du moteur (sinon au premier usage)
--   v4.16 : choix du modèle dans les deux fenêtres (pour tout le lot, mémorisé) : « 6 pistes » (actuel, par
--           défaut) ou « 5 pistes » (MDX23C DrumSep de jarredou : kick, caisse claire et toms plus propres,
--           ride et crash ensemble). Le 5 pistes est téléchargé au premier usage (438 Mo) et accepté seulement
--           si son empreinte SHA-256 est la bonne ; prises et fichiers marqués « 5 pistes » pour comparer.
--           Micro réglé en Ride ou Crash avec le 5 pistes : piste cymbales du modèle
--   v4.15 : Spike et MIDI : le filtre contre le timbre qui frise par sympathie ne s'applique plus qu'à la
--           caisse claire dessous ; sur la caisse claire dessus, il écartait un vrai coup faible (l'IA laisse
--           parfois un peu de l'attaque de la caisse dans la piste de la grosse caisse ou des toms)
--   v4.14 : Spike devient une option, comme MIDI : le rendu (nouvelle prise) se choisit entre DeBleed, Hybride
--           et Porte, recliquer sur le rendu actif le désactive ; Spike et MIDI s'ajoutent à n'importe quel
--           rendu ou s'utilisent seuls. Une piste sans rendu ni option est ignorée. Les pistes réglées en
--           Spike par une version précédente sont reprises en « aucun rendu + Spike »
--   v4.13 : Spike et MIDI, réglés sur une vraie batterie (kick, caisse claire dessus et dessous, 2 toms) :
--           - caisse claire dessous : quand les aigus ne marquent pas les coups (le timbre frise en continu),
--             l'attaque est jugée sur l'énergie de toute la caisse ; les coups faibles qui tombent avec un coup
--             de grosse caisse ou de tom du même micro (timbre qui frise par sympathie) sont ignorés
--             (piste d'essai : 76 coups manqués et 18 en trop -> 1 et 1) ;
--           - toms : les coups du tom voisin, qui arrivent par la repisse, sont ignorés (18 dB sous les coups) ;
--           - le journal indique l'indice d'attaque et le seuil retenus pour chaque piste
--   v4.12 : Spike et MIDI, réglé sur une vraie caisse claire : le seuil de confirmation par les aigus s'adapte
--           à chaque piste (il se place entre les remontées de la queue et les vrais coups) ; juste après
--           un coup, là où tombaient les doubles (2e grande oscillation du fût), il faut un saut plus net.
--           Sur la piste d'essai : 16 fausses détections retirées, aucun vrai coup perdu (flams compris)
--   v4.11 : caisse claire : confirmation par les aigus remise à 4 dB (à 3 dB, les remontées de la queue
--           repassaient) ; l'écart minimal de 20 ms entre deux coups est conservé
--   v4.10 : caisse claire : 20 ms minimum entre deux coups (au lieu de 12) contre les doubles détections
--           juste après l'attaque (les triples croches passent jusqu'à 375 BPM) ; confirmation par les aigus
--           ramenée de 4 à 3 dB : les doubles croches rapides (300 BPM) ne perdent plus de coups
--   v4.9 : piste MIDI : notes courtes (quadruple croche) comme des impacts, items affichés directement en
--          losanges (mode batterie) dans l'éditeur MIDI, nom de la note sur la piste (« Grosse caisse »...)
--   v4.8 : Spike et MIDI : plus de faux coups dans les queues. Un coup doit apporter d'un coup de l'énergie
--          dans les aigus (attaque de la baguette ou de la batte) ; les remontées de la résonance (modes des
--          fûts qui battent, piste IA qui pompe) n'en apportent pas et sont ignorées. Porte inchangée
--   v4.7 : option MIDI par piste (combinable avec tous les rendus) : piste « <piste> - MIDI » avec une note
--          par coup, détectée sur l'élément isolé (même détecteur que le Spike), vélocité = force du coup,
--          canal 10. Note General MIDI proposée selon l'élément (kick 36, caisse claire 38, toms 48/45/43/41
--          d'après le nom de la piste, charley 42, ride 51, crash 49), modifiable dans un menu, mémorisée
--   v4.6 : porte plus serrée (Porte et Hybride) : elle ne garde que le signal utile. Elle se ferme aussi dès
--          que la queue est couverte par la repisse présente sur le micro à ce moment-là (réglage mask_db),
--          et plus seulement quand elle passe sous le résidu de l'IA ; hold et release raccourcis
--   v4.5 : porte corrigée (rendus Porte et Hybride) : elle restait ouverte presque tout le temps. La piste IA
--          sert de clé de sidechain avec un seuil automatique placé juste au-dessus de la repisse que l'IA a
--          laissée (mesurée sur chaque piste) : queues et résonances gardées tant qu'elles dépassent la
--          repisse, puis vraie fermeture entre les coups. En hybride, les aigus d'origine suivent les aigus
--          de l'élément isolé (clic du kick, timbre de la caisse claire) et non sa queue grave. Le résumé
--          affiche le seuil retenu pour chaque piste
--   v4.4 : rendu Spike plus fiable sur les roulements et les doubles : passe-haut (sans décalage) appliqué
--          avant la détection (200 Hz pour kick, caisse claire et toms ; 1 kHz pour les cymbales), enveloppe
--          de détection plus courte pour les fûts, départ du coup recalé plus finement ; un coup placé pile
--          au début de l'item est maintenant détecté
--   v4.3 : 4e rendu « Spike » : piste « <piste> - Spike » créée sous la piste, une impulsion par coup détecté
--          sur l'élément isolé (départ précis à l'échantillon, dynamique conservée, coup le plus fort à -1 dBFS),
--          sans envoi vers le master et envoyée sur les entrées 3/4 de la piste : pour piloter une porte en
--          sidechain (Drum Gate 2...) ou un déclencheur (Trigger 2...)
--   v4.2 : trois rendus par piste dans l'action micros : DeBleed (IA seule), Hybride (graves IA + aigus
--          d'origine ouverts sur les coups) et Porte (son d'origine ouvert/fermé par l'IA, queues et
--          résonances conservées) ; nouvelle fenêtre de réglages à boutons (qualité, élément, rendu),
--          choix mémorisés dans chaque piste ; qualité à boutons aussi pour l'action overheads
--   v4.1 : scripts renommés avec le préfixe grindvince_ (actions « grindvince_DeBleed ... ») ;
--          réattribuer raccourcis/boutons et désinstaller l'ancien paquet DeBleed (obsolète) dans ReaPack
--   v4.0 : nouvelle action « DeBleed overheads » : sépare un overhead ou un room en pistes Kick, Snare, Toms,
--          Cymbales et Reste (dossier sous la piste ; éléments + Reste = original exact) ; cœur commun aux deux actions
--   v3.1 : nouvelles prises dans la résolution du projet ; volume, polarité, panoramique et effets de la prise d'origine reportés
--   v3.0 : traitement par lot (modèle chargé une seule fois), fréquence d'origine, contrôle d'alignement, versions figées
-- @provides
--   [main] grindvince_DeBleed overheads.lua
--   DeBleed/DeBleed_core.lua
-- @about
--   Deux actions basées sur le modèle IA DrumSep (MDX23C, aufr33 & jarredou) :
--
--   « DeBleed micro batterie (mono) » : pour chaque item sélectionné sur une piste de micro
--   (kick, snare, toms, HH...), garde UNIQUEMENT l'élément capté par ce micro et l'ajoute comme
--   NOUVELLE PRISE du même item (touche T pour revenir à l'original). Rendu au choix pour chaque
--   piste : DeBleed (l'élément isolé par l'IA), Hybride (graves de l'IA + aigus d'origine ouverts
--   seulement sur les coups), Porte (le son d'origine, ouvert et fermé par l'IA, queues conservées)
--   ou Spike (piste de déclenchement envoyée en sidechain sur les entrées 3/4).
--   Option MIDI : en plus, une piste MIDI avec une note par coup (vélocité = force du coup).
--
--   « DeBleed overheads » : pour chaque item sélectionné (overheads, room...), crée sous la piste
--   des pistes enfants Kick, Snare, Toms, Cymbales et Reste. La piste devient un dossier (ses effets
--   s'appliquent à la somme) et l'item d'origine est rendu muet. Éléments + Reste = original exact.
--
--   Dans les deux cas : mono -> mono, stéréo -> stéréo, fréquence d'origine, résolution du projet,
--   alignement vérifié, réglages de prise reportés, tous les items traités en un seul passage.
--
--   Moteur installé au premier lancement dans <ressources REAPER>/Data/DeBleed (Python privé,
--   aucune installation de Python nécessaire). Lancer une action SANS item sélectionné ouvre les
--   réglages du moteur (CPU <-> GPU, réparer).

local sep = package.config:sub(1, 1)
local dir = (({ reaper.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local core = dir .. sep .. "DeBleed" .. sep .. "DeBleed_core.lua"
local ok, M = pcall(dofile, core)
if not ok or type(M) ~= "table" then
  reaper.ShowMessageBox("Impossible de charger le cœur de DeBleed :\n" .. core .. "\n\n" .. tostring(M) ..
    "\n\nRéinstalle le paquet avec ReaPack.", "DeBleed", 0)
  return
end
M.run("mic")
