-- @description grindvince_auto_beat_detective : cale une batterie multipiste sur la grille par découpe, sans time-stretch
-- @version 1.3
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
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
--   3. Fais une sélection temporelle sur la section à traiter, choisis la grille, puis « Caler ».
--   Changer un réglage et recliquer sur « Caler » repart toujours de la prise d'origine.
--
--   - Force : 100 % = pile sur la grille ; moins = une partie du placement du batteur est conservée.
--   - Tolérance : les coups déjà à moins de X ms de la grille ne sont pas touchés.
--   - Écart max : le script suit l'avance ou le retard du batteur. Un coup qui s'en écarte de plus de X % d'une
--     case est jugé douteux : il suit le coup précédent et reçoit un marqueur « DQ? ».
--   - Humaniser / Placement : petits écarts au hasard autour de la grille / jeu devant ou au fond du temps.
--   - Raccords : le fondu enchaîné finit avant l'attaque. Un trou est comblé avec la fin de résonance qui
--     précède le coup déplacé, jamais en prolongeant la tranche d'avant (l'attaque d'origine s'entendrait).
--   - Restaurer : remet la prise d'origine sur la sélection temporelle (ou partout sans sélection).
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
local MARGE        = 2.5        -- s, analyse avant et après la section (donne le contexte au suivi du batteur)
local VOISIN       = 0.6        -- s, au plus loin après la section, le coup où le calage s'arrête
-- Suivi du batteur : chaque coup est attribué à une ligne de grille en suivant son avance ou son retard du moment,
-- pas à la ligne la plus proche (à 220 BPM une double croche fait 68 ms, une avance de 40 ms suffit à se tromper).
local SUIVI = {
  portee = 0.110,                -- s, avance ou retard maximal recherché
  gigue  = 0.012,                -- s, imprécision normale d'un coup à l'autre
  derive = 0.018,                -- s par racine de seconde, vitesse à laquelle l'avance ou le retard évolue
  moyen  = 0.040,                -- s, dispersion autour de l'avance moyenne de la section
  meme   = 6,                    -- coût de deux coups sur la même ligne
  rang   = { 0, 0.8, 1.0, 2.2, 3.6 },   -- coût d'une ligne : noire, croche, triolet, double, plus fin
  sur    = 1.0,                  -- en dessous, deux lignes sont presque aussi plausibles : coup douteux
}
local APRES_COUP   = 0.025      -- s, toujours gardées après un coup : son attaque arrive ~10 ms plus tard dans la room
local MEME_COUPE   = 0.015      -- s, une coupe existante aussi proche d'une nouvelle est la même (marge changée)
local DECALAGE_MAX = 0.3        -- s, au-delà un item a été déplacé à la main : il est traité comme un nouvel item
local PREFIXE_MARQ = "DQ?"      -- marqueurs des coups douteux

----------------------------------------------------------------------
-- RÉGLAGES (mémorisés)
----------------------------------------------------------------------
local DEFAUTS = {
  grille = 4, force = 100, tol = 3, ecart_max = 50, hum = 0, place = 0, fondu = 5, marge = 5,
  marq = 1, group = 1, midi = 1, graine = 1,
}
local S = {}
for k, v in pairs(DEFAUTS) do S[k] = tonumber(R.GetExtState(SECTION, k)) or v end
if not GRILLES[S.grille] then S.grille = DEFAUTS.grille end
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
local zone_items              -- { début, fin } des items pris, utilisée sans sélection temporelle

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

local function prendre_selection()
  local vues, prises, a, b = {}, {}, huge, -huge
  local function ajoute(tr)
    if tr and not vues[tr] then vues[tr] = true; prises[#prises + 1] = tr end
  end
  local function borne(it)
    local p = R.GetMediaItemInfo_Value(it, "D_POSITION")
    a, b = min(a, p), max(b, p + R.GetMediaItemInfo_Value(it, "D_LENGTH"))
  end
  local n = R.CountSelectedMediaItems(0)
  if n > 0 then
    for i = 0, n - 1 do
      local it = R.GetSelectedMediaItem(0, i)
      ajoute(R.GetMediaItemTrack(it)); borne(it)
    end
  else
    for i = 0, R.CountTracks(0) - 1 do                  -- pistes sélectionnées et contenu des dossiers
      local tr = R.GetTrack(0, i)
      local p = tr
      while p do
        if R.IsTrackSelected(p) then ajoute(tr) break end
        p = R.GetParentTrack(p)
      end
    end
    for _, tr in ipairs(prises) do
      for i = 0, R.CountTrackMediaItems(tr) - 1 do borne(R.GetTrackMediaItem(tr, i)) end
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
  zone_items = { a, b }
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
           fo = n[10], foa = n[11], fos = n[12], o = n[13], coup = n[14], fondu = n[15], cible = n[16] }   -- o = nil : tête
end

local function ecrire_etat(p)
  local r = p.rac
  local function f(x) return ("%.12g"):format(x) end
  R.GetSetMediaItemInfo_String(p.item, ITEM_KEY, table.concat({ "2", r.id, ("%.12f"):format(r.ancre),
    ("%.12f"):format(r.rs), ("%.12f"):format(r.re), f(r.grp), f(r.fi), f(r.fia), f(r.fis), f(r.fo), f(r.foa), f(r.fos),
    p.tete and "H" or ("%.12f"):format(p.o), p.coup and ("%.12f"):format(p.coup) or "H", f(p.fondu or 0),
    p.cible and ("%.12f"):format(p.cible) or "H" }, "|"), true)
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
      if e and abs(ancre - e.ancre) > DECALAGE_MAX then e = nil end
      local p = { item = item, pos = pos, len = len }
      if e then
        p.d = ancre - e.ancre
        if abs(p.d) < 1e-7 then p.d = 0 end
        p.o, p.coup, p.fondu, p.cible = e.o, e.coup, e.fondu, e.cible
        local r = par_id[e.id]
        if not r then
          r = e; r.pieces = {}; r.o, r.coup, r.fondu, r.cible = nil, nil, nil, nil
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
  for i, p in ipairs(toutes) do p.suiv = toutes[i + 1] end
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
    return tranches, morceaux
  end)
  if #morceaux == 0 then
    error({ txt = "« " .. l.nom .. " » : aucun item audio qui joue dans la section (items muets ?). Choisis une autre piste." })
  end

  -- 1er passage : énergie de chaque bande par pas de 0,5 ms
  local BLOC, son = 32768, false
  for im, m in ipairs(morceaux) do
    local acc, sr, nch, t0, buf = ouvrir_audio(m.tk, function() return BLOC end)
    t0 = t0 + (m.oa - m.p.pos)
    local b0, b1, b2, a1, a2 = coef_passe_haut(PASSE_HAUT, sr)
    local c0, c1, c2, d1, d2 = coef_passe_haut(PASSE_HAUT_ATTAQUE, sr)
    local x1, x2, y1, y2, z1, z2 = 0, 0, 0, 0, 0, 0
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
    error({ txt = "« " .. l.nom .. " » : REAPER ne renvoie aucun son dans la section (fichier hors ligne ou piste vide ?)." })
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
        if pr and coup.t - pr.t < ECART_MIN then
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
local memo_suivi
local function suivre(coups, div)
  local n = #coups
  if n == 0 then return end
  local h = 0
  for i, c in ipairs(coups) do h = (h * 31 + floor(c.ref * 1e5)) % 1000000007 end
  local cle = n .. ";" .. div .. ";" .. h .. ";" .. R.GetProjectStateChangeCount(0)
  if memo_suivi and memo_suivi.cle == cle then
    for i, c in ipairs(coups) do for k, v in pairs(memo_suivi[i]) do c[k] = v end end
    return
  end
  -- lignes possibles pour chaque coup
  local etats = {}
  for i, c in ipairs(coups) do
    local qn = R.TimeMap2_timeToQN(0, c.ref)
    local _, deb, fin = R.TimeMap_QNToMeasures(0, qn)
    local k0 = floor((qn - deb) / div + 0.5)
    local t0 = R.TimeMap2_QNToTime(0, deb + k0 * div)
    c.case = R.TimeMap2_QNToTime(0, deb + (k0 + 1) * div) - t0
    local lim = max(SUIVI.portee, 0.55 * c.case)
    local l, large = {}, math.ceil(lim / c.case)
    for k = k0 - large, k0 + large do
      local q = deb + k * div
      local _, d2 = R.TimeMap_QNToMeasures(0, q + 1e-6)
      if q >= fin - 1e-6 and k > k0 then              -- après la barre, la grille repart de la nouvelle mesure
        q = d2 + floor((q - d2) / div + 0.5) * div
      end
      local t = R.TimeMap2_QNToTime(0, q)
      if t >= 0 and abs(c.ref - t) <= lim then l[#l + 1] = { t = t, o = c.ref - t, r = rang(q - d2) } end
    end
    if #l == 0 then l[1] = { t = t0, o = c.ref - t0, r = 0 } end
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
  for _, depart in ipairs({ 0, -0.03, 0.03, -0.06, 0.06 }) do
    local mu, choix, cout, F = depart, nil, nil, nil
    for _ = 1, 3 do
      choix, cout, F = parcourir(mu)
      local o = {}
      for i, j in ipairs(choix) do o[i] = etats[i][j].o end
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
  memo_suivi = { cle = cle }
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
    memo_suivi[i] = { cible = c.cible, dev = c.dev, sur = c.sur, tend = c.tend, case = c.case }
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

local function region()
  local a, b = R.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
  if b - a > 0.01 then return a, b, true end
  if zone_items then return zone_items[1], zone_items[2], false end
end

local function faire_plan(R1, R2)
  local div = GRILLES[S.grille][2]
  local fondu, marge = S.fondu / 1000, S.marge / 1000
  local wa, wb = R1 - MARGE, R2 + MARGE
  local forts, faibles = {}, {}
  for il, l in ipairs(lignes) do
    l.n = nil
    if l.det ~= "non" then
      local cands
      if l.det == "midi" then cands = coups_midi(l, wa, wb)
      else
        local z = zones_valables(l)
        if #trous(z, R1, R2) > 0 then return nil end            -- pas encore analysée
        cands = coups_audio(l)
      end
      l.n = 0
      for _, c in ipairs(cands) do
        if c.t >= wa and c.t <= wb then
          if c.rel >= l.seuil then
            forts[#forts + 1] = { t = c.t, deb = c.deb or c.t, rel = c.rel, l = il }
            if c.t >= R1 - 0.02 and c.t < R2 - 0.02 then l.n = l.n + 1 end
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
    local fen = min(GROUPE_MAX, 0.35 * longueur_case(h.t, div))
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
    coups[#coups + 1] = c
  end
  suivre(coups, div)

  -- une seule place par ligne de grille : le coup le plus proche la prend
  for k = 1, #coups do
    local c, p = coups[k], coups[k - 1]
    if p and abs(p.cible - c.cible) < 1e-6 then
      local perd = abs(c.dev - c.tend) < abs(p.dev - p.tend) and p or c
      if perd == p and p.suit then perd = c end
      perd.suit = true
      for il in pairs(perd.pistes) do if (perd == c and p or c).pistes[il] then perd.flam = true end end
      if c.t - p.t > 0.3 * c.case then perd.doute = true end
    end
  end

  local plan = { R1 = R1, R2 = R2, coupes = {}, doutes = {}, n = 0, bouges = 0, places = 0, somme = 0, maxi = 0, avances = {},
                 fondu = fondu, marge = marge }
  local alea = hasard(S.graine)
  local sr = freq_projet()
  local ref = piste_ref()
  local avant = carte(ref and lire_piste(ref) or {})
  local dp, tp                                              -- décalage et temps du coup précédent
  for k, c in ipairs(coups) do
    if c.cible >= R1 - 1e-4 and c.cible < R2 - 1e-4 then
      plan.n = plan.n + 1
      plan.avances[plan.n] = c.dev
      if not dp then dp = avant(c.deb - marge - 0.001) end
      local hz = alea()
      local nd = c.dev
      if abs(c.dev) > S.tol / 1000 then nd = c.dev * (1 - S.force / 100) end
      nd = nd + S.place / 1000 + hz * S.hum / 1000
      local d = floor((nd - c.dev) * sr + 0.5) / sr
      local pourquoi
      if abs(c.dev - c.tend) > S.ecart_max / 100 * c.case or c.sur < SUIVI.sur then pourquoi = "loin" end
      if c.doute then pourquoi = "double" end
      if not pourquoi and not c.suit and coups[k - 1] then
        -- un raccord ne peut ni répéter l'attaque précédente, ni l'écraser : au besoin le coup bouge un peu moins
        local place = c.deb - marge - coups[k - 1].fin
        local d2 = max(dp - max(0, place - APRES_COUP), min(dp + max(0, place - fondu - 0.012), d))
        if abs(d2 - d) > 0.003 then
          plan.doutes[#plan.doutes + 1] = { t = c.t + d2, txt = ("trop serré, reste %+d ms"):format(floor((c.dev + d2) * 1000 + 0.5)) }
        end
        d = floor(d2 * sr + 0.5) / sr
      end
      if pourquoi or c.suit then
        c.d = dp                                              -- reste collé à la tranche précédente
        local der = plan.coupes[#plan.coupes]
        if der then der.fin = c.fin end
        if pourquoi then plan.doutes[#plan.doutes + 1] = { t = c.t + dp, txt = ("%+d ms"):format(floor(c.dev * 1000 + 0.5)) }
        elseif not c.flam and abs(c.dev + dp) > ECART_FUTS then
          plan.doutes[#plan.doutes + 1] = { t = c.t + dp, txt = ("fût à %+d ms"):format(floor((c.dev + dp) * 1000 + 0.5)) }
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
      plan.somme = plan.somme + abs(c.d)
      plan.maxi = max(plan.maxi, abs(c.d))
      tp = c.t
    elseif c.cible >= R2 - 1e-4 and not plan.fin and c.t < R2 + VOISIN then
      plan.fin = { o = c.deb - marge, coup = c.ref }
    end
  end
  if not plan.fin then plan.fin = { o = R2 - marge } end
  -- fin de section : même borne vis-à-vis de ce qui suit et ne bouge pas, en remontant si besoin
  local do_, dd = plan.fin.o, avant(plan.fin.o)
  if plan.fin.coup == nil and plan.coupes[1] then do_ = max(do_, plan.coupes[#plan.coupes].fin + 0.02); plan.fin.o = do_ end
  for k = #plan.coupes, 1, -1 do
    local c = plan.coupes[k]
    local place = do_ - c.fin
    local d2 = max(dd - max(0, place - fondu - 0.012), min(dd + max(0, place - APRES_COUP), c.d))
    if abs(d2 - c.d) < 1e-6 then break end
    plan.doutes[#plan.doutes + 1] = { t = c.coup + d2, txt = "bord de section, à recaler avec la suite" }
    c.d = floor(d2 * sr + 0.5) / sr
    do_, dd = c.o, c.d
  end
  table.sort(plan.avances)
  plan.avance = plan.avances[(plan.n + 1) // 2] or 0
  return plan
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
  local R1, R2, fondu = plan.R1, plan.R2, plan.fondu
  local C = plan.coupes
  local cE = plan.fin
  local function dans_region(p)
    local t = p.cible or (p.coup or p.o) + p.d
    return t >= R1 - 1e-4 and t < R2 - 1e-4
  end
  local function d_base(o)                       -- décalage hors des nouvelles coupes : inchangé, ou 0 dans la zone
    local d, deb = 0, -huge
    for _, p in ipairs(vieux) do
      if p.o <= o + 1e-6 and p.o >= deb then d, deb = dans_region(p) and 0 or p.d, p.o end
    end
    return d
  end
  local function d_neuf(o, marge_tete)
    if C[1] and o + marge_tete >= C[1].o and o < cE.o - 1e-6 then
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
        if dans_region(p) then cand[#cand + 1] = { o = p.o, coup = p.coup, d = 0, fondu = fondu }
        else cand[#cand + 1] = { o = p.o, coup = p.coup, cible = p.cible, d = p.d, fondu = p.fondu, garde = p } end
      end
    end
    local function dedans(o) return o > r.rs + bord and o < r.re - fondu - 0.002 end
    if C[1] then
      for _, c in ipairs(C) do if dedans(c.o) then cand[#cand + 1] = { o = c.o, coup = c.coup, cible = c.cible, d = c.d, fondu = fondu } end end
      if dedans(cE.o) then
        local deja
        for _, c in ipairs(cand) do if abs(c.o - cE.o) <= MEME_COUPE then deja = true end end
        if not deja then cand[#cand + 1] = { o = cE.o, coup = cE.coup, d = d_base(cE.o), fondu = fondu } end
      end
    end
    table.sort(cand, function(x, y) return x.o < y.o end)
    local par_o = {}
    for i = 2, #r.pieces do par_o[floor(r.pieces[i].o * 2000 + 0.5)] = r.pieces[i] end
    for _, c in ipairs(cand) do
      local prec = liste[#liste]
      local inutile = abs(c.d - prec.d) < 1e-6 and (not c.garde or prec.change or not prec.item)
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
    if p and meme and p.vieux and q.vieux and p.vieux.suiv ~= q.vieux then q.sale_g = true end
    if touche then
      if q.sale_g then p.sale_d = true end
      local dmin = min(p.d, q.d)
      if meme then
        p.E = q.o + dmin
        q.D = p.E - q.fondu
        q.fin_g, p.fin_d = q.fondu, q.fondu
      elseif abs(p.d - q.d) < 1e-7 then
        p.E, q.D = p.rac.re + p.d, q.rac.rs + q.d
      else
        local x = max(x0, 0)
        if x < fondu * 0.5 then x = fondu; q.fin_g, p.fin_d = fondu, fondu end
        p.E = p.rac.re + dmin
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
        if c.fin_g then regler_fondu(it, true, 0, c.fin_g, COURBE_FONDU)
        elseif c.tete then regler_fondu(it, true, r.fi, r.fia, r.fis) end
        -- repère d'accroche sur l'attaque : déplacée à la main, la tranche s'aimante sur le coup
        R.SetMediaItemInfo_Value(it, "D_SNAPOFFSET", c.coup and max(0, c.coup + c.d - pos) or 0)
      end
      R.SetMediaItemInfo_Value(it, "D_LENGTH", max(0.001, fin - pos))
      if c.sale_d then
        if c.fin_d then regler_fondu(it, false, 0, c.fin_d, COURBE_FONDU)
        else regler_fondu(it, false, r.fo, r.foa, r.fos) end
      end
      if c.tete then R.SetMediaItemInfo_Value(it, "I_GROUPID", r.grp)
      elseif c.change then R.SetMediaItemInfo_Value(it, "I_GROUPID", groupe and groupe(c.coup or c.o) or 0) end
      ecrire_etat(c)
    end
  end
  return vieux, neuf
end

local function verifier(a, b)                     -- ce qui empêcherait un résultat fiable
  for _, l in ipairs(lignes) do
    if not valide(l.piste, "MediaTrack*") then return "Une piste a disparu : clique sur « Prendre la sélection »." end
    if l.genre == "audio" then
      for i = 0, R.CountTrackMediaItems(l.piste) - 1 do
        local it = R.GetTrackMediaItem(l.piste, i)
        local p = R.GetMediaItemInfo_Value(it, "D_POSITION")
        if p < b and p + R.GetMediaItemInfo_Value(it, "D_LENGTH") > a then
          if floor(R.GetMediaItemInfo_Value(it, "C_LOCK")) & 1 == 1 then
            return "« " .. l.nom .. " » : un item est verrouillé dans la section."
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

local function effacer_marqueurs(a, b)
  for i = R.CountProjectMarkers(0) - 1, 0, -1 do
    local _, reg, pos, _, nom, num = R.EnumProjectMarkers2(0, i)
    if not reg and nom:sub(1, #PREFIXE_MARQ) == PREFIXE_MARQ and pos >= a - 0.05 and pos < b + 0.05 then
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

-- Applique un plan (ou restaure si plan.coupes est vide) sur toutes les pistes, en une seule annulation
local function appliquer(plan, titre)
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local ok, err = pcall(function()
    local groupe
    if S.group == 1 and #plan.coupes > 0 then
      local base, ids, n = premier_groupe(), {}, 0
      groupe = function(coup)
        local k = floor(coup * 5000 + 0.5)
        if not ids[k] then n = n + 1; ids[k] = base + n end
        return ids[k]
      end
    end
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
    effacer_marqueurs(plan.R1, plan.R2)
    if S.marq == 1 then
      for _, x in ipairs(plan.doutes) do
        R.AddProjectMarker2(0, false, x.t, 0, PREFIXE_MARQ .. " " .. x.txt, -1, R.ColorToNative(255, 140, 26) | 0x1000000)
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
end

local function plan_vide(a, b)
  return { R1 = a, R2 = b, coupes = {}, doutes = {}, fin = { o = b }, fondu = S.fondu / 1000, marge = S.marge / 1000 }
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
  end
  return t
end

-- Analyse ce qui manque pour traiter a..b. L'audio déjà calé ne se relit pas tel quel : dans la section, il est
-- d'abord remis à l'original ; autour, il est ignoré (les sections voisines ne sont pas touchées).
local function preparer(a, b)
  local a_faire = hors(function()
    local remettre
    for _, l in ipairs(lignes) do
      if l.det == "audio" then
        local z, tranches = zones_valables(l)
        for _, t in ipairs(trous(z, a, b)) do remettre = remettre or audio_decale(tranches, t[1], t[2]) end
      end
    end
    if remettre then appliquer(plan_vide(a, b), "retour à l'original avant analyse") end
    local res = {}
    for _, l in ipairs(lignes) do
      if l.det == "audio" then
        local z, tranches = zones_valables(l)
        for _, t in ipairs(trous(z, a - MARGE, b + MARGE)) do
          local u, v = t[1], t[2]
          if u < a and audio_decale(tranches, u, min(v, a)) then u = a end
          if v > b and audio_decale(tranches, max(u, b), v) then v = b end
          if v - u > 0.001 then res[#res + 1] = { l = l, a = u, b = v } end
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

local function zone_ou_erreur()
  if #lignes == 0 then dire("Sélectionne les items de toute la batterie, puis « Prendre la sélection ».", true) return end
  local a, b = region()
  if not a then dire("Rien à traiter.", true) return end
  local pb = verifier(a - 0.05, b + VOISIN)
  if pb then dire(pb, true) return end
  return a, b
end

local function detection_active()
  for _, l in ipairs(lignes) do if l.det ~= "non" then return true end end
  dire("Choisis au moins une piste de détection (kick, caisse claire...).", true)
end

local function caler()
  local a, b = hors(zone_ou_erreur)
  if not a or not hors(detection_active) then return end
  preparer(a, b)
  hors(function()
    local p = faire_plan(a, b)
    if not p then dire("Analyse incomplète : relance « Analyser ».", true) return end
    if p.n == 0 then dire("Aucun coup détecté dans la section : baisse le seuil ou change de piste.", true) return end
    local np = 0
    for _, l in ipairs(lignes) do if l.genre == "audio" then np = np + 1 end end
    if #p.coupes * np > 20000 and R.ShowMessageBox(("%d tranches sur %d pistes, soit %d items : REAPER risque de ramer et "
        .. "le projet de devenir très lourd.\n\nMieux vaut sélectionner un seul morceau à la fois. Continuer quand même ?")
        :format(#p.coupes, np, #p.coupes * np), TITRE, 4) ~= 6 then
      dire("Rien n'a changé. Sélectionne un seul morceau, puis « Caler ».")
      return
    end
    appliquer(p, "calage " .. GRILLES[S.grille][1])
    dire("Calé. " .. resume_plan(p) .. (#p.doutes > 0 and (". À vérifier : %d"):format(#p.doutes) or "") .. ".")
    plan_vu, cle_vue = p, nil
  end)
end

local function restaurer_ici()
  local a, b = zone_ou_erreur()
  if not a then return end
  local _, _, sel = region()
  if not sel then a, b = a - 1, b + 1 end
  appliquer(plan_vide(a, b), "prise d'origine")
  dire(sel and "Prise d'origine remise sur la sélection temporelle." or "Prise d'origine remise partout.")
end
local function restaurer() hors(restaurer_ici) end

local function lancer_analyse()
  local a, b = hors(zone_ou_erreur)
  if not a or not hors(detection_active) then return end
  preparer(a, b)
  local p = hors(function() return faire_plan(a, b) end)
  plan_vu, cle_vue = p, nil
  dire(p and ("Analysé. " .. resume_plan(p) .. (#p.doutes > 0 and (". À vérifier : %d"):format(#p.doutes) or "") .. ".") or "")
end

-- pour les tests hors de REAPER
if GVDQ_TEST then
  GVDQ_TEST.api = { S = S, prendre = prendre_selection, caler = caler, restaurer = restaurer, analyser = lancer_analyse,
    lignes = function() return lignes end, statut = function() return statut, statut_err end,
    plan = function() return plan_vu end, lire_piste = lire_piste,
    executer = function(fn) lancer(fn) while tache do avancer_tache() end end }
end

----------------------------------------------------------------------
-- INTERFACE
----------------------------------------------------------------------
local W, LIGNE_H, HAUT = 700, 26, 78
local MAX_LIGNES = 12
local defile = 0
local souris = { bas = false, prec = false, clic = false, droit = false, prec_d = false }
local actif                                    -- curseur en cours de glisse

local function hauteur() return HAUT + max(3, min(MAX_LIGNES, #lignes)) * LIGNE_H + 276 end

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

local function apercu()                          -- recalcule les chiffres quand un réglage change
  if #lignes == 0 or tache or souris.bas then return end
  local a, b = region()
  if not a then return end
  local k = { a, b, S.grille, S.force, S.tol, S.ecart_max, S.hum, S.place, S.fondu, S.marge, S.graine, R.GetProjectStateChangeCount(0) }
  for _, l in ipairs(lignes) do k[#k + 1] = l.det .. l.seuil .. "/" .. #l.zones end
  k = table.concat(k, ";")
  if k == cle_vue then return end
  cle_vue = k
  local ok, p = pcall(faire_plan, a, b)
  plan_vu = ok and p or nil
end

local function dessiner()
  gfx.set(0.13, 0.13, 0.13, 1); gfx.rect(0, 0, gfx.w, gfx.h, 1)
  gfx.setfont(1)
  local occupe = tache ~= nil
  if occupe then souris.clic, souris.clic_d = false, false end

  -- zone traitée
  local a, b, sel = region()
  if a and #lignes > 0 then
    local function pos(t) return (R.format_timestr_pos(t, "", 2):gsub("%.00$", "")) end
    texte(14, 14, (sel and "Sélection temporelle : " or "Items pris (pas de sélection temporelle) : ") .. pos(a) .. " > " .. pos(b))
  else
    texte(14, 14, "Sélectionne les items de TOUTE la batterie (overheads et room compris).")
  end
  if bouton(W - 184, 8, 170, 26, "Prendre la sélection", false, occupe) then
    if prendre_selection() then
      dire(""); cle_vue = nil
      gfx.init("", W, hauteur())
    else dire("Aucun item ni aucune piste sélectionnés.", true) end
  end

  -- pistes
  local y = 50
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

  if occupe then
    gfx.set(0.25, 0.25, 0.25, 1); gfx.rect(14, y + 20, W - 28, 6, 1)
    gfx.set(0.95, 0.55, 0.1, 1); gfx.rect(14, y + 20, floor((W - 28) * max(0, min(1, progres))), 6, 1)
  end
  if statut ~= "" then
    if statut_err then gfx.set(1, 0.45, 0.35, 1) else gfx.set(0.8, 0.8, 0.8, 1) end
    gfx.x, gfx.y = 14, y; gfx.drawstr(ajuste(statut, W - 28))
  end
  if not occupe and plan_vu and #lignes > 0 and not statut:find(resume_plan(plan_vu), 1, true) then
    texte(14, y + 19, ajuste("Aperçu : " .. resume_plan(plan_vu) .. (", à vérifier : %d"):format(#plan_vu.doutes), W - 28), 0.55)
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
    if not valide(l.piste, "MediaTrack*") then lignes, zone_items, plan_vu = {}, nil, nil break end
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
