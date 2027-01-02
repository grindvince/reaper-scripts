-- @description grindvince_auto_beat_detective : cale une batterie multipiste sur la grille par découpe, sans time-stretch
-- @version 1.6
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.6 : batterie jouée sans click : « Détecter le tempo » trouve le tempo moyen et pose une grille régulière, à tempo
--          unique ; « Caler » y ramène chaque coup sur son vrai temps, même si le batteur s'en écarte de plusieurs
--          secondes ; le premier et le dernier coup gardent leur place ; bouton « Tempo » pour choisir un autre tempo
--          (187 au lieu de 187,34) ; la grille qui suit le batteur (1.5) reste disponible : éteindre « Grille régulière » ;
--          corrige « aucun item audio » quand on passait d'une sélection temporelle à tout le morceau
--   v1.5 : batterie jouée sans click : « Détecter le tempo » écoute le passage et pose une grille qui suit le batteur
--          (repères de tempo de REAPER), puis « Caler » travaille dessus ; l'audio, le MIDI, les marqueurs et la grille
--          des autres morceaux ne bougent pas ; corrections d'un clic : ÷ 2, × 2, ternaire, 1er temps au curseur,
--          nombre de temps par mesure, un repère par temps, par mesure, toutes les 2 ou 4 mesures
--   v1.4 : travail passage par passage : le script traite les items sélectionnés (ou la sélection temporelle, ou les
--          deux), sans toucher aux voisins ; plusieurs passages à la fois ;
--          chaque passage garde ses réglages (grille, force, seuils...) : ils reviennent quand on le resélectionne ;
--          sélectionner un item sur une seule piste suffit, toute la batterie suit ;
--          bouton « Tout sélectionner » ; « Prendre la sélection » devient « Prendre les pistes » ;
--          suivi du batteur plus fiable sur un passage court : il écoute 8 s autour et s'appuie sur ce qui est déjà calé ;
--          un enregistrement coupé en plusieurs items est analysé d'un trait, une coupe n'est plus prise pour un coup ;
--          raccords corrigés entre deux items coupés près d'une attaque
--   v1.3 : renommé (avant : grindvince_Drum Quantizer) ; réglages conservés, sections déjà calées toujours restaurables
--   v1.2 : corrige les items vides après « Caler » : les tranches étaient créées en découpant au-delà de la fin du
--          fichier audio, et REAPER en faisait des prises vides ; chaque tranche est maintenant découpée à sa
--          vraie place ; en cas de problème, le script annule tout lui-même ; confirmation demandée avant de
--          créer plus de 20 000 items
--   v1.1 : corrige « 0 coup détecté » : REAPER ne renvoie aucun son quand la lecture part d'une tâche de fond,
--          elle passe maintenant par la boucle principale ; message clair si une piste ne donne aucun son ;
--          suivi du batteur : chaque coup est attribué à la grille en suivant l'avance ou le retard du moment,
--          au lieu de la ligne la plus proche (l'avance ou le retard moyen s'affiche) ;
--          caler une section ne touche plus à la fin de la section voisine ;
--          un coup trop serré bouge autant que le raccord le permet et reçoit un marqueur
--   v1.0 : première version : détection des coups sur les micros de proximité ou sur les pistes MIDI de DeBleed,
--          découpe de toutes les pistes aux mêmes endroits, calage réglable (force, tolérance, humanisation,
--          placement), raccords sans double attaque, coups douteux laissés en place et marqués,
--          restauration de la prise d'origine par section
-- @about
--   Cale une batterie multipiste sur la grille du projet en déplaçant des tranches (principe de Beat Detective).
--   Rien n'est étiré : la vitesse de lecture ne change jamais, et toutes les pistes bougent du même nombre
--   d'échantillons, donc la phase entre les micros est conservée.
--
--   1. Sélectionne les items (ou les pistes) de TOUTE la batterie, overheads et room compris, et lance l'action.
--   2. Choisis les pistes qui servent à détecter les coups (kick, caisse claire, toms), les autres suivent.
--   3. Dans REAPER, choisis le passage : sélectionne ses items, ou fais une sélection temporelle, ou les deux.
--      Un item sur une seule piste suffit. La fenêtre peut rester ouverte, elle suit la sélection.
--   4. Choisis la grille, puis « Caler ». Passe au passage suivant, avec d'autres réglages si besoin.
--   Changer un réglage et recliquer sur « Caler » refait ce passage à partir de la prise d'origine. Les voisins ne
--   bougent pas. Un passage déjà calé retrouve ses réglages quand on le resélectionne.
--
--   Morceau joué sans click : choisis le morceau entier (un seul à la fois), « Détecter le tempo », puis « Caler » : la
--   batterie est ramenée au tempo moyen, sur une grille régulière. Vérifie au métronome et corrige d'un clic si besoin
--   (÷ 2, × 2, 1er temps au curseur...). Les autres instruments enregistrés en même temps ne suivent pas.
--   « Grille régulière » éteint : c'est la grille de REAPER qui suit le batteur, et la batterie bouge à peine.
--
--   - Force : 100 % = pile sur la grille ; moins = une partie du placement du batteur est conservée.
--   - Tolérance : les coups déjà à moins de X ms de la grille ne sont pas touchés.
--   - Écart max : le script suit l'avance ou le retard du batteur. Un coup qui s'en écarte de plus de X % d'une
--     case est jugé douteux : il suit le coup précédent et reçoit un marqueur « DQ? ».
--   - Humaniser / Placement : petits écarts au hasard autour de la grille / jeu devant ou au fond du temps.
--   - Raccords : le fondu enchaîné finit avant l'attaque. Un trou est comblé avec la fin de résonance qui
--     précède le coup déplacé, jamais en prolongeant la tranche d'avant (l'attaque d'origine s'entendrait).
--   - Restaurer : remet la prise d'origine sur le passage (« Tout sélectionner » d'abord pour toute la batterie).
--
--   Pas d'extension requise.

local R = reaper
local floor, abs, min, max, huge = math.floor, math.abs, math.min, math.max, math.huge

----------------------------------------------------------------------
-- CONFIGURATION (modifiable)
----------------------------------------------------------------------
local TITRE   = "grindvince_auto_beat_detective"
local SECTION = "grindvince_DrumQuantizer"   -- ancien nom gardé exprès : réglages déjà enregistrés

local GRILLES = {               -- nom, valeur en noires
  { "1/4", 1 }, { "1/8", 1 / 2 }, { "1/8 T", 1 / 3 }, { "1/16", 1 / 4 }, { "1/16 T", 1 / 6 }, { "1/32", 1 / 8 },
}
local SEUIL_DEFAUT = { kick = -18, snare = -24, toms = -18 }   -- dB sous les coups forts de la piste
local MONTEE_DB    = 6          -- saut d'énergie minimal pour un coup (audio)
local PASSE_HAUT   = 200        -- Hz, avant détection : retire le corps grave qui s'étale d'un coup à l'autre
local PASSE_HAUT_ATTAQUE = 2000 -- Hz, seconde bande : l'attaque de la baguette ou de la batte seule
local ECART_MIN    = 0.025      -- s, écart minimal entre deux coups d'une même piste (audio)
local GROUPE_MAX   = 0.030      -- s, coups de fûts différents aussi proches = un seul coup (kick + caisse claire)
local ECART_FUTS   = 0.015      -- s, fûts d'un même coup plus écartés que ça : signalés (la découpe ne peut pas les resserrer)
local COURBE_FONDU = 1          -- 0 = linéaire, 1 = puissance constante
local MARGE        = 8        -- s, analyse avant et après le passage (donne le contexte au suivi du batteur)
local HABITUDE     = 60       -- s, autour du passage : les coups déjà calés disent si le batteur joue en avance ou en retard
local VOISIN       = 0.6        -- s, au plus loin après le passage, le coup où le calage s'arrête
-- Suivi du batteur : chaque coup est attribué à une ligne de grille en suivant son avance ou son retard du moment,
-- pas à la ligne la plus proche (à 220 BPM une double croche fait 68 ms, une avance de 40 ms suffit à se tromper).
local SUIVI = {
  portee = 0.110,                -- s, avance ou retard maximal recherché
  gigue  = 0.012,                -- s, imprécision normale d'un coup à l'autre
  derive = 0.018,                -- s par racine de seconde, vitesse à laquelle l'avance ou le retard évolue
  moyen  = 0.040,                -- s, dispersion autour de l'avance moyenne du passage
  meme   = 6,                    -- coût de deux coups sur la même ligne
  rang   = { 0, 0.8, 1.0, 2.2, 3.6 },   -- coût d'une ligne : noire, croche, triolet, double, plus fin
  sur    = 1.0,                  -- en dessous, deux lignes sont presque aussi plausibles : coup douteux
}
local APRES_COUP   = 0.025      -- s, toujours gardées après un coup : son attaque arrive ~10 ms plus tard dans la room
local MEME_COUPE   = 0.015      -- s, une coupe existante aussi proche d'une nouvelle est la même (marge changée)
local JUSTE_AVANT  = 0.012      -- s, attaque aussi proche du début d'un item : le coup est celui de cet item
local DECALAGE_MAX = 0.3        -- s, au-delà un item a été déplacé à la main : il est traité comme un nouvel item
local PREFIXE_MARQ = "DQ?"      -- marqueurs des coups douteux
-- Tempo d'une batterie jouée sans click. Case : la plus petite pulsation régulière entendue, le plus souvent la croche.
local PULSE = {
  bas = 2, haut = 20, pas = 0.025,   -- Hz, pulsations cherchées
  fenetre = 6,                   -- s, durée écoutée autour de chaque seconde
  cout    = 20,                  -- résistance au changement de tempo
  gigue   = 0.030,               -- s, imprécision admise d'un coup par rapport à la pulsation
  derive  = 0.010,               -- s par racine de seconde, glissement admis de la pulsation
  demi    = 0.3,                 -- poids des coups entre deux cases
  fond    = 0.12,                -- poids des coups n'importe où ailleurs
  dyn     = 24,                  -- dB, un coup aussi faible ne compte presque plus
}
local SUIVIS = {                -- nom, temps ou mesures entre deux repères de tempo
  { "1 temps", temps = 1 }, { "1 mesure", mesures = 1 }, { "2 mesures", mesures = 2 }, { "4 mesures", mesures = 4 },
}

----------------------------------------------------------------------
-- RÉGLAGES (mémorisés)
----------------------------------------------------------------------
local DEFAUTS = {
  grille = 4, force = 100, tol = 3, ecart_max = 50, hum = 0, place = 0, fondu = 5, marge = 5,
  marq = 1, group = 1, midi = 1, graine = 1, mesure = 4, fixe = 1, suivi = 2, bpm_vu = 0,
}
local S = {}
for k, v in pairs(DEFAUTS) do S[k] = tonumber(R.GetExtState(SECTION, k)) or v end
if not GRILLES[S.grille] then S.grille = DEFAUTS.grille end
if not SUIVIS[S.suivi] then S.suivi = DEFAUTS.suivi end
local function sauver_reglages()
  for k in pairs(DEFAUTS) do R.SetExtState(SECTION, k, tostring(S[k]), true) end
end

----------------------------------------------------------------------
-- PISTES
----------------------------------------------------------------------
local ITEM_KEY  = "P_EXT:gvDQ"        -- état de chaque tranche, enregistré avec l'item
local TRACK_KEY = "P_EXT:gvDQ_det"    -- réglage de détection, enregistré avec la piste

local function nom_piste(tr)
  local _, n = R.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
  if n ~= "" then return n end
  return "Piste " .. floor(R.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
end

local MOTS = {
  kick = "kick", kik = "kick", kck = "kick", bd = "kick", gc = "kick", bombo = "kick",
  snare = "snare", snr = "snare", sn = "snare", sd = "snare", cc = "snare",
  tom = "toms", toms = "toms", floor = "toms", ft = "toms", rack = "toms", tt = "toms",
  oh = "autre", ohl = "autre", ohr = "autre", room = "autre", amb = "autre", hh = "autre", hat = "autre",
  ride = "autre", crash = "autre", overhead = "autre", overheads = "autre", reste = "autre",
}
local function role_piste(nom)
  local low = nom:lower()
  local colle = low:gsub("[^%a]", "")
  if colle:find("overhead", 1, true) or colle:find("hihat", 1, true) or colle:find("charley", 1, true)
     or colle:find("cymb", 1, true) then return "autre" end
  if colle:find("grossecaisse", 1, true) or colle:find("bassdrum", 1, true) then return "kick" end
  if colle:find("caisseclaire", 1, true) then return "snare" end
  for w in low:gmatch("%a+") do if MOTS[w] then return MOTS[w] end end
  for w in low:gmatch("%a+") do
    if w:sub(1, 4) == "kick" then return "kick" end
    if w:sub(1, 5) == "snare" then return "snare" end
    if w:sub(1, 3) == "tom" then return "toms" end
  end
  if low:match("%f[%w]t%d%f[%D]") then return "toms" end          -- « T1 », « T2 »
  return "autre"
end

-- micro préféré quand un fût en a plusieurs : dedans pour le kick, dessus pour la caisse claire
local function micro_secondaire(role, nom)
  local low = " " .. nom:lower():gsub("[^%a]", " ") .. " "
  if role == "kick" then
    return low:find(" out ", 1, true) or low:find("dehors", 1, true) or low:find(" ext", 1, true) or low:find(" sub ", 1, true)
  end
  return low:find(" bot", 1, true) or low:find(" btm", 1, true) or low:find("dessous", 1, true) or low:find(" under", 1, true)
end

local lignes = {}             -- pistes prises dans la fenêtre

local function valide(ptr, typ) return ptr and R.ValidatePtr2(0, ptr, typ) end

local function premiere_prise(item)
  for t = 0, R.CountTakes(item) - 1 do
    local tk = R.GetTake(item, t)
    if tk then return tk end
  end
end

local function prise_vide(tk)
  local src = tk and R.GetMediaItemTake_Source(tk)
  return not src or R.GetMediaSourceType(src, "") == "EMPTY"
end

local function contenu_piste(tr)       -- "audio", "midi" ou nil (piste vide)
  local m
  for i = 0, R.CountTrackMediaItems(tr) - 1 do
    local tk = R.GetActiveTake(R.GetTrackMediaItem(tr, i))
    if tk then
      if not R.TakeIsMIDI(tk) then return "audio" end
      m = "midi"
    end
  end
  return m
end

local function memoriser_ligne(l)
  R.GetSetMediaTrackInfo_String(l.piste, TRACK_KEY, l.det .. ":" .. l.seuil, true)
end

-- Pistes de la batterie, retenues dans le projet au premier calage : relancé sur un seul passage (ou sur une seule
-- piste), le script retrouve tout le kit. Sans ça, les pistes oubliées ne seraient pas découpées avec les autres.
local function lire_kit()
  local ok, v = R.GetProjExtState(0, SECTION, "kit")
  local kit, n = {}, 0
  if ok and ok ~= 0 then for g in v:gmatch("[^;]+") do kit[g] = true; n = n + 1 end end
  return n > 0 and kit or nil
end

local function memoriser_kit()
  local t = {}
  for _, l in ipairs(lignes) do t[#t + 1] = R.GetTrackGUID(l.piste) end
  t = table.concat(t, ";")
  local _, v = R.GetProjExtState(0, SECTION, "kit")
  if v ~= t then R.SetProjExtState(0, SECTION, "kit", t) end
end

local function prendre_selection(exacte)
  local vues, prises = {}, {}
  local function ajoute(tr)
    if tr and not vues[tr] then vues[tr] = true; prises[#prises + 1] = tr end
  end
  local function item_choisi(tr)
    for i = 0, R.CountTrackMediaItems(tr) - 1 do
      if R.IsMediaItemSelected(R.GetTrackMediaItem(tr, i)) then return true end
    end
  end
  for i = 0, R.CountTracks(0) - 1 do
    local tr = R.GetTrack(0, i)
    if item_choisi(tr) then ajoute(tr) end
  end
  if #prises == 0 then
    for i = 0, R.CountTracks(0) - 1 do                  -- pistes sélectionnées et contenu des dossiers
      local tr = R.GetTrack(0, i)
      local p = tr
      while p do
        if R.IsTrackSelected(p) then ajoute(tr) break end
        p = R.GetParentTrack(p)
      end
    end
  end
  local kit = not exacte and lire_kit()
  if kit then
    local dedans = true
    for _, tr in ipairs(prises) do dedans = dedans and kit[R.GetTrackGUID(tr)] end
    if dedans then
      for i = 0, R.CountTracks(0) - 1 do
        local tr = R.GetTrack(0, i)
        if kit[R.GetTrackGUID(tr)] then ajoute(tr) end
      end
    end
  end
  if #prises == 0 then return false end

  -- pistes « <nom> - MIDI » et « <nom> - Spike » créées par DeBleed
  local par_nom = {}
  for i = 0, R.CountTracks(0) - 1 do
    local tr = R.GetTrack(0, i)
    par_nom[nom_piste(tr)] = par_nom[nom_piste(tr)] or tr
  end
  local midi_de = {}
  for i = 1, #prises do
    local nom = nom_piste(prises[i])
    local m = par_nom[nom .. " - MIDI"]
    if m and contenu_piste(m) == "midi" then midi_de[prises[i]] = m; vues[m] = "attachée" end
    ajoute(par_nom[nom .. " - Spike"])
  end
  table.sort(prises, function(x, y)
    return R.GetMediaTrackInfo_Value(x, "IP_TRACKNUMBER") < R.GetMediaTrackInfo_Value(y, "IP_TRACKNUMBER")
  end)

  lignes = {}
  local principal = {}
  for _, tr in ipairs(prises) do
    local genre = contenu_piste(tr)
    if genre and not (genre == "midi" and vues[tr] == "attachée") then
      local nom = nom_piste(tr)
      local l = { piste = tr, nom = nom, genre = genre, midi = genre == "midi" and tr or midi_de[tr],
                  role = nom:find(" - Spike$") and "autre" or role_piste(nom), zones = {} }
      l.seuil = SEUIL_DEFAUT[l.role] or -24
      l.det = "non"
      lignes[#lignes + 1] = l
      if l.role == "kick" or l.role == "snare" then
        local p = principal[l.role]
        if not p or (micro_secondaire(l.role, p.nom) and not micro_secondaire(l.role, nom)) then principal[l.role] = l end
      elseif l.role == "toms" or genre == "midi" then
        l.det = l.midi and "midi" or "audio"
      end
    end
  end
  for _, l in pairs(principal) do l.det = l.midi and "midi" or "audio" end
  for _, l in ipairs(lignes) do                           -- choix déjà faits pour ces pistes
    local ok, v = R.GetSetMediaTrackInfo_String(l.piste, TRACK_KEY, "", false)
    local d, s = (ok and v or ""):match("^(%a+):(%-?%d+)$")
    if d and (d ~= "midi" or l.midi) and (d ~= "audio" or l.genre == "audio") then l.det, l.seuil = d, tonumber(s) end
  end
  return #lignes > 0
end

local function piste_ref()             -- première piste audio : sert de référence pour les notes MIDI
  for _, l in ipairs(lignes) do if l.genre == "audio" then return l.piste end end
end

----------------------------------------------------------------------
-- TRANCHES : lecture de l'état des items
--   « Temps d'origine » = position qu'aurait l'audio sans calage. Chaque tranche garde l'ancre de son item
--   d'origine (position - début de lecture) : son décalage réel se recalcule toujours, même après une
--   retouche à la main, et la prise d'origine se restaure sans copie de sauvegarde.
----------------------------------------------------------------------
local function lire_etat(item)
  local ok, v = R.GetSetMediaItemInfo_String(item, ITEM_KEY, "", false)
  if not ok or v == "" then return nil end
  local c = {}
  for x in v:gmatch("[^|]+") do c[#c + 1] = x end
  if c[1] ~= "2" or #c < 16 then return nil end
  local n = {}
  for i = 3, 16 do n[i] = tonumber(c[i]) end
  return { id = c[2], ancre = n[3], rs = n[4], re = n[5], grp = n[6], fi = n[7], fia = n[8], fis = n[9],
           fo = n[10], foa = n[11], fos = n[12], o = n[13], coup = n[14], fondu = n[15], cible = n[16],   -- o = nil : tête
           reg = c[17] ~= "-" and c[17] or nil, lim = tonumber(c[18] or ""),    -- réglages utilisés, fin du passage calé
           dec = tonumber(c[19] or "") or 0 }                                   -- décalage posé par le script
end

local function ecrire_etat(p)
  local r = p.rac
  local function f(x) return ("%.12g"):format(x) end
  R.GetSetMediaItemInfo_String(p.item, ITEM_KEY, table.concat({ "2", r.id, ("%.12f"):format(r.ancre),
    ("%.12f"):format(r.rs), ("%.12f"):format(r.re), f(r.grp), f(r.fi), f(r.fia), f(r.fis), f(r.fo), f(r.foa), f(r.fos),
    p.tete and "H" or ("%.12f"):format(p.o), p.coup and ("%.12f"):format(p.coup) or "H", f(p.fondu or 0),
    p.cible and ("%.12f"):format(p.cible) or "H", p.cible and p.reg or "-", p.cible and p.lim and ("%.12f"):format(p.lim) or "-",
    ("%.9f"):format(p.d or 0) }, "|"), true)
end

local function freq_source(take)
  local src = R.GetMediaItemTake_Source(take)
  local sr = src and R.GetMediaSourceSampleRate(src) or 0
  if (not sr or sr <= 0) and src then
    local parent = R.GetMediaSourceParent(src)
    if parent then sr = R.GetMediaSourceSampleRate(parent) end
  end
  sr = floor((sr or 0) + 0.5)
  return sr >= 8000 and sr or 44100
end

local function freq_projet()
  for _, l in ipairs(lignes) do
    if l.genre == "audio" then
      for i = 0, R.CountTrackMediaItems(l.piste) - 1 do
        local tk = R.GetActiveTake(R.GetTrackMediaItem(l.piste, i))
        if tk and not R.TakeIsMIDI(tk) then return freq_source(tk) end
      end
    end
  end
  return 44100
end

-- Tranches audio d'une piste, dans l'ordre : { item, rac, tete, o (début d'origine), coup, d (décalage) }
local function lire_piste(tr)
  local par_id, racines = {}, {}
  for i = 0, R.CountTrackMediaItems(tr) - 1 do
    local item = R.GetTrackMediaItem(tr, i)
    local tk, act = premiere_prise(item), R.GetActiveTake(item)
    if tk and act and not R.TakeIsMIDI(act) then
      local pos = R.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = R.GetMediaItemInfo_Value(item, "D_LENGTH")
      local ancre = pos - R.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS") / R.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE")
      local e = lire_etat(item)
      if e and abs(ancre - e.ancre - e.dec) > DECALAGE_MAX then e = nil end
      local p = { item = item, pos = pos, len = len }
      if e then
        p.d = ancre - e.ancre
        if abs(p.d) < 1e-7 then p.d = 0 end
        p.o, p.coup, p.fondu, p.cible, p.reg, p.lim = e.o, e.coup, e.fondu, e.cible, e.reg, e.lim
        local r = par_id[e.id]
        if not r then
          r = e; r.pieces = {}; r.o, r.coup, r.fondu, r.cible, r.reg, r.lim = nil, nil, nil, nil, nil, nil
          par_id[e.id] = r; racines[#racines + 1] = r
        end
        p.rac = r
      else
        local _, id = R.GetSetMediaItemInfo_String(item, "GUID", "", false)
        id = id:gsub("[{}]", "")
        if par_id[id] then id = id .. "b" .. i end
        local function g(k) return R.GetMediaItemInfo_Value(item, k) end
        local r = { id = id, ancre = ancre, rs = pos, re = pos + len, grp = g("I_GROUPID"), pieces = {},
                    fi = g("D_FADEINLEN"), fia = g("D_FADEINLEN_AUTO"), fis = g("C_FADEINSHAPE"),
                    fo = g("D_FADEOUTLEN"), foa = g("D_FADEOUTLEN_AUTO"), fos = g("C_FADEOUTSHAPE") }
        par_id[id] = r; racines[#racines + 1] = r
        p.rac, p.d = r, 0
      end
      local r = p.rac
      r.voie = R.GetMediaItemInfo_Value(item, "I_FIXEDLANE") or 0
      r.pieces[#r.pieces + 1] = p
    end
  end

  -- chaque racine : tranches triées ; un trou laissé par une suppression à la main sépare en deux racines
  local toutes, k = {}, 1
  while racines[k] do
    local r = racines[k]
    table.sort(r.pieces, function(x, y) return (x.o or -huge) < (y.o or -huge) or
      ((x.o or -huge) == (y.o or -huge) and x.pos < y.pos) end)
    local garde, prec = {}, nil
    for i, p in ipairs(r.pieces) do
      local deb = p.pos - p.d
      if prec then
        local fin = prec.pos + prec.len - prec.d
        if not p.o or abs(p.o - (prec.o or r.rs)) < 1e-7 then p.o, p.coup, p.cible = deb, nil, nil end   -- recoupée à la main
        if p.o + min(0, p.d - prec.d) - fin > 0.05 then
          local r2 = {}
          for kk, v in pairs(r) do r2[kk] = v end
          r2.id, r2.pieces, r2.rs, r.re = r.id .. "t" .. floor(deb * 1000), {}, deb, fin
          for j = i, #r.pieces do r.pieces[j].rac = r2; r2.pieces[#r2.pieces + 1] = r.pieces[j] end
          r2.pieces[1].o = nil
          racines[#racines + 1] = r2
          break
        end
      else
        p.tete = true
        if p.o or abs(deb - r.rs) > 0.25 then r.rs = deb end      -- le début a été retaillé
        p.o, p.coup, p.cible = r.rs, nil, nil
      end
      garde[#garde + 1] = p
      prec = p
    end
    r.pieces = garde
    local fin = prec.pos + prec.len - prec.d
    if abs(fin - r.re) > 0.25 then r.re = fin end
    for _, p in ipairs(garde) do toutes[#toutes + 1] = p end
    k = k + 1
  end
  table.sort(toutes, function(x, y)
    if x.rac.voie ~= y.rac.voie then return x.rac.voie < y.rac.voie end
    if x.rac ~= y.rac and x.rac.rs ~= y.rac.rs then return x.rac.rs < y.rac.rs end
    if x.rac ~= y.rac then return x.rac.id < y.rac.id end
    return x.o < y.o
  end)
  for i, p in ipairs(toutes) do
    local q = toutes[i + 1]
    p.suiv = q
    if q and q.rac ~= p.rac then                          -- recouvrement des deux items d'origine (fondu enchaîné à la coupe)
      q.rac.chev = q.rac.voie == p.rac.voie and max(0, min(0.25, p.rac.re - q.rac.rs)) or 0
    end
  end
  return toutes
end

-- Renvoie une fonction t -> décalage. t est un temps d'origine, ou un temps déjà calé si « cale ».
local function carte(tranches, cale)
  local pts = {}
  for _, p in ipairs(tranches) do pts[#pts + 1] = { p.o + (cale and p.d or 0), p.d } end
  table.sort(pts, function(x, y) return x[1] < y[1] end)
  return function(t)
    local a, b = 1, #pts
    if b == 0 or t < pts[1][1] then return 0 end
    while a < b do
      local m = (a + b + 1) // 2
      if pts[m][1] <= t then a = m else b = m - 1 end
    end
    return pts[a][2]
  end
end

----------------------------------------------------------------------
-- TEMPO FIXE : un morceau joué sans click, ramené sur une grille régulière. L'écart entre le batteur et cette grille
-- atteint vite plusieurs temps : la ligne la plus proche ne veut plus rien dire. Le projet garde donc, pour chaque
-- morceau détecté, sur quel temps le batteur se trouve à chaque instant. Une battue ne sert que tant que la grille
-- posée avec elle est en place et que l'audio n'a pas été déplacé.
--   { id, t0 (première barre), bpm, fin, n = { { t (temps d'origine), q (noires depuis t0) } }, ancres }
----------------------------------------------------------------------
local TEMPS_LIBRE = 5                                   -- s, autour du premier et du dernier coup : même décalage qu'eux
local function ancres_de(a, b)                          -- position des enregistrements joués entre a et b
  local t, vu, ref = {}, {}, piste_ref()
  for _, p in ipairs(ref and lire_piste(ref) or {}) do
    if not vu[p.rac] and p.rac.re > a and p.rac.rs < b then vu[p.rac] = true; t[#t + 1] = p.rac.ancre end
  end
  return t
end

local function liste_battues()
  local _, v = R.GetProjExtState(0, SECTION, "battues")
  local t = {}
  for id in (v or ""):gmatch("[^,]+") do
    local _, x = R.GetProjExtState(0, SECTION, "battue_" .. id)
    local t0, bpm, fin, nd, anc = (x or ""):match("^([^|]+)|([^|]+)|([^|]+)|([^|]+)|(.*)$")
    if t0 then
      local b = { id = id, t0 = tonumber(t0), bpm = tonumber(bpm), fin = tonumber(fin), n = {}, ancres = {} }
      for a, q in nd:gmatch("([^,;]+),([^,;]+)") do b.n[#b.n + 1] = { tonumber(a), tonumber(q) } end
      for x in anc:gmatch("[^;]+") do b.ancres[#b.ancres + 1] = tonumber(x) end
      if #b.n >= 2 then t[#t + 1] = b end
    end
  end
  return t
end

local memo_battues
local function oublier_battues() memo_battues = nil end

-- Battues utilisables. Une battue dont la grille a disparu (annulation, tempo changé à la main) ou dont l'audio a bougé
-- est gardée à part, pour prévenir.
local function battues()
  local n = R.GetProjectStateChangeCount(0)
  if memo_battues and memo_battues.n == n then return memo_battues end
  local m = { n = n, perdues = {} }
  for _, b in ipairs(liste_battues()) do
    local fin = min(b.fin, b.t0 + b.n[#b.n][2] * 60 / b.bpm)           -- dernier coup : après lui, la suite peut commencer
    local q0, q1 = R.TimeMap2_timeToQN(0, b.t0), R.TimeMap2_timeToQN(0, fin)
    local _, deb = R.TimeMap_QNToMeasures(0, q0 + 1e-6)
    local qm = R.TimeMap2_timeToQN(0, (b.t0 + fin) / 2)
    local grille = abs(deb - q0) < 0.002 and abs(q1 - q0 - (fin - b.t0) * b.bpm / 60) < 0.002
                   and abs(qm - (q0 + q1) / 2) < 0.002
    local son = true
    for _, x in ipairs(ancres_de(b.n[1][1], b.n[#b.n][1])) do
      local connu = false
      for _, y in ipairs(b.ancres) do connu = connu or abs(x - y) < 0.002 end
      son = son and connu
    end
    if grille and son then m[#m + 1] = b
    else b.pourquoi = grille and "son" or "grille"; m.perdues[#m.perdues + 1] = b end
  end
  memo_battues = m
  return m
end

local function interpoler(n, x, de, vers)               -- pente 1 au-delà des bouts : géré par l'appelant
  local a, b = 1, #n - 1
  while a < b do
    local m = (a + b + 1) // 2
    if n[m][de] <= x then a = m else b = m - 1 end
  end
  local p, q = n[a], n[a + 1]
  return p[vers] + (q[vers] - p[vers]) * (x - p[de]) / (q[de] - p[de])
end

-- La battue où tombe t, sinon la plus proche à moins de TEMPS_LIBRE ; x : t ramené entre son premier et son dernier coup
local function battue_a(t, deb, fin)
  local res, x, mini
  for _, b in ipairs(battues()) do
    local y = max(deb(b), min(fin(b), t))
    local e = abs(t - y)
    if e <= TEMPS_LIBRE and (not mini or e < mini) then res, x, mini = b, y, e end
  end
  return res, x
end

-- Temps d'origine -> temps que le même instant aurait à tempo fixe (sans battue : inchangé)
local function a_tempo_fixe(t)
  local b, x = battue_a(t, function(b) return b.n[1][1] end, function(b) return b.n[#b.n][1] end)
  if not b then return t end
  return b.t0 + interpoler(b.n, x, 1, 2) * 60 / b.bpm + t - x, b
end

local function temps_origine(t)                         -- l'inverse
  local b, x = battue_a(t, function(b) return b.t0 + b.n[1][2] * 60 / b.bpm end, function(b) return b.t0 + b.n[#b.n][2] * 60 / b.bpm end)
  if not b then return t end
  return interpoler(b.n, (x - b.t0) * b.bpm / 60, 2, 1) + t - x, b
end

-- Enregistre la battue d'un morceau (ou l'efface si n est nil) ; celles qui le recouvrent sont remplacées
local function garder_battue(a, b, t0, bpm, fin, n)
  local ids, libre = {}, 1
  for _, x in ipairs(liste_battues()) do
    if x.n[1][1] < b and x.n[#x.n][1] > a then R.SetProjExtState(0, SECTION, "battue_" .. x.id, "")
    else ids[#ids + 1] = x.id; libre = max(libre, tonumber(x.id) + 1) end
  end
  if n then
    local nd, anc = {}, ancres_de(a, b)
    for i, x in ipairs(n) do nd[i] = ("%.6f,%.6f"):format(x[1], x[2]) end
    for i, x in ipairs(anc) do anc[i] = ("%.6f"):format(x) end
    R.SetProjExtState(0, SECTION, "battue_" .. libre, ("%.12f|%.12f|%.12f|%s|%s"):format(t0, bpm, fin, table.concat(nd, ";"), table.concat(anc, ";")))
    ids[#ids + 1] = libre
  end
  R.SetProjExtState(0, SECTION, "battues", table.concat(ids, ","))
  oublier_battues()
end

----------------------------------------------------------------------
-- PASSAGES À TRAITER : items sélectionnés, limités à la sélection temporelle s'il y en a une
--   Zone : { a, b (pour l'affichage), g, d (bords gauche et droit), items }. Un bord est
--   { ligne = t } : un temps posé sur la grille ou choisi à la main. Un coup est dedans si la ligne qu'il vise l'est :
--                   joué 40 ms en avance, le premier temps d'une mesure fait quand même partie de cette mesure ;
--   { orig = o }  : le début (en temps d'origine) d'une tranche ou d'un item coupé hors grille. Un coup est dedans
--                   s'il s'y trouve : les tranches sélectionnées sont traitées, leurs voisines jamais.
--   borne : fin de l'item d'origine, que le dernier coup ne dépasse pas.
----------------------------------------------------------------------
local function sur_grille(t)
  local qn = R.TimeMap2_timeToQN(0, t)
  local _, deb = R.TimeMap_QNToMeasures(0, qn + 1e-6)
  for _, div in ipairs({ 1 / 4, 1 / 6 }) do
    if abs(R.TimeMap2_QNToTime(0, deb + floor((qn - deb) / div + 0.5) * div) - t) < 0.0005 then return true end
  end
  return false
end

-- Ligne de grille où l'item a été coupé (cote : 1 = son début, -1 = sa fin). Si REAPER a mis un fondu enchaîné à la
-- coupe, l'item déborde d'une partie ou de tout le fondu.
local function ligne_du_bord(it, t, cote)
  local f = max(0, R.GetMediaItemInfo_Value(it, cote > 0 and "D_FADEINLEN_AUTO" or "D_FADEOUTLEN_AUTO"))
  for _, x in ipairs({ 0, f / 2, f }) do
    if sur_grille(t + cote * x) then return t + cote * x end
  end
end

local function bornes(z)                                 -- en temps d'origine
  return z.g.ligne and temps_origine(z.g.ligne) or z.g.orig, z.d.ligne and temps_origine(z.d.ligne) or z.d.orig
end

-- o : temps d'origine, t : ligne visée ou place finale, c : attaque du coup. Renvoie : dedans ?, après la zone ?
-- Entre deux items coupés, un coup dont l'attaque tombe juste avant la coupe appartient à celui qui le joue, le second.
local function dans_zone(z, o, t, c)
  local function passe(b)                               -- au-delà de ce bord ?
    if b.ligne then return t >= b.ligne - 1e-4 end
    if b.coupe and c then return c >= b.orig - JUSTE_AVANT end
    return o >= b.orig - 0.003
  end
  local apres = passe(z.d)
  return passe(z.g) and not apres, apres
end

local function tranche_dans_zone(z, p)
  local o = p.o + (p.tete and p.rac.chev or 0)
  return dans_zone(z, o, p.cible or p.coup and p.coup + p.d or p.tete and o or o + p.d, p.coup)
end

local function calculer_zones()
  local ta, tb = R.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  local temps = tb - ta > 0.01
  -- morceau à ramener à tempo fixe, pas encore calé : la sélection temporelle désigne l'audio tel qu'il a été joué
  local function bord_temps(t)
    local _, b = temps_origine(t)
    local ref = b and piste_ref()
    if not ref then return { ligne = t } end
    for _, p in ipairs(lire_piste(ref)) do
      if p.cible and p.coup > b.n[1][1] - 0.03 and p.coup < b.n[#b.n][1] + 0.03 then return { ligne = t } end
    end
    return { orig = t, temps = true }
  end
  local liste, autres = {}, {}
  for _, l in ipairs(lignes) do
    for i = 0, R.CountTrackMediaItems(l.piste) - 1 do
      local it = R.GetTrackMediaItem(l.piste, i)
      if R.IsMediaItemSelected(it) then
        local tk, pos = R.GetActiveTake(it), R.GetMediaItemInfo_Value(it, "D_POSITION")
        local x = { it = it, tr = l.piste, a = pos, b = pos + R.GetMediaItemInfo_Value(it, "D_LENGTH") }
        if tk and not R.TakeIsMIDI(tk) then liste[#liste + 1] = x elseif tk then autres[#autres + 1] = x end
      end
    end
  end
  if #liste == 0 then liste = autres end
  if #liste == 0 then
    if temps then return { { a = ta, b = tb, g = bord_temps(ta), d = bord_temps(tb) } }, "sélection temporelle" end
    return {}, "", "Sélectionne des items ou un temps dans REAPER, ou clique sur « Tout sélectionner »."
  end

  -- items qui se touchent = un seul passage
  table.sort(liste, function(x, y) return x.a < y.a end)
  local blocs = {}
  for _, x in ipairs(liste) do
    local c = blocs[#blocs]
    if c and x.a <= c.b + 0.05 then
      if x.b > c.b then c.b, c.der = x.b, x end
    else blocs[#blocs + 1] = { a = x.a, b = x.b, pre = x, der = x } end
  end
  local cache = {}
  local function tranche(x)
    local c = cache[x.tr]
    if not c then
      c = {}
      for _, p in ipairs(lire_piste(x.tr)) do c[p.item] = p end
      cache[x.tr] = c
    end
    return c[x.it]
  end
  local function bord(it, t, p, o)                      -- p : tranche qui commence à ce bord
    local franc = not p or (p.tete and p.d == 0) or (not p.tete and not p.coup)
    local x = franc and ligne_du_bord(it, t, 1)
    return x and { ligne = x } or { orig = o, coupe = not p or p.tete }
  end
  local zones, limite = {}, false
  for _, c in ipairs(blocs) do
    local z = { a = c.a, b = c.b, items = true }
    if temps and ta > c.a - 0.002 then z.a, z.g, limite = ta, bord_temps(ta), true
    else
      local p = tranche(c.pre)
      z.g = bord(c.pre.it, c.a, p, p and p.o or c.a)
      z.va = p and p.cible
    end
    if temps and tb < c.b + 0.002 then z.b, z.d, limite = tb, bord_temps(tb), true
    else
      local q = tranche(c.der)
      local n = q and q.suiv and q.suiv.rac == q.rac and q.suiv
      if n then z.d = bord(n.item, n.pos, n, n.o); z.vb = n.cible
      elseif q then
        local x = q.d == 0 and ligne_du_bord(c.der.it, c.b, -1)
        local fin = q.rac.re                                -- là où l'item d'après commence, s'ils se recouvrent
        if q.suiv and q.suiv.rac.chev and q.suiv.rac.chev > 0 then fin = q.suiv.rac.rs end
        z.d = x and { ligne = x } or { orig = fin, coupe = true }
        z.d.borne = fin
      else z.d = { orig = c.b } end
    end
    if z.b - z.a > 0.01 then zones[#zones + 1] = z end
  end
  if #zones == 0 then return {}, "", "Les items sélectionnés sont en dehors de la sélection temporelle." end
  return zones, limite and "items + sélection temporelle" or "items sélectionnés"
end

-- Ce qui est sélectionné (items des pistes prises et temps) : change dès que l'utilisateur choisit autre chose
local function empreinte_selection()
  local h, n = 0, 0
  for il, l in ipairs(lignes) do
    for i = 0, R.CountTrackMediaItems(l.piste) - 1 do
      local it = R.GetTrackMediaItem(l.piste, i)
      if R.IsMediaItemSelected(it) then
        n = n + 1
        h = (h * 31 + il * 100003 + i * 7 + floor(R.GetMediaItemInfo_Value(it, "D_POSITION") * 1e5)) % 1000000007
      end
    end
  end
  local a, b = R.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  return ("%d;%d;%.6f;%.6f;%d"):format(n, h, a, b, #lignes)
end

-- Passages en cours. Après un calage ou une restauration, la zone reste la même tant que la sélection ne change pas :
-- recliquer sur « Caler » avec d'autres réglages retraite exactement le même passage.
local choix = { zones = {}, source = "", num = 0, vu = 0, pause = 0.12 }
local zone_nouvelle                                     -- appelée quand l'utilisateur choisit un autre passage
local function zones_choisies(tout_de_suite)
  local t = R.time_precise()
  if not tout_de_suite and choix.sig and abs(t - choix.vu) < choix.pause then return choix.zones end
  local sig = empreinte_selection()
  choix.vu = R.time_precise()
  choix.pause = max(0.12, min(1.5, 12 * (choix.vu - t)))     -- très gros projet : regarde moins souvent
  if sig ~= choix.sig then
    choix.sig = sig
    choix.zones, choix.source, choix.pourquoi = calculer_zones()
    choix.num = choix.num + 1
    if zone_nouvelle then zone_nouvelle() end
  end
  return choix.zones
end

----------------------------------------------------------------------
-- RÉGLAGES PAR PASSAGE : chaque tranche garde l'empreinte des réglages qui l'ont placée, le projet en garde le détail
----------------------------------------------------------------------
local ORDRE = { "grille", "force", "tol", "ecart_max", "hum", "place", "fondu", "marge", "graine" }

local function reglages_texte()
  local t = {}
  for _, k in ipairs(ORDRE) do t[#t + 1] = k .. "=" .. ("%d"):format(S[k]) end
  for _, l in ipairs(lignes) do
    if l.det ~= "non" then t[#t + 1] = R.GetTrackGUID(l.piste) .. "=" .. l.det .. ":" .. ("%d"):format(l.seuil) end
  end
  return table.concat(t, ";")
end

local function memoriser_reglages()                     -- renvoie l'empreinte à écrire dans les tranches
  local txt, h1, h2 = reglages_texte(), 5381, 52711
  for i = 1, #txt do
    h1 = (h1 * 33 + txt:byte(i)) % 4294967296
    h2 = (h2 * 37 + txt:byte(i)) % 4294967296
  end
  local cle = ("%08x%08x"):format(h1, h2)
  local _, v = R.GetProjExtState(0, SECTION, "reg_" .. cle)
  if v ~= txt then R.SetProjExtState(0, SECTION, "reg_" .. cle, txt) end
  return cle
end

local function lire_reglages(cle)
  local ok, v = R.GetProjExtState(0, SECTION, "reg_" .. cle)
  if not ok or ok == 0 or v == "" then return nil end
  local r = { det = {} }
  for k, x in v:gmatch("([^;=]+)=([^;]+)") do
    local d, seuil = x:match("^(%a+):(%-?%d+)$")
    if d then r.det[k] = { d, tonumber(seuil) } else r[k] = tonumber(x) end
  end
  if not r.grille or not GRILLES[r.grille] then return nil end
  return r
end

local function rappeler_reglages(r)                     -- renvoie vrai si quelque chose a changé
  local change = false
  for _, k in ipairs(ORDRE) do
    if r[k] and k ~= "graine" and r[k] ~= S[k] then change = true end
    S[k] = r[k] or S[k]
  end
  for _, l in ipairs(lignes) do
    local d = r.det[R.GetTrackGUID(l.piste)]
    local det, seuil = d and d[1] or "non", d and d[2] or l.seuil
    if (det == "midi" and not l.midi) or (det == "audio" and l.genre ~= "audio") then det = l.det end
    if det ~= l.det or seuil ~= l.seuil then change = true end
    l.det, l.seuil = det, seuil
  end
  return change
end

----------------------------------------------------------------------
-- DÉTECTION SUR L'AUDIO
----------------------------------------------------------------------
local function canaux(take)
  local cm = R.GetMediaItemTakeInfo_Value(take, "I_CHANMODE")
  if cm >= 2 and cm <= 66 then return 1 end
  local n = R.GetMediaSourceNumChannels(R.GetMediaItemTake_Source(take))
  return n <= 1 and 1 or 2
end

-- L'analyse tourne dans une coroutine pour garder la fenêtre vivante, mais GetAudioAccessorSamples n'y renvoie
-- rien (tampon vide). Tout appel à REAPER est donc confié à la boucle principale : hors(f) lui passe f et
-- attend le résultat. Hors coroutine, f est simplement appelée.
local function hors(f)
  if not coroutine.isyieldable() then return f() end
  local r = table.pack(coroutine.yield(f))
  if not r[1] then error(r[2], 0) end
  return table.unpack(r, 2, r.n)
end

local function lire_audio(acc, sr, nch, t, n, buf)
  return hors(function()
    buf.clear()
    R.GetAudioAccessorSamples(acc, sr, nch, t, n, buf)
    return buf.table(1, n * nch)
  end)
end

local function ouvrir_audio(take, taille)          -- accès, fréquence, canaux, début, tampon
  return hors(function()
    local sr, nch = freq_source(take), canaux(take)
    local acc = R.CreateTakeAudioAccessor(take)
    return acc, sr, nch, R.GetAudioAccessorStartTime(acc), R.new_array(taille(sr) * nch)
  end)
end

local function fermer_audio(acc) hors(function() R.DestroyAudioAccessor(acc) end) end

local function coef_passe_haut(fc, sr)
  local w = 2 * math.pi * min(fc, 0.45 * sr) / sr
  local c, al = math.cos(w), math.sin(w) / (2 * 0.70710678)
  local a0 = 1 + al
  return (1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - al) / a0
end

local function signature(tranches, a, b)          -- change si l'audio de la zone n'est plus le même
  local s, vu = {}, {}
  for _, p in ipairs(tranches) do
    local r = p.rac
    if not vu[r] and r.re > a and r.rs < b then
      vu[r] = true
      local tk = R.GetActiveTake(p.item)
      local src = R.GetMediaItemTake_Source(tk)
      s[#s + 1] = ("%s:%.6f:%s"):format(r.id, r.ancre, src and R.GetMediaSourceFileName(src, "") or "")
    end
  end
  return table.concat(s, ";")
end

-- Zones déjà analysées et toujours valables (l'audio n'a pas changé)
local function zones_valables(l)
  local tranches, res = lire_piste(l.piste), {}
  for _, z in ipairs(l.zones) do
    if signature(tranches, z.a, z.b) == z.sig then res[#res + 1] = z end
  end
  table.sort(res, function(x, y) return x.a < y.a end)
  l.zones = res
  return res, tranches
end

local function trous(zones, a, b)                  -- parties de a..b sans analyse
  local res, x = {}, a
  for _, z in ipairs(zones) do
    if z.b > x and z.a < b then
      if z.a > x + 0.001 then res[#res + 1] = { x, z.a } end
      x = max(x, z.b)
    end
  end
  if x < b - 0.001 then res[#res + 1] = { x, b } end
  return res
end

local function audio_decale(tranches, a, b)        -- la zone (temps d'origine) contient-elle des tranches déplacées ?
  for _, p in ipairs(tranches) do
    local deb = p.pos - p.d
    if p.d ~= 0 and deb < b and deb + p.len > a then return true end
  end
end

-- Coups d'une piste audio : zones réunies, niveaux par rapport aux coups forts de la piste
local function coups_audio(l)
  local cands = {}
  for _, z in ipairs(zones_valables(l)) do for _, c in ipairs(z.cands) do cands[#cands + 1] = c end end
  local function reference(cle)
    local niv = {}
    for _, c in ipairs(cands) do if c[cle] then niv[#niv + 1] = c[cle] end end
    table.sort(niv)
    return niv[max(1, math.ceil(#niv * 0.95))] or 0
  end
  local r1, r2 = reference("db1"), reference("db2")
  for _, c in ipairs(cands) do c.rel = max(c.db1 and c.db1 - r1 or -200, c.db2 and c.db2 - r2 or -200) end
  return cands
end

-- Analyse d'une piste entre a et b (temps d'origine, tranches non décalées). Deux bandes : tout le fût
-- (au-dessus de PASSE_HAUT) et l'attaque seule (au-dessus de PASSE_HAUT_ATTAQUE), qui ressort même quand le
-- coup tombe dans la résonance du précédent (roulements de toms, double grosse caisse).
local function analyser(l, za, zb, avance)
  local a, b = za - 0.05, zb + 0.05
  local PAS = 0.0005
  local n_pas = floor((b - a) / PAS) + 1
  local E1, E2 = {}, {}
  for i = 1, n_pas do E1[i], E2[i] = 0, 0 end
  local tranches, morceaux = hors(function()
    local tranches, morceaux = lire_piste(l.piste), {}
    local voies = R.GetMediaTrackInfo_Value(l.piste, "I_FREEMODE") == 2      -- piste à voies fixes (REAPER 7)
    for _, p in ipairs(tranches) do
      local oa, ob = max(a, p.pos), min(b, p.pos + p.len)
      local joue = R.GetMediaItemInfo_Value(p.item, "B_MUTE") ~= 1
                   and not (voies and R.GetMediaItemInfo_Value(p.item, "C_LANEPLAYS") == 0)
      if joue and p.d == 0 and ob - oa > 0.002 then morceaux[#morceaux + 1] = { p = p, oa = oa, ob = ob, tk = R.GetActiveTake(p.item) } end
    end
    table.sort(morceaux, function(x, y) return x.oa < y.oa end)
    for i, m in ipairs(morceaux) do
      local av = morceaux[i - 1]
      if not m.p.tete and not (av and av.ob > m.p.pos - 0.0005) then m.franc = m.p.pos + 0.003 end
      m.suite = av and abs(av.ob - m.oa) < 0.0005 and freq_source(av.tk) == freq_source(m.tk) and canaux(av.tk) == canaux(m.tk)
    end
    return tranches, morceaux
  end)
  if #morceaux == 0 then
    error({ txt = "« " .. l.nom .. " » : aucun item audio qui joue dans ce passage (items muets ?). Choisis une autre piste." })
  end

  -- 1er passage : énergie de chaque bande par pas de 0,5 ms
  -- (un enregistrement coupé en plusieurs items est lu d'un trait : une coupe dans une résonance n'est pas un coup)
  local BLOC, son = 32768, false
  local x1, x2, y1, y2, z1, z2 = 0, 0, 0, 0, 0, 0
  for im, m in ipairs(morceaux) do
    local acc, sr, nch, t0, buf = ouvrir_audio(m.tk, function() return BLOC end)
    t0 = t0 + (m.oa - m.p.pos)
    local b0, b1, b2, a1, a2 = coef_passe_haut(PASSE_HAUT, sr)
    local c0, c1, c2, d1, d2 = coef_passe_haut(PASSE_HAUT_ATTAQUE, sr)
    if not m.suite then x1, x2, y1, y2, z1, z2 = 0, 0, 0, 0, 0, 0 end
    local total, fait = floor((m.ob - m.oa) * sr), 0
    local par_pas = 1 / (sr * PAS)
    local dec = (m.oa - a) / PAS + 1
    while fait < total do
      local n = min(BLOC, total - fait)
      local t = lire_audio(acc, sr, nch, t0 + fait / sr, n, buf)
      local j = 1
      for k = 0, n - 1 do
        local x = t[j]
        if nch == 2 then x = x + t[j + 1] end
        j = j + nch
        local y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        local z = c0 * x + c1 * x1 + c2 * x2 - d1 * z1 - d2 * z2
        x2 = x1; x1 = x; y2 = y1; y1 = y; z2 = z1; z1 = z
        local i = floor(dec + (fait + k) * par_pas)
        local e = E1[i]
        if e then E1[i] = e + y * y; E2[i] = E2[i] + z * z end
      end
      fait = fait + n
      son = son or y1 ~= 0 or y2 ~= 0
      if avance then avance((im - 1 + fait / total) / #morceaux * 0.9) end
    end
    fermer_audio(acc)
  end
  if not son then
    error({ txt = "« " .. l.nom .. " » : REAPER ne renvoie aucun son dans ce passage (fichier hors ligne ou piste vide ?)." })
  end

  -- montées : crête des 3 ms qui suivent contre crête des 22 ms qui précèdent (plus long que les battements
  -- de la résonance, qui sinon seraient pris pour des coups)
  local ratio, bruit = 10 ^ (MONTEE_DB / 10), 1e-9
  local function monte(E, i)
    local ap, av = 0, bruit
    for k = i, i + 5 do if E[k] > ap then ap = E[k] end end
    if ap <= bruit * ratio then return false end
    local s = ap / ratio
    for k = max(1, i - 44), i - 1 do if E[k] > s then return false end end
    return ap > av * ratio
  end
  local debuts, i = {}, 1
  while i <= n_pas - 6 do
    if monte(E2, i) or monte(E1, i) then
      debuts[#debuts + 1] = i
      i = i + 12
    end
    i = i + 1
  end
  E1, E2 = nil, nil

  -- 2e passage : départ précis à l'échantillon et niveau de chaque coup
  local cands, im, ouvert = {}, 1, nil
  local function fermer() if ouvert then fermer_audio(ouvert.acc) ouvert = nil end end
  for _, ip in ipairs(debuts) do
    local t = a + (ip - 1) * PAS
    while morceaux[im + 1] and t >= morceaux[im + 1].oa - 0.003 do im = im + 1 end
    local m = morceaux[im]
    if m then
      if not ouvert or ouvert.m ~= m then
        fermer()
        local acc, sr, nch, t0, buf = ouvrir_audio(m.tk, function(f) return floor(0.05 * f) end)
        ouvert = { m = m, sr = sr, nch = nch, acc = acc, t0 = t0, buf = buf,
                   { coef_passe_haut(PASSE_HAUT, sr) }, { coef_passe_haut(PASSE_HAUT_ATTAQUE, sr) } }
      end
      local sr, nch = ouvert.sr, ouvert.nch
      local td, n = t - 0.025, floor(0.043 * sr)
      local s = lire_audio(ouvert.acc, sr, nch, ouvert.t0 + td - m.p.pos, n, ouvert.buf)
      local function completer(v, k1, k2)                     -- échantillons k1 à k2 (depuis 0) lus dans l'item voisin
        if k2 < k1 then return end
        local acc, _, _, t0, buf = ouvrir_audio(v.tk, function(f) return floor(0.05 * f) end)
        local x = lire_audio(acc, sr, nch, t0 + td + k1 / sr - v.p.pos, k2 - k1 + 1, buf)
        for k = 1, #x do s[k1 * nch + k] = x[k] end
        fermer_audio(acc)
      end
      local suivant = morceaux[im + 1]
      if m.suite and td < m.oa then completer(morceaux[im - 1], 0, min(n, math.ceil((m.oa - td) * sr)) - 1) end
      if suivant and suivant.suite and td + n / sr > m.ob then completer(suivant, max(0, math.ceil((m.ob - td) * sr)), n - 1) end
      local function filtrer(c)
        local x1, x2, y1, y2, v = 0, 0, 0, 0, {}
        for k = 0, n - 1 do
          local x = s[k * nch + 1]
          if nch == 2 then x = x + s[k * nch + 2] end
          local y = c[1] * x + c[2] * x1 + c[3] * x2 - c[4] * y1 - c[5] * y2
          x2 = x1; x1 = x; y2 = y1; y1 = y
          v[k + 1] = y < 0 and -y or y
        end
        return v
      end
      local function crete(v, ta, tb)
        local mx, imx = 0, 0
        for k = max(1, floor(ta * sr)), min(n, floor(tb * sr)) do if v[k] > mx then mx, imx = v[k], k end end
        return mx, imx
      end
      -- départ dans chaque bande où le coup sort nettement de ce qui précède ; on garde le plus tôt des deux
      local function depart(v)
        local queue = crete(v, 0.012, 0.024)
        local pic, ipic = crete(v, 0.0245, 0.0425)
        if pic < 2 * queue or pic < 1e-5 then return nil end
        local seuil = queue + 0.12 * (pic - queue)
        local dep = ipic
        for k = floor(0.024 * sr), ipic do if v[k] and v[k] >= seuil then dep = k break end end
        -- remonte jusqu'au vrai début de l'attaque : dernier calme de 0,7 ms avant ce point
        local bas, calme, k = 1.3 * queue + 0.02 * pic, 0, dep
        while k > dep - 0.004 * sr and k > 1 and calme < 0.0007 * sr do
          k = k - 1
          if v[k] > bas then dep, calme = k, 0 else calme = calme + 1 end
        end
        return dep, pic
      end
      local d1, n1 = depart(filtrer(ouvert[1]))
      local d2, n2 = depart(filtrer(ouvert[2]))
      if d1 or d2 then
        local function db(x) return x and 20 * math.log(x, 10) or nil end
        local coup = { t = td + (min(d1 or huge, d2 or huge) - 1) / sr, db1 = db(n1), db2 = db(n2) }
        local pr = cands[#cands]
        if m.franc and coup.t < m.franc then pr = nil                -- l'audio commence ici au milieu d'une résonance
        elseif pr and coup.t - pr.t < ECART_MIN then
          -- petit coup juste avant un plus fort (flam) : on cale le fort, on coupera avant le petit
          if (coup.db1 or -200) > (pr.db1 or -200) + 3 or (not coup.db1 and not pr.db1 and coup.db2 > pr.db2 + 3) then
            coup.deb = pr.deb or pr.t
            cands[#cands] = coup
          end
        else
          cands[#cands + 1] = coup
        end
      end
    end
  end
  fermer()
  local dedans = {}
  for _, c in ipairs(cands) do if c.t >= za and c.t < zb then dedans[#dedans + 1] = c end end
  l.zones[#l.zones + 1] = { a = za, b = zb, sig = hors(function() return signature(tranches, za, zb) end), cands = dedans }
  if avance then avance(1) end
end

----------------------------------------------------------------------
-- COUPS D'UNE LIGNE (audio analysé ou notes MIDI), en temps d'origine
----------------------------------------------------------------------
local function prises_midi(tr)
  local res = {}
  for i = 0, R.CountTrackMediaItems(tr) - 1 do
    local tk = R.GetActiveTake(R.GetTrackMediaItem(tr, i))
    if tk and R.TakeIsMIDI(tk) then res[#res + 1] = tk end
  end
  return res
end

local function coups_midi(l, a, b)
  local ref = l.genre == "audio" and l.piste or piste_ref()
  local dec = ref and carte(lire_piste(ref), true) or function() return 0 end
  local res = {}
  for _, tk in ipairs(prises_midi(l.midi)) do
    local _, nn = R.MIDI_CountEvts(tk)
    for k = 0, nn - 1 do
      local ok, _, muet, p0, _, _, _, vel = R.MIDI_GetNote(tk, k)
      if ok and not muet then
        local t = R.MIDI_GetProjTimeFromPPQPos(tk, p0)
        t = t - dec(t)
        if t >= a and t <= b then res[#res + 1] = { t = t, rel = 40 * math.log(max(1, vel) / 127, 10) } end
      end
    end
  end
  table.sort(res, function(x, y) return x.t < y.t end)
  return res
end

----------------------------------------------------------------------
-- TEMPO : retrouver la pulsation d'une batterie jouée sans click
--   1. tempo au fil du morceau : régularité des coups autour de chaque seconde, pour toutes les pulsations possibles,
--      puis le chemin le plus plausible (un tempo ne saute pas d'une seconde à l'autre) ;
--   2. place de chaque coup sur cette pulsation, coup par coup (Viterbi sur la phase).
----------------------------------------------------------------------
-- coups : { t, p (poids) } triés. Renvoie la position de chaque coup, en cases, et la pulsation médiane (Hz)
local function pulsation(coups, avance)
  local n, P = #coups, PULSE
  local nf = floor((P.haut - P.bas) / P.pas) + 1
  local lnf, cout = {}, {}
  for j = 1, nf do lnf[j] = math.log(P.bas + (j - 1) * P.pas) end
  for j = 2, nf do cout[j] = P.cout * (lnf[j] - lnf[j - 1]) end
  local t0, t1 = coups[1].t, coups[n].t
  local nc = max(2, math.ceil(t1 - t0) + 1)

  local D, retour, prem = nil, {}, 1
  for i = 1, nc do
    local c = t0 + i - 1
    local re, im = {}, {}
    for j = 1, nf do re[j], im[j] = 0, 0 end
    while prem <= n and coups[prem].t < c - P.fenetre / 2 do prem = prem + 1 end
    local som, som2, nb, k = 0, 0, 0, prem
    while k <= n and coups[k].t <= c + P.fenetre / 2 do
      local d = coups[k].t - c
      local w = coups[k].p * math.cos(math.pi * d / P.fenetre) ^ 2
      som, som2, nb = som + w, som2 + w * w, nb + 1
      local a, da = 2 * math.pi * P.bas * d, 2 * math.pi * P.pas * d
      local x, y, cx, sx = w * math.cos(a), w * math.sin(a), math.cos(da), math.sin(da)
      for j = 1, nf do
        re[j], im[j] = re[j] + x, im[j] + y
        x, y = x * cx - y * sx, x * sx + y * cx
      end
      k = k + 1
    end
    local confiance = nb >= 3 and som2 > 0 and (1 - math.exp(-som * som / som2 / 8)) / som or 0
    local q, de = {}, {}
    for j = 1, nf do q[j] = confiance * math.sqrt(re[j] * re[j] + im[j] * im[j]) end
    if D then
      local b = {}
      for j = 1, nf do b[j], de[j] = D[j], j end
      for j = 2, nf do if b[j - 1] - cout[j] > b[j] then b[j], de[j] = b[j - 1] - cout[j], de[j - 1] end end
      for j = nf - 1, 1, -1 do if b[j + 1] - cout[j + 1] > b[j] then b[j], de[j] = b[j + 1] - cout[j + 1], de[j + 1] end end
      for j = 1, nf do q[j] = q[j] + b[j] end
    end
    D, retour[i] = q, de
    if avance then avance(0.7 * i / nc) end
  end
  local m = 1
  for j = 2, nf do if D[j] > D[m] then m = j end end
  local f = {}
  for i = nc, 1, -1 do
    f[i] = P.bas + (m - 1) * P.pas
    if i > 1 then m = retour[i][m] end
  end
  local cum = { 0 }
  for i = 2, nc do cum[i] = cum[i - 1] + (f[i - 1] + f[i]) / 2 end
  local function lire(tab, t)
    local x = max(0, min(nc - 1.000001, t - t0))
    local i = floor(x)
    return tab[i + 1] + (tab[i + 2] - tab[i + 1]) * (x - i)
  end

  local NP = 48                                            -- positions dans une case
  local sauts, E = {}, {}
  for i = 1, n do
    local c = coups[i]
    local fl = lire(f, c.t)
    local s, em = P.gigue * fl, {}
    for p = 0, NP - 1 do
      local x = p / NP
      local d0, d5 = min(x, 1 - x) / s, abs(x - 0.5) / s
      em[p] = c.p * math.log(math.exp(-0.5 * d0 * d0) + P.demi * math.exp(-0.5 * d5 * d5) + P.fond)
    end
    if i == 1 then E = em
    else
      local dt = c.t - coups[i - 1].t
      local av = (lire(cum, c.t) - lire(cum, coups[i - 1].t)) * NP
      local b = floor(av + 0.5)
      local fr, sp = av - b, max(0.6, NP * P.derive * fl * math.sqrt(dt))
      local r = max(2, math.ceil(2.5 * sp))
      local N, sa = {}, {}
      for p = 0, NP - 1 do
        local best, bb = -huge, 0
        for e = -r, r do
          local z = (e - fr) / sp
          local v = E[(p - b - e) % NP] - 0.5 * z * z
          if v > best then best, bb = v, b + e end
        end
        N[p], sa[p] = best + em[p], bb
      end
      E, sauts[i] = N, sa
    end
    if avance and i % 100 == 0 then avance(0.7 + 0.3 * i / n) end
  end
  local p = 0
  for q = 1, NP - 1 do if E[q] > E[p] then p = q end end
  local pas = {}
  for i = n, 2, -1 do
    pas[i] = sauts[i][p]
    p = (p - pas[i]) % NP
  end
  local X = { p / NP }
  if X[1] >= 0.5 then X[1] = X[1] - 1 end
  for i = 2, n do X[i] = X[i - 1] + pas[i] / NP end
  table.sort(f)
  return X, f[(nc + 1) // 2]
end

-- Droite ajustée sur les coups à moins de H cases de L, coups aberrants écartés : instant de L, durée d'une case
local function ajuster(B, L, H)
  local k, t, w = B.k, B.t, B.w
  local i, j = 1, #k + 1                                   -- premier coup à partir de L - H
  while i < j do
    local m = (i + j) // 2
    if k[m] < L - H then i = m + 1 else j = m end
  end
  local a, b, av, ap = i, i - 1, 0, 0
  while k[b + 1] and k[b + 1] <= L + H do
    b = b + 1
    if k[b] <= L then av = av + 1 end
    if k[b] >= L then ap = ap + 1 end
  end
  if b - a < 2 then return nil, nil, 0, 0 end
  local v, pente
  for tour = 1, 4 do
    local s, sx, sy, sxx, sxy = 0, 0, 0, 0, 0
    for i = a, b do
      local x = k[i] - L
      local p = w[i] * (1.0001 - (x / H) ^ 2) ^ 2
      if v then p = p / (1 + ((t[i] - v - pente * x) / 0.015) ^ 2) end
      s, sx, sy, sxx, sxy = s + p, sx + p * x, sy + p * t[i], sxx + p * x * x, sxy + p * x * t[i]
    end
    local det = s * sxx - sx * sx
    if det < 1e-9 then return nil, nil, 0, 0 end
    pente = (s * sxy - sx * sy) / det
    v = (sy - pente * sx) / s
  end
  return v, pente, av, ap
end

-- Instant de la ligne L. Dans un trou sans batterie, tempo régulier d'un bord à l'autre ; avant le premier coup et
-- après le dernier, tempo du moment.
local function instant(B, L, h)
  for _, H in ipairs({ h, 1.6 * h, 2.6 * h }) do
    local v, _, av, ap = ajuster(B, L, H)
    if v and av >= 2 and ap >= 2 and av + ap >= 5 then return v end
  end
  local g, d                                               -- coups qui encadrent L
  for i, k in ipairs(B.k) do
    if k <= L then g = i elseif not d then d = i break end
  end
  local function bord(i)
    local v, pente = ajuster(B, B.k[i], 2 * h)
    if not v or abs(v - B.t[i]) > 0.06 then v = B.t[i] end
    if not pente or pente * B.f < 0.8 or pente * B.f > 1.25 then pente = 1 / B.f end
    return v, pente
  end
  local v1, p1, v2, p2
  if g then v1, p1 = bord(g) end
  if d then v2, p2 = bord(d) end
  if g and d then return v1 + (v2 - v1) * (L - B.k[g]) / (B.k[d] - B.k[g]) end
  if g then return v1 + (L - B.k[g]) * p1 end
  return v2 + (L - B.k[d]) * p2
end

-- Pulsation trouvée -> temps (noires) et premier temps. Le niveau (noire à 110 ou à 220) et le premier temps sont des
-- choix musicaux : ceux-ci sont les plus probables, la fenêtre permet de les corriger d'un clic.
local function lire_battue(coups, avance)
  local X, f = pulsation(coups, avance)
  local B = { k = {}, t = {}, w = {}, f = f, n = #coups, nets = 0 }
  for i, c in ipairs(coups) do
    local k = floor(X[i] * 2 + 0.5) / 2
    if abs(X[i] - k) < 0.22 then
      B.k[#B.k + 1], B.t[#B.t + 1], B.w[#B.w + 1] = k, c.t, c.p * (k % 1 == 0 and 1 or 0.6)
      if abs(X[i] - k) * 1 / f < 0.025 then B.nets = B.nets + 1 end
    end
  end
  for i = 2, #B.k do B.k[i] = max(B.k[i], B.k[i - 1]) end
  -- cases par temps : croches (2) par défaut ; près du dernier tempo corrigé à la main s'il y en a un
  local function bpm(npt) return 60 * f / npt end
  B.npt = 2
  if S.bpm_vu > 0 then
    local best = huge
    for _, npt in ipairs({ 1, 2, 4 }) do
      local d = abs(math.log(bpm(npt) / S.bpm_vu))
      if d < best - 1e-9 then best, B.npt = d, npt end
    end
  end
  while bpm(B.npt) > 270 do B.npt = B.npt * 2 end
  while bpm(B.npt) < 70 do B.npt = B.npt / 2 end
  -- premier temps : le premier coup franc tombant sur les lignes où la grosse caisse frappe le plus fort
  local som = {}
  for i, c in ipairs(coups) do
    local k = floor(X[i] + 0.5)
    if abs(X[i] - k) < 0.2 then
      local r = k % B.npt
      som[r] = (som[r] or 0) + (c.kick or 0) + 0.4 * (c.caisse or 0)
    end
  end
  local phase = 0
  for r, v in pairs(som) do if v > (som[phase] or 0) * 1.0001 or (v == som[phase] and r < phase) then phase = r end end
  B.un = nil
  for i, c in ipairs(coups) do
    local k = floor(X[i] + 0.5)
    if not B.un and c.p > 0.5 and abs(X[i] - k) < 0.2 and k % B.npt == phase % B.npt then B.un = k end
  end
  B.un = B.un or phase
  return B
end

-- Tempo fixe : un seul repère. Le premier et le dernier coup gardent leur place, le tempo est donc la moyenne exacte du
-- morceau (ou B.duree, s'il a été choisi à la main : seul le premier coup garde alors sa place). Les lignes ne dépendent
-- ni du niveau ni du premier temps : corriger ces deux-là ne déplace aucune ligne. B.noeuds : où en est le batteur.
local function regulier(B)
  local k1, k2 = B.k[1], B.k[#B.k]
  if k2 - k1 < 8 then return nil end
  if not B.noeuds then
    local N, L = {}, k1
    while true do
      N[#N + 1] = { L = L, t = instant(B, L, 8) }
      if L >= k2 - 1e-6 then break end
      L = L + 8 <= k2 - 2 and L + 8 or k2
    end
    for i, x in ipairs(N) do                                    -- filet de sécurité : jamais de tempo aberrant
      local p = N[i - 1]
      if p then
        local du = (x.L - p.L) / B.f
        if not x.t or x.t - p.t < 0.5 * du or x.t - p.t > 2 * du then x.t = p.t + du end
      elseif not x.t then return nil end
    end
    B.noeuds = N
  end
  local N, mes = B.noeuds, S.mesure * B.npt
  local t1 = N[1].t
  B.duree_moyenne = (N[#N].t - t1) / (k2 - k1)                  -- durée d'une case
  local P = B.duree or B.duree_moyenne
  local L0 = B.un + floor((k1 - B.un) / mes + 1e-6) * mes
  local Lf = L0 + math.ceil((k2 - L0) / mes + 1e-6) * mes
  while t1 + (L0 - k1) * P < -1e-6 do L0 = L0 + mes end         -- levée avant le début du projet : mesure suivante
  if Lf <= L0 then return nil end
  local res = { { t = t1 + (L0 - k1) * P, bpm = 60 / (P * B.npt), temps = (Lf - L0) / B.npt } }
  local mn, mx, ecart = huge, 0, 0
  for i, x in ipairs(N) do
    ecart = max(ecart, abs(t1 + (x.L - k1) * P - x.t))
    if i > 1 and x.L - N[i - 1].L >= 4 then
      local b = 60 * (x.L - N[i - 1].L) / B.npt / (x.t - N[i - 1].t)
      mn, mx = min(mn, b), max(mx, b)
    end
  end
  res.fin, res.mn, res.mx, res.moyen, res.ecart = t1 + (Lf - k1) * P, mn, mx, res[1].bpm, ecart
  res.mesures = floor((Lf - L0) / mes + 0.5)
  res.fixe, res.allonge = true, (k2 - k1) * (P - B.duree_moyenne)
  res.pas = mes * P
  res.noeuds = {}
  for i, x in ipairs(N) do res.noeuds[i] = { x.t, (x.L - L0) / B.npt } end
  return res
end

-- Repères de tempo : { t, temps (noires jusqu'au suivant), bpm }, et fin du dernier
local function reperes(B)
  if S.fixe == 1 then return regulier(B) end
  local mes = S.mesure * B.npt
  local sv = SUIVIS[S.suivi]
  local pas = sv.temps and sv.temps * B.npt or sv.mesures * mes
  local h = sv.temps and 1.5 * B.npt or max(0.75 * pas, mes)
  local k1, k2 = B.k[1], B.k[#B.k]
  local L0 = B.un + floor((k1 - B.un) / mes + 1e-6) * mes       -- mesure du premier coup
  local Lf = L0 + math.ceil((k2 - L0) / mes + 1e-6) * mes       -- barre après le dernier
  local T, L = {}, L0
  while true do
    T[#T + 1] = { L = L, t = instant(B, L, h) }
    if L >= Lf - 1e-6 then break end
    L = min(L + pas, Lf)
  end
  local norme = B.npt / B.f
  for i, r in ipairs(T) do                                      -- filet de sécurité : jamais de tempo aberrant
    local p = T[i - 1]
    if p then
      local du = (r.L - p.L) / B.npt * norme
      if not r.t or r.t - p.t < 0.5 * du or r.t - p.t > 2 * du then r.t = p.t + du end
    elseif not r.t then return nil end
  end
  local res, mn, mx = {}, huge, 0
  for i = 1, #T - 1 do
    local temps = (T[i + 1].L - T[i].L) / B.npt
    local b = 60 * temps / (T[i + 1].t - T[i].t)
    res[i] = { t = T[i].t, bpm = b, temps = temps }
    mn, mx = min(mn, b), max(mx, b)
  end
  if #res == 0 then return nil end
  res.fin, res.mn, res.mx = T[#T].t, mn, mx
  res.moyen = 60 * (Lf - L0) / B.npt / (res.fin - res[1].t)
  res.mesures = floor((Lf - L0) / mes + 0.5)
  return res
end

----------------------------------------------------------------------
-- PLAN : quels coups bougent, et de combien
----------------------------------------------------------------------
local function longueur_case(t, div)
  local qn = R.TimeMap2_timeToQN(0, t)
  return R.TimeMap2_QNToTime(0, qn + div) - t
end

local function rang(x)                         -- importance rythmique d'une ligne, x en noires depuis le début de mesure
  local function entier(v) return abs(v - floor(v + 0.5)) < 1e-3 end
  local r = SUIVI.rang
  return entier(x) and r[1] or entier(2 * x) and r[2] or entier(3 * x) and r[3] or (entier(4 * x) or entier(6 * x)) and r[4] or r[5]
end

-- Attribue une ligne de grille à chaque coup : la suite de lignes la plus plausible (Viterbi) sachant que
-- l'avance ou le retard du batteur évolue lentement. Remplit cible, case, dev, tend (tendance) et sur (netteté).
-- Un coup déjà calé hors de la zone (fixe) garde sa ligne, même si elle n'existe pas dans la grille choisie ici :
-- il renseigne sur l'avance ou le retard du batteur à l'entrée et à la sortie du passage. habitude : écarts des coups
-- déjà calés plus loin dans le morceau, pour situer l'avance ou le retard moyen d'un passage court.
-- u : temps du coup une fois ramené à tempo fixe (celui du coup, sinon).
local memo_suivi, n_memo = {}, 0
local function suivre(coups, div, habitude)
  local n = #coups
  if n == 0 then return end
  local h = 0
  for _, c in ipairs(coups) do h = (h * 31 + floor(c.u * 1e5) + (c.fixe and floor(c.fixe * 1e4) + 7 or 0)) % 1000000007 end
  for _, x in ipairs(habitude) do h = (h * 31 + floor(x * 1e5) + 20011) % 1000000007 end
  local cle = n .. ";" .. div .. ";" .. h .. ";" .. R.GetProjectStateChangeCount(0)
  if memo_suivi[cle] then
    for i, c in ipairs(coups) do for k, v in pairs(memo_suivi[cle][i]) do c[k] = v end end
    return
  end
  -- lignes possibles pour chaque coup
  local etats = {}
  for i, c in ipairs(coups) do
    local qn = R.TimeMap2_timeToQN(0, c.u)
    local _, deb, fin = R.TimeMap_QNToMeasures(0, qn)
    local k0 = floor((qn - deb) / div + 0.5)
    local t0 = R.TimeMap2_QNToTime(0, deb + k0 * div)
    c.case = R.TimeMap2_QNToTime(0, deb + (k0 + 1) * div) - t0
    local lim = max(c.b and 0 or SUIVI.portee, 0.55 * c.case)      -- à tempo fixe, la battue dit déjà où en est le batteur
    local l, large = {}, math.ceil(lim / c.case)
    for k = k0 - large, k0 + large do
      local q = deb + k * div
      local _, d2 = R.TimeMap_QNToMeasures(0, q + 1e-6)
      if q >= fin - 1e-6 and k > k0 then              -- après la barre, la grille repart de la nouvelle mesure
        q = d2 + floor((q - d2) / div + 0.5) * div
      end
      local t = R.TimeMap2_QNToTime(0, q)
      if t >= 0 and abs(c.u - t) <= lim then l[#l + 1] = { t = t, o = c.u - t, r = rang(q - d2) } end
    end
    if c.fixe then l = { { t = c.fixe, o = c.u - c.fixe, r = 0 } } end
    if #l == 0 then l[1] = { t = t0, o = c.u - t0, r = 0 } end
    etats[i] = l
  end
  local v0, vd, vm = 2 * SUIVI.gigue ^ 2, SUIVI.derive ^ 2, 2 * SUIVI.moyen ^ 2
  local function passage(p, q, v)                      -- coût entre deux coups voisins
    local dt = q.t - p.t
    if dt < -1e-4 then return 1e6 end
    local x = min(12, (q.o - p.o) ^ 2 / v)
    return dt < 1e-4 and x + SUIVI.meme or x
  end
  local function variance(i) return 2 * (v0 + vd * min(4, coups[i].ref - coups[i - 1].ref)) end
  local function parcourir(mu)
    local F, ret = {}, {}
    for i, l in ipairs(etats) do
      local f, b = {}, {}
      local v = i > 1 and variance(i)
      for a, s in ipairs(l) do
        local best, ib = 0, 1
        if i > 1 then
          best = huge
          for k, p in ipairs(etats[i - 1]) do
            local x = F[i - 1][k] + passage(p, s, v)
            if x < best then best, ib = x, k end
          end
        end
        f[a], b[a] = best + s.r + (s.o - mu) ^ 2 / vm, ib
      end
      F[i], ret[i] = f, b
    end
    local j, cout = 1, huge
    for a, x in ipairs(F[n]) do if x < cout then j, cout = a, x end end
    local choix = {}
    for i = n, 1, -1 do choix[i] = j; j = ret[i][j] end
    return choix, cout, F
  end
  local function mediane(t)
    table.sort(t)
    return t[(#t + 1) // 2]
  end
  local meilleur
  for _, depart in ipairs(coups[1].b and { 0 } or { 0, -0.03, 0.03, -0.06, 0.06 }) do
    local mu, choix, cout, F = depart, nil, nil, nil
    for _ = 1, 3 do
      choix, cout, F = parcourir(mu)
      local o = {}
      for i, j in ipairs(choix) do o[i] = etats[i][j].o end
      for _, x in ipairs(habitude) do o[#o + 1] = x end
      local m = mediane(o)
      if abs(m - mu) < 0.002 then break end
      mu = m
    end
    cout = cout + (mu / 0.045) ^ 2 / 2
    if not meilleur or cout < meilleur.cout - 1e-6 then meilleur = { cout = cout, choix = choix, F = F, mu = mu } end
  end
  -- netteté du choix : surcoût de la meilleure autre ligne pour ce coup, tout le reste étant réarrangé au mieux
  local B = {}
  for i = n, 1, -1 do
    B[i] = {}
    for a, s in ipairs(etats[i]) do
      if i == n then B[i][a] = 0
      else
        local best, v = huge, variance(i + 1)
        for k, q in ipairs(etats[i + 1]) do
          best = min(best, B[i + 1][k] + passage(s, q, v) + q.r + (q.o - meilleur.mu) ^ 2 / vm)
        end
        B[i][a] = best
      end
    end
  end
  if n_memo >= 24 then memo_suivi, n_memo = {}, 0 end
  local memo = {}
  memo_suivi[cle], n_memo = memo, n_memo + 1
  for i, c in ipairs(coups) do
    local j = meilleur.choix[i]
    local s, autre = etats[i][j], huge
    for a in ipairs(etats[i]) do if a ~= j then autre = min(autre, meilleur.F[i][a] + B[i][a]) end end
    c.cible, c.dev, c.sur = s.t, s.o, autre - (meilleur.F[i][j] + B[i][j])
  end
  for i, c in ipairs(coups) do
    local o = {}
    for k = max(1, i - 6), min(n, i + 6) do if abs(coups[k].ref - c.ref) < 4 then o[#o + 1] = coups[k].dev end end
    c.tend = mediane(o)
    memo[i] = { cible = c.cible, dev = c.dev, sur = c.sur, tend = c.tend, case = c.case }
  end
end

local function hasard(graine)                  -- générateur propre au script : même graine, même résultat
  local x = (graine * 2654435761 + 12345) % 4294967296
  local function u()
    x = (x * 1664525 + 1013904223) % 4294967296
    return x / 4294967296
  end
  for _ = 1, 5 do u() end
  local lent = 0
  return function()
    local g = (u() + u() + u()) / 1.5 - 1       -- centré, entre -1 et 1
    lent = 0.6 * lent + 0.8 * g                 -- dérive douce d'un coup à l'autre
    return max(-1, min(1, lent))
  end
end

-- Ce dont tous les passages ont besoin, lu une seule fois : tranches de la piste de référence, coups de chaque piste
local function contexte()
  local ref = piste_ref()
  local ctx = { ref = ref, tranches = ref and lire_piste(ref) or {}, audio = {} }
  for il, l in ipairs(lignes) do
    if l.det == "audio" then
      local z = zones_valables(l)
      ctx.audio[il] = { zones = z, cands = coups_audio(l) }
    end
  end
  return ctx
end

local function faire_plan(z, ctx)
  local div = GRILLES[S.grille][2]
  local fondu, marge = S.fondu / 1000, S.marge / 1000
  local oa, ob = bornes(z)
  local wa, wb = oa - MARGE, ob + MARGE
  local forts, faibles, analyse = {}, {}, {}
  for il, l in ipairs(lignes) do
    if l.det ~= "non" then
      local cands
      if l.det == "midi" then cands = coups_midi(l, wa, wb)
      else
        local x = ctx.audio[il]
        if #trous(x.zones, oa, ob) > 0 then return nil end        -- pas encore analysée
        analyse[#analyse + 1] = x.zones
        cands = x.cands
      end
      for _, c in ipairs(cands) do
        if c.t >= wa and c.t <= wb then
          if c.rel >= l.seuil then forts[#forts + 1] = { t = c.t, deb = c.deb or c.t, rel = c.rel, l = il }
          else faibles[#faibles + 1] = c.t end
        end
      end
    end
  end
  table.sort(forts, function(x, y) return x.t < y.t end)
  table.sort(faibles)

  -- coups simultanés de plusieurs fûts = un seul coup
  local coups, i = {}, 1
  while forts[i] do
    local h = forts[i]
    local fen = min(GROUPE_MAX, 0.35 * longueur_case(a_tempo_fixe(h.t), div))
    local c = { t = h.t, deb = h.deb, fin = h.t, ref = h.t }
    local par_l, double, fort = { [h.l] = true }, false, h
    i = i + 1
    while forts[i] and forts[i].t - h.t <= fen do
      local g = forts[i]
      if par_l[g.l] then double = true end
      par_l[g.l] = true
      if g.rel > fort.rel then fort = g end
      c.fin, c.deb = g.t, min(c.deb, g.deb)
      i = i + 1
    end
    c.pistes, c.flam = par_l, double
    if double then c.ref = fort.t                                -- flam : le coup principal
    elseif c.fin - c.t > 0.005 then c.ref = (c.t + c.fin) / 2 end  -- moins de 5 ms : même coup, ou repisse
    c.u, c.b = a_tempo_fixe(c.ref)
    coups[#coups + 1] = c
  end

  -- Coups déjà calés : hors de la zone, leur place ne change pas. Ceux que l'analyse n'a pas (audio déjà déplacé,
  -- script relancé, seuil changé) sont ajoutés d'après leurs tranches, pour que le passage s'arrête pile avant eux.
  local tranches, ajouts = ctx.tranches, {}
  local function analysee(t)
    for _, zs in ipairs(analyse) do if #trous(zs, t - 0.001, t + 0.001) > 0 then return false end end
    return #analyse > 0
  end
  for _, p in ipairs(tranches) do
    if p.coup and p.coup > wa and p.coup < wb then
      local a, b, c = 1, #coups, nil                                -- coup le plus proche
      while a < b do
        local m = (a + b) // 2
        if coups[m].ref < p.coup then a = m + 1 else b = m end
      end
      for k = max(1, a - 1), min(#coups, a + 1) do
        if abs(coups[k].ref - p.coup) < MEME_COUPE and (not c or abs(coups[k].ref - p.coup) < abs(c.ref - p.coup)) then c = coups[k] end
      end
      local dedans = p.cible and tranche_dans_zone(z, p)
      if not c and (p.cible and not dedans or not analysee(p.coup)) then
        c = { t = p.coup, deb = p.coup, fin = p.coup, ref = p.coup, pistes = {} }
        c.u, c.b = a_tempo_fixe(p.coup)
        ajouts[#ajouts + 1] = c
      end
      if c and not c.p then
        c.p, c.o = p, p.o
        if p.cible and not dedans then c.fixe = p.cible end
      end
    end
  end
  for _, c in ipairs(ajouts) do coups[#coups + 1] = c end
  if #ajouts > 0 then table.sort(coups, function(x, y) return x.t < y.t end) end
  local libres, k0 = {}, 0
  for _, c in ipairs(coups) do
    if not c.p then                                                 -- coup sans tranche à lui dans une partie déjà calée
      while tranches[k0 + 1] and tranches[k0 + 1].o <= c.deb - marge + 0.002 and tranches[k0 + 1].rac.voie == tranches[1].rac.voie do k0 = k0 + 1 end
      local q = tranches[k0]
      local cale = q and (q.d ~= 0 or (q.cible and q.lim and c.deb - marge < q.lim - 0.002))
      if cale and not dans_zone(z, c.t, c.ref + q.d, c.t) then
        c.hors, c.cible, c.sur, c.case = true, c.ref + q.d, huge, longueur_case(c.u, div)
        c.dev = c.u - c.cible
        c.tend = c.dev
      end
    end
    if not c.hors then libres[#libres + 1] = c end
  end
  local habitude = {}
  for _, p in ipairs(tranches) do
    if p.cible and p.coup > oa - HABITUDE and p.coup < ob + HABITUDE and not (p.coup > wa and p.coup < wb) then
      habitude[#habitude + 1] = a_tempo_fixe(p.coup) - p.cible
    end
  end
  suivre(libres, div, habitude)
  for _, c in ipairs(coups) do
    if c.p and c.p.cible then c.dedans, c.apres = tranche_dans_zone(z, c.p)
    else c.dedans, c.apres = dans_zone(z, c.hors and c.ref or c.t, c.cible, c.t) end
    if c.dedans then
      c.o = nil
      if z.g.orig then c.deb = max(c.deb, min(z.g.orig + marge, c.t)) end      -- ne pas mordre sur la tranche d'avant
      for il in pairs(c.pistes) do lignes[il].n = (lignes[il].n or 0) + 1 end
    end
  end

  -- une seule place par ligne de grille : le coup le plus proche la prend
  for k = 1, #coups do
    local c, p = coups[k], coups[k - 1]
    if p and abs(p.cible - c.cible) < 1e-6 and (p.dedans or c.dedans) then
      local perd = abs(c.dev - c.tend) < abs(p.dev - p.tend) and p or c
      if perd == p and p.suit then perd = c end
      if p.dedans ~= c.dedans then perd = p.dedans and p or c end    -- un voisin hors de la zone garde sa place
      perd.suit = true
      for il in pairs(perd.pistes) do if (perd == c and p or c).pistes[il] then perd.flam = true end end
      if c.t - p.t > 0.3 * c.case then perd.doute = true end
    end
  end

  local plan = { z = z, coupes = {}, doutes = {}, n = 0, bouges = 0, places = 0, somme = 0, maxi = 0, derive = 0, avances = {},
                 fondu = fondu, marge = marge }
  local alea = hasard(S.graine)
  local sr = freq_projet()
  local function avant_zone(o)                              -- décalage de la tranche voisine, juste avant la zone
    local k
    for i, p in ipairs(tranches) do
      if p.o < o and (not k or p.o >= tranches[k].o) then k = i end
    end
    while k and tranche_dans_zone(z, tranches[k]) do
      local p, q = tranches[k], tranches[k - 1]
      if p.tete and not (q and q.rac.voie == p.rac.voie and abs(p.rac.rs - q.rac.re) < 0.02) then return 0 end    -- rien juste avant
      k = k - 1
    end
    return k and tranches[k].d or 0
  end
  local dp                                                  -- décalage du coup précédent
  for k, c in ipairs(coups) do
    if c.dedans then
      plan.n = plan.n + 1
      plan.avances[plan.n] = c.dev
      if not dp then
        dp = avant_zone(c.deb - marge - MEME_COUPE)
        plan.d0 = dp                                        -- ce qui reste avant la première coupe suit la tranche voisine
      end
      local hz = alea()
      local nd = c.dev
      if abs(c.dev) > S.tol / 1000 then nd = c.dev * (1 - S.force / 100) end
      nd = nd + S.place / 1000 + hz * S.hum / 1000
      local derive = c.u - c.ref                              -- ce que le tempo fixe demande déjà
      plan.derive = max(plan.derive, abs(derive))
      local d = floor((nd - c.dev + derive) * sr + 0.5) / sr
      local pourquoi
      if abs(c.dev - c.tend) > S.ecart_max / 100 * c.case or c.sur < SUIVI.sur then pourquoi = "loin" end
      if c.doute then pourquoi = "double" end
      if not pourquoi and not c.suit and coups[k - 1] then
        -- un raccord ne peut ni répéter l'attaque précédente, ni l'écraser : au besoin le coup bouge un peu moins
        local place = c.deb - marge - coups[k - 1].fin
        local d2 = max(dp - max(0, place - APRES_COUP), min(dp + max(0, place - fondu - 0.012), d))
        if abs(d2 - d) > 0.003 then
          plan.doutes[#plan.doutes + 1] = { t = c.t + d2, txt = ("trop serré, reste %+d ms"):format(floor((c.dev + d2 - derive) * 1000 + 0.5)) }
        end
        d = floor(d2 * sr + 0.5) / sr
      end
      if pourquoi or c.suit then
        c.d = dp                                              -- reste collé à la tranche précédente
        local der = plan.coupes[#plan.coupes]
        if der then der.fin = c.fin end
        if pourquoi then plan.doutes[#plan.doutes + 1] = { t = c.t + dp, txt = ("%+d ms"):format(floor(c.dev * 1000 + 0.5)) }
        elseif not c.flam and abs(c.dev + dp - derive) > ECART_FUTS then
          plan.doutes[#plan.doutes + 1] = { t = c.t + dp, txt = ("fût à %+d ms"):format(floor((c.dev + dp - derive) * 1000 + 0.5)) }
        end
      else
        local delta = d - dp
        if delta > marge then                                 -- la fin de résonance recopiée contient-elle un petit coup ?
          for _, f in ipairs(faibles) do
            if f > c.deb - marge then break end
            if f > c.deb - marge - fondu - delta then
              plan.doutes[#plan.doutes + 1] = { t = c.t + d, txt = "petit coup avant" }
              break
            end
          end
        end
        if not c.flam and c.fin - c.t > ECART_FUTS then
          plan.doutes[#plan.doutes + 1] = { t = c.t + d, txt = ("fûts écartés de %d ms"):format(floor((c.fin - c.t) * 1000 + 0.5)) }
        end
        c.d = d
        plan.coupes[#plan.coupes + 1] = { o = c.deb - marge, coup = c.ref, d = d, cible = c.cible, fin = c.fin }
        dp = d
      end
      if abs(c.d) > 0.0005 then plan.bouges = plan.bouges + 1 else plan.places = plan.places + 1 end
      plan.somme = plan.somme + abs(c.d - derive)
      plan.maxi = max(plan.maxi, abs(c.d - derive))
    elseif c.apres and not plan.fin and c.t < ob + VOISIN then
      plan.fin = { o = c.o or c.deb - marge, coup = c.ref }
    end
  end
  -- Fin du passage : au prochain coup, mais jamais au-delà d'une coupe voisine ni de la fin de l'item sélectionné
  local der = plan.coupes[#plan.coupes]
  for _, p in ipairs(tranches) do
    if not p.tete and (not der or p.o > der.fin) and (not plan.fin or p.o < plan.fin.o - 1e-6) then
      local _, apres = tranche_dans_zone(z, p)
      if apres then plan.fin = { o = p.o, coup = p.coup } end
    end
  end
  local borne = z.d.borne or z.d.orig
  if borne and (not plan.fin or plan.fin.o > borne - 1e-6) then
    plan.fin = { o = borne, coup = plan.fin and plan.fin.o < borne + 1e-6 and plan.fin.coup or nil, bord = z.d.borne and true }
  end
  if not plan.fin then
    plan.fin = { o = z.d.orig or ob - marge }
    if der then plan.fin.o = max(plan.fin.o, der.fin + 0.02) end
  end
  if z.d.coupe and plan.fin.coup then                        -- ce coup est celui de l'item d'après : il le suit
    for _, p in ipairs(tranches) do
      if p.tete and abs(p.o - borne) < 0.02 and p.o > plan.fin.o then plan.fin.d = p.d end
    end
  end
  -- même limite vis-à-vis de ce qui suit et ne bouge pas, en remontant si besoin
  local do_, dd, ff = plan.fin.o, nil, fondu
  do
    local deb = -huge
    for _, p in ipairs(tranches) do
      if p.o <= do_ + 1e-6 and p.o >= deb then
        deb = p.o
        dd = not (plan.fin.bord and p.o < do_ - 0.1) and p.d or nil      -- rien derrière l'item : pas de limite
        ff = abs(p.o - do_) < 1e-6 and max(fondu, p.fondu or 0) or fondu
      end
    end
    dd = plan.fin.d or dd
  end
  for k = dd and #plan.coupes or 0, 1, -1 do
    local c = plan.coupes[k]
    local place = do_ - c.fin
    local d2 = max(dd - max(0, place - ff - 0.012), min(dd + max(0, place - APRES_COUP), c.d))
    ff = fondu
    if abs(d2 - c.d) < 1e-6 then break end
    plan.doutes[#plan.doutes + 1] = { t = c.coup + d2, txt = "bord de passage, à recaler avec la suite" }
    c.d = floor(d2 * sr + 0.5) / sr
    do_, dd = c.o, c.d
  end
  return plan
end

-- Plans de tous les passages choisis, et leurs chiffres réunis
local function faire_plans(zones)
  for _, l in ipairs(lignes) do l.n = nil end
  local ctx, t = contexte(), { n = 0, bouges = 0, places = 0, somme = 0, maxi = 0, derive = 0, coupes = 0, doutes = 0 }
  local av = {}
  for _, l in ipairs(lignes) do if l.det ~= "non" then l.n = 0 end end
  for i, z in ipairs(zones) do
    local p = faire_plan(z, ctx)
    if not p then
      for _, l in ipairs(lignes) do l.n = nil end
      return nil
    end
    t[i] = p
    for _, k in ipairs({ "n", "bouges", "places", "somme" }) do t[k] = t[k] + p[k] end
    t.derive = max(t.derive, p.derive)
    t.maxi, t.coupes, t.doutes = max(t.maxi, p.maxi), t.coupes + #p.coupes, t.doutes + #p.doutes
    for _, a in ipairs(p.avances) do av[#av + 1] = a end
  end
  table.sort(av)
  t.avance = av[(#av + 1) // 2] or 0
  return t
end

----------------------------------------------------------------------
-- APPLICATION : découpe, déplacement, raccords
----------------------------------------------------------------------
local function regler_fondu(item, entree, manuel, auto, forme)
  local c = entree and "IN" or "OUT"
  R.SetMediaItemInfo_Value(item, "D_FADE" .. c .. "LEN", manuel)
  R.SetMediaItemInfo_Value(item, "D_FADE" .. c .. "LEN_AUTO", max(0, auto))
  R.SetMediaItemInfo_Value(item, "C_FADE" .. c .. "SHAPE", forme)
end

-- plan.coupes vide = restauration. Renvoie les tranches d'avant et d'après (pour les notes MIDI).
local function appliquer_piste(tr, plan, groupe)
  local vieux = lire_piste(tr)
  local z, fondu = plan.z, plan.fondu
  local C = plan.coupes
  local cE = plan.fin
  local function dans_region(p)                  -- le premier coup après le passage reste où il est, même joué avant la barre
    return not (C[1] and p.o >= cE.o - 0.003) and (tranche_dans_zone(z, p))
  end
  local d0 = C[1] and plan.d0 or 0
  local function d_base(o, dehors)               -- décalage hors des nouvelles coupes : inchangé, ou d0 dans la zone
    local d, deb = 0, -huge
    for _, p in ipairs(vieux) do
      if p.o <= o + 1e-6 and p.o >= deb then d, deb = not dehors and dans_region(p) and d0 or p.d, p.o end
    end
    return d
  end
  -- items sélectionnés avant : les tranches du passage le restent, le calage peut être refait aussitôt
  local choisie = false
  for _, p in ipairs(vieux) do
    p.sel = R.IsMediaItemSelected(p.item)
    choisie = choisie or p.sel
  end
  local function d_neuf(o, marge_tete)
    if C[1] and o + marge_tete >= C[1].o and o + marge_tete < cE.o then      -- (commence juste avant la fin : c'est le voisin)
      local d = C[1].d
      for _, c in ipairs(C) do if c.o <= o + marge_tete then d = c.d else break end end
      return d
    end
    return d_base(o)
  end

  -- nouvelle liste de tranches, racine par racine
  local neuf, racines, vu = {}, {}, {}
  for _, p in ipairs(vieux) do if not vu[p.rac] then vu[p.rac] = true; racines[#racines + 1] = p.rac end end
  for _, r in ipairs(racines) do
    local bord = fondu + plan.marge + 0.002
    local tete = r.pieces[1]
    local liste = { { rac = r, tete = true, o = r.rs, d = d_neuf(r.rs, bord), item = tete.item, vieux = tete, fondu = 0 } }
    if abs(liste[1].d - tete.d) < 1e-7 then liste[1].d = tete.d else liste[1].change = true end
    local cand = {}
    for i = 2, #r.pieces do
      local p = r.pieces[i]
      local remplacee = C[1] and p.o >= C[1].o - MEME_COUPE and p.o < cE.o - MEME_COUPE
      if not remplacee then
        if dans_region(p) then cand[#cand + 1] = { o = p.o, coup = p.coup, d = d0, fondu = fondu }
        else cand[#cand + 1] = { o = p.o, coup = p.coup, cible = p.cible, reg = p.reg, lim = p.lim, d = p.d, fondu = p.fondu, garde = p } end
      end
    end
    local function dedans(o) return o > r.rs + bord and o < r.re - fondu - 0.002 end
    if C[1] then
      for _, c in ipairs(C) do if dedans(c.o) then cand[#cand + 1] = { o = c.o, coup = c.coup, cible = c.cible, reg = plan.reg, lim = cE.o, d = c.d, fondu = fondu } end end
      if dedans(cE.o) then
        local deja
        for _, c in ipairs(cand) do if abs(c.o - cE.o) <= MEME_COUPE then deja = true end end
        if not deja then cand[#cand + 1] = { o = cE.o, coup = cE.coup, d = cE.d or d_base(cE.o, true), fondu = fondu } end
      end
    end
    table.sort(cand, function(x, y) return x.o < y.o end)
    local par_o = {}
    for i = 2, #r.pieces do par_o[floor(r.pieces[i].o * 2000 + 0.5)] = r.pieces[i] end
    for _, c in ipairs(cand) do
      local prec = liste[#liste]
      local inutile = abs(c.d - prec.d) < 1e-6 and not (c.garde and (c.cible or not (prec.change or not prec.item)))
      if not inutile then
        c.rac = r
        local k = floor(c.o * 2000 + 0.5)
        local p = c.garde or par_o[k] or par_o[k - 1] or par_o[k + 1]
        if p and not p.pris then p.pris = true; c.item, c.vieux = p.item, p end
        c.change = not c.garde and true or nil
        liste[#liste + 1] = c
      end
    end
    r.liste = liste
    for _, c in ipairs(liste) do neuf[#neuf + 1] = c end
  end

  -- bords : pour chaque raccord, fin de la tranche de gauche et début de celle de droite
  for i, q in ipairs(neuf) do
    local p = neuf[i - 1]
    local meme = p and p.rac == q.rac
    local x0 = p and not meme and p.rac.voie == q.rac.voie and p.rac.re - q.rac.rs
    local touche = meme or (x0 and x0 > -0.0006 and x0 < 0.25)
    q.sale_g = q.change or not q.item
    if p and touche and (p.change or not p.item) then q.sale_g = true end
    if p and touche and p.vieux and q.vieux and p.vieux.suiv ~= q.vieux then q.sale_g = true end
    if touche then
      if q.sale_g then p.sale_d = true end
      local dmin = min(p.d, q.d)
      if meme then
        p.E = q.o + dmin
        q.D = p.E - q.fondu
        q.fin_g, p.fin_d = q.fondu, q.fondu
        if abs(p.d - q.d) < 1e-6 then q.forme_g, p.forme_d = 0, 0 end      -- même son des deux côtés : somme constante
      elseif abs(p.d - q.d) < 1e-7 then
        p.E, q.D = p.rac.re + p.d, q.rac.rs + q.d
      else
        local x = max(x0, 0)
        if x < fondu * 0.5 then x = fondu; q.fin_g, p.fin_d = fondu, fondu end
        local fin = p.rac.re
        if x0 > 0 and x0 <= 0.02 and q.rac.rs - q.rac.ancre > fondu + abs(p.d - q.d) then
          fin, x = q.rac.rs, fondu                            -- fondu enchaîné posé à la coupe : ramené au début de l'item
          q.fin_g, p.fin_d = fondu, fondu
        end
        local function coupee(c, d)                           -- attaque coupée en deux par le bord : elle passe en entier à droite
          if c.o < p.rac.re and c.o >= p.rac.re - fondu - 0.002 and abs(d - q.d) < 1e-7 then
            fin = min(fin, c.o)
            x = fondu; q.fin_g, p.fin_d = fondu, fondu
          end
        end
        for _, c in ipairs(C) do coupee(c, c.d) end
        if C[1] and cE.coup then coupee(cE, q.d) end
        p.E = fin + dmin
        q.D = p.E - x
        -- pas assez d'audio avant le début de l'item : on s'arrête au début du fichier
        local tk = premiere_prise(q.vieux.item)
        local reste = (q.rac.rs - q.rac.ancre)
        if q.rac.rs - (q.D - q.d) > max(0, reste) and tk then q.D = q.rac.rs + q.d - max(0, reste) end
      end
    else
      q.D = q.rac.rs + q.d
      if p and not p.E then p.E = p.rac.re + p.d; if p.change then p.sale_d = true end end
      if p and p.change then p.sale_d = true end
    end
  end
  local der = neuf[#neuf]
  if der then der.E = der.rac.re + der.d; if der.change then der.sale_d = true end end
  -- début d'item si court que le coup suivant le recouvre : il s'efface, la tranche d'avant s'arrête à ce coup
  for i = #neuf, 2, -1 do
    local p, q = neuf[i - 1], neuf[i]
    if q.tete and q.sale_g and q.sale_d and p.sale_d and p.rac.voie == q.rac.voie and q.E < q.D + 0.001 and p.E > q.E then
      p.E, p.fin_d, p.forme_d = q.E, q.fin_d, q.forme_d
      q.D, q.fin_g, q.fin_d = q.E - 0.001, nil, nil
    end
  end
  for i, q in ipairs(neuf) do
    if q.change or not q.item then q.sale_g, q.sale_d = true, true
    elseif q.vieux.suiv ~= (neuf[i + 1] and neuf[i + 1].vieux) then q.sale_d = true end
  end

  -- création des tranches manquantes (par découpe de la précédente), suppression de celles en trop
  for _, r in ipairs(racines) do
    for i, c in ipairs(r.liste) do
      if not c.item then
        -- La coupe se fait à la vraie place du coup dans l'audio, la tranche précédente étant d'abord étendue
        -- jusqu'à la fin de l'item d'origine. (Découpée au-delà de la fin du fichier, une prise devient vide.)
        local avant = r.liste[i - 1].item
        local tk = premiere_prise(avant)
        local pos = R.GetMediaItemInfo_Value(avant, "D_POSITION")
        local dec = pos - R.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS") / R.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE") - r.ancre
        R.SetMediaItemInfo_Value(avant, "D_LENGTH", r.re + dec - pos)
        c.item = R.SplitMediaItem(avant, c.o + dec)
        if not c.item then error("REAPER a refusé de découper un item (piste « " .. nom_piste(tr) .. " »)", 0) end
        local act = R.GetActiveTake(avant)                    -- contrôle : l'audio attendu est bien là
        if act and not prise_vide(act) then
          local fin = R.GetMediaSourceLength(R.GetMediaItemTake_Source(act))
          local ici = R.GetMediaItemTakeInfo_Value(act, "D_STARTOFFS")
                      + (c.o + dec - pos) * R.GetMediaItemTakeInfo_Value(act, "D_PLAYRATE")
          if ici < fin - 0.01 and prise_vide(R.GetActiveTake(c.item)) then
            error("une tranche de « " .. nom_piste(tr) .. " » s'est retrouvée vide", 0)
          end
        end
        r.liste[i - 1].sale_d = true
      end
    end
    for i = 2, #r.pieces do
      if not r.pieces[i].pris then R.DeleteTrackMediaItem(tr, r.pieces[i].item) end
    end
  end

  -- mise en place
  for _, c in ipairs(neuf) do
    if c.sale_g or c.sale_d then
      local it, r = c.item, c.rac
      local tk0 = premiere_prise(it)
      local pos = R.GetMediaItemInfo_Value(it, "D_POSITION")
      local fin = c.sale_d and c.E or pos + R.GetMediaItemInfo_Value(it, "D_LENGTH")
      if c.sale_g then
        -- début aligné sur les échantillons du fichier : la phase entre les micros ne bouge pas
        local sr = freq_source(tk0)
        local D = r.rs + c.d + floor((c.D - c.d - r.rs) * sr + 0.5) / sr
        local ici = pos - (pos - R.GetMediaItemTakeInfo_Value(tk0, "D_STARTOFFS")
                    / R.GetMediaItemTakeInfo_Value(tk0, "D_PLAYRATE") - r.ancre)
        local dO = (D - c.d) - ici
        for t = 0, R.CountTakes(it) - 1 do
          local tk = R.GetTake(it, t)
          if tk then
            R.SetMediaItemTakeInfo_Value(tk, "D_STARTOFFS", R.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS")
              + dO * R.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE"))
          end
        end
        R.SetMediaItemInfo_Value(it, "D_POSITION", D)
        pos = D
        if c.fin_g then regler_fondu(it, true, 0, c.fin_g, c.forme_g or COURBE_FONDU)
        elseif c.tete then regler_fondu(it, true, r.fi, r.fia, r.fis) end
        -- repère d'accroche sur l'attaque : déplacée à la main, la tranche s'aimante sur le coup
        R.SetMediaItemInfo_Value(it, "D_SNAPOFFSET", c.coup and max(0, c.coup + c.d - pos) or 0)
      end
      R.SetMediaItemInfo_Value(it, "D_LENGTH", max(0.001, fin - pos))
      if c.sale_d then
        if c.fin_d then regler_fondu(it, false, 0, c.fin_d, c.forme_d or COURBE_FONDU)
        else regler_fondu(it, false, r.fo, r.foa, r.fos) end
      end
      if c.tete then R.SetMediaItemInfo_Value(it, "I_GROUPID", r.grp)
      elseif c.change then R.SetMediaItemInfo_Value(it, "I_GROUPID", groupe and groupe(c.coup or c.o) or 0) end
      ecrire_etat(c)
    end
  end

  for _, r in ipairs(racines) do
    local parent = false
    for _, c in ipairs(r.liste) do
      local voulu = parent
      if c.vieux then voulu = c.vieux.sel end
      if z.items and choisie and C[1] then
        if c.o >= C[1].o - 0.003 and c.o < cE.o - 0.003 then voulu = true
        elseif not c.vieux and z.d.orig and not z.d.temps and c.o >= cE.o - 0.003 then voulu = false
        elseif not c.vieux and z.d.borne and c.o >= cE.o - 0.003 then voulu = false end
      end
      if R.IsMediaItemSelected(c.item) ~= voulu then R.SetMediaItemSelected(c.item, voulu) end
      parent = voulu
    end
  end
  return vieux, neuf
end

local function verifier(a, b)                     -- ce qui empêcherait un résultat fiable
  for _, l in ipairs(lignes) do
    if not valide(l.piste, "MediaTrack*") then return "Une piste a disparu : clique sur « Prendre les pistes »." end
    if l.genre == "audio" then
      for i = 0, R.CountTrackMediaItems(l.piste) - 1 do
        local it = R.GetTrackMediaItem(l.piste, i)
        local p = R.GetMediaItemInfo_Value(it, "D_POSITION")
        if p < b and p + R.GetMediaItemInfo_Value(it, "D_LENGTH") > a then
          if floor(R.GetMediaItemInfo_Value(it, "C_LOCK")) & 1 == 1 then
            return "« " .. l.nom .. " » : un item est verrouillé dans ce passage."
          end
          for t = 0, R.CountTakes(it) - 1 do
            local tk = R.GetTake(it, t)
            if tk and R.GetTakeNumStretchMarkers(tk) > 0 then
              return "« " .. l.nom .. " » : retire d'abord les stretch markers (Item: Remove all stretch markers)."
            end
            if tk and R.CountTakeEnvelopes(tk) > 0 then
              return "« " .. l.nom .. " » : une prise a une enveloppe. Fais d'abord un glue de l'item."
            end
          end
        end
      end
    end
  end
end

local function premier_groupe()
  local g = 0
  for i = 0, R.CountMediaItems(0) - 1 do g = max(g, R.GetMediaItemInfo_Value(R.GetMediaItem(0, i), "I_GROUPID")) end
  return g
end

local function effacer_marqueurs(z)               -- ceux du passage, jamais ceux des voisins
  local a, b
  local ref = piste_ref()
  for _, p in ipairs(ref and lire_piste(ref) or {}) do
    if tranche_dans_zone(z, p) then a, b = min(a or huge, p.pos), max(b or 0, p.pos + p.len) end
  end
  a, b = a or z.a, b or z.b
  if z.g.ligne then a = max(min(a, z.a), z.g.ligne - 0.05) end
  if z.d.ligne then b = min(max(b, z.b), z.d.ligne + 0.05) end
  for i = R.CountProjectMarkers(0) - 1, 0, -1 do
    local _, reg, pos, _, nom, num = R.EnumProjectMarkers2(0, i)
    if not reg and nom:sub(1, #PREFIXE_MARQ) == PREFIXE_MARQ and pos >= a and pos < b then
      R.DeleteProjectMarker(0, num, false)
    end
  end
end

local function deplacer_notes(piste_midi, avant, apres)
  local de, vers = carte(avant, true), carte(apres)
  for _, tk in ipairs(prises_midi(piste_midi)) do
    local _, nn = R.MIDI_CountEvts(tk)
    local touche
    for k = 0, nn - 1 do
      local ok, sel, muet, p0, p1, can, note, vel = R.MIDI_GetNote(tk, k)
      if ok then
        local t = R.MIDI_GetProjTimeFromPPQPos(tk, p0)
        local o = t - de(t)
        local t2 = o + vers(o)
        if abs(t2 - t) > 5e-5 then
          local n0 = max(0, floor(R.MIDI_GetPPQPosFromProjTime(tk, t2) + 0.5))
          R.MIDI_SetNote(tk, k, sel, muet, n0, n0 + (p1 - p0), can, note, vel, true)
          touche = true
        end
      end
    end
    if touche then R.MIDI_Sort(tk) end
  end
end

-- Applique des plans, un par passage (ou restaure si coupes est vide), sur toutes les pistes, en une seule annulation
local function appliquer(plans, titre)
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local ok, err = pcall(function()
    local groupe
    if S.group == 1 then
      local base, ids, n
      groupe = function(coup)
        base, ids, n = base or premier_groupe(), ids or {}, n or 0
        local k = floor(coup * 5000 + 0.5)
        if not ids[k] then n = n + 1; ids[k] = base + n end
        return ids[k]
      end
    end
    for _, plan in ipairs(plans) do
      if #plan.coupes > 0 then
        plan.reg = memoriser_reglages()
        memoriser_kit()
      end
      effacer_marqueurs(plan.z)
      local etats = {}
      for _, l in ipairs(lignes) do
        if l.genre == "audio" then
          local v, n = appliquer_piste(l.piste, plan, groupe)
          etats[l.piste] = { v, n }
        end
      end
      if S.midi == 1 then
        local ref = piste_ref()
        for _, l in ipairs(lignes) do
          local e = etats[l.genre == "audio" and l.piste or ref]
          if l.midi and e then deplacer_notes(l.midi, e[1], e[2]) end
        end
      end
      if S.marq == 1 then
        for _, x in ipairs(plan.doutes) do
          R.AddProjectMarker2(0, false, x.t, 0, PREFIXE_MARQ .. " " .. x.txt, -1, R.ColorToNative(255, 140, 26) | 0x1000000)
        end
      end
    end
  end)
  R.PreventUIRefresh(-1)
  R.UpdateArrange()
  R.UpdateTimeline()
  R.Undo_EndBlock2(0, "Auto Beat Detective : " .. titre, -1)
  if not ok then                                      -- ne jamais laisser le projet à moitié modifié
    R.Undo_DoUndo2(0)
    error({ txt = "Tout a été annulé, rien n'a changé : " .. tostring(err) .. "." })
  end
  for _, plan in ipairs(plans) do                     -- première attaque redétectée un peu plus tôt : le bord la suit
    local g, c = plan.z.g, plan.coupes[1]
    if g.orig and not g.coupe and c then g.orig = min(g.orig, c.o) end
  end
  choix.sig = empreinte_selection()                   -- même passage tant que l'utilisateur ne choisit pas autre chose
end

local function plans_vides(zones)
  local t = {}
  for i, z in ipairs(zones) do
    local _, ob = bornes(z)
    t[i] = { z = z, coupes = {}, doutes = {}, fin = { o = ob }, fondu = S.fondu / 1000, marge = S.marge / 1000 }
  end
  return t
end

----------------------------------------------------------------------
-- TÂCHES (découpées en petites étapes pour garder la fenêtre vivante)
----------------------------------------------------------------------
local tache, progres, statut, statut_err = nil, 0, "", false
local plan_vu, cle_vue                              -- aperçu du dernier plan
local function dire(txt, err) statut, statut_err = txt, err or false end

local function resume_plan(p)
  local t = ("%d coups : %d déplacés, %d en place"):format(p.n, p.bouges, p.places)
  if p.n > 0 then
    local av = floor(abs(p.avance) * 1000 + 0.5)
    t = t .. (" (moy. %.0f ms, max %.0f ms)"):format(p.somme / p.n * 1000, p.maxi * 1000)
    if av >= 5 then t = t .. (" - batteur %d ms en %s"):format(av, p.avance < 0 and "avance" or "retard") end
    if p.derive > 0.02 then t = t .. (" - dérive rattrapée : %s"):format(p.derive < 1 and ("%d ms"):format(floor(p.derive * 1000 + 0.5)) or ("%.1f s"):format(p.derive)) end
  end
  return t
end

local function nom_reglages(r)
  return GRILLES[r.grille][1] .. ", force " .. floor(r.force) .. " %"
end

-- Que sait-on du passage choisi ? S'il a déjà été calé, ses réglages reviennent dans la fenêtre (rappeler).
local info, info_alerte = "", false
local function lire_passage(rappeler)
  info, info_alerte = "", false
  local ref = piste_ref()
  if not ref or #choix.zones == 0 then return end
  local n, liste, cales, libres = {}, {}, 0, 0
  for _, p in ipairs(lire_piste(ref)) do
    if p.cible then
      for _, z in ipairs(choix.zones) do
        if tranche_dans_zone(z, p) then
          cales = cales + 1
          if p.reg then
            if not n[p.reg] then n[p.reg] = 0; liste[#liste + 1] = p.reg end
            n[p.reg] = n[p.reg] + 1
          else libres = libres + 1 end
          break
        end
      end
    end
  end
  if cales == 0 then return end
  table.sort(liste, function(x, y) return n[x] > n[y] or (n[x] == n[y] and x < y) end)
  local connus = {}
  for _, k in ipairs(liste) do
    local r = lire_reglages(k)
    if r then connus[#connus + 1] = r end
  end
  if #connus == 0 then info = "Passage déjà calé."
  elseif #connus == 1 and libres == 0 then
    local change = rappeler and rappeler_reglages(connus[1])
    info = "Passage calé en " .. nom_reglages(connus[1]) .. (change and " : ses réglages sont rappelés ci-dessous." or ".")
  else
    local noms, vus = {}, {}
    for _, r in ipairs(connus) do
      local t = nom_reglages(r)
      if not vus[t] then vus[t] = true; noms[#noms + 1] = t end
    end
    info = ("Plusieurs réglages ici (%s%s) : « Caler » les remplace tous."):format(table.concat(noms, " ; ", 1, min(3, #noms)),
      #noms > 3 and " ; ..." or "")
    info_alerte = true
  end
end
zone_nouvelle = function()
  if not tache then dire("") end
  lire_passage(true)
end

-- Analyse ce qui manque pour traiter les passages. L'audio déjà calé ne se relit pas tel quel : dans un passage, il est
-- d'abord remis à l'original ; autour, il est ignoré (les voisins ne sont pas touchés).
local function preparer(zones)
  local a_faire = hors(function()
    local remettre = {}
    for _, z in ipairs(zones) do
      local a, b = bornes(z)
      local oui
      for _, l in ipairs(lignes) do
        if l.det == "audio" then
          local zs, tranches = zones_valables(l)
          for _, t in ipairs(trous(zs, a, b)) do oui = oui or audio_decale(tranches, t[1], t[2]) end
        end
      end
      if oui then remettre[#remettre + 1] = z end
    end
    if #remettre > 0 then appliquer(plans_vides(remettre), "retour à l'original avant analyse") end
    local res = {}
    for _, l in ipairs(lignes) do
      if l.det == "audio" then
        local zs, tranches = zones_valables(l)
        local faits = {}
        for _, z in ipairs(zs) do faits[#faits + 1] = z end
        for _, z in ipairs(zones) do
          local a, b = bornes(z)
          for _, t in ipairs(trous(faits, a - MARGE, b + MARGE)) do
            local u, v = t[1], t[2]
            if u < a and audio_decale(tranches, u, min(v, a)) then u = a end
            if v > b and audio_decale(tranches, max(u, b), v) then v = b end
            local joue = #zs == 0                                -- déjà analysée ailleurs : un bout sans audio n'a rien à dire
            for _, p in ipairs(joue and {} or tranches) do joue = joue or p.rac.rs < v + 0.05 and p.rac.re > u - 0.05 end
            if v - u > 0.001 and not joue then
              l.zones[#l.zones + 1] = { a = u, b = v, cands = {}, sig = signature(tranches, u, v) }
            elseif v - u > 0.001 then
              res[#res + 1] = { l = l, a = u, b = v }
              faits[#faits + 1] = { a = u, b = v }
              table.sort(faits, function(x, y) return x.a < y.a end)
            end
          end
        end
      end
    end
    return res
  end)
  local dernier = R.time_precise()
  for i, x in ipairs(a_faire) do
    dire("Analyse de « " .. x.l.nom .. " »...")
    analyser(x.l, x.a, x.b, function(f)
      progres = (i - 1 + f) / #a_faire
      if R.time_precise() - dernier > 0.04 then coroutine.yield(); dernier = R.time_precise() end
    end)
  end
end

local function lancer(fn)
  if tache then return end
  progres = 0
  tache = coroutine.create(fn)
end

-- Fait avancer la tâche jusqu'à sa prochaine pause, en exécutant ici ce qu'elle confie à la boucle principale
local function avancer_tache()
  local r = table.pack(coroutine.resume(tache))
  while r[1] and type(r[2]) == "function" and coroutine.status(tache) ~= "dead" do
    r = table.pack(coroutine.resume(tache, pcall(r[2])))
  end
  if not r[1] then
    local e = r[2]
    if type(e) == "table" then dire(e.txt, true)
    else
      dire("Erreur : " .. tostring(e), true)
      R.ShowConsoleMsg(TITRE .. " : " .. debug.traceback(tache, tostring(e)) .. "\n")
    end
  end
  if coroutine.status(tache) == "dead" then tache = nil end
end

local function zones_ou_erreur()
  if #lignes == 0 then dire("Sélectionne les items de toute la batterie, puis « Prendre les pistes ».", true) return end
  local zones = zones_choisies(true)
  if #zones == 0 then dire(choix.pourquoi or "Rien à traiter.", true) return end
  for _, z in ipairs(zones) do
    local pb = verifier(z.a - 0.05, z.b + VOISIN)
    if pb then dire(pb, true) return end
  end
  return zones
end

local function detection_active()
  for _, l in ipairs(lignes) do if l.det ~= "non" then return true end end
  dire("Choisis au moins une piste de détection (kick, caisse claire...).", true)
end

local function combien(zones) return #zones > 1 and (" %d passages."):format(#zones) or "" end

-- Morceau à tempo fixe : l'écart se compte en secondes, un calage partiel au départ n'aurait pas de raccord possible
local function obstacle_tempo(zones)
  local ref = piste_ref()
  local tranches = ref and lire_piste(ref) or {}
  local function calees(b, mini)
    for _, p in ipairs(tranches) do
      if p.cible and p.coup > b.n[1][1] - 0.03 and p.coup < b.n[#b.n][1] + 0.03 and abs(p.d) >= mini then return true end
    end
  end
  for _, z in ipairs(zones) do
    local oa, ob = bornes(z)
    for _, b in ipairs(battues()) do
      local t1, t2, derive = b.n[1][1], b.n[#b.n][1], 0
      for _, x in ipairs(b.n) do derive = max(derive, abs(a_tempo_fixe(x[1]) - x[1])) end
      if t1 < ob and t2 > oa and derive > 0.05 and (oa > t1 + 0.05 or ob < t2 - 0.05) and not calees(b, 0) then
        return "Tempo fixe : cale d'abord tout le morceau où le tempo a été détecté. Ensuite, tu pourras reprendre des passages."
      end
    end
    for _, b in ipairs(battues().perdues) do
      if b.pourquoi == "grille" and b.n[1][1] < ob and b.n[#b.n][1] > oa and calees(b, DECALAGE_MAX) then
        return "La grille de ce morceau a changé depuis son calage à tempo fixe : sélectionne-le en entier et relance « Détecter le tempo »."
      end
    end
  end
end

local function caler()
  local zones = hors(zones_ou_erreur)
  if not zones or not hors(detection_active) then return end
  local pb = hors(function() return obstacle_tempo(zones) end)
  if pb then dire(pb, true) return end
  preparer(zones)
  hors(function()
    local p = faire_plans(zones)
    if not p then dire("Analyse incomplète : relance « Analyser ».", true) return end
    if p.n == 0 then dire("Aucun coup détecté dans ce passage : baisse le seuil ou change de piste.", true) return end
    local np = 0
    for _, l in ipairs(lignes) do if l.genre == "audio" then np = np + 1 end end
    if p.coupes * np > 20000 and R.ShowMessageBox(("%d tranches sur %d pistes, soit %d items : REAPER risque de ramer et "
        .. "le projet de devenir très lourd.\n\nMieux vaut sélectionner un seul morceau à la fois. Continuer quand même ?")
        :format(p.coupes, np, p.coupes * np), TITRE, 4) ~= 6 then
      dire("Rien n'a changé. Sélectionne un seul morceau, puis « Caler ».")
      return
    end
    appliquer(p, "calage " .. GRILLES[S.grille][1])
    dire("Calé." .. combien(zones) .. " " .. resume_plan(p) .. (p.doutes > 0 and (". À vérifier : %d"):format(p.doutes) or "") .. ".")
    plan_vu, cle_vue = p, nil
    lire_passage(false)
  end)
end

local function restaurer_ici()
  local zones = zones_ou_erreur()
  if not zones then return end
  for _, p in ipairs(piste_ref() and lire_piste(piste_ref()) or {}) do
    for _, z in ipairs(zones) do
      local q = p.suiv
      if q and tranche_dans_zone(z, p) ~= tranche_dans_zone(z, q) and abs((tranche_dans_zone(z, p) and q or p).d) > DECALAGE_MAX then
        dire("Ce morceau est ramené à tempo fixe : sélectionne-le en entier pour le restaurer.", true) return
      end
    end
  end
  appliquer(plans_vides(zones), "prise d'origine")
  local ref, ecart = piste_ref(), 0                     -- voisins toujours calés : le raccord peut s'entendre
  for _, p in ipairs(ref and lire_piste(ref) or {}) do
    local q = p.suiv
    for _, z in ipairs(zones) do
      if q and tranche_dans_zone(z, p) ~= tranche_dans_zone(z, q) then ecart = max(ecart, abs(p.d - q.d)) end
    end
  end
  dire("Prise d'origine remise sur " .. (#zones > 1 and #zones .. " passages." or "ce passage.")
    .. (ecart > 0.010 and (" Les voisins restent calés (écart de %d ms) : écoute les raccords."):format(floor(ecart * 1000 + 0.5)) or ""))
  lire_passage(false)
end
local function restaurer() hors(restaurer_ici) end

local function lancer_analyse()
  local zones = hors(zones_ou_erreur)
  if not zones or not hors(detection_active) then return end
  preparer(zones)
  local p = hors(function() return faire_plans(zones) end)
  plan_vu, cle_vue = p, nil
  dire(p and ("Analysé." .. combien(zones) .. " " .. resume_plan(p) .. (p.doutes > 0 and (". À vérifier : %d"):format(p.doutes) or "") .. ".") or "")
end

local function tout_selectionner()
  for _, l in ipairs(lignes) do
    for i = 0, R.CountTrackMediaItems(l.piste) - 1 do R.SetMediaItemSelected(R.GetTrackMediaItem(l.piste, i), true) end
  end
  R.UpdateArrange()
end

----------------------------------------------------------------------
-- GRILLE DE REAPER : repères de tempo posés sur la batterie. Rien d'autre ne bouge : ni l'audio, ni le MIDI, ni les
-- marqueurs, ni la grille avant et après le passage.
----------------------------------------------------------------------
local function accents(t, nouveau)                     -- motif du métronome de la mesure à l'instant t
  if not R.TimeMap_GetMetronomePattern then return nil end
  local ok, _, m = pcall(R.TimeMap_GetMetronomePattern, 0, t + 1e-4, nouveau and "SET:" .. nouveau or "EXTENDED")
  return ok and m ~= "" and m or nil
end

local function lire_carte()
  local t = {}
  for i = 0, R.CountTempoTimeSigMarkers(0) - 1 do
    local ok, pos, _, _, bpm, num, den, lin = R.GetTempoTimeSigMarker(0, i)
    if ok then
      local m = { t = pos, bpm = bpm, num = num > 0 and num or nil, den = den, lin = lin,
                  drap = R.GetSetTempoTimeSigMarkerFlag(0, i, 0, false) }
      if m.num then m.motif = accents(pos) end
      t[#t + 1] = m
    end
  end
  return t
end

local function empreinte_carte()
  local t = {}
  for i, m in ipairs(lire_carte()) do t[i] = ("%.6f:%.5f:%d"):format(m.t, m.bpm, m.num or 0) end
  return table.concat(t, ";")
end

-- Remplace tous les repères à partir de l'instant a par ceux de la liste (dans l'ordre du temps : aucun repère n'est
-- ajouté avant un autre, qui glisserait)
local function ecrire_carte(a, liste)
  for i = R.CountTempoTimeSigMarkers(0) - 1, 0, -1 do
    local _, t = R.GetTempoTimeSigMarker(0, i)
    if t >= a - 1e-7 then R.DeleteTempoTimeSigMarker(0, i) end
  end
  for _, m in ipairs(liste) do
    -- une signature se cale d'office sur la barre suivante : tempo seul d'abord, puis « mesure incomplète avant »
    -- autorisée, puis la signature
    R.SetTempoTimeSigMarker(0, -1, m.t, -1, -1, m.bpm, 0, 0, m.lin or false)
    local i = R.CountTempoTimeSigMarkers(0) - 1
    if m.num then
      R.GetSetTempoTimeSigMarkerFlag(0, i, 4, true)
      R.SetTempoTimeSigMarker(0, i, m.t, -1, -1, m.bpm, m.num, m.den, m.lin or false)
      R.GetSetTempoTimeSigMarkerFlag(0, i, m.drap or 5, true)
      if m.motif and accents(m.t) ~= m.motif then accents(m.t, m.motif) end
    elseif m.drap and m.drap ~= 0 then R.GetSetTempoTimeSigMarkerFlag(0, i, m.drap, true) end
  end
end

local function notes_midi(tk)                          -- tous les événements d'une prise, en temps du projet
  local ok, buf = R.MIDI_GetAllEvts(tk, "")
  if not ok then return nil end
  local evts, pos, ppq = {}, 1, 0
  while pos < #buf do
    local dec, drap, msg
    dec, drap, msg, pos = string.unpack("i4Bs4", buf, pos)
    ppq = ppq + dec
    evts[#evts + 1] = { t = R.MIDI_GetProjTimeFromPPQPos(tk, ppq), ppq = ppq, drap = drap, msg = msg }
  end
  return evts
end

local function remettre_notes(tk, evts)
  local bouge, res, prec = false, {}, 0
  for i, e in ipairs(evts) do
    local p = max(prec, floor(R.MIDI_GetPPQPosFromProjTime(tk, e.t) + 0.5))
    bouge = bouge or p ~= e.ppq
    res[i] = string.pack("i4Bs4", p - prec, e.drap, e.msg)
    prec = p
  end
  if bouge then R.MIDI_SetAllEvts(tk, table.concat(res)) end
end

-- Exécute f (qui change le tempo à partir de a) puis remet tout ce que REAPER aurait déplacé ou étiré.
-- Renvoie le nombre d'items qui n'ont pas pu être remis en place.
local function sans_rien_bouger(a, f)
  local CLES = { "D_POSITION", "D_LENGTH", "D_FADEINLEN", "D_FADEOUTLEN", "D_FADEINLEN_AUTO", "D_FADEOUTLEN_AUTO", "D_SNAPOFFSET" }
  local pistes, items, marq = {}, {}, {}
  for i = -1, R.CountTracks(0) - 1 do
    local tr = i < 0 and R.GetMasterTrack(0) or R.GetTrack(0, i)
    pistes[#pistes + 1] = { tr = tr, mode = R.GetMediaTrackInfo_Value(tr, "C_BEATATTACHMODE") }
  end
  for i = 0, R.CountMediaItems(0) - 1 do
    local it = R.GetMediaItem(0, i)
    local x = { it = it, mode = R.GetMediaItemInfo_Value(it, "C_BEATATTACHMODE"), prises = {} }
    for _, k in ipairs(CLES) do x[k] = R.GetMediaItemInfo_Value(it, k) end
    for t = 0, R.CountTakes(it) - 1 do
      local tk = R.GetTake(it, t)
      if tk then
        local midi = R.TakeIsMIDI(tk) and x.D_POSITION + x.D_LENGTH > a
        x.prises[#x.prises + 1] = { tk = tk, v = R.GetMediaItemTakeInfo_Value(tk, "D_PLAYRATE"), notes = midi and notes_midi(tk) or nil }
      end
    end
    items[i + 1] = x
  end
  for i = 0, R.CountProjectMarkers(0) - 1 do
    local _, reg, pos, fin, nom, num, coul = R.EnumProjectMarkers3(0, i)
    marq[i + 1] = { reg, pos, fin, nom, num, coul }
  end
  local sa, sb = R.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  local ba, bb = R.GetSet_LoopTimeRange2(0, false, true, 0, 0, false)
  local cur = R.GetCursorPositionEx(0)
  for _, x in ipairs(pistes) do R.SetMediaTrackInfo_Value(x.tr, "C_BEATATTACHMODE", 0) end
  for _, x in ipairs(items) do R.SetMediaItemInfo_Value(x.it, "C_BEATATTACHMODE", 0) end

  local ok, err = pcall(f)

  for _, x in ipairs(items) do
    for _, p in ipairs(x.prises) do
      if abs(R.GetMediaItemTakeInfo_Value(p.tk, "D_PLAYRATE") - p.v) > 1e-9 then R.SetMediaItemTakeInfo_Value(p.tk, "D_PLAYRATE", p.v) end
    end
    local function remettre()
      for _, k in ipairs(CLES) do
        if abs(R.GetMediaItemInfo_Value(x.it, k) - x[k]) > 1e-9 then R.SetMediaItemInfo_Value(x.it, k, x[k]) end
      end
    end
    remettre()
    for _, p in ipairs(x.prises) do if p.notes then remettre_notes(p.tk, p.notes); remettre() end end
  end
  for _, x in ipairs(items) do R.SetMediaItemInfo_Value(x.it, "C_BEATATTACHMODE", x.mode) end
  for _, x in ipairs(pistes) do R.SetMediaTrackInfo_Value(x.tr, "C_BEATATTACHMODE", x.mode) end
  local retouche = false
  for i, m in ipairs(marq) do
    local _, _, pos, fin = R.EnumProjectMarkers3(0, i - 1)
    if abs(pos - m[2]) > 1e-7 or (m[1] and abs(fin - m[3]) > 1e-7) then
      R.SetProjectMarkerByIndex2(0, i - 1, m[1], m[2], m[3], m[5], m[4], m[6], 2)      -- 2 : sans retrier à chaque fois
      retouche = true
    end
  end
  if retouche then R.SetProjectMarkerByIndex2(0, -1, false, 0, 0, 0, "", 0, 2) end
  R.GetSet_LoopTimeRange2(0, true, false, sa, sb, false)
  R.GetSet_LoopTimeRange2(0, true, true, ba, bb, false)
  if abs(R.GetCursorPositionEx(0) - cur) > 1e-7 then R.SetEditCurPos2(0, cur, false, false) end
  if not ok then error(err, 0) end
  local rates = 0
  for _, x in ipairs(items) do
    if abs(R.GetMediaItemInfo_Value(x.it, "D_POSITION") - x.D_POSITION) > 1e-6
      or abs(R.GetMediaItemInfo_Value(x.it, "D_LENGTH") - x.D_LENGTH) > 1e-6 then rates = rates + 1 end
  end
  return rates
end

local battue                                            -- dernière détection : permet les corrections d'un clic

local function barre_a(t)                              -- la barre de mesure la plus proche de t, en temps
  local _, a, b = R.TimeMap_QNToMeasures(0, R.TimeMap2_timeToQN(0, t) + 1e-6)
  a, b = R.TimeMap2_QNToTime(0, a), R.TimeMap2_QNToTime(0, b)
  return abs(a - t) < abs(b - t) and a or b, b
end

local function tempo_a(carte, t)                       -- tempo à l'instant t d'après la grille en place
  local m
  for _, x in ipairs(carte) do if x.t <= t + 1e-6 then m = x end end
  if m and not m.lin then return m.bpm, false end
  return (R.TimeMap2_timeToQN(0, t + 0.001) - R.TimeMap2_timeToQN(0, t)) * 60000, m ~= nil
end

local function poser_grille(titre)
  local B = battue
  local rep = reperes(B)
  while rep and #rep > 0 and rep[1].t < -1e-6 do                       -- levée avant le début du projet : mesure suivante
    local nb = 0
    repeat nb = nb + table.remove(rep, 1).temps until #rep == 0 or nb % S.mesure == 0
  end
  if not rep or #rep == 0 then dire("Passage trop court pour une grille.", true) return end
  for _, r in ipairs(rep) do
    if r.bpm < 20 or r.bpm > 900 then dire("Tempo hors limites : essaie « ÷ 2 » ou « × 2 ».", true) return end
  end
  if rep[1].t < 1e-4 and not rep.fixe then rep[1].t = 0 end
  rep[1].t = max(0, rep[1].t)
  if rep.fixe and abs(rep.allonge) > 0.01 then                       -- tempo choisi à la main : la fin du morceau se déplace
    local bout, place = B.t[#B.t], B.limite and B.limite - B.t[#B.t] - 0.05 or huge
    if rep.allonge > 0 then
      for _, l in ipairs(lignes) do
        for _, p in ipairs(l.genre == "audio" and lire_piste(l.piste) or {}) do
          if p.tete and p.rac.rs > bout + 0.3 then place = min(place, p.pos - bout - 0.5) end
        end
      end
    end
    if abs(rep.allonge) > place then
      dire(("À ce tempo, le morceau finirait %.1f s plus %s et il n'y a pas la place jusqu'à la suite. Rien n'a changé."):format(abs(rep.allonge),
        rep.allonge > 0 and "tard" or "tôt"), true)
      return false
    end
  end
  local refaire = B.avant and B.empreinte == empreinte_carte()       -- correction : repart de la grille d'avant
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local ok, err = pcall(function()
    local debut = min(rep[1].t, refaire and B.avant.debut or huge)
    local rates = sans_rien_bouger(debut, function()
      if refaire then
        local l = {}
        for _, m in ipairs(B.avant) do if m.t >= B.avant.debut - 1e-7 then l[#l + 1] = m end end
        ecrire_carte(B.avant.debut, l)
      end
      local avant = lire_carte()
      avant.debut = rep[1].t
      -- après le passage, l'ancienne grille reprend à sa première barre, si quelque chose s'y trouve
      local liste, reprise = {}, nil
      for i, r in ipairs(rep) do liste[i] = { t = r.t, bpm = r.bpm } end
      liste[1].num, liste[1].den = S.mesure, 4
      local suite = #avant > 0 and avant[#avant].t > rep.fin
      for i = 0, R.CountMediaItems(0) - 1 do
        suite = suite or R.GetMediaItemInfo_Value(R.GetMediaItem(0, i), "D_POSITION") > rep.fin - 0.05
      end
      if suite then
        local duree = (rep.fin - rep[1].t) / rep.mesures
        local _, t = barre_a(rep.fin)
        if t - rep.fin < 0.25 * duree then _, t = barre_a(t) end
        local num, den = R.TimeMap_GetTimeSigAtTime(0, t + 1e-4)
        local bpm, lin = tempo_a(avant, t)
        reprise = { t = t, bpm = bpm, num = num, den = den, lin = lin, drap = 5, motif = accents(t) }
        liste[#liste + 1] = reprise
        for _, m in ipairs(avant) do
          if m.t > t + 1e-6 then liste[#liste + 1] = m
          elseif m.t > t - 1e-6 and m.num then reprise.drap = (m.drap or 1) | 5 end
        end
      end
      local zero = avant[1] and avant[1].t < rep[1].t - 1e-6
      if not zero and rep[1].t > 1e-6 then                            -- aucun repère avant : fige le tempo du projet
        local num, den = R.TimeMap_GetTimeSigAtTime(0, 0)
        local bpm = tempo_a({}, 0)
        ecrire_carte(0, { { t = 0, bpm = bpm, num = num, den = den, drap = 1 } })
      end
      ecrire_carte(rep[1].t, liste)
      -- vérifie le résultat dans REAPER : chaque barre prévue tombe à sa place, la suite aussi
      local nb = 0
      for _, r in ipairs(rep) do
        if nb % S.mesure == 0 and abs(barre_a(r.t) - r.t) > 0.001 then
          error({ txt = ("REAPER n'a pas accepté la grille (barre à %.2f s). Rien n'a changé."):format(r.t) })
        end
        nb = nb + r.temps
      end
      for i = 1, rep.fixe and 3 or 0 do
        local t = rep[1].t + floor(rep.mesures * i / 4) * rep.pas
        if abs(barre_a(t) - t) > 0.001 then error({ txt = ("REAPER n'a pas accepté la grille (barre à %.2f s). Rien n'a changé."):format(t) }) end
      end
      if reprise and abs(barre_a(reprise.t) - reprise.t) > 0.001 then
        error({ txt = "La grille de la suite du projet aurait bougé. Rien n'a changé." })
      end
      B.avant = avant
    end)
    if rates > 0 then error({ txt = rates .. " items auraient bougé. Rien n'a changé." }) end
    garder_battue(B.t[1], B.t[#B.t], rep[1].t, rep[1].bpm, rep.fin, rep.noeuds)
  end)
  R.PreventUIRefresh(-1)
  R.UpdateTimeline()
  R.UpdateArrange()
  R.Undo_EndBlock2(0, "Auto Beat Detective : " .. titre, -1)
  if not ok then
    R.Undo_DoUndo2(0)
    oublier_battues()
    battue = nil
    error(type(err) == "table" and err or { txt = "Tout a été annulé, rien n'a changé : " .. tostring(err) .. "." })
  end
  B.empreinte, B.rep = empreinte_carte(), rep
  cle_vue = nil
  choix.sig = nil                                                    -- bords du passage à relire avec la nouvelle grille
  local cale, accord = false, true
  local ref = piste_ref()
  for _, p in ipairs(ref and lire_piste(ref) or {}) do
    if p.cible and p.coup > B.t[1] - 0.03 and p.coup < B.t[#B.t] + 0.03 then
      cale = true
      accord = accord and abs(a_tempo_fixe(p.coup) - p.coup - p.d) < 0.15
    end
  end
  local suite = B.nets / B.n < 0.6 and "Pulsation peu nette : vérifie bien au métronome."
  if rep.fixe then
    local autres, pris = 0, {}
    for _, l in ipairs(lignes) do pris[l.piste] = true; if l.midi then pris[l.midi] = true end end
    for i = 0, R.CountTracks(0) - 1 do
      local tr = R.GetTrack(0, i)
      for k = 0, pris[tr] and -1 or R.CountTrackMediaItems(tr) - 1 do
        local it = R.GetTrackMediaItem(tr, k)
        local p = R.GetMediaItemInfo_Value(it, "D_POSITION")
        local tk = R.GetActiveTake(it)
        if tk and not R.TakeIsMIDI(tk) and p < B.t[#B.t] and p + R.GetMediaItemInfo_Value(it, "D_LENGTH") > B.t[1] then autres = autres + 1 break end
      end
    end
    suite = suite or (cale and accord and "La batterie calée est toujours dessus."
      or cale and "Le tempo a changé : reclique sur « Caler »." or "Clique sur « Caler », puis vérifie au métronome.")
    if autres > 0 and rep.ecart > 0.02 then suite = suite .. (" %d autre%s piste%s audio ne suivr%s pas."):format(autres,
      autres > 1 and "s" or "", autres > 1 and "s" or "", autres > 1 and "ont" or "a") end
    dire(("Grille régulière posée à %.2f BPM, %d mesures%s. %s"):format(rep.moyen, rep.mesures,
      B.trous > 0 and (", %d trou%s sans batterie"):format(B.trous, B.trous > 1 and "s" or "") or "", suite))
    return true
  end
  dire(("Grille posée : %d BPM en moyenne (%d à %d), %d mesures%s. %s"):format(floor(rep.moyen + 0.5), floor(rep.mn + 0.5),
    floor(rep.mx + 0.5), rep.mesures, B.trous > 0 and (", %d trou%s sans batterie"):format(B.trous, B.trous > 1 and "s" or "") or "",
    suite or cale and "Ce passage était déjà calé : reclique sur « Caler »." or "Vérifie au métronome, puis « Caler »."))
  return true
end

local function coups_tempo(z)                          -- coups de toutes les pistes de détection, regroupés
  local oa, ob = bornes(z)
  local tous, res = {}, {}
  for _, l in ipairs(lignes) do
    if l.det ~= "non" then
      for _, c in ipairs(l.det == "midi" and coups_midi(l, oa, ob) or coups_audio(l)) do
        if c.t >= oa - 0.02 and c.t < ob and c.rel >= l.seuil then tous[#tous + 1] = { t = c.t, rel = c.rel, role = l.role } end
      end
    end
  end
  table.sort(tous, function(x, y) return x.t < y.t end)
  for _, c in ipairs(tous) do
    local g = res[#res]
    if not g or c.t - g.t0 > 0.025 then
      g = { t = c.t, t0 = c.t, rel = c.rel }
      res[#res + 1] = g
    elseif c.rel > g.rel then g.t, g.rel = c.t, c.rel end
    local cle = c.role == "kick" and "kick" or c.role == "snare" and "caisse"
    if cle then g[cle] = max(g[cle] or 0, 10 ^ (c.rel / 20)) end
  end
  for _, g in ipairs(res) do g.p = max(0.15, min(1, 1 + g.rel / PULSE.dyn)) end
  return res
end

local function detecter_tempo()
  local zones = hors(zones_ou_erreur)
  if not zones or not hors(detection_active) then return end
  if #zones > 1 then dire("Le tempo se cherche sur un seul passage à la fois : sélectionne un seul morceau.", true) return end
  if not hors(function() return R.GetSetTempoTimeSigMarkerFlag ~= nil end) then
    dire("Cette version de REAPER est trop ancienne pour la détection de tempo : mets-la à jour.", true) return
  end
  preparer(zones)
  local coups = hors(function() return coups_tempo(zones[1]) end)
  if #coups < 16 or coups[#coups].t - coups[1].t < 4 then
    dire("Pas assez de coups pour trouver un tempo : choisis un passage plus long ou baisse le seuil.", true) return
  end
  dire("Recherche du tempo...")
  local dernier = R.time_precise()
  local B = lire_battue(coups, function(f)
    progres = f
    if R.time_precise() - dernier > 0.04 then coroutine.yield(); dernier = R.time_precise() end
  end)
  B.limite = hors(function()                                         -- l'audio continue après le passage : place disponible
    local _, ob = bornes(zones[1])
    return not zones[1].d.borne and ob or nil
  end)
  B.trous = 0
  for i = 2, #coups do if coups[i].t - coups[i - 1].t > 2.5 then B.trous = B.trous + 1 end end
  battue = B
  hors(function()
    poser_grille("grille de tempo")
    zones_choisies(true)
    if battue then battue.num = choix.num end
  end)
end

-- Corrections : la grille est réécrite à partir des mêmes coups
local function corriger(f, retenir)                    -- retenir : niveau choisi, pris pour les morceaux suivants
  return function()
    hors(function()
      local B = battue
      if not B then return end
      local avant = { npt = B.npt, un = B.un, ternaire = B.ternaire, duree = B.duree }
      if f(B) == false then return end
      if poser_grille("correction de la grille de tempo") == false then      -- refusée : réglages d'avant
        B.npt, B.un, B.ternaire, B.duree = avant.npt, avant.un, avant.ternaire, avant.duree
        return
      end
      zones_choisies(true)
      if battue then battue.num = choix.num end
      if retenir and battue and battue.rep then S.bpm_vu = floor(battue.rep.moyen + 0.5); sauver_reglages() end
    end)
  end
end
local tempo_double = corriger(function(B) B.npt = B.npt / 2 end, true)
local tempo_moitie = corriger(function(B) B.npt = B.npt * 2 end, true)
local tempo_ternaire = corriger(function(B)
  B.npt = B.ternaire and B.npt / 1.5 or B.npt * 1.5
  B.ternaire = not B.ternaire
end)
local tempo_reecrire = corriger(function() end)
local choisir_tempo = corriger(function(B)
  local ok, v = R.GetUserInputs(TITRE, 1, "Tempo fixe en BPM (vide : moyenne)", ("%.2f"):format(B.rep.moyen))
  if not ok then return false end
  v = v:gsub("%s", ""):gsub(",", ".")
  if v == "" then B.duree = nil return end
  v = tonumber(v)
  local npt, d = B.npt, huge
  for _, x in ipairs(v and v > 0 and { 1, 0.5, 2 } or {}) do              -- double ou moitié : change aussi de niveau
    local e = abs(math.log(60 / (B.duree_moyenne * B.npt * x) / v))
    if e < d - 1e-9 then npt, d = B.npt * x, e end
  end
  if d > 0.18 then
    dire(not v and "Tempo non compris : tape un nombre, par exemple 187 ou 187,5."
      or ("Trop loin du tempo joué (%.1f BPM de moyenne) : la batterie serait méconnaissable."):format(60 / (B.duree_moyenne * B.npt)), true)
    return false
  end
  B.npt, B.duree = npt, 60 / (v * npt)
end)
local premier_temps = corriger(function(B)
  local t = R.GetCursorPositionEx(0)
  local ref = piste_ref()
  if ref then t = t - carte(lire_piste(ref), true)(t) end                -- passage déjà calé : retour à l'instant joué
  if t < B.t[1] - 2 or t > B.t[#B.t] + 2 then
    dire("Place d'abord le curseur de REAPER sur un vrai premier temps, dans le passage.", true) return false
  end
  local fin = B.ternaire and B.npt / 3 or max(0.5, B.npt / 4)            -- au plus près, une double croche
  local g, d
  for i, x in ipairs(B.t) do if x <= t then g = i elseif not d then d = i break end end
  local p = (g and (not d or t - B.t[g] < B.t[d] - t)) and g or d
  local k = B.k[p]                                                       -- un coup est tout près : c'est lui
  if abs(t - B.t[p]) > 0.04 then
    k = k + (t - B.t[p]) * (g and d and B.k[d] > B.k[g] and (B.k[d] - B.k[g]) / (B.t[d] - B.t[g]) or B.f)
  end
  B.un = B.un + floor((k - B.un) / fin + 0.5) * fin
end)

-- pour les tests hors de REAPER
if GVDQ_TEST then
  GVDQ_TEST.api = { S = S, prendre = prendre_selection, caler = caler, restaurer = restaurer, analyser = lancer_analyse,
    lignes = function() return lignes end, statut = function() return statut, statut_err end,
    plan = function() return plan_vu end, lire_piste = lire_piste, tout = tout_selectionner,
    zones = function() return zones_choisies(true), choix.source, choix.pourquoi, info end, pistes = function() return prendre_selection(true) end,
    executer = function(fn) lancer(fn) while tache do avancer_tache() end end, battue = lire_battue, reperes = reperes,
    tempo = detecter_tempo, double = tempo_double, moitie = tempo_moitie, ternaire = tempo_ternaire, premier = premier_temps,
    reecrire = tempo_reecrire, choisir = choisir_tempo, fixe = a_tempo_fixe, origine = temps_origine, battues = battues, en_cours = function() return battue end, carte = lire_carte }
end

----------------------------------------------------------------------
-- INTERFACE
----------------------------------------------------------------------
local W, LIGNE_H, HAUT = 700, 26, 94
local MAX_LIGNES = 12
local defile = 0
local souris = { bas = false, prec = false, clic = false, droit = false, prec_d = false }
local actif                                    -- curseur en cours de glisse

local function hauteur() return HAUT + max(3, min(MAX_LIGNES, #lignes)) * LIGNE_H + 344 end

local function dans(x, y, w, h)
  return gfx.mouse_x >= x and gfx.mouse_x < x + w and gfx.mouse_y >= y and gfx.mouse_y < y + h
end
local function texte(x, y, s, c)
  local v = c or 0.85
  gfx.set(v, v, v, 1); gfx.x, gfx.y = x, y; gfx.drawstr(s)
end
local function ajuste(s, w)
  if gfx.measurestr(s) <= w then return s end
  while #s > 1 and gfx.measurestr(s .. "...") > w do
    s = s:sub(1, (utf8.offset(s, -1) or #s) - 1)
  end
  return s .. "..."
end
local function bouton(x, y, w, h, s, allume, inactif)
  local survol = not inactif and dans(x, y, w, h)
  if inactif then gfx.set(0.17, 0.17, 0.17, 1)
  elseif allume then gfx.set(0.95, 0.55, 0.1, 1)
  elseif survol then gfx.set(0.34, 0.34, 0.34, 1)
  else gfx.set(0.23, 0.23, 0.23, 1) end
  gfx.rect(x, y, w, h, 1)
  if inactif then gfx.set(0.4, 0.4, 0.4, 1) elseif allume then gfx.set(0.08, 0.08, 0.08, 1) else gfx.set(0.92, 0.92, 0.92, 1) end
  local tw, th = gfx.measurestr(s)
  gfx.x, gfx.y = x + floor((w - tw) / 2), y + floor((h - th) / 2)
  gfx.drawstr(s)
  return survol and souris.clic
end
-- curseur : glisser, molette ou clic droit pour la valeur par défaut
local function curseur(id, x, y, w, val, mn, mx, defaut, bipolaire)
  local survol = dans(x, y - 3, w, 20)
  if survol and souris.clic then actif = id end
  local nv = val
  if actif == id and souris.bas then nv = mn + (mx - mn) * max(0, min(1, (gfx.mouse_x - x - 4) / (w - 8))) end
  if survol and souris.clic_d then nv = defaut end
  if survol and gfx.mouse_wheel ~= 0 then nv = val + (gfx.mouse_wheel > 0 and 1 or -1); gfx.mouse_wheel = 0 end
  nv = max(mn, min(mx, floor(nv + 0.5)))
  gfx.set(0.23, 0.23, 0.23, 1); gfx.rect(x, y + 4, w, 6, 1)
  local px = x + 4 + floor((w - 8) * (nv - mn) / (mx - mn))
  local z = bipolaire and x + 4 + floor((w - 8) * (0 - mn) / (mx - mn)) or x
  gfx.set(0.95, 0.55, 0.1, 1); gfx.rect(min(px, z), y + 4, abs(px - z), 6, 1)
  if actif == id or survol then gfx.set(1, 1, 1, 1) else gfx.set(0.85, 0.85, 0.85, 1) end
  gfx.rect(px - 4, y, 8, 14, 1)
  return nv, nv ~= val
end
local function coche(x, y, s, v)
  local w = gfx.measurestr(s) + 24
  gfx.set(0.3, 0.3, 0.3, 1); gfx.rect(x, y + 1, 14, 14, 1)
  if v == 1 then gfx.set(0.95, 0.55, 0.1, 1); gfx.rect(x + 3, y + 4, 8, 8, 1) end
  texte(x + 21, y, s, dans(x, y - 2, w, 20) and 1 or 0.85)
  if dans(x, y - 2, w, 20) and souris.clic then return 1 - v, true end
  return v, false
end

local LIB_DET = { non = "Suit", audio = "Audio", midi = "MIDI" }

local function apercu()                          -- recalcule les chiffres quand un réglage ou le passage change
  if #lignes == 0 or tache or souris.bas then return end
  local zones = zones_choisies()
  if #zones == 0 then
    if plan_vu then
      plan_vu, cle_vue = nil, nil
      for _, l in ipairs(lignes) do l.n = nil end
    end
    return
  end
  local k = { choix.num, S.grille, S.force, S.tol, S.ecart_max, S.hum, S.place, S.fondu, S.marge, S.graine, R.GetProjectStateChangeCount(0) }
  for _, l in ipairs(lignes) do k[#k + 1] = l.det .. l.seuil .. "/" .. #l.zones end
  k = table.concat(k, ";")
  if k == cle_vue then return end
  cle_vue = k
  local ok, p = pcall(faire_plans, zones)
  plan_vu = ok and p or nil
end

local function dessiner()
  gfx.set(0.13, 0.13, 0.13, 1); gfx.rect(0, 0, gfx.w, gfx.h, 1)
  gfx.setfont(1)
  local occupe = tache ~= nil
  if occupe then souris.clic, souris.clic_d = false, false end

  -- passage traité
  local zones = choix.zones
  if #lignes == 0 then
    texte(14, 14, "Sélectionne les items de TOUTE la batterie (overheads et room compris).")
  elseif #zones > 0 then
    local function pos(t) return (R.format_timestr_pos(t, "", 2):gsub("%.00$", "")) end
    local t = #zones > 1 and ("%d passages, de "):format(#zones) or "Passage : "
    texte(14, 14, ajuste(t .. pos(zones[1].va or zones[1].a) .. (#zones > 1 and " à " or " > ") .. pos(zones[#zones].vb or zones[#zones].b) .. " (" .. choix.source .. ")", W - 340))
  else texte(14, 14, ajuste("Aucun passage choisi.", W - 340), 0.6) end
  if info ~= "" and #zones > 0 then
    if info_alerte then gfx.set(1, 0.72, 0.3, 1) else gfx.set(0.6, 0.6, 0.6, 1) end
    gfx.x, gfx.y = 14, 40; gfx.drawstr(ajuste(info, W - 28))
  elseif #lignes > 0 and #zones == 0 then
    texte(14, 40, ajuste(choix.pourquoi or "", W - 28), 0.6)
  end
  if bouton(W - 318, 8, 146, 26, "Tout sélectionner", false, occupe or #lignes == 0) then tout_selectionner() end
  if bouton(W - 164, 8, 150, 26, "Prendre les pistes", false, occupe) then
    if prendre_selection(true) then
      dire(""); cle_vue, choix.sig = nil, nil
      gfx.init("", W, hauteur())
    else dire("Aucun item ni aucune piste sélectionnés.", true) end
  end

  -- pistes
  local y = 68
  texte(14, y, "Piste", 0.6); texte(250, y, "Détection", 0.6); texte(350, y, "Seuil (sous les coups forts)", 0.6); texte(630, y, "Coups", 0.6)
  y = HAUT
  local vis = max(3, min(MAX_LIGNES, #lignes))
  if #lignes > vis and dans(0, HAUT, 340, vis * LIGNE_H) and gfx.mouse_wheel ~= 0 then
    defile = defile - (gfx.mouse_wheel > 0 and 1 or -1); gfx.mouse_wheel = 0
  end
  defile = max(0, min(defile, #lignes - vis))
  for i = 1, vis do
    local l = lignes[i + defile]
    if l then
      local yy = y + (i - 1) * LIGNE_H
      if i % 2 == 1 then gfx.set(0.155, 0.155, 0.155, 1); gfx.rect(8, yy - 2, W - 16, LIGNE_H, 1) end
      texte(14, yy + 3, ajuste(l.nom, 226), l.det == "non" and 0.6 or 0.95)
      if bouton(250, yy, 80, 22, LIB_DET[l.det], l.det ~= "non", occupe) then
        if l.det == "non" then l.det = l.genre == "audio" and "audio" or "midi"
        elseif l.det == "audio" and l.midi then l.det = "midi"
        else l.det = "non" end
        memoriser_ligne(l)
      end
      if l.det ~= "non" then
        local v, ch = curseur("s" .. (i + defile), 350, yy + 4, 190, l.seuil, -50, 0, SEUIL_DEFAUT[l.role] or -24)
        if ch then l.seuil = v; memoriser_ligne(l) end
        texte(552, yy + 3, l.seuil .. " dB")
        texte(630, yy + 3, l.n and tostring(l.n) or "-", l.n and 0.95 or 0.5)
      end
    end
  end
  if #lignes == 0 then texte(14, y + 6, "Aucune piste.", 0.5) end
  y = y + vis * LIGNE_H + 10

  -- grille
  texte(14, y + 5, "Grille")
  for i, g in ipairs(GRILLES) do
    if bouton(90 + (i - 1) * 72, y, 66, 26, g[1], S.grille == i, occupe) then S.grille = i; sauver_reglages() end
  end
  y = y + 40

  -- tempo d'un morceau joué sans click
  local B = battue and battue.rep and battue.num == choix.num and battue
  texte(14, y + 5, "Tempo")
  if bouton(90, y, 150, 26, "Détecter le tempo", false, occupe or #lignes == 0) then lancer(detecter_tempo) end
  local function reecrire() sauver_reglages(); if B then lancer(tempo_reecrire) end end
  if bouton(246, y, 126, 26, "Grille régulière", S.fixe == 1, occupe) then S.fixe = 1 - S.fixe; reecrire() end
  if B then
    texte(384, y + 5, ajuste(B.rep.fixe and ("%s (joué %d à %d), dérive %s"):format(B.duree and "tempo choisi" or "moyenne",
      floor(B.rep.mn + 0.5), floor(B.rep.mx + 0.5), B.rep.ecart < 1 and ("%d ms"):format(floor(B.rep.ecart * 1000 + 0.5)) or ("%.1f s"):format(B.rep.ecart))
      or ("%.1f BPM (%d à %d), %d mesures"):format(B.rep.moyen, floor(B.rep.mn + 0.5), floor(B.rep.mx + 0.5), B.rep.mesures), W - 398))
  else texte(384, y + 5, ajuste(S.fixe == 1 and "Joué sans click : un seul tempo, le moyen." or "Joué sans click : la grille suit le batteur.", W - 398), 0.5) end
  y = y + 30
  local fige = occupe or not B
  if bouton(90, y, 42, 26, "÷ 2", false, fige) then lancer(tempo_moitie) end
  if bouton(138, y, 42, 26, "× 2", false, fige) then lancer(tempo_double) end
  if bouton(186, y, 72, 26, "Ternaire", B and B.ternaire, fige) then lancer(tempo_ternaire) end
  if bouton(264, y, 156, 26, "1er temps au curseur", false, fige) then lancer(premier_temps) end
  if bouton(426, y, 96, 26, "Mesure " .. S.mesure .. "/4", false, occupe) then
    S.mesure = S.mesure % 7 + 1
    if S.mesure == 1 then S.mesure = 2 end
    reecrire()
  end
  if S.fixe == 1 then
    if bouton(528, y, 158, 26, B and ("Tempo : %.2f"):format(B.rep.moyen) or "Tempo : moyen", B and B.duree, fige) then lancer(choisir_tempo) end
  elseif bouton(528, y, 158, 26, "Repère : " .. SUIVIS[S.suivi][1], false, occupe) then
    S.suivi = S.suivi % #SUIVIS + 1
    reecrire()
  end
  y = y + 38

  -- curseurs
  local function reglage(col, lig, id, nom, mn, mx, unite, bip)
    local x, yy = col == 1 and 14 or 364, y + (lig - 1) * 26
    texte(x, yy - 1, nom)
    local v, ch = curseur(id, x + 100, yy, 150, S[id], mn, mx, DEFAUTS[id], bip)
    if ch then S[id] = v; sauver_reglages() end
    texte(x + 260, yy - 1, ((bip and v > 0) and "+" or "") .. v .. unite)
  end
  reglage(1, 1, "force", "Force", 0, 100, " %")
  reglage(1, 2, "tol", "Tolérance", 0, 20, " ms")
  reglage(1, 3, "ecart_max", "Écart max", 10, 80, " %")
  reglage(2, 1, "hum", "Humaniser", 0, 20, " ms")
  reglage(2, 2, "place", "Placement", -20, 20, " ms", true)
  reglage(2, 3, "fondu", "Fondu", 1, 15, " ms")
  reglage(1, 4, "marge", "Marge", 4, 15, " ms")
  texte(364, y + 77, "Marge : gardée intacte avant chaque attaque", 0.5)
  y = y + 110

  local ch
  S.marq, ch = coche(14, y, "Marquer les coups douteux", S.marq); if ch then sauver_reglages() end
  S.group, ch = coche(236, y, "Grouper les tranches", S.group); if ch then sauver_reglages() end
  S.midi, ch = coche(420, y, "Les pistes MIDI suivent", S.midi); if ch then sauver_reglages() end
  y = y + 30

  -- actions
  if bouton(14, y, 200, 34, "Caler", true, occupe) then lancer(caler) end
  if bouton(222, y, 180, 34, "Autre hasard", false, occupe or S.hum == 0) then
    S.graine = S.graine % 9999 + 1; sauver_reglages(); lancer(caler)
  end
  if bouton(410, y, 130, 34, "Restaurer", false, occupe) then lancer(restaurer) end
  if bouton(548, y, 138, 34, "Analyser", false, occupe) then lancer(lancer_analyse) end
  y = y + 44

  local deux = false
  if occupe then
    gfx.set(0.25, 0.25, 0.25, 1); gfx.rect(14, y + 20, W - 28, 6, 1)
    gfx.set(0.95, 0.55, 0.1, 1); gfx.rect(14, y + 20, floor((W - 28) * max(0, min(1, progres))), 6, 1)
  end
  if statut ~= "" then
    if statut_err then gfx.set(1, 0.45, 0.35, 1) else gfx.set(0.8, 0.8, 0.8, 1) end
    local l1, l2 = statut, ""
    while gfx.measurestr(l1) > W - 28 and l1:find(" ", 1, true) do                -- deux lignes au besoin
      local debut, mot = l1:match("^(.*) (%S+)$")
      if not debut then break end
      l1, l2 = debut, mot .. (l2 ~= "" and " " .. l2 or "")
    end
    gfx.x, gfx.y = 14, y; gfx.drawstr(ajuste(l1, W - 28))
    if l2 ~= "" then gfx.x, gfx.y = 14, y + 19; gfx.drawstr(ajuste(l2, W - 28)); deux = true end
  end
  if not occupe and not deux and plan_vu and #lignes > 0 and not statut:find(resume_plan(plan_vu), 1, true) then
    texte(14, y + 19, ajuste("Aperçu : " .. resume_plan(plan_vu) .. (", à vérifier : %d"):format(plan_vu.doutes), W - 28), 0.55)
  end
end

----------------------------------------------------------------------
-- FENÊTRE
----------------------------------------------------------------------
if GVDQ_TEST and not GVDQ_TEST.fenetre then return end

prendre_selection()
local wx = tonumber(R.GetExtState(SECTION, "x")) or 200
local wy = tonumber(R.GetExtState(SECTION, "y")) or 150
gfx.init(TITRE, W, hauteur(), 0, wx, wy)
gfx.setfont(1, "Arial", 15)

-- état « allumé » du bouton de barre d'outils
local _, _, sec, cmd = R.get_action_context()
R.SetToggleCommandState(sec, cmd, 1)
R.RefreshToolbar2(sec, cmd)
R.atexit(function()
  local _, x, y = gfx.dock(-1, 0, 0, 0, 0)
  R.SetExtState(SECTION, "x", tostring(x), true)
  R.SetExtState(SECTION, "y", tostring(y), true)
  R.SetToggleCommandState(sec, cmd, 0)
  R.RefreshToolbar2(sec, cmd)
  gfx.quit()
end)

local function boucle()
  local ch = gfx.getchar()
  if ch == -1 or ch == 27 then return end
  if ch == 32 then R.Main_OnCommand(40044, 0) end                    -- espace : lecture / stop
  if ch == 26 then R.Main_OnCommand(40029, 0) end                    -- Ctrl+Z : annuler

  for _, l in ipairs(lignes) do                                      -- projet changé ou piste supprimée
    if not valide(l.piste, "MediaTrack*") then
      lignes, plan_vu, info, battue = {}, nil, "", nil
      choix.sig, choix.zones = nil, {}
      break
    end
  end

  local g, d = gfx.mouse_cap & 1 == 1, gfx.mouse_cap & 2 == 2
  souris.clic, souris.clic_d = g and not souris.prec, d and not souris.prec_d
  souris.bas, souris.prec, souris.prec_d = g, g, d
  if not g then actif = nil end

  if tache then avancer_tache() end
  apercu()
  dessiner()
  gfx.mouse_wheel = 0
  gfx.update()
  R.defer(boucle)
end

boucle()
