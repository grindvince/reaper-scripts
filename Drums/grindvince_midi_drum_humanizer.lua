-- @description grindvince_midi_drum_humanizer : reconstruit une batterie MIDI à partir de ta bibliothèque de grooves (Toontrack)
-- @version 1.4
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.4 : renommé (avant : grindvince_midi_drum_rebuilder) ; réglages et index de la bibliothèque conservés
--   v1.3 : renommé (avant : grindvince_Drum Rebuilder) ; réglages et index de la bibliothèque conservés
--   v1.2 : option « Éviter les vélocités plates » (cochée par défaut) : grooves programmés à vélocité
--          quasi fixe repérés à l'indexation (réindexation automatique) et signalés dans la colonne
--          « Vélocités » de la liste des bibliothèques
--   v1.1 : liste des bibliothèques à cocher au moment de la reconstruction (choix mémorisé, recherche,
--          tout cocher / décocher) ; mots-clés facultatifs en plus ;
--          option « Retirer les coups en trop » (ne garde des grooves que les coups présents dans ta piste,
--          par famille, ghost notes en option) ;
--          cymbales supplémentaires des EZX/SDX reconnues (notes 27-32, 86, 115, 116 : réindexation
--          automatique au premier lancement) ; tempo lu dans les noms de dossiers Toontrack (« 123_BPM »)
--   v1.0 : première version : index de la bibliothèque MIDI (mapping Toontrack / GM), reconstruction
--          par mesure, demi-mesure ou auto, grooves complets ou par éléments, cohérence entre mesures,
--          jeu humain conservé, sortie en nouvelle prise ou nouvelle piste
-- @about
--   Reconstruit une piste MIDI de batterie en piochant dans ta bibliothèque de fichiers MIDI
--   (grooves Toontrack ou compatibles). Le script analyse chaque mesure de ta piste
--   (grosse caisse, caisse claire, charleston, ride, crashs, toms), cherche les mesures les
--   plus proches dans la bibliothèque et les recolle en gardant le jeu humain des fichiers
--   (vélocités, micro-timing, ghost notes, ouvertures de charleston).
--
--   - Grooves complets : chaque mesure vient d'un seul fichier (le plus réaliste).
--   - Par éléments : peaux et cymbales (ou 3 / 4 couches) piochées séparément.
--   - Granularité : mesure entière, demi-mesure, ou auto.
--   - Cohérence : favorise les enchaînements naturels (mesure suivante du même fichier).
--   - Le résultat arrive dans une nouvelle prise de l'item (ou sur une nouvelle piste).
--
--   Nécessite ReaImGui (ReaPack > ReaTeam Extensions). js_ReaScriptAPI est optionnel
--   (sélecteur de dossier). L'index de la bibliothèque est mis en cache dans
--   <ressources REAPER>/Data/grindvince_DrumRebuilder.
--
--   Le mapping des notes (table NOTE_MAP en haut du script) suit le mapping Toontrack :
--   si ta bibliothèque utilise d'autres notes, la section « Notes de la bibliothèque »
--   des réglages avancés les liste ; l'index se reconstruit tout seul si tu modifies la table.

local r = reaper
local floor, abs, min, max = math.floor, math.abs, math.min, math.max
local LOG2 = math.log(2)

local SCRIPT_TITLE = "grindvince_midi_drum_humanizer"
local EXT_SECTION  = "grindvince_DrumRebuilder"   -- ancien nom gardé exprès : réglages déjà enregistrés
local TAKE_PREFIX  = "DrumRebuild"

---------------------------------------------------------------------------
-- CONFIGURATION (modifiable)
---------------------------------------------------------------------------
-- Familles d'instruments par numéro de note (mapping Toontrack / GM).
-- Les notes non listées sont copiées telles quelles depuis la bibliothèque mais
-- ne servent pas à la comparaison. La section « Notes de la bibliothèque » de
-- l'interface liste les notes trouvées dans tes fichiers pour t'aider à compléter.
-- Si tu modifies cette table, l'index est reconstruit automatiquement.
local NOTE_MAP = {
  kick    = { 35, 36 },
  snare   = { 37, 38, 39, 40 },                          -- centre, rimshot, sidestick...
  hat     = { 11, 18, 19, 20, 21, 22, 42, 44, 61, 62, 63, 119, 122 },   -- fermé, serré, pédale
  hatopen = { 12, 13, 14, 15, 16, 17, 23, 24, 25, 26, 46, 60, 120, 121, 123, 124 }, -- ouverts 1 à 5
  ride    = { 51, 53, 59, 116 },                         -- 116 : crash/ride joué en ride (Drumkit From Hell)
  crash   = { 27, 28, 29, 30, 32, 49, 52, 55, 57, 86, 115 },  -- crashs, china, splash (dont cymbales d'EZX/SDX)
  toms    = { 41, 43, 45, 47, 48, 50, 75, 80, 82 },      -- dont rimshots de toms
}
local GHOST_VEL  = 45          -- caisse claire sous cette vélocité = ghost note
local FILL_WORDS = { "fill" }  -- mot(s) dans le chemin d'un fichier qui le marquent comme fill

---------------------------------------------------------------------------
-- Constantes internes
---------------------------------------------------------------------------
local SPQ = 12                 -- pas de grille par noire (couvre doubles croches et triolets)
local MAX_STEPS = 128          -- mesures jusqu'à 10 noires et demie
local MAX_BARS_PER_FILE = 256
local INDEX_VERSION = 2
local CAND_M, CAND_K, INST_CAP, BEAM = 120, 40, 400, 80
local NEAR = 0.6               -- poids d'un coup décalé d'un pas
local LEAD = 1.25              -- un coup joué jusqu'à 1,25 pas en avance appartient au temps suivant
local LEADQN = LEAD / SPQ

local NC = 8
local C_K, C_S, C_SG, C_H, C_HO, C_R, C_C, C_T, C_P = 1, 2, 3, 4, 5, 6, 7, 8, 9
local CLASS_LABEL = { "Grosse caisse", "Caisse claire", "Ghost notes", "Charleston",
  "Charleston ouvert", "Ride", "Crash / china / splash", "Toms", "Autre" }
local COARSE = { C_K, C_S, C_H, C_R }

local NOTE_CLASS = {}
do
  local fam = { kick = C_K, snare = C_S, hat = C_H, hatopen = C_HO, ride = C_R, crash = C_C, toms = C_T }
  for name, list in pairs(NOTE_MAP) do
    local c = fam[name]
    if c then for _, n in ipairs(list) do NOTE_CLASS[n] = c end end
  end
end

local function classOf(pitch, vel)
  local c = NOTE_CLASS[pitch] or C_P
  if c == C_S and vel < GHOST_VEL then return C_SG end
  return c
end

local function classSignature()
  local t = {}
  for p = 0, 127 do t[#t + 1] = tostring(NOTE_CLASS[p] or 0) end
  return ("spq%d;g%d;%s"):format(SPQ, GHOST_VEL, table.concat(t))
end

local ALL_CLASSES = {}
for c = 1, C_P do ALL_CLASSES[c] = true end
local function set(list) local s = {}; for _, c in ipairs(list) do s[c] = true end; return s end

local FULL_LAYERS = { { name = "Groove complet", cls = ALL_CLASSES } }
local LAYER_PRESETS = {
  { name = "2 couches : peaux / cymbales", layers = {
      { name = "Peaux (GC, CC, toms)", cls = set({ C_K, C_S, C_SG, C_T }) },
      { name = "Cymbales", cls = set({ C_H, C_HO, C_R, C_C, C_P }) } } },
  { name = "3 couches : GC+CC / charley+ride / toms+crashs", layers = {
      { name = "GC + CC", cls = set({ C_K, C_S, C_SG }) },
      { name = "Charley + ride", cls = set({ C_H, C_HO, C_R, C_P }) },
      { name = "Toms + crashs", cls = set({ C_T, C_C }) } } },
  { name = "4 couches : GC / CC / cymbales / toms", layers = {
      { name = "Grosse caisse", cls = set({ C_K }) },
      { name = "Caisse claire", cls = set({ C_S, C_SG }) },
      { name = "Cymbales", cls = set({ C_H, C_HO, C_R, C_C, C_P }) },
      { name = "Toms", cls = set({ C_T }) } } },
}

---------------------------------------------------------------------------
-- Réglages et état
---------------------------------------------------------------------------
local DEFAULTS = {
  libRoot = "", filter = "",
  mode = 1, layers = 1, gran = 3,
  coherence = 60, variation = 25, seed = 1,
  human = 100, velAdapt = 0,
  keepK = false, keepS = false, keepT = false, keepC = false,
  borrowHuman = true, useTimeSel = false, output = 1,
  avoidFlat = true,
  trimExtra = false, trimK = true, trimS = true, trimT = true, trimHR = true, trimC = true, trimKeepGhost = true,
  wK = 1.0, wS = 1.0, wSG = 0.15, wH = 0.7, wHO = 0.35, wR = 0.6, wC = 0.35, wT = 0.7,
  tempoW = 0.15, autoThr = 0.88,
}
local settings = {}
for k, v in pairs(DEFAULTS) do settings[k] = v end

local state = {
  lib = nil, buckets = nil, bucketsKey = nil,
  job = nil, jobName = "", progress = 0, progressLabel = "",
  msg = nil, err = nil, report = nil,
  last = {},
  midiCache = {}, midiCacheN = 0,
}

local JOB_T0 = 0
local function fail(msg) error({ user = msg }, 0) end
local function errText(e)
  if type(e) == "table" and e.user then return e.user end
  return tostring(e)
end
local function progress(frac, label)
  state.progress = frac or state.progress
  if label then state.progressLabel = label end
  if coroutine.isyieldable() and r.time_precise() - JOB_T0 > 0.04 then coroutine.yield() end
end

---------------------------------------------------------------------------
-- Utilitaires
---------------------------------------------------------------------------
local PC16 = { [0] = 0 }
for i = 1, 65535 do PC16[i] = PC16[i >> 1] + (i & 1) end
local function popcount(x)
  if x == 0 then return 0 end
  return PC16[x & 0xFFFF] + PC16[(x >> 16) & 0xFFFF] + PC16[(x >> 32) & 0xFFFF] + PC16[(x >> 48) & 0xFFFF]
end

-- Quantification adaptative : pour chaque temps, choisit la grille la plus plausible
-- (doubles croches, triolets de croches ou sextolets) d'après les positions jouées.
-- xs : positions en pas (origine alignée sur un temps) ; renvoie les pas entiers.
local function snapSteps(xs, n)
  local out, groups = {}, {}
  for i = 1, n do
    local b = floor((xs[i] + LEAD) / SPQ)
    local g = groups[b]
    if not g then g = {}; groups[b] = g end
    g[#g + 1] = i
  end
  for b, g in pairs(groups) do
    local base = b * SPQ
    local e3, e4, e2 = 0, 0, 0
    for _, i in ipairs(g) do
      local y = xs[i] - base
      local d = y - 3 * floor(y / 3 + 0.5); e3 = e3 + d * d
      d = y - 4 * floor(y / 4 + 0.5); e4 = e4 + d * d
      d = y - 2 * floor(y / 2 + 0.5); e2 = e2 + d * d
    end
    local m = #g
    local grid, best = 3, e3 / m
    if e4 / m + 0.03 < best then grid, best = 4, e4 / m + 0.03 end
    if e2 / m + 0.08 < best then grid = 2 end
    for _, i in ipairs(g) do
      out[i] = base + grid * floor((xs[i] - base) / grid + 0.5)
    end
  end
  return out
end

local function validMask(steps, k)
  local nb = steps - 64 * (k - 1)
  if nb >= 64 then return -1 elseif nb <= 0 then return 0 end
  return (1 << nb) - 1
end

local function wordsToHex(w, n)
  local t = {}
  for k = 1, n do t[k] = string.format("%x", w[k]) end
  return table.concat(t, ",")
end

local function parseHexWords(hex, n)
  local w, i = {}, 0
  for h in hex:gmatch("[^,]+") do i = i + 1; w[i] = tonumber(h, 16) or 0 end
  for k = i + 1, n do w[k] = 0 end
  return w
end

local function meterKey(num, den)
  return string.format("%d/%d", floor(num + 0.5), floor(den + 0.5))
end

local function trim(s)
  local x = (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
  return x
end

local function normRoot(p)
  p = trim(p):gsub('^"(.*)"$', "%1")
  p = p:gsub("[/\\]+$", "")
  return p
end

local function hashStr(s)
  local h = 5381
  for i = 1, #s do h = ((h * 33) + s:byte(i)) & 0xFFFFFFFF end
  return string.format("%08x", h)
end

local function dataDir() return r.GetResourcePath() .. "/Data/grindvince_DrumRebuilder" end
local function indexPath(root)
  local key = normRoot(root):lower():gsub("\\", "/")
  return dataDir() .. "/index_" .. hashStr(key) .. ".txt"
end


local function readFile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end

local function fileSize(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:seek("end")
  f:close()
  return s
end

local function fileExists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

local idxExistsCache = {}
local function indexExists(root, refresh)
  local p = indexPath(root)
  local now = r.time_precise()
  local c = idxExistsCache[p]
  if refresh or not c or now - c.t > 2 then
    c = { v = fileExists(p), t = now }
    idxExistsCache[p] = c
  end
  return c.v
end



local function isFillPath(rel)
  local l = rel:lower()
  for _, w in ipairs(FILL_WORDS) do if l:find(w, 1, true) then return true end end
  return false
end

local function parseFilter(s)
  local inc, exc = {}, {}
  for tok in (s or ""):gmatch("[^,;]+") do
    tok = trim(tok):lower()
    if tok ~= "" then
      if tok:sub(1, 1) == "-" then
        if #tok > 1 then exc[#exc + 1] = trim(tok:sub(2)) end
      else
        inc[#inc + 1] = tok
      end
    end
  end
  return inc, exc
end

local function passFilter(rel, inc, exc)
  local l = rel:lower()
  for _, w in ipairs(exc) do if l:find(w, 1, true) then return false end end
  if #inc == 0 then return true end
  for _, w in ipairs(inc) do if l:find(w, 1, true) then return true end end
  return false
end

local KEEP_UPPER = { EZX = true, EZD = true, SDX = true, AOR = true, UK = true, USA = true, II = true,
  III = true, IV = true, MIDI = true, ["N.Y"] = true, EZ = true, SD3 = true, DFH = true }
local function packLabel(dir)
  local s = dir:gsub("^%d+_?@_?", ""):gsub("^_+", "")
  s = s:gsub("#", "/"):gsub("_", " ")
  s = s:gsub("(%S+)", function(w)
    if KEEP_UPPER[w:upper()] then return w:upper() end
    local x = w:sub(1, 1):upper() .. w:sub(2):lower()
    x = x:gsub("([/%-])(%l)", function(a, b) return a .. b:upper() end)
    x = x:gsub("^Ez(%l)", "EZ%1")
    return x
  end)
  return s ~= "" and s or dir
end

local function shortName(rel)
  local a, b = rel:match("([^/]+)/([^/]+)$")
  local s = a and (a .. "/" .. b) or rel
  return (s:gsub("%.[Mm][Ii][Dd][Ii]?$", ""))
end

---------------------------------------------------------------------------
-- Lecture des fichiers MIDI (SMF format 0 et 1)
---------------------------------------------------------------------------
local function be16(s, p) local a, b = s:byte(p, p + 1); return (a << 8) | b end
local function be32(s, p) local a, b, c, d = s:byte(p, p + 3); return (a << 24) | (b << 16) | (c << 8) | d end

local function readVLQ(s, p)
  local v, n = 0, 0
  while true do
    local b = s:byte(p)
    if not b then return nil, p end
    p = p + 1; n = n + 1
    v = (v << 7) | (b & 0x7F)
    if b < 0x80 then return v, p end
    if n > 4 then return nil, p end
  end
end

-- Renvoie { ppq, notes = {{tick, pitch, vel, ch, offtick}}, ccs = {{tick, cc, val, ch}}, tempos, sigs, eot }
local function parseMIDI(data)
  if #data < 14 or data:sub(1, 4) ~= "MThd" then return nil end
  local hlen = be32(data, 5)
  local ntrk, div = be16(data, 11), be16(data, 13)
  if div & 0x8000 ~= 0 or div == 0 then return nil end
  local res = { ppq = div, notes = {}, ccs = {}, tempos = {}, sigs = {}, eot = 0 }
  local notes, ccs = res.notes, res.ccs
  local p, size, trk = 9 + hlen, #data, 0
  while p + 7 <= size and trk < ntrk do
    local id, len = data:sub(p, p + 3), be32(data, p + 4)
    p = p + 8
    local tend = min(p + len, size + 1)
    if id == "MTrk" then
      trk = trk + 1
      local t, rs = 0, 0
      local open = {}
      while p < tend do
        local d
        d, p = readVLQ(data, p)
        if not d then break end
        t = t + d
        local b = data:byte(p)
        if not b then break end
        local st
        if b >= 0x80 then st = b; p = p + 1 else st = rs end
        if st == 0xFF then
          local typ = data:byte(p); p = p + 1
          local l
          l, p = readVLQ(data, p)
          if not l or not typ then break end
          if typ == 0x51 and l == 3 then
            local a, b2, c = data:byte(p, p + 2)
            res.tempos[#res.tempos + 1] = { t, (a << 16) | (b2 << 8) | c }
          elseif typ == 0x58 and l >= 2 then
            local nn, dd = data:byte(p, p + 1)
            local den = (dd and dd < 7) and (1 << dd) or 4
            res.sigs[#res.sigs + 1] = { t, (nn and nn > 0) and nn or 4, den }
          end
          p = p + l
          rs = 0
        elseif st == 0xF0 or st == 0xF7 then
          local l
          l, p = readVLQ(data, p)
          if not l then break end
          p = p + l
          rs = 0
        elseif st >= 0x80 and st < 0xF0 then
          if b >= 0x80 then rs = st end
          local hi, ch = st & 0xF0, st & 0x0F
          if hi == 0xC0 or hi == 0xD0 then
            p = p + 1
          else
            local d1, d2 = data:byte(p, p + 1)
            p = p + 2
            if not d2 then break end
            if hi == 0x90 and d2 > 0 then
              local n = { t, d1, d2, ch, -1 }
              notes[#notes + 1] = n
              local k = ch * 128 + d1
              local q = open[k]
              if not q then q = {}; open[k] = q end
              q[#q + 1] = n
            elseif hi == 0x80 or hi == 0x90 then
              local q = open[ch * 128 + d1]
              if q and #q > 0 then table.remove(q, 1)[5] = t end
            elseif hi == 0xB0 then
              ccs[#ccs + 1] = { t, d1, d2, ch }
            end
          end
        elseif st == 0xF2 then p = p + 2
        elseif st == 0xF3 then p = p + 1
        elseif st > 0xF0 then -- messages système sans données
        else break end
      end
      if t > res.eot then res.eot = t end
    end
    p = tend
  end
  local dflt = div // 8
  for _, n in ipairs(notes) do if n[5] < n[1] then n[5] = n[1] + dflt end end
  table.sort(notes, function(a, b) return a[1] < b[1] end)
  table.sort(ccs, function(a, b) return a[1] < b[1] end)
  return res
end

-- Découpe un fichier en mesures et calcule les masques de coups par famille.
-- Mesure = { start, len, num, den, steps, vel, hex }
local function analyzeMidi(mf)
  local ppq, notes, sigs = mf.ppq, mf.notes, mf.sigs
  table.sort(sigs, function(a, b) return a[1] < b[1] end)
  local lastOn = -1
  for i = 1, #notes do if notes[i][1] > lastOn then lastOn = notes[i][1] end end
  if lastOn < 0 then return nil end
  local stepT = ppq / SPQ
  local endTick = max(mf.eot, lastOn + stepT)
  local bars = {}
  local t, num, den, si = 0, 4, 4, 1
  while si <= #sigs and sigs[si][1] <= stepT do num, den = sigs[si][2], sigs[si][3]; si = si + 1 end
  while t < endTick - stepT / 2 and #bars < MAX_BARS_PER_FILE do
    local len = ppq * 4 * num / den
    local steps = floor(SPQ * 4 * num / den + 0.5)
    local nw = max(1, (steps + 63) // 64)
    local w = {}
    for k = 1, NC * nw do w[k] = 0 end
    bars[#bars + 1] = { start = t, len = len, num = num, den = den, steps = steps, nw = nw, w = w, vs = 0, vn = 0 }
    t = t + len
    while si <= #sigs and sigs[si][1] <= t + stepT do num, den = sigs[si][2], sigs[si][3]; si = si + 1 end
  end
  local nb = #bars
  if nb == 0 then return nil end
  local pitches = {}
  local lead = LEAD * stepT
  local members = {}
  for b = 1, nb do members[b] = {} end
  local bi = 1
  for i = 1, #notes do
    local tk = notes[i][1]
    while bi < nb and tk >= bars[bi + 1].start - lead do bi = bi + 1 end
    local bar = bars[bi]
    if tk >= bar.start - lead and tk < bar.start + bar.len - lead then
      local L = members[bi]
      L[#L + 1] = i
    end
  end
  for b = 1, nb do
    local bar, L = bars[b], members[b]
    if #L > 0 then
      local xs = {}
      for j, i in ipairs(L) do xs[j] = (notes[i][1] - bar.start) / stepT end
      local sn = snapSteps(xs, #L)
      for j, i in ipairs(L) do
        local n = notes[i]
        pitches[n[2]] = (pitches[n[2]] or 0) + 1
        local c = classOf(n[2], n[3])
        if c <= NC and bar.steps <= MAX_STEPS then
          local s = sn[j]
          if s < 0 then s = 0 elseif s >= bar.steps then s = bar.steps - 1 end
          local idx = (c - 1) * bar.nw + 1 + (s >> 6)
          bar.w[idx] = bar.w[idx] | (1 << (s & 63))
        end
        bar.vs = bar.vs + n[3]; bar.vn = bar.vn + 1
      end
    end
  end
  while nb > 0 and bars[nb].vn == 0 do bars[nb] = nil; nb = nb - 1 end
  local out = {}
  for i = 1, nb do
    local b = bars[i]
    out[i] = { b.start, b.len, b.num, b.den, b.steps,
      b.vn > 0 and floor(b.vs / b.vn + 0.5) or 0, wordsToHex(b.w, NC * b.nw) }
  end
  return out, pitches
end

local function detectBpm(rel, mf)
  local function scan(s)
    local v = tonumber(s:match("(%d+%.?%d*)[%s_%-]*[Bb][Pp][Mm]"))
    if v and v >= 30 and v <= 400 then return v end
  end
  local v = scan(rel:match("([^/]+)$") or rel)
  if not v then
    for seg in rel:gmatch("[^/]+") do local x = scan(seg); if x then v = x end end
  end
  if v then return v end
  local tp = mf.tempos[1]
  if tp and tp[2] > 0 then return 60000000 / tp[2] end
  return 0
end

-- Platitude des vélocités (0 à 100) : pour la grosse caisse et pour la caisse claire (hors
-- ghost notes), part des coups à ±2 de la vélocité la plus fréquente ; moyenne des deux familles
-- (grosse caisse comptée dès 3 coups, caisse claire dès 2, au moins 6 coups en tout).
local function velFlatness(mf)
  local byClass = { [C_K] = {}, [C_S] = {} }
  for _, n in ipairs(mf.notes) do
    local t = byClass[classOf(n[2], n[3])]
    if t then t[#t + 1] = n[3] end
  end
  if #byClass[C_K] + #byClass[C_S] < 6 then return 0 end   -- trop peu de coups pour juger
  local sum, nf = 0, 0
  for c, v in pairs(byClass) do
    if #v >= ((c == C_K) and 3 or 2) then
      local cnt, mode, best = {}, 0, -1
      for _, x in ipairs(v) do
        cnt[x] = (cnt[x] or 0) + 1
        if cnt[x] > best then best, mode = cnt[x], x end
      end
      local near = 0
      for _, x in ipairs(v) do if abs(x - mode) <= 2 then near = near + 1 end end
      sum, nf = sum + near / #v, nf + 1
    end
  end
  return (nf > 0) and floor(100 * sum / nf + 0.5) or 0
end
local FLAT_PCT = 80   -- fichier considéré comme « plat » à partir de ce score

local function pitchesToStr(p)
  local keys = {}
  for k in pairs(p) do keys[#keys + 1] = k end
  table.sort(keys)
  local t = {}
  for _, k in ipairs(keys) do t[#t + 1] = k .. ":" .. p[k] end
  return table.concat(t, ",")
end

---------------------------------------------------------------------------
-- Index de la bibliothèque (cache disque)
---------------------------------------------------------------------------
local function finalizeLib(lib)
  lib.hist, lib.nBars, lib.nErr = {}, 0, 0
  lib.packs = {}
  local pmap = {}
  for _, fe in ipairs(lib.files) do
    local dir = fe.rel:match("^([^/]+)/") or ""
    local pk = pmap[dir]
    if not pk then
      pk = { dir = dir, label = (dir == "") and "(fichiers à la racine)" or packLabel(dir), n = 0 }
      pmap[dir] = pk
      lib.packs[#lib.packs + 1] = pk
    end
    pk.n = pk.n + 1
    if (fe.flat or 0) >= FLAT_PCT then pk.nFlat = (pk.nFlat or 0) + 1 end
    fe.pack = pk
    fe.fill = isFillPath(fe.rel)
    lib.nBars = lib.nBars + #fe.bars
    for p, c in (fe.pitches or ""):gmatch("(%d+):(%d+)") do
      p = tonumber(p)
      lib.hist[p] = (lib.hist[p] or 0) + tonumber(c)
    end
  end
  for _ in pairs(lib.errors) do lib.nErr = lib.nErr + 1 end
  table.sort(lib.packs, function(a, b) return a.label:lower() < b.label:lower() end)
  return lib
end

local function saveIndex(lib)
  r.RecursiveCreateDirectory(dataDir(), 0)
  local path = indexPath(lib.root)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "w")
  if not f then return false end
  f:write("DRUMREBUILD\t", tostring(INDEX_VERSION), "\t", classSignature(), "\n")
  f:write("R\t", lib.root, "\n")
  f:write("D\t", lib.date or os.date("%Y-%m-%d %H:%M"), "\n")
  for _, fe in ipairs(lib.files) do
    f:write(("F\t%s\t%d\t%d\t%.3f\t%d\t%s\n"):format(fe.rel, fe.size, fe.ppq, fe.bpm or 0, fe.flat or 0, fe.pitches or ""))
    for _, b in ipairs(fe.bars) do
      f:write(("B\t%.10g\t%.10g\t%d\t%d\t%d\t%d\t%s\n"):format(b[1], b[2], b[3], b[4], b[5], b[6], b[7]))
    end
  end
  for rel, size in pairs(lib.errors) do f:write(("E\t%s\t%d\n"):format(rel, size)) end
  f:close()
  os.remove(path)
  return os.rename(tmp, path) and true or false
end

local function loadIndex(root)
  local path = indexPath(root)
  local total = fileSize(path)
  local f = total and io.open(path, "r")
  if not f then return nil end
  local header = f:read("l") or ""
  local ver, sig = header:match("^DRUMREBUILD\t(%d+)\t(.*)$")
  if tonumber(ver) ~= INDEX_VERSION or sig ~= classSignature() then
    f:close()
    return nil, "obsolete"
  end
  local lib = { root = root, files = {}, errors = {} }
  local cur, nl = nil, 0
  for line in f:lines() do
    local tag = line:sub(1, 1)
    if tag == "B" then
      if cur then
        local a, b, c, d, e, v, m = line:match("^B\t([^\t]+)\t([^\t]+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)\t(.*)$")
        if a then
          local bars = cur.bars
          bars[#bars + 1] = { tonumber(a), tonumber(b), tonumber(c), tonumber(d), tonumber(e), tonumber(v), m }
        end
      end
    elseif tag == "F" then
      local rel, size, ppq, bpm, flat, pit = line:match("^F\t(.-)\t(%d+)\t(%d+)\t([^\t]+)\t(%d+)\t(.*)$")
      if rel then
        cur = { rel = rel, size = tonumber(size), ppq = tonumber(ppq), bpm = tonumber(bpm) or 0, flat = tonumber(flat) or 0,
          pitches = pit, bars = {} }
        lib.files[#lib.files + 1] = cur
      else
        cur = nil
      end
    elseif tag == "E" then
      local rel, size = line:match("^E\t(.-)\t(%d+)$")
      if rel then lib.errors[rel] = tonumber(size) end
      cur = nil
    elseif tag == "D" then
      lib.date = line:sub(3)
    end
    nl = nl + 1
    if nl % 4000 == 0 then progress((f:seek() or 0) / total, "Chargement de l'index...") end
  end
  f:close()
  return finalizeLib(lib)
end

local function listMidiFiles(root)
  local out, stack, ndir = {}, { "" }, 0
  while #stack > 0 do
    local rel = table.remove(stack)
    local abs = (rel == "") and root or (root .. "/" .. rel)
    r.EnumerateFiles(abs, -1)
    local i = 0
    while true do
      local f = r.EnumerateFiles(abs, i)
      if not f then break end
      local ext = (f:match("%.([^%.]+)$") or ""):lower()
      if ext == "mid" or ext == "midi" then out[#out + 1] = (rel == "") and f or (rel .. "/" .. f) end
      i = i + 1
    end
    i = 0
    local subs = {}
    while true do
      local d = r.EnumerateSubdirectories(abs, i)
      if not d then break end
      if d:sub(1, 1) ~= "." then subs[#subs + 1] = (rel == "") and d or (rel .. "/" .. d) end
      i = i + 1
    end
    for j = #subs, 1, -1 do stack[#stack + 1] = subs[j] end
    ndir = ndir + 1
    if ndir % 20 == 0 then progress(0, ("Recherche des fichiers MIDI... %d trouvés"):format(#out)) end
  end
  table.sort(out)
  return out
end

local function buildIndex(root, full)
  progress(0, "Recherche des fichiers MIDI...")
  local old = (not full) and loadIndex(root) or nil
  local oldMap = {}
  if old then for _, fe in ipairs(old.files) do oldMap[fe.rel] = fe end end
  local files = listMidiFiles(root)
  if #files == 0 then fail("Aucun fichier .mid trouvé dans ce dossier.") end
  local lib = { root = root, files = {}, errors = {} }
  local nNew = 0
  for i, rel in ipairs(files) do
    local path = root .. "/" .. rel
    local size = fileSize(path) or -1
    local fe = oldMap[rel]
    if fe and fe.size == size then
      lib.files[#lib.files + 1] = fe
    elseif old and old.errors[rel] == size then
      lib.errors[rel] = size
    else
      local ok = false
      local data = readFile(path)
      if data then
        local okp, mf = pcall(parseMIDI, data)
        if okp and mf then
          local oka, bars, pitches = pcall(analyzeMidi, mf)
          if oka and bars and #bars > 0 then
            lib.files[#lib.files + 1] = { rel = rel, size = size, ppq = mf.ppq, bpm = detectBpm(rel, mf),
              flat = velFlatness(mf), pitches = pitchesToStr(pitches), bars = bars }
            ok = true
            nNew = nNew + 1
          end
        end
      end
      if not ok then lib.errors[rel] = size end
    end
    if i % 10 == 0 then progress(i / #files, ("Indexation : %d / %d fichiers"):format(i, #files)) end
  end
  lib.date = os.date("%Y-%m-%d %H:%M")
  saveIndex(lib)
  return finalizeLib(lib), nNew
end

---------------------------------------------------------------------------
-- Masques et « seaux » de mesures comparables
---------------------------------------------------------------------------
-- Extrait la moitié (1 ou 2) d'une mesure : renvoie mots, nb de mots, nb de pas
local function halfWords(w, nw, steps, which)
  local h = steps // 2
  local nw2 = max(1, (h + 63) // 64)
  local out = {}
  if nw == 1 then
    local m = (h >= 64) and -1 or ((1 << h) - 1)
    for c = 1, NC do
      local x = w[c]
      out[c] = (which == 1) and (x & m) or ((x >> h) & m)
    end
  else
    local start = (which == 1) and 0 or h
    for c = 1, NC do
      local base, ob = (c - 1) * nw, (c - 1) * nw2
      for k = 1, nw2 do out[ob + k] = 0 end
      for i = 0, h - 1 do
        local s = start + i
        local x = w[base + 1 + (s >> 6)] or 0
        if (x >> (s & 63)) & 1 == 1 then
          local idx = ob + 1 + (i >> 6)
          out[idx] = out[idx] | (1 << (i & 63))
        end
      end
    end
  end
  return out, nw2, h
end

local function dilate(w, nw, steps)
  local d = {}
  for c = 1, NC do
    for k = 1, nw do
      local idx = (c - 1) * nw + k
      local x = w[idx]
      d[idx] = (x | (x << 1) | (x >> 1)) & validMask(steps, k)
    end
  end
  return d
end

local function buildBuckets(lib)
  local B = { map = {}, list = {}, bySteps = {}, nUnits = 0, nFiles = 0, nPatterns = 0 }
  local function getB(key, steps, isHalf)
    local bk = B.map[key]
    if not bk then
      local nw = max(1, (steps + 63) // 64)
      local vm = {}
      for k = 1, nw do vm[k] = validMask(steps, k) end
      bk = { key = key, steps = steps, nw = nw, vm = vm, half = isHalf,
        P = 0, pm = {}, pc = {}, pu = {}, sig2p = {},
        n = 0, uf = {}, ub = {}, uh = {}, uvel = {}, ufill = {}, ubpm = {}, upat = {}, uflat = {}, lookup = {} }
      B.map[key] = bk
      B.list[#B.list + 1] = bk
    end
    return bk
  end
  local function addUnit(bk, w, sig, f, b, h, vel, fe)
    local nw = bk.nw
    local p = bk.sig2p[sig]
    if p == 0 then return end
    if not p then
      local cnt, tot = {}, 0
      for c = 1, NC do
        local n = 0
        for k = 1, nw do n = n + popcount(w[(c - 1) * nw + k]) end
        cnt[c] = n; tot = tot + n
      end
      if tot == 0 then bk.sig2p[sig] = 0; return end
      p = bk.P + 1
      bk.P = p
      bk.sig2p[sig] = p
      local mb, cb = (p - 1) * NC * nw, (p - 1) * NC
      for k = 1, NC * nw do bk.pm[mb + k] = w[k] end
      for c = 1, NC do bk.pc[cb + c] = cnt[c] end
      bk.pu[p] = {}
      B.nPatterns = B.nPatterns + 1
    end
    local u = bk.n + 1
    bk.n = u
    bk.uf[u], bk.ub[u], bk.uh[u], bk.uvel[u], bk.ubpm[u], bk.upat[u] = f, b, h, vel, fe.bpm or 0, p
    bk.uflat[u] = (fe.flat or 0) / 100
    bk.ufill[u] = fe.fill or bk.pc[(p - 1) * NC + C_T] >= 3
    local pu = bk.pu[p]
    pu[#pu + 1] = u
    bk.lookup[(f * 1024 + b) * 4 + h] = u
    B.nUnits = B.nUnits + 1
  end
  local nf = #lib.files
  for f, fe in ipairs(lib.files) do
    do
      B.nFiles = B.nFiles + 1
      for b, bar in ipairs(fe.bars) do
        local steps = bar[5]
        if steps > 0 and steps <= MAX_STEPS and bar[6] > 0 then
          local nw = max(1, (steps + 63) // 64)
          local w = parseHexWords(bar[7], NC * nw)
          local key = meterKey(bar[3], bar[4])
          addUnit(getB(key, steps, false), w, bar[7], f, b, 0, bar[6], fe)
          if bar[3] % 2 == 0 and steps % 2 == 0 then
            local hw1, nw2, hs = halfWords(w, nw, steps, 1)
            local hw2 = halfWords(w, nw, steps, 2)
            local hb = getB(key .. "|h", hs, true)
            addUnit(hb, hw1, wordsToHex(hw1, NC * nw2), f, b, 1, bar[6], fe)
            addUnit(hb, hw2, wordsToHex(hw2, NC * nw2), f, b, 2, bar[6], fe)
          end
        end
      end
    end
    if f % 100 == 0 then progress(f / nf, "Préparation de la bibliothèque...") end
  end
  for _, bk in ipairs(B.list) do
    local k = (bk.half and "h" or "f") .. bk.steps
    local cur = B.bySteps[k]
    if not cur or bk.n > cur.n then B.bySteps[k] = bk end
  end
  return B
end

-- Sélection (bibliothèques cochées + mots-clés) : fichiers autorisés, puis nombre
-- d'occurrences autorisées par motif (un motif sans occurrence autorisée est ignoré).
local function computeAllowed(lib, filter, off)
  local inc, exc = parseFilter(filter)
  local allowed, n = {}, 0
  for f, fe in ipairs(lib.files) do
    local ok = not off[fe.pack.dir] and passFilter(fe.rel, inc, exc)
    allowed[f] = ok
    if ok then n = n + 1 end
  end
  return allowed, n
end

local function applySelection(B, allowed)
  local done = 0
  for _, bk in ipairs(B.list) do
    local pa = {}
    for p = 1, bk.P do pa[p] = 0 end
    local uf, up = bk.uf, bk.upat
    for u = 1, bk.n do
      if allowed[uf[u]] then local p = up[u]; pa[p] = pa[p] + 1 end
      done = done + 1
      if done % 50000 == 0 then progress(nil, "Sélection des bibliothèques...") end
    end
    bk.pallow = pa
  end
end

local function bucketFor(B, su)
  return B.map[su.key] or B.bySteps[(su.half ~= 0 and "h" or "f") .. su.steps]
end

---------------------------------------------------------------------------
-- Analyse de la piste source
---------------------------------------------------------------------------
-- notes : {{qn, len, pitch, vel, chan}} ; barList : {{qs, qe, num, den, bpm, disp, rebuild}}
local function analyzeSource(notes, barList)
  local half = LEADQN
  table.sort(notes, function(a, b) return a.qn < b.qn end)
  local bars = {}
  for i, bl in ipairs(barList) do
    local steps = floor((bl.qe - bl.qs) * SPQ + 0.5)
    local nw = max(1, (steps + 63) // 64)
    local w = {}
    for k = 1, NC * nw do w[k] = 0 end
    bars[i] = { qs = bl.qs, qe = bl.qe, num = bl.num, den = bl.den, bpm = bl.bpm or 0, disp = bl.disp or i,
      rebuild = bl.rebuild ~= false and steps > 0 and steps <= MAX_STEPS,
      steps = steps, nw = nw, w = w, vs = 0, vn = 0, notes = {} }
  end
  local totals = {}
  for c = 1, NC do totals[c] = 0 end
  local nb, bi = #bars, 1
  for _, n in ipairs(notes) do
    n.cls = classOf(n.pitch, n.vel)
    while bi < nb and n.qn >= bars[bi + 1].qs - half do bi = bi + 1 end
    local bar = bars[bi]
    if bar and n.qn >= bar.qs - half and n.qn < bar.qe - half then
      n.bar = bi
      bar.notes[#bar.notes + 1] = n
    end
  end
  for _, bar in ipairs(bars) do
    local L = bar.notes
    if #L > 0 and bar.steps > 0 and bar.steps <= MAX_STEPS then
      local xs = {}
      for j, n in ipairs(L) do xs[j] = (n.qn - bar.qs) * SPQ end
      local sn = snapSteps(xs, #L)
      for j, n in ipairs(L) do
        if n.cls <= NC then
          local s = sn[j]
          if s < 0 then s = 0 elseif s >= bar.steps then s = bar.steps - 1 end
          local idx = (n.cls - 1) * bar.nw + 1 + (s >> 6)
          bar.w[idx] = bar.w[idx] | (1 << (s & 63))
          totals[n.cls] = totals[n.cls] + 1
        end
      end
    end
    for _, n in ipairs(L) do bar.vs = bar.vs + n.vel; bar.vn = bar.vn + 1 end
  end
  local sCounts = {}
  for _, bar in ipairs(bars) do
    bar.cnt, bar.tot = {}, 0
    for c = 1, NC do
      local k = 0
      for j = 1, bar.nw do k = k + popcount(bar.w[(c - 1) * bar.nw + j]) end
      bar.cnt[c] = k; bar.tot = bar.tot + k
    end
    bar.vel = bar.vn > 0 and bar.vs / bar.vn or 0
    if bar.tot > 0 then sCounts[#sCounts + 1] = bar.cnt[C_S] end
  end
  table.sort(sCounts)
  local med = sCounts[(#sCounts + 1) // 2] or 0
  for _, bar in ipairs(bars) do
    bar.fill = bar.cnt[C_T] >= 2 or bar.cnt[C_S] >= max(6, 1.8 * med)
  end
  return { bars = bars, totals = totals, notes = notes }
end

local function makeUnit(bar, bi, half)
  local u = { bar = bi, half = half, num = bar.num, den = bar.den, bpm = bar.bpm, vel = bar.vel, disp = bar.disp }
  if half == 0 then
    u.w, u.nw, u.steps = bar.w, bar.nw, bar.steps
    u.qs, u.len = bar.qs, bar.qe - bar.qs
    u.key = meterKey(bar.num, bar.den)
  else
    u.w, u.nw, u.steps = halfWords(bar.w, bar.nw, bar.steps, half)
    local hl = (bar.qe - bar.qs) / 2
    u.qs, u.len = bar.qs + ((half == 2) and hl or 0), hl
    u.key = meterKey(bar.num, bar.den) .. "|h"
  end
  u.cnt, u.tot = {}, 0
  for c = 1, NC do
    local k = 0
    for j = 1, u.nw do k = k + popcount(u.w[(c - 1) * u.nw + j]) end
    u.cnt[c] = k; u.tot = u.tot + k
  end
  u.fill = bar.fill
  if half ~= 0 then u.fill = bar.fill and (u.cnt[C_T] >= 1 or u.cnt[C_S] >= 3) end
  u.dil = dilate(u.w, u.nw, u.steps)
  u.sig = wordsToHex(u.w, NC * u.nw)
  return u
end

---------------------------------------------------------------------------
-- Comparaison
---------------------------------------------------------------------------
local function coarseScores(bk, su, W, out)
  local nw, P, pm, pc = bk.nw, bk.P, bk.pm, bk.pc
  local stride = NC * nw
  local cls, ws, na, nc = {}, {}, {}, 0
  for _, c in ipairs(COARSE) do
    if W[c] > 0 then nc = nc + 1; cls[nc] = c; ws[nc] = W[c]; na[nc] = su.cnt[c] end
  end
  if nc == 0 then
    for p = 1, P do out[p] = (bk.pallow and bk.pallow[p] == 0) and -1 or 0 end
    return
  end
  local sw = su.w
  local pa = bk.pallow
  for p = 1, P do
    if pa and pa[p] == 0 then out[p] = -1; goto continue end
    local mb, cb = (p - 1) * stride, (p - 1) * NC
    local s, wsum = 0, 0
    for j = 1, nc do
      local c = cls[j]
      local a, b = na[j], pc[cb + c]
      if a + b > 0 then
        local e = 0
        local o1, o2 = (c - 1) * nw, mb + (c - 1) * nw
        for k = 1, nw do
          local x = sw[o1 + k] & pm[o2 + k]
          if x ~= 0 then
            e = e + PC16[x & 0xFFFF] + PC16[(x >> 16) & 0xFFFF] + PC16[(x >> 32) & 0xFFFF] + PC16[(x >> 48) & 0xFFFF]
          end
        end
        s = s + ws[j] * 2 * e / (a + b)
        wsum = wsum + ws[j]
      end
    end
    out[p] = (wsum > 0) and (s / wsum) or 0
    ::continue::
  end
end

local function fineScore(bk, p, su, W)
  local nw = bk.nw
  local mb, cb = (p - 1) * NC * nw, (p - 1) * NC
  local pm, pc, vm = bk.pm, bk.pc, bk.vm
  local sw, sd = su.w, su.dil
  local b2 = W.beta2 or 1   -- > 1 : les coups manquants comptent plus que les coups en trop
  local s, wsum = 0, 0
  for c = 1, NC do
    local wc = W[c]
    if wc > 0 then
      local na, nb = su.cnt[c], pc[cb + c]
      if na > 0 or nb > 0 then
        local sim
        if na == 0 then sim = 1 / (1 + nb / b2)
        elseif nb == 0 then sim = 1 / (1 + na)
        else
          local e, ea, eb = 0, 0, 0
          local o1, o2 = (c - 1) * nw, mb + (c - 1) * nw
          for k = 1, nw do
            local a, b = sw[o1 + k], pm[o2 + k]
            local db = (b | (b << 1) | (b >> 1)) & vm[k]
            e = e + popcount(a & b)
            ea = ea + popcount(a & db)
            eb = eb + popcount(b & sd[o1 + k])
          end
          local rc = (e + NEAR * (ea - e)) / na
          local pr = (e + NEAR * (eb - e)) / nb
          local den = b2 * pr + rc
          sim = (den > 0) and ((1 + b2) * rc * pr / den) or 0
        end
        s = s + wc * sim
        wsum = wsum + wc
      end
    end
  end
  return (wsum > 0) and (s / wsum) or 0
end

local function unitExtras(bk, u, su, cm)
  local e = -0.1 * abs(bk.uvel[u] - su.vel) / 127
  if cm.tempoW > 0 then
    local fb = bk.ubpm[u]
    if fb > 0 and su.bpm > 0 then
      e = e - cm.tempoW * min(1, abs(math.log(fb / su.bpm) / LOG2))
    else
      e = e - cm.tempoW * 0.15
    end
  end
  local lf = bk.ufill[u]
  if lf and not su.fill then e = e - 0.12 elseif su.fill and not lf then e = e - 0.04 end
  if su.half ~= 0 and bk.uh[u] ~= su.half then e = e - 0.02 end
  if cm.avoidFlat then
    local fl = bk.uflat[u] or 0
    if fl > 0.7 then e = e - 0.3 * min(1, (fl - 0.7) / 0.25) end   -- rien sous 70, maximum à 95
  end
  return e
end

local function topIndices(scores, n, M, rnd)
  local res = {}
  local valid = 0
  for i = 1, n do if scores[i] >= 0 then valid = valid + 1 end end
  if valid <= M then
    for i = 1, n do if scores[i] >= 0 then res[#res + 1] = i end end
    return res
  end
  local NB = 200
  local hist = {}
  for b = 0, NB do hist[b] = 0 end
  for i = 1, n do
    if scores[i] >= 0 then
      local b = floor(scores[i] * NB)
      if b > NB then b = NB end
      hist[b] = hist[b] + 1
    end
  end
  local acc, thr = 0, 0
  for b = NB, 0, -1 do
    if acc + hist[b] >= M then thr = b; break end
    acc = acc + hist[b]
  end
  local prob = (M - acc) / max(1, hist[thr])
  for i = 1, n do
    if scores[i] >= 0 then
      local b = floor(scores[i] * NB)
      if b > NB then b = NB end
      if b > thr or (b == thr and (prob >= 1 or rnd() < prob)) then res[#res + 1] = i end
    end
  end
  return res
end

local function computeCands(bk, su, W, cm)
  if bk.P == 0 then return {} end
  coarseScores(bk, su, W, cm.scratch)
  local top = topIndices(cm.scratch, bk.P, CAND_M, cm.rnd)
  local cands = {}
  for _, p in ipairs(top) do
    local fs = fineScore(bk, p, su, W)
    local pu = bk.pu[p]
    if bk.pallow and bk.pallow[p] < #pu then
      local al, l2 = cm.allowed, {}
      for _, u in ipairs(pu) do if al[bk.uf[u]] then l2[#l2 + 1] = u end end
      pu = l2
    end
    local ni = #pu
    local stepI = (ni > INST_CAP) and (ni / INST_CAP) or 1
    local j = 1 + ((stepI > 1) and cm.rnd() * (stepI - 1) or 0)
    while j <= ni + 1e-9 do
      local u = pu[floor(j)]
      cands[#cands + 1] = { u = u, f = bk.uf[u], b = bk.ub[u], h = bk.uh[u], fine = fs, s = fs + unitExtras(bk, u, su, cm) }
      j = j + stepI
    end
  end
  table.sort(cands, function(a, b) return a.s > b.s end)
  for i = #cands, CAND_K + 1, -1 do cands[i] = nil end
  return cands
end

---------------------------------------------------------------------------
-- Enchaînement (programmation dynamique avec continuité)
---------------------------------------------------------------------------
local function succKey(c, nextHalf, lib)
  local fe = lib.files[c.f]
  local nb = #fe.bars
  local endMid = (c.h == 1)
  if nextHalf == 0 and endMid then return nil end
  if nextHalf ~= 0 and endMid then return (c.f * 1024 + c.b) * 4 + 2, false end
  local b2, wrap = c.b + 1, false
  if b2 > nb then
    if fe.fill then return nil end
    b2, wrap = 1, true
  end
  return (c.f * 1024 + b2) * 4 + ((nextHalf == 0) and 0 or 1), wrap
end

local function adjacent(a, b) return abs(a.qs + a.len - b.qs) < 1e-6 end

local function runDP(units, lists, lib, st, cm, W)
  local n = #units
  if n == 0 then return {} end
  local contB = 0.2 * st.coherence / 100
  local fileB = 0.05 * st.coherence / 100
  local noiseA = 0.12 * st.variation / 100
  local rnd = cm.rnd
  local prev = nil
  local layers = {}
  for i = 1, n do
    local su = units[i]
    local list, seen = {}, {}
    for _, c in ipairs(lists[i]) do
      local k = (c.f * 1024 + c.b) * 4 + c.h
      if not seen[k] then
        local cc = { u = c.u, f = c.f, b = c.b, h = c.h, s = c.s, fine = c.fine, key = k }
        list[#list + 1] = cc
        seen[k] = cc
      end
    end
    local adj = (i > 1) and adjacent(units[i - 1], su)
    if adj and contB > 0 then
      local bk = su.bk
      for _, pc in ipairs(prev) do
        local k = succKey(pc, su.half, lib)
        if k and not seen[k] then
          local u = bk.lookup[k]
          if u and (not cm.allowed or cm.allowed[bk.uf[u]]) then
            local fs = fineScore(bk, bk.upat[u], su, W)
            local cc = { u = u, f = bk.uf[u], b = bk.ub[u], h = bk.uh[u], fine = fs, s = fs + unitExtras(bk, u, su, cm), key = k }
            list[#list + 1] = cc
            seen[k] = cc
          end
        end
      end
    end
    for _, c in ipairs(list) do c.ls = c.s + noiseA * rnd() end
    if i == 1 then
      for _, c in ipairs(list) do c.acc = c.ls end
    else
      local succ = {}
      if adj then
        for _, pc in ipairs(prev) do
          local k, wrap = succKey(pc, su.half, lib)
          if k then
            local L = succ[k]
            if not L then L = {}; succ[k] = L end
            L[#L + 1] = pc
            L[#L + 1] = wrap
          end
        end
      end
      local bestAll, bestAllC = -math.huge, nil
      local bestFile = {}
      for _, pc in ipairs(prev) do
        if pc.acc > bestAll then bestAll, bestAllC = pc.acc, pc end
        local bf = bestFile[pc.f]
        if not bf or pc.acc > bf.acc then bestFile[pc.f] = pc end
      end
      for _, c in ipairs(list) do
        local best, bc, cont = bestAll, bestAllC, false
        local bf = bestFile[c.f]
        if bf and bf.acc + fileB > best then best, bc = bf.acc + fileB, bf end
        local L = succ[c.key]
        if L then
          for j = 1, #L, 2 do
            local v = L[j].acc + (L[j + 1] and contB * 0.6 or contB)
            if v >= best then best, bc, cont = v, L[j], true end
          end
        end
        c.acc = best + c.ls
        c.prev = bc
        c.cont = cont
      end
    end
    if #list > BEAM then
      table.sort(list, function(a, b) return a.acc > b.acc end)
      for j = #list, BEAM + 1, -1 do list[j] = nil end
    end
    layers[i] = list
    prev = list
  end
  local best, bc = -math.huge, nil
  for _, c in ipairs(layers[n]) do if c.acc > best then best, bc = c.acc, c end end
  local chosen = {}
  for i = n, 1, -1 do
    chosen[i] = bc
    bc = bc and bc.prev
  end
  return chosen
end

---------------------------------------------------------------------------
-- Rendu des notes
---------------------------------------------------------------------------
local function getMidi(lib, f)
  local mf = state.midiCache[f]
  if mf == nil then
    if state.midiCacheN > 300 then state.midiCache, state.midiCacheN = {}, 0 end
    local data = readFile(lib.root .. "/" .. lib.files[f].rel)
    local ok, res = false, nil
    if data then ok, res = pcall(parseMIDI, data) end
    mf = (ok and res) or false
    state.midiCache[f] = mf
    state.midiCacheN = state.midiCacheN + 1
  end
  return mf or nil
end

local function keptClasses(st)
  local k = {}
  if st.keepK then k[C_K] = true end
  if st.keepS then k[C_S] = true; k[C_SG] = true end
  if st.keepT then k[C_T] = true end
  if st.keepC then k[C_H] = true; k[C_HO] = true; k[C_R] = true; k[C_C] = true; k[C_P] = true end
  return k
end

local function lowerBound(notes, tick)
  local lo, hi = 1, #notes + 1
  while lo < hi do
    local mid = (lo + hi) // 2
    if notes[mid][1] < tick then lo = mid + 1 else hi = mid end
  end
  return lo
end

local function render(src, units, chosen, layersDef, lib, st)
  local outN, outC = {}, {}
  local chan = src.chan
  local q0, q1 = src.q0, src.q1
  local half = LEADQN
  local keep = keptClasses(st)
  local human = st.human / 100
  local velA = st.velAdapt / 100

  -- « Retirer les coups en trop » : classes à filtrer -> familles à chercher dans la piste
  local trimSet, trimmed = {}, 0
  if st.trimExtra then
    local function fam(enabled, classes, lookup)
      if not enabled then return end
      local present = false
      for _, c in ipairs(lookup) do if (src.totals[c] or 0) > 0 then present = true end end
      if present then for _, c in ipairs(classes) do trimSet[c] = lookup end end
    end
    fam(st.trimK, { C_K }, { C_K })
    fam(st.trimS, st.trimKeepGhost and { C_S } or { C_S, C_SG }, { C_S, C_SG })
    fam(st.trimT, { C_T }, { C_T })
    -- cymbales : un coup est gardé là où ta piste a un coup de cymbale, quelle qu'elle soit
    -- (main droite sur une crash ou une china dans le groove, charley dans ta piste...)
    local CYM = { C_H, C_HO, C_R, C_C }
    fam(st.trimHR, { C_H, C_HO, C_R }, CYM)
    fam(st.trimC, { C_C }, CYM)
  end
  local function srcHas(u, lookup, stp)
    for _, c in ipairs(lookup) do
      local base = (c - 1) * u.nw
      for d = -1, 1 do
        local x = stp + d
        if x >= 0 and x < u.steps and (u.w[base + 1 + (x >> 6)] >> (x & 63)) & 1 == 1 then return true end
      end
    end
    return false
  end

  local function push(qn, len, pitch, vel, ch)
    if qn < q0 then
      if qn > q0 - half then qn = q0 else return end
    end
    if qn >= q1 - 1e-9 then return end
    vel = floor(vel + 0.5)
    if vel < 1 then vel = 1 elseif vel > 127 then vel = 127 end
    outN[#outN + 1] = { qn = qn, len = len, pitch = pitch, vel = vel, chan = ch }
  end

  local ranges = {}
  for _, u in ipairs(units) do ranges[#ranges + 1] = { u.qs - half, u.qs + u.len - half } end
  table.sort(ranges, function(a, b) return a[1] < b[1] end)
  local function inRebuilt(qn)
    local lo, hi = 1, #ranges
    while lo <= hi do
      local mid = (lo + hi) // 2
      local rg = ranges[mid]
      if qn < rg[1] then hi = mid - 1
      elseif qn >= rg[2] then lo = mid + 1
      else return true end
    end
    return false
  end

  for ui, u in ipairs(units) do
    local borrow = {}
    for li, L in ipairs(layersDef) do
      local c = chosen[li][ui]
      local mf = c and getMidi(lib, c.f)
      if mf then
        local fe = lib.files[c.f]
        local bar = fe.bars[c.b]
        local ppq = fe.ppq
        local uS = bar[1] + ((c.h == 2) and bar[2] / 2 or 0)
        local uL = (c.h == 0) and bar[2] or bar[2] / 2
        local stepT = ppq / SPQ
        local lo, hi = uS - LEAD * stepT, uS + uL - LEAD * stepT
        local scale = u.len / (uL / ppq)
        local dv = (u.vel - (bar[6] or u.vel)) * velA
        local notes = mf.notes
        local i0 = lowerBound(notes, lo)
        local i1 = i0
        while i1 <= #notes and notes[i1][1] < hi do i1 = i1 + 1 end
        local xs = {}
        for i = i0, i1 - 1 do xs[i - i0 + 1] = (notes[i][1] - uS) / stepT end
        local sn = snapSteps(xs, i1 - i0)
        for i = i0, i1 - 1 do
          local n = notes[i]
          local tk = n[1]
          local cls = classOf(n[2], n[3])
          if L.cls[cls] then
            local off = (tk - uS) / ppq
            local stp = sn[i - i0 + 1]
            local grid = stp / SPQ
            local dev = off - grid
            if keep[cls] then
              local bc = borrow[cls]
              if not bc then bc = {}; borrow[cls] = bc end
              if not bc[stp] then bc[stp] = { dev = dev * scale, vel = n[3] } end
            elseif trimSet[cls] and not srcHas(u, trimSet[cls], stp) then
              trimmed = trimmed + 1
            else
              local lenq = min(max((n[5] - tk) / ppq, 1 / 64), 0.5)
              push(u.qs + (grid + dev * human) * scale, lenq, n[2], n[3] + dv, chan)
            end
          end
        end
        if L.cls[C_H] and not keep[C_H] then
          local ccs = mf.ccs
          for i = lowerBound(ccs, lo), #ccs do
            local cc = ccs[i]
            if cc[1] >= hi then break end
            local qn = u.qs + (cc[1] - uS) / ppq * scale
            if qn >= q0 and qn < q1 then
              outC[#outC + 1] = { qn = qn, msg = 0xB0, chan = chan, m2 = cc[2], m3 = cc[3] }
            end
          end
        end
      end
    end
    -- éléments conservés de la piste d'origine
    local kept = {}
    for _, n in ipairs(src.bars[u.bar].notes) do
      if keep[n.cls] and n.qn >= u.qs - half and n.qn < u.qs + u.len - half then kept[#kept + 1] = n end
    end
    if #kept > 0 then
      local xs = {}
      for j, n in ipairs(kept) do xs[j] = (n.qn - u.qs) * SPQ end
      local sn = snapSteps(xs, #kept)
      for j, n in ipairs(kept) do
        local qn, vel = n.qn, n.vel
        if st.borrowHuman then
          local stp = sn[j]
          local bc = borrow[n.cls]
          local hit = bc and bc[stp]
          if hit then
            local dv2 = max(-0.4 / SPQ, min(0.4 / SPQ, hit.dev))   -- emprunt limité à ±0,4 pas
            qn = u.qs + stp / SPQ + dv2 * human
            vel = hit.vel + (n.vel - hit.vel) * velA
          end
        end
        push(qn, n.len, n.pitch, vel, n.chan)
      end
    end
  end

  -- tout ce qui n'est pas reconstruit est recopié tel quel
  for _, n in ipairs(src.notes) do
    if not inRebuilt(n.qn) then push(n.qn, n.len, n.pitch, n.vel, n.chan) end
  end
  for _, c in ipairs(src.ccs or {}) do
    if keep[C_H] or not inRebuilt(c.qn) then outC[#outC + 1] = c end
  end

  -- doublons et chevauchements d'une même note
  table.sort(outN, function(a, b)
    if a.pitch ~= b.pitch then return a.pitch < b.pitch end
    return a.qn < b.qn
  end)
  local res = {}
  for i, n in ipairs(outN) do
    local nx = outN[i + 1]
    local keepIt = true
    if nx and nx.pitch == n.pitch then
      if nx.qn - n.qn < 1 / 96 then
        if n.vel > nx.vel then nx.vel = n.vel end
        keepIt = false
      elseif n.qn + n.len > nx.qn - 1e-4 then
        n.len = max(1 / 256, nx.qn - n.qn - 1e-4)
      end
    end
    if keepIt then res[#res + 1] = n end
  end
  table.sort(res, function(a, b) return a.qn < b.qn end)
  table.sort(outC, function(a, b) return a.qn < b.qn end)
  return res, outC, trimmed
end

---------------------------------------------------------------------------
-- Reconstruction d'une source
---------------------------------------------------------------------------
local function rebuildSource(src, lib, B, st, cm, prog)
  local layersDef = (st.mode == 2) and LAYER_PRESETS[st.layers].layers or FULL_LAYERS
  local baseW = { st.wK, st.wS, st.wSG, st.wH, st.wHO, st.wR, st.wC, st.wT }
  for c = 1, NC do if src.totals[c] == 0 then baseW[c] = 0 end end
  local beta2 = st.trimExtra and 4 or 1
  baseW.beta2 = beta2
  baseW.id = table.concat(baseW, ",") .. "|b" .. beta2
  local LW = {}
  for li, L in ipairs(layersDef) do
    local w = {}
    for c = 1, NC do w[c] = (L.cls[c] and 1 or 0.25) * baseW[c] end
    w.beta2 = beta2
    w.id = table.concat(w, ",") .. "|b" .. beta2
    LW[li] = w
  end

  local function getCands(su, W)
    local bk = su.bk
    if not bk then return {} end
    local key = table.concat({ bk.key, su.sig, W.id, floor(su.bpm + 0.5), su.fill and 1 or 0, floor(su.vel / 8), su.half }, "|")
    local c = cm.cache[key]
    if not c then
      c = computeCands(bk, su, W, cm)
      cm.cache[key] = c
    end
    return c
  end

  local function halvesOf(bar, bi)
    local t = {}
    for h = 1, 2 do
      local hu = makeUnit(bar, bi, h)
      if hu.tot > 0 then hu.bk = bucketFor(B, hu); t[#t + 1] = hu end
    end
    return t
  end

  local units = {}
  local nb = #src.bars
  for bi, bar in ipairs(src.bars) do
    if bar.rebuild and bar.tot > 0 then
      local halvable = (floor(bar.num + 0.5) % 2 == 0) and (bar.steps % 2 == 0)
      local full = makeUnit(bar, bi, 0)
      full.bk = bucketFor(B, full)
      local g = halvable and st.gran or 1
      local pick
      if g == 1 then
        pick = { full }
      elseif g == 2 then
        pick = halvesOf(bar, bi)
      else
        local cf = getCands(full, baseW)
        local bestF = cf[1] and cf[1].fine or -1
        if bestF >= st.autoThr or not full.bk then
          pick = { full }
        else
          local hs = halvesOf(bar, bi)
          local sum = 0
          for h = 1, 2 do
            local hu
            for _, x in ipairs(hs) do if x.half == h then hu = x end end
            if hu then
              local ch = getCands(hu, baseW)
              sum = sum + (ch[1] and ch[1].fine or 0)
            else
              sum = sum + 1
            end
          end
          if #hs > 0 and sum / 2 > bestF + 0.04 then pick = hs else pick = { full } end
        end
      end
      for _, u in ipairs(pick) do units[#units + 1] = u end
    end
    if prog then prog(0.6 * bi / max(1, nb)) end
  end

  local okUnits, failed = {}, 0
  for ui, u in ipairs(units) do
    u.lists = {}
    local ok = (u.bk ~= nil)
    if ok then
      for li = 1, #layersDef do
        local cl = getCands(u, LW[li])
        if #cl == 0 then ok = false; break end
        u.lists[li] = cl
      end
    end
    u.ok = ok
    if ok then okUnits[#okUnits + 1] = u else failed = failed + 1 end
    if prog then prog(0.6 + 0.3 * ui / max(1, #units)) end
  end

  local chosen = {}
  for li = 1, #layersDef do
    local lists = {}
    for i, u in ipairs(okUnits) do lists[i] = u.lists[li] end
    chosen[li] = runDP(okUnits, lists, lib, st, cm, LW[li])
  end
  if prog then prog(0.95) end

  local notes, ccs, trimmed = render(src, okUnits, chosen, layersDef, lib, st)

  -- rapport
  local rows, sum, cnt, conts = {}, 0, 0, 0
  for i, u in ipairs(okUnits) do
    local label = tostring(u.disp) .. ((u.half == 1) and " (1/2)" or (u.half == 2) and " (2/2)" or "")
    for li, L in ipairs(layersDef) do
      local c = chosen[li][i]
      if c then
        local fe = lib.files[c.f]
        rows[#rows + 1] = { bar = label, layer = L.name, file = shortName(fe.rel), rel = fe.rel,
          libBar = tostring(c.b) .. ((c.h == 1) and "a" or (c.h == 2) and "b" or ""),
          score = c.fine or 0, cont = c.cont }
        sum = sum + (c.fine or 0); cnt = cnt + 1
        if c.cont then conts = conts + 1 end
      end
    end
  end
  return { notes = notes, ccs = ccs, rows = rows, nUnits = #okUnits, failed = failed, trimmed = trimmed,
    avg = (cnt > 0) and (sum / cnt) or 0, conts = conts, nChoices = cnt, layers = #layersDef }
end

---------------------------------------------------------------------------
-- Entrées / sorties REAPER
---------------------------------------------------------------------------
local P_EXT_SRC = "P_EXT:" .. EXT_SECTION .. "_src"

local function takeGUID(take)
  local _, g = r.GetSetMediaItemTakeInfo_String(take, "GUID", "", false)
  return g or ""
end

-- Renvoie la prise d'origine (et la prise reconstruite si l'active en est une)
local function resolveSourceTake(item)
  local act = r.GetActiveTake(item)
  if not act then return nil end
  local _, srcG = r.GetSetMediaItemTakeInfo_String(act, P_EXT_SRC, "", false)
  if srcG and srcG ~= "" then
    for i = 0, r.CountTakes(item) - 1 do
      local tk = r.GetTake(item, i)
      if tk and takeGUID(tk) == srcG then return tk, act end
    end
    return nil, nil, "output"
  end
  return act, nil
end

local function readSource(item, take, st)
  local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
  local q0 = r.TimeMap2_timeToQN(0, pos)
  local q1 = r.TimeMap2_timeToQN(0, pos + len)
  local loopLen = 0
  if r.GetMediaItemInfo_Value(item, "B_LOOPSRC") > 0.5 then
    local l, isQN = r.GetMediaSourceLength(r.GetMediaItemTake_Source(take))
    if isQN and l and l > 0 then loopLen = l end
  end
  local notes, ccs, chanCount = {}, {}, {}
  local _, nn, ncc = r.MIDI_CountEvts(take)
  for i = 0, nn - 1 do
    local ok, _, muted, sp, ep, chan, pitch, vel = r.MIDI_GetNote(take, i)
    if ok and not muted then
      local qs = r.MIDI_GetProjQNFromPPQPos(take, sp)
      local ql = r.MIDI_GetProjQNFromPPQPos(take, ep) - qs
      chanCount[chan] = (chanCount[chan] or 0) + 1
      local k, qn = 0, qs
      repeat
        if qn >= q0 - LEADQN and qn < q1 then
          notes[#notes + 1] = { qn = qn, len = ql, pitch = pitch, vel = vel, chan = chan }
        end
        k = k + 1
        qn = qs + k * loopLen
      until loopLen <= 0 or qn >= q1 or k > 100000
    end
  end
  for i = 0, ncc - 1 do
    local ok, _, muted, pp, msg, chan, m2, m3 = r.MIDI_GetCC(take, i)
    if ok and not muted then
      local qs = r.MIDI_GetProjQNFromPPQPos(take, pp)
      local k, qn = 0, qs
      repeat
        if qn >= q0 and qn < q1 then ccs[#ccs + 1] = { qn = qn, msg = msg, chan = chan, m2 = m2, m3 = m3 } end
        k = k + 1
        qn = qs + k * loopLen
      until loopLen <= 0 or qn >= q1 or k > 100000
    end
  end
  local chan, best = 9, -1
  for ch, c in pairs(chanCount) do if c > best then chan, best = ch, c end end

  local tsq0, tsq1
  if st.useTimeSel then
    local ts, te = r.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)
    if te > ts then tsq0, tsq1 = r.TimeMap2_timeToQN(0, ts), r.TimeMap2_timeToQN(0, te) end
  end
  local bars, qn, guard = {}, q0, 0
  while qn < q1 - 1e-6 and guard < 20000 do
    local _, qs, qe = r.TimeMap_QNToMeasures(0, qn + 1e-7)
    if not qs or not qe or qe <= qs + 1e-9 then break end
    local t = r.TimeMap2_QNToTime(0, qs)
    local num, den, bpm = r.TimeMap_GetTimeSigAtTime(0, t)
    local _, meas = r.TimeMap2_timeToBeats(0, t + 1e-9)
    local mid = (qs + qe) / 2
    bars[#bars + 1] = { qs = qs, qe = qe, num = num, den = den, bpm = bpm, disp = floor(meas or 0) + 1,
      rebuild = (not tsq0) or (mid >= tsq0 and mid < tsq1) }
    qn = qe
    guard = guard + 1
  end
  local A = analyzeSource(notes, bars)
  A.ccs, A.q0, A.q1, A.chan, A.item, A.take = ccs, q0, q1, chan, item, take
  return A
end

local function clearTake(take)
  local _, nn, ncc, ntx = r.MIDI_CountEvts(take)
  for i = nn - 1, 0, -1 do r.MIDI_DeleteNote(take, i) end
  for i = ncc - 1, 0, -1 do r.MIDI_DeleteCC(take, i) end
end

local function addMidiTake(item, name)
  local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
  local q0, q1 = r.TimeMap2_timeToQN(0, pos), r.TimeMap2_timeToQN(0, pos + len)
  local ticks = max(1, floor((q1 - q0) * 960 + 0.5))
  local ok, chunk = r.GetItemStateChunk(item, "", false)
  if not ok or not chunk then return nil end
  local last = chunk:match(".*()>")
  if not last then return nil end
  local before = r.CountTakes(item)
  local safe = name:gsub('"', "'")
  local tk = ('TAKE\nNAME "%s"\n<SOURCE MIDI\nHASDATA 1 960 QN\nE %d b0 7b 00\n>\n'):format(safe, ticks)
  r.SetItemStateChunk(item, chunk:sub(1, last - 1) .. tk .. chunk:sub(last), false)
  local n = r.CountTakes(item)
  if n <= before then return nil end
  local take = r.GetTake(item, n - 1)
  if not take or not r.TakeIsMIDI(take) then return nil end
  r.SetActiveTake(take)
  return take
end

local function createTrackItem(item, name, trackMap)
  local tr = r.GetMediaItem_Track(item)
  local nt = trackMap and trackMap[tr]
  if not nt then
    local idx = floor(r.GetMediaTrackInfo_Value(tr, "IP_TRACKNUMBER"))
    r.InsertTrackAtIndex(idx, true)
    nt = r.GetTrack(0, idx)
    local _, tn = r.GetSetMediaTrackInfo_String(tr, "P_NAME", "", false)
    r.GetSetMediaTrackInfo_String(nt, "P_NAME", ((tn ~= "") and tn or "Batterie") .. " - " .. TAKE_PREFIX, true)
    if trackMap then trackMap[tr] = nt end
  end
  local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
  local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
  local it = r.CreateNewMIDIItemInProj(nt, pos, pos + len, false)
  return it and r.GetActiveTake(it)
end

local function writeEvents(take, res)
  for _, n in ipairs(res.notes) do
    local sp = r.MIDI_GetPPQPosFromProjQN(take, n.qn)
    local ep = r.MIDI_GetPPQPosFromProjQN(take, n.qn + n.len)
    if ep <= sp then ep = sp + 1 end
    r.MIDI_InsertNote(take, false, false, sp, ep, n.chan, n.pitch, n.vel, true)
  end
  for _, c in ipairs(res.ccs) do
    r.MIDI_InsertCC(take, false, false, r.MIDI_GetPPQPosFromProjQN(take, c.qn), c.msg, c.chan, c.m2, c.m3)
  end
  r.MIDI_Sort(take)
end

local function gatherTargets(regen)
  local targets, skipped = {}, 0
  local n = r.CountSelectedMediaItems(0)
  for i = 0, n - 1 do
    local item = r.GetSelectedMediaItem(0, i)
    local srcTake, rebuildTake = resolveSourceTake(item)
    if srcTake and r.TakeIsMIDI(srcTake) then
      local t = { item = item, srcTake = srcTake }
      if regen then
        if rebuildTake then
          t.reuseTake = rebuildTake
        else
          local L = state.last[item]
          if L and L.outTake and r.ValidatePtr2(0, L.outTake, "MediaItem_Take*") then t.reuseTake = L.outTake end
        end
      end
      targets[#targets + 1] = t
    else
      skipped = skipped + 1
    end
  end
  if #targets == 0 and regen then
    for item, L in pairs(state.last) do
      if r.ValidatePtr2(0, item, "MediaItem*") and L.srcTake and r.ValidatePtr2(0, L.srcTake, "MediaItem_Take*") then
        local t = { item = item, srcTake = L.srcTake }
        if L.outTake and r.ValidatePtr2(0, L.outTake, "MediaItem_Take*") then t.reuseTake = L.outTake end
        targets[#targets + 1] = t
      end
    end
  end
  return targets, skipped
end

---------------------------------------------------------------------------
-- Tâches (exécutées par morceaux pour garder l'interface fluide)
---------------------------------------------------------------------------
local function packKeyFor(root) return "packsOff_" .. hashStr(normRoot(root):lower()) end

local function loadPackOff(root)
  local off = {}
  for d in (r.GetExtState(EXT_SECTION, packKeyFor(root)) or ""):gmatch("[^|]+") do off[d] = true end
  state.packOff = off
  state.selVersion = (state.selVersion or 0) + 1
end

local function savePackOff()
  if not state.lib then return end
  local t = {}
  for d in pairs(state.packOff or {}) do t[#t + 1] = d end
  table.sort(t)
  r.SetExtState(EXT_SECTION, packKeyFor(state.lib.root), table.concat(t, "|"), true)
  state.selVersion = (state.selVersion or 0) + 1
end

local function setLib(lib)
  if lib then loadPackOff(lib.root) end
  state.lib = lib
  state.buckets, state.bucketsKey = nil, nil
  state.midiCache, state.midiCacheN = {}, 0
end

local function ensureLib(root)
  root = normRoot(root)
  if root == "" then fail("Choisis d'abord le dossier de ta bibliothèque MIDI.") end
  if state.lib and state.lib.root == root then return state.lib end
  local lib, why = loadIndex(root)
  if not lib then
    if why == "obsolete" then
      lib = buildIndex(root, true)
    else
      fail("Bibliothèque pas encore indexée : clique sur « Indexer / mettre à jour ».")
    end
  end
  setLib(lib)
  return lib
end

local function ensureBuckets(lib)
  local key = tostring(lib)
  if state.buckets and state.bucketsKey == key then return state.buckets end
  local B = buildBuckets(lib)
  if B.nUnits == 0 then fail("Aucune mesure exploitable dans la bibliothèque.") end
  state.buckets, state.bucketsKey = B, key
  return B
end

local function makeMatchCtx(st)
  return { cache = {}, scratch = {}, rnd = math.random, tempoW = st.tempoW, avoidFlat = st.avoidFlat }
end

local function jobIndex(full)
  local root = normRoot(settings.libRoot)
  if root == "" then fail("Choisis d'abord le dossier de ta bibliothèque MIDI.") end
  setLib(nil)
  local lib, nNew = buildIndex(root, full)
  setLib(lib)
  state.msg = ("Index à jour : %d fichiers, %d mesures (%d nouveaux, %d illisibles)."):format(
    #lib.files, lib.nBars, nNew, lib.nErr)
end

local function jobLoad()
  local lib = ensureLib(settings.libRoot)
  state.msg = ("Index chargé : %d fichiers, %d mesures."):format(#lib.files, lib.nBars)
end

local function jobRebuild(regen)
  if regen then settings.seed = (settings.seed % 99999) + 1 end
  local targets, skipped = gatherTargets(regen)
  if #targets == 0 then
    fail("Sélectionne au moins un item MIDI de batterie (l'item d'origine, pas un item de sortie).")
  end
  local st = {}
  for k, v in pairs(settings) do st[k] = v end
  -- lecture des sources tout de suite (avant que le projet ne change)
  for _, t in ipairs(targets) do t.src = readSource(t.item, t.srcTake, st) end
  local lib = ensureLib(st.libRoot)
  local B = ensureBuckets(lib)
  local allowed, nAllowed = computeAllowed(lib, st.filter, state.packOff or {})
  if nAllowed == 0 then
    fail("Aucun groove utilisable : coche au moins une bibliothèque (et vérifie les mots-clés).")
  end
  applySelection(B, allowed)
  math.randomseed(st.seed)
  local cm = makeMatchCtx(st)
  cm.allowed = allowed
  for ti, t in ipairs(targets) do
    t.res = rebuildSource(t.src, lib, B, st, cm, function(f)
      progress((ti - 1 + f) / #targets, ("Reconstruction : item %d / %d"):format(ti, #targets))
    end)
  end
  -- écriture (un seul bloc d'annulation, sans interruption)
  r.Undo_BeginBlock()
  r.PreventUIRefresh(1)
  local trackMap, written, report = {}, 0, { items = {} }
  local name = ("%s s%d"):format(TAKE_PREFIX, st.seed)
  for _, t in ipairs(targets) do
    if r.ValidatePtr2(0, t.item, "MediaItem*") and r.ValidatePtr2(0, t.srcTake, "MediaItem_Take*") then
      local take = t.reuseTake
      if take and r.ValidatePtr2(0, take, "MediaItem_Take*") then
        clearTake(take)
      else
        take = nil
        if st.output == 1 then take = addMidiTake(t.item, name) end
        if not take then take = createTrackItem(t.item, name, trackMap) end
      end
      if take then
        r.GetSetMediaItemTakeInfo_String(take, "P_NAME", name, true)
        r.GetSetMediaItemTakeInfo_String(take, P_EXT_SRC, takeGUID(t.srcTake), true)
        writeEvents(take, t.res)
        state.last[t.item] = { srcTake = t.srcTake, outTake = take }
        written = written + 1
        local _, iname = r.GetSetMediaItemTakeInfo_String(t.srcTake, "P_NAME", "", false)
        report.items[#report.items + 1] = { name = iname, res = t.res }
      end
    end
  end
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  r.Undo_EndBlock(SCRIPT_TITLE .. " : reconstruction", -1)
  state.report = report
  local nU, sum, nC, conts, failed, trimmedAll = 0, 0, 0, 0, 0, 0
  for _, it in ipairs(report.items) do
    trimmedAll = trimmedAll + (it.res.trimmed or 0)
    nU = nU + it.res.nUnits
    sum = sum + it.res.avg * it.res.nChoices
    nC = nC + it.res.nChoices
    conts = conts + it.res.conts
    failed = failed + it.res.failed
  end
  state.msg = ("%d item(s) reconstruit(s) (graine %d) : %d segments, similarité moyenne %d %%, %d enchaînements naturels."):format(
    written, st.seed, nU, floor(100 * sum / max(1, nC) + 0.5), conts)
  if st.trimExtra then state.msg = state.msg .. (" %d coup(s) en trop retiré(s)."):format(trimmedAll) end
  if failed > 0 then
    state.msg = state.msg .. (" %d segment(s) sans équivalent dans la bibliothèque (laissés d'origine)."):format(failed)
  end
  if skipped > 0 then state.msg = state.msg .. (" %d item(s) ignoré(s) (pas MIDI)."):format(skipped) end
end

local function startJob(label, fn, ...)
  if state.job then return end
  local args = table.pack(...)
  state.err, state.msg = nil, nil
  state.progress, state.progressLabel, state.jobName = 0, label, label
  state.job = coroutine.create(function()
    local ok, e = xpcall(function() fn(table.unpack(args, 1, args.n)) end, function(x)
      if type(x) == "table" and x.user then return x.user end
      return debug.traceback(tostring(x), 2)
    end)
    if not ok then state.err = errText(e) end
  end)
end

local function runJobSlice()
  local job = state.job
  if not job then return end
  JOB_T0 = r.time_precise()
  local ok, e = coroutine.resume(job)
  if not ok then state.err = errText(e); state.job = nil
  elseif coroutine.status(job) == "dead" then state.job = nil end
end

---------------------------------------------------------------------------
-- Réglages persistants
---------------------------------------------------------------------------
local function saveSettings()
  local t = {}
  for k, v in pairs(settings) do t[#t + 1] = k .. "=" .. tostring(v) end
  table.sort(t)
  r.SetExtState(EXT_SECTION, "settings", table.concat(t, "\n"), true)
end

local function loadSettings()
  local s = r.GetExtState(EXT_SECTION, "settings") or ""
  for line in s:gmatch("[^\n]+") do
    local k, v = line:match("^([^=]+)=(.*)$")
    local d = k and DEFAULTS[k]
    if d ~= nil then
      if math.type(d) == "integer" then settings[k] = floor(tonumber(v) or d)
      elseif type(d) == "number" then settings[k] = tonumber(v) or d
      elseif type(d) == "boolean" then settings[k] = (v == "true")
      else settings[k] = v end
    end
  end
  if not LAYER_PRESETS[settings.layers] then settings.layers = 1 end
end

local function browseFolder()
  if r.JS_Dialog_BrowseForFolder then
    local rv, folder = r.JS_Dialog_BrowseForFolder("Dossier de la bibliothèque MIDI", settings.libRoot)
    if rv == 1 and folder and folder ~= "" then settings.libRoot = normRoot(folder) end
  else
    local rv, file = r.GetUserFileNameForRead("", "Choisis un fichier .mid à la racine de ta bibliothèque", ".mid")
    if rv and file and file ~= "" then settings.libRoot = normRoot(file:match("^(.*)[/\\][^/\\]+$") or file) end
  end
end

local function reportText()
  local rep = state.report
  if not rep then return "" end
  local t = {}
  for _, it in ipairs(rep.items) do
    t[#t + 1] = "== " .. (it.name or "item")
    for _, row in ipairs(it.res.rows) do
      t[#t + 1] = ("%s\t%s\t%s\tmes. %s\t%d %%%s"):format(row.bar, row.layer, row.rel, row.libBar,
        floor(row.score * 100 + 0.5), row.cont and "\tsuite" or "")
    end
  end
  return table.concat(t, "\n")
end

---------------------------------------------------------------------------
-- Interface ReaImGui
---------------------------------------------------------------------------
local ImGui, ctx

local function loadImGui()
  if not r.ImGui_GetBuiltinPath then return false end
  package.path = r.ImGui_GetBuiltinPath() .. "/?.lua;" .. package.path
  local ok, mod = pcall(require, "imgui")
  if not ok or not mod then return false end
  local ok2, api = pcall(mod, "0.9")
  if not ok2 or not api then return false end
  ImGui = api
  return true
end

local function tip(text)
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, text) end
end

local function sliderPct(label, key, help)
  ImGui.SetNextItemWidth(ctx, 220)
  local rv, v = ImGui.SliderInt(ctx, label, settings[key], 0, 100, "%d %%")
  if rv then settings[key] = v end
  if help then tip(help) end
end

local function sliderW(label, key, maxv)
  ImGui.SetNextItemWidth(ctx, 180)
  local rv, v = ImGui.SliderDouble(ctx, label, settings[key], 0, maxv or 2, "%.2f")
  if rv then settings[key] = v end
end

local COL_ERR, COL_OK, COL_DIM = 0xFF7070FF, 0x8FD18FFF, 0x9A9A9AFF

local function drawLibrary(busy)
  ImGui.SeparatorText(ctx, "1. Bibliothèque MIDI")
  ImGui.BeginDisabled(ctx, busy)
  ImGui.SetNextItemWidth(ctx, -110)
  local rv, v = ImGui.InputTextWithHint(ctx, "##root", "Dossier racine de ta bibliothèque de grooves", settings.libRoot)
  if rv then settings.libRoot = v end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Parcourir...", -1) then browseFolder() end
  if ImGui.Button(ctx, "Indexer / mettre à jour") then startJob("Indexation", jobIndex, false) end
  tip("Analyse les nouveaux fichiers et ceux qui ont changé. La première fois, compte quelques\nminutes pour une très grosse bibliothèque ; ensuite c'est quasi instantané.")
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Tout réindexer") then startJob("Indexation complète", jobIndex, true) end
  local root = normRoot(settings.libRoot)
  local loaded = state.lib and state.lib.root == root
  if not loaded and root ~= "" and indexExists(root) then
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Charger l'index") then startJob("Chargement", jobLoad) end
  end
  ImGui.EndDisabled(ctx)
  if loaded then
    local lib = state.lib
    ImGui.TextColored(ctx, COL_OK, ("%d fichiers, %d mesures indexées%s"):format(#lib.files, lib.nBars,
      lib.date and (" (index du " .. lib.date .. ")") or ""))
    if lib.nErr > 0 then ImGui.SameLine(ctx); ImGui.TextColored(ctx, COL_DIM, ("- %d illisibles"):format(lib.nErr)) end
  elseif root ~= "" then
    ImGui.TextColored(ctx, COL_DIM, "Index non chargé.")
  end
end

local function drawPacks(busy)
  ImGui.SeparatorText(ctx, "2. Bibliothèques utilisées")
  local lib = state.lib
  if not (lib and lib.root == normRoot(settings.libRoot) and lib.packs) then
    ImGui.TextColored(ctx, COL_DIM, "Charge ou indexe ta bibliothèque pour choisir les packs à utiliser.")
    return
  end
  local off = state.packOff or {}
  state.packOff = off
  local sum = state.selSummary
  if not sum or sum.v ~= state.selVersion or sum.filter ~= settings.filter or sum.lib ~= lib then
    local inc, exc = parseFilter(settings.filter)
    local nf, np = 0, 0
    for _, pk in ipairs(lib.packs) do if not off[pk.dir] then np = np + 1 end end
    for _, fe in ipairs(lib.files) do
      if not off[fe.pack.dir] and passFilter(fe.rel, inc, exc) then nf = nf + 1 end
    end
    sum = { v = state.selVersion, filter = settings.filter, lib = lib, nf = nf, np = np }
    state.selSummary = sum
  end
  ImGui.TextColored(ctx, (sum.nf > 0) and COL_OK or COL_ERR,
    ("%d bibliothèque(s) cochée(s) sur %d : %d grooves utilisables"):format(sum.np, #lib.packs, sum.nf))
  ImGui.BeginDisabled(ctx, busy)
  ImGui.SetNextItemWidth(ctx, 220)
  local rvs, vs = ImGui.InputTextWithHint(ctx, "##packsearch", "Rechercher une bibliothèque...", state.packSearch or "")
  if rvs then state.packSearch = vs end
  local q = trim(state.packSearch or ""):lower()
  local visible = {}
  for _, pk in ipairs(lib.packs) do
    if q == "" or pk.label:lower():find(q, 1, true) or pk.dir:lower():find(q, 1, true) then visible[#visible + 1] = pk end
  end
  local scope = (q ~= "") and "\n(seulement les bibliothèques affichées par la recherche)" or ""
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "Tout cocher") then
    for _, pk in ipairs(visible) do off[pk.dir] = nil end
    savePackOff()
  end
  tip("Coche toutes les bibliothèques." .. scope)
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "Tout décocher") then
    for _, pk in ipairs(visible) do off[pk.dir] = true end
    savePackOff()
  end
  tip("Décoche toutes les bibliothèques." .. scope)
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, "Inverser") then
    for _, pk in ipairs(visible) do off[pk.dir] = (not off[pk.dir]) or nil end
    savePackOff()
  end
  tip("Inverse les coches." .. scope)
  local flags = ImGui.TableFlags_ScrollY | ImGui.TableFlags_RowBg | ImGui.TableFlags_BordersInnerV
  if ImGui.BeginTable(ctx, "packs", 3, flags, 0, 190) then
    ImGui.TableSetupScrollFreeze(ctx, 0, 1)
    ImGui.TableSetupColumn(ctx, "Bibliothèque", ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, "Grooves", ImGui.TableColumnFlags_WidthFixed, 60)
    ImGui.TableSetupColumn(ctx, "Vélocités", ImGui.TableColumnFlags_WidthFixed, 110)
    ImGui.TableHeadersRow(ctx)
    for _, pk in ipairs(visible) do
      ImGui.TableNextRow(ctx)
      ImGui.TableNextColumn(ctx)
      local rc, vc = ImGui.Checkbox(ctx, pk.label .. "##" .. pk.dir, not off[pk.dir])
      if rc then
        off[pk.dir] = (not vc) or nil
        savePackOff()
      end
      if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, (pk.dir ~= "") and pk.dir or "(racine)") end
      ImGui.TableNextColumn(ctx)
      ImGui.Text(ctx, tostring(pk.n))
      ImGui.TableNextColumn(ctx)
      local fp = floor(100 * (pk.nFlat or 0) / max(1, pk.n) + 0.5)
      if fp >= 50 then
        ImGui.TextColored(ctx, 0xE0A040FF, ("plates (%d %%)"):format(fp))
      elseif fp >= 15 then
        ImGui.TextColored(ctx, 0xD8C070FF, ("en partie (%d %%)"):format(fp))
      else
        ImGui.TextColored(ctx, COL_DIM, "variées")
      end
      if ImGui.IsItemHovered(ctx) then
        ImGui.SetTooltip(ctx, ("%d fichier(s) sur %d à vélocités quasi fixes"):format(pk.nFlat or 0, pk.n))
      end
    end
    ImGui.EndTable(ctx)
  end
  ImGui.SetNextItemWidth(ctx, -1)
  local rv2, v2 = ImGui.InputTextWithHint(ctx, "##filter", "Mots-clés en plus, facultatif (ex : -fill, ballad)", settings.filter)
  if rv2 then settings.filter = v2 end
  tip("Affine encore dans les bibliothèques cochées, d'après le chemin des fichiers :\n"
    .. "un mot = ne garder que les chemins qui le contiennent ; -mot = exclure.\n"
    .. "Ex : « -fill » enlève les fills, « verse, chorus » ne garde que couplets et refrains.")
  ImGui.EndDisabled(ctx)
end

local function drawOptions(busy)
  ImGui.SeparatorText(ctx, "3. Reconstruction")
  ImGui.BeginDisabled(ctx, busy)
  if ImGui.RadioButton(ctx, "Grooves complets", settings.mode == 1) then settings.mode = 1 end
  tip("Chaque mesure (ou demi-mesure) vient d'un seul fichier : tous les éléments\nsont joués ensemble par le même batteur. Le plus réaliste.")
  ImGui.SameLine(ctx)
  if ImGui.RadioButton(ctx, "Par éléments", settings.mode == 2) then settings.mode = 2 end
  tip("Les peaux et les cymbales (ou 3 / 4 couches) sont cherchées séparément :\ncolle au plus près de ta piste, un peu moins homogène.")
  if settings.mode == 2 then
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, -1)
    local items = {}
    for _, p in ipairs(LAYER_PRESETS) do items[#items + 1] = p.name end
    local rv, v = ImGui.Combo(ctx, "##layers", settings.layers - 1, table.concat(items, "\0") .. "\0")
    if rv then settings.layers = v + 1 end
  end
  ImGui.SetNextItemWidth(ctx, 260)
  local rv, v = ImGui.Combo(ctx, "Granularité", settings.gran - 1,
    "Mesure entière\0Demi-mesure\0Auto (mesure, sinon demi-mesure)\0")
  if rv then settings.gran = v + 1 end
  tip("Auto : garde des mesures entières quand la bibliothèque a un équivalent proche,\nsinon assemble deux demi-mesures (pratique pour les fills sur les temps 3-4).")
  sliderPct("Cohérence", "coherence", "Favorise la mesure suivante du même fichier : le groove « continue »\ncomme un vrai batteur au lieu de sauter d'un fichier à l'autre.")
  sliderPct("Variation", "variation", "Part d'aléatoire dans le choix entre candidats proches.\nChange la graine pour obtenir une autre version.")
  ImGui.SetNextItemWidth(ctx, 120)
  local rvs, vs = ImGui.InputInt(ctx, "Graine", settings.seed)
  if rvs then settings.seed = max(1, vs) end
  sliderPct("Jeu humain", "human", "Micro-timing des fichiers de la bibliothèque. 0 % = tout calé sur la grille.")
  sliderPct("Dynamique de ta piste", "velAdapt", "0 % = vélocités de la bibliothèque. 100 % = ramenées au niveau moyen de ta piste.")

  ImGui.Text(ctx, "Garder de ta piste :")
  ImGui.SameLine(ctx)
  local rk, vk = ImGui.Checkbox(ctx, "GC", settings.keepK); if rk then settings.keepK = vk end
  tip("Garde ta grosse caisse telle quelle (pratique quand elle suit les riffs).")
  ImGui.SameLine(ctx)
  local rsn, vsn = ImGui.Checkbox(ctx, "CC", settings.keepS); if rsn then settings.keepS = vsn end
  tip("Garde ta caisse claire.")
  ImGui.SameLine(ctx)
  local rt, vt = ImGui.Checkbox(ctx, "Toms", settings.keepT); if rt then settings.keepT = vt end
  ImGui.SameLine(ctx)
  local rc, vc = ImGui.Checkbox(ctx, "Cymbales", settings.keepC); if rc then settings.keepC = vc end
  if settings.keepK or settings.keepS or settings.keepT or settings.keepC then
    local rb, vb = ImGui.Checkbox(ctx, "Humaniser les éléments gardés avec la bibliothèque", settings.borrowHuman)
    if rb then settings.borrowHuman = vb end
    tip("Les coups gardés prennent le placement et la vélocité du coup correspondant\ndans le groove choisi, quand il existe.")
  end
  local raf, vaf = ImGui.Checkbox(ctx, "Éviter les vélocités plates", settings.avoidFlat)
  if raf then settings.avoidFlat = vaf end
  tip("Écarte les grooves programmés à vélocité quasi fixe (grosse caisse et caisse claire\n"
    .. "presque toutes à la même valeur, comme dans EZX Drumkit From Hell).\n"
    .. "Ils ne sont plus pris que si rien d'approchant n'existe ailleurs.\n"
    .. "La colonne « Vélocités » de la liste des bibliothèques indique les packs concernés.")
  local rtr, vtr = ImGui.Checkbox(ctx, "Retirer les coups en trop", settings.trimExtra)
  if rtr then settings.trimExtra = vtr end
  tip("Ne garde des grooves que les coups qui existent aussi dans ta piste (même place, même famille) :\n"
    .. "ton rythme, joué avec le placement et les nuances du batteur de la bibliothèque.\n"
    .. "Les grooves qui contiennent tous tes coups sont alors privilégiés.\n"
    .. "Une famille absente de toute ta piste n'est pas touchée : la bibliothèque la fournit.")
  if settings.trimExtra then
    ImGui.Indent(ctx)
    local function tc(label, key, help)
      local r1, v1 = ImGui.Checkbox(ctx, label, settings[key]); if r1 then settings[key] = v1 end
      if help then tip(help) end
    end
    tc("GC", "trimK"); ImGui.SameLine(ctx)
    tc("CC", "trimS"); ImGui.SameLine(ctx)
    tc("Toms", "trimT"); ImGui.SameLine(ctx)
    tc("Charley / ride", "trimHR", "Un coup de cymbale du groove est gardé là où ta piste a un coup de cymbale,\nquelle qu'elle soit (ride à la place de ton charleston, par exemple)."); ImGui.SameLine(ctx)
    tc("Crashs", "trimC", "Retire les crashs, chinas et splashs du groove placés là où ta piste n'a aucune cymbale.")
    tc("Garder les ghost notes de la bibliothèque", "trimKeepGhost", "Les ghost notes de caisse claire du groove restent, même si ta piste n'en a pas.")
    ImGui.Unindent(ctx)
  end
  local rts, vts = ImGui.Checkbox(ctx, "Seulement dans la sélection temporelle", settings.useTimeSel)
  if rts then settings.useTimeSel = vts end
  tip("Les mesures hors de la sélection temporelle sont recopiées telles quelles.")
  ImGui.Text(ctx, "Sortie :")
  ImGui.SameLine(ctx)
  if ImGui.RadioButton(ctx, "Nouvelle prise dans l'item", settings.output == 1) then settings.output = 1 end
  ImGui.SameLine(ctx)
  if ImGui.RadioButton(ctx, "Nouvelle piste", settings.output == 2) then settings.output = 2 end
  tip("La nouvelle piste n'a pas d'instrument : envoie-la vers ton EZdrummer / Superior Drummer.")

  if ImGui.CollapsingHeader(ctx, "Réglages avancés") then
    ImGui.TextColored(ctx, COL_DIM, "Importance de chaque élément dans la comparaison :")
    sliderW("Grosse caisse", "wK"); ImGui.SameLine(ctx); sliderW("Caisse claire", "wS")
    sliderW("Charleston", "wH"); ImGui.SameLine(ctx); sliderW("Charleston ouvert", "wHO")
    sliderW("Ride", "wR"); ImGui.SameLine(ctx); sliderW("Crashs", "wC")
    sliderW("Toms", "wT"); ImGui.SameLine(ctx); sliderW("Ghost notes", "wSG")
    ImGui.TextColored(ctx, COL_DIM, "Un élément absent de toute ta piste est ignoré : la bibliothèque le fournit.")
    sliderW("Respect du tempo", "tempoW", 0.5)
    tip("Pénalise les grooves enregistrés à un tempo très différent du projet.")
    ImGui.SameLine(ctx)
    sliderW("Seuil auto", "autoThr", 1)
    tip("Granularité auto : en dessous de cette similarité, la mesure est découpée en deux.")
    if ImGui.Button(ctx, "Valeurs par défaut") then
      for _, k in ipairs({ "wK", "wS", "wSG", "wH", "wHO", "wR", "wC", "wT", "tempoW", "autoThr" }) do settings[k] = DEFAULTS[k] end
    end
    if state.lib and ImGui.TreeNode(ctx, "Notes de la bibliothèque") then
      local list = {}
      for p, c in pairs(state.lib.hist) do list[#list + 1] = { p, c } end
      table.sort(list, function(a, b) return a[2] > b[2] end)
      ImGui.TextColored(ctx, COL_DIM, "Note - famille - nombre de coups (à compléter dans NOTE_MAP en haut du script).")
      for i = 1, min(#list, 48) do
        local p, c = list[i][1], list[i][2]
        local cls = NOTE_CLASS[p]
        local col = cls and 0xDDDDDDFF or 0xE0B060FF
        ImGui.TextColored(ctx, col, ("%3d  %-24s %d"):format(p, cls and CLASS_LABEL[cls] or "non classée", c))
      end
      ImGui.TreePop(ctx)
    end
  end
  ImGui.EndDisabled(ctx)
end

local function drawActions(busy)
  ImGui.Spacing(ctx)
  ImGui.BeginDisabled(ctx, busy)
  local w = ImGui.GetContentRegionAvail(ctx)
  if ImGui.Button(ctx, "Reconstruire l'item sélectionné", w * 0.6, 30) then startJob("Reconstruction", jobRebuild, false) end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Régénérer (autre version)", -1, 30) then startJob("Régénération", jobRebuild, true) end
  tip("Nouvelle graine, et remplace le contenu de la dernière prise reconstruite\nau lieu d'en ajouter une nouvelle.")
  ImGui.EndDisabled(ctx)
  if busy then
    ImGui.ProgressBar(ctx, state.progress or 0, -1, 0, state.progressLabel or "")
  end
  if state.err then ImGui.TextColored(ctx, COL_ERR, state.err) end
  if state.msg then
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextColored(ctx, COL_OK, state.msg)
    ImGui.PopTextWrapPos(ctx)
  end
end

local function drawReport()
  local rep = state.report
  if not rep or #rep.items == 0 then return end
  ImGui.SeparatorText(ctx, "Rapport")
  if ImGui.SmallButton(ctx, "Copier le rapport") then ImGui.SetClipboardText(ctx, reportText()) end
  local flags = ImGui.TableFlags_ScrollY | ImGui.TableFlags_RowBg | ImGui.TableFlags_BordersInnerV | ImGui.TableFlags_Resizable
  local _, h = ImGui.GetContentRegionAvail(ctx)
  if ImGui.BeginTable(ctx, "report", 5, flags, 0, max(120, h - 4)) then
    ImGui.TableSetupScrollFreeze(ctx, 0, 1)
    ImGui.TableSetupColumn(ctx, "Mesure", ImGui.TableColumnFlags_WidthFixed, 70)
    ImGui.TableSetupColumn(ctx, "Couche", ImGui.TableColumnFlags_WidthFixed, 110)
    ImGui.TableSetupColumn(ctx, "Groove utilisé", ImGui.TableColumnFlags_WidthStretch)
    ImGui.TableSetupColumn(ctx, "Mes.", ImGui.TableColumnFlags_WidthFixed, 40)
    ImGui.TableSetupColumn(ctx, "Simil.", ImGui.TableColumnFlags_WidthFixed, 60)
    ImGui.TableHeadersRow(ctx)
    for _, it in ipairs(rep.items) do
      if #rep.items > 1 then
        ImGui.TableNextRow(ctx)
        ImGui.TableNextColumn(ctx)
        ImGui.TextColored(ctx, COL_DIM, it.name or "item")
      end
      for _, row in ipairs(it.res.rows) do
        ImGui.TableNextRow(ctx)
        ImGui.TableNextColumn(ctx); ImGui.Text(ctx, row.bar)
        ImGui.TableNextColumn(ctx); ImGui.Text(ctx, row.layer)
        ImGui.TableNextColumn(ctx)
        ImGui.Text(ctx, (row.cont and "  > " or "") .. row.file)
        if ImGui.IsItemHovered(ctx) then
          ImGui.SetTooltip(ctx, row.rel .. (row.cont and "\n(suite naturelle de la mesure précédente)" or ""))
        end
        ImGui.TableNextColumn(ctx); ImGui.Text(ctx, row.libBar)
        ImGui.TableNextColumn(ctx)
        local pct = floor(row.score * 100 + 0.5)
        ImGui.TextColored(ctx, (pct >= 85) and COL_OK or (pct >= 65) and 0xE0D070FF or COL_ERR, pct .. " %")
      end
    end
    ImGui.EndTable(ctx)
  end
end

local function frame()
  ImGui.SetNextWindowSize(ctx, 640, 780, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, SCRIPT_TITLE, true)
  if visible then
    local busy = state.job ~= nil
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextColored(ctx, COL_DIM, "Sélectionne un ou plusieurs items MIDI de batterie puis lance la reconstruction. Le résultat arrive dans une nouvelle prise : passe de l'une à l'autre avec T.")
    ImGui.PopTextWrapPos(ctx)
    drawLibrary(busy)
    drawPacks(busy)
    drawOptions(busy)
    drawActions(busy)
    drawReport()
    ImGui.End(ctx)
  end
  return open
end

local function loop()
  runJobSlice()
  if frame() then
    r.defer(loop)
  else
    saveSettings()
  end
end

---------------------------------------------------------------------------
-- Mode simplifié (sans ReaImGui)
---------------------------------------------------------------------------
local function runSync(fn, ...)
  local args = table.pack(...)
  local co = coroutine.create(function() fn(table.unpack(args, 1, args.n)) end)
  while true do
    JOB_T0 = r.time_precise()
    local ok, e = coroutine.resume(co)
    if not ok then error(errText(e), 0) end
    if coroutine.status(co) == "dead" then break end
  end
end

local function runSimpleMode()
  if normRoot(settings.libRoot) == "" or not fileExists(indexPath(settings.libRoot)) then browseFolder() end
  if normRoot(settings.libRoot) == "" then return end
  local ok, csv = r.GetUserInputs(SCRIPT_TITLE .. " (mode simplifié)", 5,
    "Mode (1=complet 2=éléments),Granularité (1=mes. 2=demi 3=auto),Cohérence (0-100),Variation (0-100),Graine,extrawidth=60",
    ("%d,%d,%d,%d,%d"):format(settings.mode, settings.gran, settings.coherence, settings.variation, settings.seed))
  if not ok then return end
  local v = {}
  for x in (csv .. ","):gmatch("([^,]*),") do v[#v + 1] = tonumber(x) end
  settings.mode = (v[1] == 2) and 2 or 1
  settings.gran = (v[2] == 1 or v[2] == 2) and v[2] or 3
  settings.coherence = max(0, min(100, v[3] or settings.coherence))
  settings.variation = max(0, min(100, v[4] or settings.variation))
  settings.seed = max(1, floor(v[5] or settings.seed))
  saveSettings()
  local okRun, err = pcall(function()
    if not fileExists(indexPath(settings.libRoot)) then
      r.ShowConsoleMsg("Indexation de la bibliothèque (première fois, patience)...\n")
      runSync(jobIndex, false)
    end
    runSync(jobRebuild, false)
  end)
  if not okRun then r.ShowMessageBox(tostring(err), SCRIPT_TITLE, 0); return end
  r.ShowConsoleMsg((state.msg or "") .. "\n\n" .. reportText() .. "\n")
end

---------------------------------------------------------------------------
-- Lancement
---------------------------------------------------------------------------
local M = {
  parseMIDI = parseMIDI, analyzeMidi = analyzeMidi, buildIndex = buildIndex, loadIndex = loadIndex,
  buildBuckets = buildBuckets, analyzeSource = analyzeSource, rebuildSource = rebuildSource,
  makeMatchCtx = makeMatchCtx, readSource = readSource, jobRebuild = jobRebuild, jobIndex = jobIndex,
  settings = settings, state = state, popcount = popcount, packLabel = packLabel, velFlatness = velFlatness, halfWords = halfWords, classOf = classOf,
  runSync = runSync, SPQ = SPQ, NC = NC,
}
if DRUMREBUILD_TEST then return M end

loadSettings()
r.atexit(saveSettings)
if not loadImGui() then
  local rv = r.ShowMessageBox("ReaImGui n'est pas installé (Extensions > ReaPack > Browse packages > ReaImGui).\n\n"
    .. "Lancer le mode simplifié (sans interface) ?", SCRIPT_TITLE, 4)
  if rv == 6 then runSimpleMode() end
  return
end
ctx = ImGui.CreateContext(SCRIPT_TITLE)
if normRoot(settings.libRoot) ~= "" and fileExists(indexPath(settings.libRoot)) then startJob("Chargement", jobLoad) end
r.defer(loop)
