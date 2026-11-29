-- @description grindvince_Musiciens : batteur, bassiste et guitariste en MIDI (styles rock et metal)
-- @version 1.0
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.0 : première version : portage des musiciens d'AI Music Studio (band.ts) + styles metal
--          (skank beat, double pédale, galop, blast beat, breakdown ; basse et guitare qui suivent la grosse caisse)
-- @about
--   Ajoute un batteur, un bassiste et un guitariste qui jouent une grille d'accords, en MIDI éditable
--   (une piste par musicien). Les accords viennent d'un texte (« Em C D Em », ou « Em | C D | ... ») ou des
--   régions d'accords du projet (celles que crée « grindvince_Audio vers MIDI »).
--   Tout est déterministe pour une graine donnée : « Nouvelle version » change la graine.
--   Batterie en notes General MIDI sur le canal 10 (kick 36, caisse claire 38, charleston 42, crash 49,
--   ride 51, china 52, toms 50/48/47/45/43/41).
--   Aucune IA, aucun moteur à installer : ce sont des règles et des motifs. Nécessite ReaImGui.
--   Licence GPL-3.0 : portage de lib/band.ts d'AI Music Studio v1.0.3 (pierrecinema, GPL-3.0).

local R = reaper
local TITLE = "grindvince_Musiciens"
local S = "grindvince_BAND"

---------------------------------------------------------------------------
-- Théorie : accords (portage de band.ts)
---------------------------------------------------------------------------
local NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }
local INTERVALS = { maj = { 0, 4, 7 }, min = { 0, 3, 7 }, ["7"] = { 0, 4, 7, 10 }, maj7 = { 0, 4, 7, 11 },
  min7 = { 0, 3, 7, 10 }, dim = { 0, 3, 6 }, sus4 = { 0, 5, 7 }, ["5"] = { 0, 7 } }
local QMAP = { [""] = "maj", maj = "maj", M = "maj", m = "min", min = "min", ["-"] = "min", ["7"] = "7",
  dom7 = "7", maj7 = "maj7", M7 = "maj7", ["Δ"] = "maj7", m7 = "min7", min7 = "min7", ["-7"] = "min7",
  dim = "dim", o = "dim", sus4 = "sus4", sus = "sus4", ["5"] = "5" }

local function has(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end

local function parse_chord(text)
  local t = (text or ""):match("^%s*(.-)%s*$"):match("^[^/]*")
  local l, acc, rest = t:match("^([A-Ga-g])([#b]?)(.*)$")
  if not l then return nil end
  local root
  for i, n in ipairs(NAMES) do if n == l:upper() then root = i - 1 end end
  if acc == "#" then root = root + 1 elseif acc == "b" then root = root + 11 end
  local q = QMAP[rest]
  if not q then return nil end
  return { root = root % 12, quality = q }
end

-- « Am F C G » (chaque accord dure beats_per_chord) ou « Am | F | C G » (les accords d'une mesure se la partagent)
local function parse_progression(text, bpb, bpc)
  local chords, bad, beat = {}, {}, 0
  if text:find("|", 1, true) then
    for bar in (text .. "|"):gmatch("([^|]*)|") do
      local parts = {}
      for p in bar:gmatch("%S+") do parts[#parts + 1] = p end
      if #parts > 0 then
        local len = bpb / #parts
        for _, p in ipairs(parts) do
          if p == "-" or p == "%" then
            if #chords > 0 then chords[#chords].length = chords[#chords].length + len end
          else
            local c = parse_chord(p)
            if c then c.beat, c.length = beat, len; chords[#chords + 1] = c else bad[#bad + 1] = p end
          end
          beat = beat + len
        end
      end
    end
  else
    for p in text:gmatch("[^%s,]+") do
      if p == "-" or p == "%" then
        if #chords > 0 then chords[#chords].length = chords[#chords].length + bpc end
      else
        local c = parse_chord(p)
        if c then c.beat, c.length = beat, bpc; chords[#chords + 1] = c else bad[#bad + 1] = p end
      end
      beat = beat + bpc
    end
  end
  return chords, bad
end

local function fill_chords(chords, beats)
  if #chords == 0 then return {} end
  local cycle = chords[#chords].beat + chords[#chords].length
  local out, base = {}, 0
  while base < beats - 1e-9 do
    for _, c in ipairs(chords) do
      local b = base + c.beat
      if b >= beats - 1e-9 then break end
      out[#out + 1] = { root = c.root, quality = c.quality, beat = b, length = math.min(c.length, beats - b) }
    end
    base = base + cycle
  end
  return out
end

-- petit générateur pseudo-aléatoire avec graine (xorshift 32 bits, comme band.ts)
local function rng(seed)
  local s = math.floor(seed) & 0xFFFFFFFF
  if s == 0 then s = 1 end
  return function()
    s = s ~ ((s << 13) & 0xFFFFFFFF)
    s = s ~ (s >> 17)
    s = s ~ ((s << 5) & 0xFFFFFFFF)
    return s / 4294967296
  end
end

local function clamp(v, a, b) return math.max(a, math.min(b, v)) end

local function humanize(notes, o, rand, bpm)
  local h = clamp(o.humanize or 0.3, 0, 1)
  local sw = clamp(o.swing or 0, 0, 1)
  local ms = bpm / 60000
  for _, n in ipairs(notes) do
    local start = n.start
    local p16 = math.floor(start * 4 + 0.5)
    if sw > 0 and math.abs(start * 4 - p16) < 1e-6 and p16 % 2 == 1 then start = start + sw * 0.0833 end
    start = start + (rand() - 0.5) * 2 * h * 12 * ms
    n.start = math.max(0, start)
    n.vel = clamp(math.floor(n.vel * (1 + (rand() - 0.5) * 0.25 * h) + 0.5), 1, 127)
  end
  return notes
end

---------------------------------------------------------------------------
-- Batteur
---------------------------------------------------------------------------
local DRUM = { kick = 36, rim = 37, snare = 38, clap = 39, hat = 42, pedal = 44, open = 46, tomLow = 45,
  tomMid = 47, tomHigh = 50, tomHM = 48, floorHi = 43, floor = 41, crash = 49, ride = 51, china = 52, bell = 53,
  tamb = 54, shaker = 70, conga = 63, congaLow = 64, bongo = 60 }
local function steps(a, b, step) local t = {} for s = a, b, step or 1 do t[#t + 1] = s end return t end

-- une mesure en doubles croches : { note, pas, vélocité } ; hat : 'eighths' | 'sixteenths' | 'quarters' | 'ride' | 'ridequarters' | 'china' | 'none'
local GROOVES = {
  -- motifs repris d'AI Music Studio
  rock = { base = { { DRUM.kick, { 0, 8 }, 110 }, { DRUM.snare, { 4, 12 }, 112 } }, busy = { { DRUM.kick, { 10 }, 95 } }, hat = "eighths" },
  pop = { base = { { DRUM.kick, { 0, 6, 8 }, 105 }, { DRUM.snare, { 4, 12 }, 108 } }, busy = { { DRUM.kick, { 14 }, 85 }, { DRUM.tamb, { 4, 12 }, 60 } }, hat = "eighths" },
  hiphop = { base = { { DRUM.kick, { 0, 7, 10 }, 112 }, { DRUM.snare, { 4, 12 }, 115 } }, busy = { { DRUM.kick, { 15 }, 80 }, { DRUM.snare, { 15 }, 45 } }, hat = "eighths" },
  funk = { base = { { DRUM.kick, { 0, 3, 10 }, 110 }, { DRUM.snare, { 4, 12 }, 112 }, { DRUM.snare, { 7, 9, 15 }, 38 } }, busy = { { DRUM.kick, { 6, 14 }, 90 }, { DRUM.open, { 14 }, 75 } }, hat = "sixteenths" },
  ballad = { base = { { DRUM.kick, { 0, 10 }, 95 }, { DRUM.rim, { 8 }, 90 } }, busy = { { DRUM.snare, { 8 }, 95 }, { DRUM.kick, { 6 }, 75 } }, hat = "quarters" },
  dnb = { base = { { DRUM.kick, { 0, 10 }, 115 }, { DRUM.snare, { 4, 12 }, 115 } }, busy = { { DRUM.kick, { 7 }, 90 }, { DRUM.snare, { 9, 15 }, 45 } }, hat = "eighths" },
  metal16 = { base = { { DRUM.kick, steps(0, 15), 105 }, { DRUM.snare, { 4, 12 }, 120 } }, busy = { { DRUM.crash, { 0, 8 }, 90 } }, hat = "none" },
  -- styles metal ajoutés
  heavy = { base = { { DRUM.kick, { 0, 6, 8, 10 }, 112 }, { DRUM.snare, { 4, 12 }, 120 } }, busy = { { DRUM.kick, { 14, 15 }, 100 } }, hat = "eighths" },
  skank = { base = { { DRUM.kick, { 0, 4, 8, 12 }, 112 }, { DRUM.snare, { 2, 6, 10, 14 }, 118 } }, busy = { { DRUM.crash, { 0, 8 }, 95 } }, hat = "quarters" },
  thrash = { base = { { DRUM.kick, { 0, 2, 6, 8, 10, 14 }, 110 }, { DRUM.snare, { 4, 12 }, 120 } }, busy = { { DRUM.kick, { 3, 11 }, 95 } }, hat = "eighths" },
  double8 = { base = { { DRUM.kick, steps(0, 14, 2), 108 }, { DRUM.snare, { 4, 12 }, 120 } }, busy = { { DRUM.crash, { 0, 8 }, 92 } }, hat = "ridequarters" },
  gallop = { base = { { DRUM.kick, { 0, 2, 3, 4, 6, 7, 8, 10, 11, 12, 14, 15 }, 108 }, { DRUM.snare, { 4, 12 }, 120 } }, busy = { { DRUM.crash, { 0 }, 95 } }, hat = "quarters" },
  blast = { base = { { DRUM.kick, steps(0, 14, 2), 110 }, { DRUM.snare, steps(1, 15, 2), 112 } }, busy = { { DRUM.crash, { 0, 8 }, 95 } }, hat = "ride" },
  breakdown = { base = { { DRUM.kick, { 0, 3, 6, 10, 11 }, 115 }, { DRUM.snare, { 8 }, 122 } }, busy = { { DRUM.kick, { 14, 15 }, 105 } }, hat = "china" },
}
local DRUM_STYLES = {
  { "skank", "Thrash : skank beat (kick / caisse claire en alternance)", 200 },
  { "thrash", "Thrash : beat rapide (croches)", 190 },
  { "double8", "Double pédale en croches", 170 },
  { "metal16", "Double pédale en doubles croches", 160 },
  { "gallop", "Galop (croche, deux doubles)", 170 },
  { "blast", "Blast beat", 220 },
  { "breakdown", "Breakdown demi-tempo (china)", 140 },
  { "heavy", "Heavy rock", 120 },
  { "rock", "Rock", 120 }, { "pop", "Pop", 110 }, { "funk", "Funk", 100 }, { "hiphop", "Hip-hop", 90 },
  { "dnb", "Drum & bass", 174 }, { "ballad", "Ballade", 70 },
}

local function drummer(o, bpm)
  local rand = rng(o.seed or 1)
  local bpb = o.bpb or 4
  local nsteps = math.floor(bpb * 4 + 0.5)
  local g = GROOVES[o.style] or GROOVES.rock
  local intensity = clamp(o.intensity or 0.5, 0, 1)
  local out = {}
  local function hit(p, beat, vel, dur) out[#out + 1] = { pitch = p, start = beat, len = dur or 0.25, vel = clamp(math.floor(vel + 0.5), 1, 127) } end
  local metal = has({ "skank", "thrash", "double8", "metal16", "gallop", "blast", "breakdown", "heavy" }, o.style)
  for bar = 0, o.bars - 1 do
    local b0 = bar * bpb
    local fill_here = (o.fills or 0) > 0 and (bar + 1) % o.fills == 0
    local fill_from = fill_here and (nsteps - (intensity > 0.6 and 8 or 4)) or nsteps
    local s = 0
    while s < math.min(nsteps, fill_from) do
      local bp = b0 + s / 4
      local accent = (s % 4 == 0) and 1 or 0.75
      if g.hat == "eighths" and s % 2 == 0 then
        hit((intensity > 0.85 and (o.style == "rock" or metal)) and DRUM.ride or DRUM.hat, bp, 82 * accent + 10 * intensity)
      elseif g.hat == "sixteenths" then
        if intensity >= 0.3 or s % 2 == 0 then hit(DRUM.hat, bp, (s % 2 == 0 and 80 or 55) * accent + 12 * intensity) end
      elseif g.hat == "quarters" and s % 4 == 0 then
        hit(metal and DRUM.ride or DRUM.hat, bp, metal and 90 or 70)
      elseif g.hat == "ridequarters" and s % 4 == 0 then
        hit(DRUM.ride, bp, 92)
      elseif g.hat == "ride" and s % 2 == 0 then
        hit(DRUM.ride, bp, 88 * accent)
      elseif g.hat == "china" and s % 4 == 0 then
        hit(DRUM.china, bp, 100)
      end
      s = s + 1
    end
    local lanes = {}
    for _, l in ipairs(g.base) do lanes[#lanes + 1] = l end
    if intensity >= 0.6 then for _, l in ipairs(g.busy) do lanes[#lanes + 1] = l end end
    for _, lane in ipairs(lanes) do
      for _, st in ipairs(lane[2]) do
        if st < fill_from and st < nsteps then hit(lane[1], b0 + st / 4, lane[3] * (0.85 + 0.2 * intensity)) end
      end
    end
    if intensity < 0.25 then
      for i = #out, 1, -1 do
        local n = out[i]
        if n.start >= b0 and n.pitch == DRUM.kick and math.abs((n.start - b0) % 2) > 1e-6 and rand() < 0.6 then table.remove(out, i) end
      end
    end
    if (bar == 0 and o.crash_first ~= false) or (bar > 0 and (o.fills or 0) > 0 and bar % o.fills == 0) then
      hit(DRUM.crash, b0, 105)
      if metal then hit(DRUM.kick, b0, 115) end
    end
    if fill_here then
      local toms = { DRUM.snare, DRUM.snare, DRUM.tomHigh, DRUM.tomHigh, DRUM.tomMid, DRUM.tomMid, DRUM.tomLow, DRUM.floor }
      local n = nsteps - fill_from
      for k = 0, n - 1 do
        local st = fill_from + k
        if not (intensity < 0.4 and k % 2 == 1) then
          local which = toms[math.min(#toms, math.floor((k / n) * #toms) + 1)]
          hit(which, b0 + st / 4, 80 + 35 * (k / n))
          if metal and k % 2 == 0 then hit(DRUM.kick, b0 + st / 4, 100) end
        end
      end
    end
  end
  table.sort(out, function(a, b) if a.start ~= b.start then return a.start < b.start end return a.pitch < b.pitch end)
  return humanize(out, o, rand, bpm)
end

---------------------------------------------------------------------------
-- Bassiste
---------------------------------------------------------------------------
local BASS_STYLES = {
  { "kick", "Suit la grosse caisse (unisson metal)" }, { "eighths", "Croches sur la fondamentale" },
  { "sixteenths", "Doubles croches sur la fondamentale" }, { "gallop", "Galop (croche, deux doubles)" },
  { "root", "Notes longues (fondamentale)" }, { "rootfifth", "Fondamentale et quinte" },
  { "octaves", "Octaves" }, { "walking", "Walking bass (jazz)" }, { "funk", "Funk (doubles croches, notes fantômes)" },
}

local function bass_root(root, octave) return 28 + ((octave or 1) - 1) * 12 + ((root - 4 + 12) % 12) end

local function kick_times(drums)
  local t = {}
  for _, n in ipairs(drums or {}) do if n.pitch == DRUM.kick then t[#t + 1] = n.start end end
  return t
end

local function bassist(o, bpm, kicks)
  local rand = rng((o.seed or 1) + 101)
  local bpb = o.bpb or 4
  local total = o.bars * bpb
  local chords = fill_chords(o.chords, total)
  local intensity = clamp(o.intensity or 0.5, 0, 1)
  local out = {}
  local function play(p, beat, dur, vel)
    if beat >= total - 1e-6 then return end
    out[#out + 1] = { pitch = p, start = beat, len = math.max(0.05, math.min(dur, total - beat)), vel = clamp(math.floor(vel + 0.5), 1, 127) }
  end
  for ci, c in ipairs(chords) do
    local r = bass_root(c.root, o.octave)
    local third = r + (has(INTERVALS[c.quality], 3) and 3 or 4)
    local fifth = r + ((c.quality == "dim") and 6 or 7)
    local nx = chords[ci + 1]
    local next_root = nx and bass_root(nx.root, o.octave) or r
    local b, L = c.beat, c.length
    local v = 95 + 20 * intensity
    local st = o.style
    if st == "kick" then
      local list = {}
      for _, k in ipairs(kicks or {}) do if k >= b - 1e-6 and k < b + L - 1e-6 then list[#list + 1] = k end end
      if #list == 0 then for t = 0, L - 1e-6, 0.5 do list[#list + 1] = b + t end end
      for i, k in ipairs(list) do
        local nxt = list[i + 1] or (b + L)
        play(r, k, math.min(0.45, nxt - k - 0.02), v)
      end
    elseif st == "eighths" then
      for t = 0, L - 1e-6, 0.5 do play(r, b + t, 0.42, (t % 1 == 0) and v or v - 12) end
    elseif st == "sixteenths" then
      for t = 0, L - 1e-6, 0.25 do play(r, b + t, 0.2, (t % 1 == 0) and v or v - 14) end
    elseif st == "gallop" then
      for t = 0, L - 1e-6, 1 do
        play(r, b + t, 0.42, v); play(r, b + t + 0.5, 0.2, v - 10); play(r, b + t + 0.75, 0.2, v - 10)
      end
    elseif st == "root" then
      for t = 0, L - 1e-6, bpb do play(r, b + t, math.min(bpb, L - t) - 0.05, v) end
      if intensity > 0.6 and L >= 2 then play(fifth, b + L - 0.5, 0.45, v - 15) end
    elseif st == "rootfifth" then
      for t = 0, L - 1e-6, 1 do
        local p = (t % 2 == 0) and r or ((fifth - 12 < 28) and fifth or fifth - 12)
        play(p, b + t, 0.9, v - (t % 2) * 8)
      end
    elseif st == "octaves" then
      for t = 0, L - 1e-6, 0.5 do play((t % 1 == 0) and r or r + 12, b + t, 0.4, (t % 1 == 0) and v or v - 10) end
    elseif st == "walking" then
      local t = 0
      while t < L - 1e-6 do
        local k = math.floor(t + 0.5) % 4
        local p = r
        if k == 1 then p = (rand() < 0.5) and third or fifth
        elseif k == 2 then p = (rand() < 0.5) and fifth or (r + 12 - ((rand() < 0.5) and 2 or 0))
        elseif k == 3 or t + 1 >= L then p = next_root + ((rand() < 0.5) and -1 or 1) end
        if t == 0 then p = r end
        play(p, b + t, 0.92, v - 10 + ((k == 0) and 10 or 0))
        t = t + 1
      end
    elseif st == "funk" then
      local pat = { { 0, r, 0.2, 1 }, { 0.75, r, 0.15, 0.4 }, { 1.5, r + 12, 0.2, 0.9 }, { 2.25, r, 0.15, 0.4 },
        { 2.5, fifth, 0.2, 0.85 }, { 3.5, r + 12, 0.2, 0.8 }, { 3.75, r + 10, 0.15, 0.7 } }
      for t = 0, L - 1e-6, 4 do
        for _, x in ipairs(pat) do
          if t + x[1] < L and (intensity > 0.4 or x[4] > 0.5) then play(x[2], b + t + x[1], x[3], v * x[4]) end
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.start < b.start end)
  local oo = { humanize = o.humanize, swing = (o.style == "walking") and math.max(o.swing or 0, 0.6) or o.swing }
  return humanize(out, oo, rand, bpm)
end

---------------------------------------------------------------------------
-- Guitariste
---------------------------------------------------------------------------
local GUITAR_STYLES = {
  { "pm8", "Power chords en croches (palm mute, accents sur les temps)" },
  { "pm16", "Power chords en doubles croches (palm mute)" },
  { "gallop", "Galop en power chords" },
  { "kick", "Suit la grosse caisse" },
  { "sustain", "Accords tenus" },
  { "power", "Power chords rock (croches)" },
  { "strum", "Rythmique pop (aller-retour)" },
  { "arpeggio", "Arpèges" },
  { "ballad", "Ballade (accords longs)" },
}

-- un accord tenu comme à la guitare (portage de guitarVoicing) ; low : note la plus grave possible (E2 = 40)
local function voicing(c, power, low)
  low = low or 40
  local root = low + ((c.root - (low % 12) + 12) % 12)
  if power then return { root, root + 7, root + 12 } end
  local tones = INTERVALS[c.quality]
  local out = { root }
  local t1 = tones[2] or 4
  local shape = { 7, 12, 12 + t1, 19, 24 }
  for _, s in ipairs(shape) do
    local p, skip = root + s, false
    if c.quality == "sus4" and s == 12 + t1 then p = root + 17 end
    if (c.quality == "7" or c.quality == "min7" or c.quality == "maj7") and s == 12 then p = root + (tones[4] or 10) end
    if c.quality == "dim" and (s == 7 or s == 19) then p = root + s - 1 end
    if c.quality == "5" and s == 12 + t1 then skip = true end
    if not skip and p <= 76 then out[#out + 1] = p end
  end
  return out
end

local function guitarist(o, bpm, kicks)
  local rand = rng((o.seed or 1) + 202)
  local bpb = o.bpb or 4
  local total = o.bars * bpb
  local chords = fill_chords(o.chords, total)
  local intensity = clamp(o.intensity or 0.5, 0, 1)
  local out = {}
  local function play(p, beat, dur, vel)
    if beat >= total - 1e-6 then return end
    out[#out + 1] = { pitch = p, start = beat, len = math.max(0.04, math.min(dur, total - beat)), vel = clamp(math.floor(vel + 0.5), 1, 127) }
  end
  local function strum(notes, beat, dur, vel, up)
    local list = notes
    if up then
      list = {}
      for i = #notes, 1, -1 do list[#list + 1] = notes[i] end
      while #list > math.max(3, #notes - 2) do table.remove(list) end
    end
    for k, p in ipairs(list) do play(p, beat + (k - 1) * 0.028, dur - (k - 1) * 0.028, vel * (up and 0.8 or 1) - (k - 1) * 2) end
  end
  local power_styles = { pm8 = true, pm16 = true, gallop = true, kick = true, sustain = true, power = true }
  for _, c in ipairs(chords) do
    local v = 80 + 25 * intensity
    local voice = voicing(c, o.power or power_styles[o.style], o.low)
    local b, L, st = c.beat, c.length, o.style
    local function chord(beat, dur, vel) for _, p in ipairs(voice) do play(p, beat, dur, vel) end end
    if st == "pm8" then
      for t = 0, L - 1e-6, 0.5 do chord(b + t, 0.3, (t % 1 == 0) and v + 5 or v - 14) end
    elseif st == "pm16" then
      for t = 0, L - 1e-6, 0.25 do chord(b + t, 0.18, (t % 1 == 0) and v + 5 or v - 16) end
    elseif st == "gallop" then
      for t = 0, L - 1e-6, 1 do chord(b + t, 0.4, v + 5); chord(b + t + 0.5, 0.2, v - 12); chord(b + t + 0.75, 0.2, v - 12) end
    elseif st == "kick" then
      local list = {}
      for _, k in ipairs(kicks or {}) do if k >= b - 1e-6 and k < b + L - 1e-6 then list[#list + 1] = k end end
      if #list == 0 then for t = 0, L - 1e-6, 0.5 do list[#list + 1] = b + t end end
      for i, k in ipairs(list) do
        local nxt = list[i + 1] or (b + L)
        chord(k, math.min(0.35, nxt - k - 0.02), ((k - b) % 1 < 1e-6) and v + 5 or v - 10)
      end
    elseif st == "sustain" then
      chord(b, L - 0.05, v + 5)
    elseif st == "power" then
      for t = 0, L - 1e-6, 0.5 do chord(b + t, (intensity > 0.5) and 0.42 or 0.3, (t % 2 == 0) and v + 5 or v - 12) end
    elseif st == "strum" then
      local pat = (intensity > 0.5) and { { 0, false }, { 1, false }, { 1.5, true }, { 2.5, true }, { 3, false }, { 3.5, true } }
                                      or { { 0, false }, { 1, false }, { 2, false }, { 2.5, true }, { 3, false } }
      for t = 0, L - 1e-6, 4 do for _, x in ipairs(pat) do if t + x[1] < L then strum(voice, b + t + x[1], 0.48, v, x[2]) end end end
    elseif st == "ballad" then
      for t = 0, L - 1e-6, 2 do strum(voice, b + t, math.min(2, L - t) - 0.05, v - 10) end
    elseif st == "arpeggio" then
      local order = { 1, 3, 2, 4, 3, 5, 4, 6 }
      local k = 0
      for t = 0, L - 1e-6, 0.5 do
        play(voice[math.min(order[k % 8 + 1], #voice)], b + t, 0.9, v - 10 - (k % 2) * 6)
        k = k + 1
      end
    end
  end
  table.sort(out, function(a, b) if a.start ~= b.start then return a.start < b.start end return a.pitch < b.pitch end)
  return humanize(out, o, rand, bpm)
end

---------------------------------------------------------------------------
-- Accords depuis les régions du projet
---------------------------------------------------------------------------
local function chords_from_regions(t0, t1)
  local out = {}
  local qn0 = R.TimeMap2_timeToQN(0, t0)
  local _, nm, nr = R.CountProjectMarkers(0)
  for i = 0, nm + nr - 1 do
    local _, isrgn, pos, rend, name = R.EnumProjectMarkers(i)
    if isrgn and rend > t0 + 1e-6 and pos < t1 - 1e-6 then
      local c = parse_chord(name)
      if c then
        local a = math.max(pos, t0)
        local b = math.min(rend, t1)
        c.beat = R.TimeMap2_timeToQN(0, a) - qn0
        c.length = R.TimeMap2_timeToQN(0, b) - R.TimeMap2_timeToQN(0, a)
        out[#out + 1] = c
      end
    end
  end
  table.sort(out, function(a, b) return a.beat < b.beat end)
  return out
end

---------------------------------------------------------------------------
-- Interface
---------------------------------------------------------------------------
if not R.ImGui_GetBuiltinPath then
  R.ShowMessageBox("Ce script a besoin de l'extension ReaImGui.\n\nExtensions > ReaPack > Browse packages, cherche « ReaImGui », " ..
    "clic droit > Install, puis Apply, et redémarre REAPER.", TITLE, 0)
  return
end
package.path = R.ImGui_GetBuiltinPath() .. "/?.lua;" .. package.path
local okg, ImGui = pcall(function() return require("imgui")("0.9") end)
if not okg then R.ShowMessageBox("ReaImGui 0.9 ou plus récent est nécessaire :\n" .. tostring(ImGui), TITLE, 0) return end

local function getx(k, d)
  local v = R.GetExtState(S, k)
  if v == "" then return d end
  if type(d) == "number" then return tonumber(v) or d end
  if type(d) == "boolean" then return v == "1" end
  return v
end
local P = {
  text = getx("text", "Em | C | D | Em"), source = getx("source", 0), bars = getx("bars", 8),
  drums = getx("drums", true), dstyle = getx("dstyle", 0), fills = getx("fills", 1),
  bass = getx("bass", true), bstyle = getx("bstyle", 0), boct = getx("boct", 1),
  guitar = getx("guitar", true), gstyle = getx("gstyle", 0), glow = getx("glow", 0),
  intensity = getx("intensity", 0.7), humanize = getx("humanize", 0.25), swing = getx("swing", 0.0), seed = getx("seed", 1),
}
local function save() for k, v in pairs(P) do R.SetExtState(S, k, tostring(type(v) == "boolean" and (v and "1" or "0") or v), true) end end
local FILLS = { { 0, "Aucun break" }, { 4, "Un break toutes les 4 mesures" }, { 8, "Un break toutes les 8 mesures" } }
local SOURCES = { "Texte ci-dessous", "Régions d'accords du projet (sélection temporelle)" }
local LOWS = { { 40, "Mi (standard)" }, { 39, "Mib (un demi-ton plus bas)" }, { 38, "Ré (drop D / D standard)" },
  { 37, "Do# (drop C#)" }, { 36, "Do (drop C)" }, { 35, "Si (7 cordes / drop B)" } }
local function items_of(list) local t = {} for i, v in ipairs(list) do t[i] = (type(v) == "table") and v[2] or v end return table.concat(t, "\0") .. "\0" end

local note, note_err = "", false

local function insert_range()
  local a, b = R.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if b - a > 0.05 then return a, b end
  return R.GetCursorPosition(), nil
end

local function make_track(after_idx, name)
  R.InsertTrackAtIndex(after_idx, true)
  local tr = R.GetTrack(0, after_idx)
  R.GetSetMediaTrackInfo_String(tr, "P_NAME", name, true)
  return tr
end

local function write_part(track, t0, qn0, total_qn, notes, chan, label)
  local t1 = R.TimeMap2_QNToTime(0, qn0 + total_qn)
  local it = R.CreateNewMIDIItemInProj(track, t0, t1, false)
  local take = R.GetActiveTake(it)
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME", label, true)
  for _, n in ipairs(notes) do
    local sp = R.MIDI_GetPPQPosFromProjQN(take, qn0 + n.start)
    local ep = R.MIDI_GetPPQPosFromProjQN(take, qn0 + math.min(total_qn, n.start + n.len))
    if ep <= sp then ep = sp + 10 end
    R.MIDI_InsertNote(take, false, false, sp, ep, chan, n.pitch, n.vel, true)
  end
  R.MIDI_Sort(take)
end

local function generate()
  local t0, t1 = insert_range()
  local num, den, bpm = R.TimeMap_GetTimeSigAtTime(0, t0)
  local bpb = num * 4 / den
  local qn0 = R.TimeMap2_timeToQN(0, t0)
  local bars = P.bars
  if t1 then bars = math.max(1, math.floor((R.TimeMap2_timeToQN(0, t1) - qn0) / bpb + 0.5)) end
  local total = bars * bpb
  local chords, bad
  if P.source == 1 then
    chords = chords_from_regions(t0, t1 or R.TimeMap2_QNToTime(0, qn0 + total))
    if #chords == 0 then error("aucune région d'accord (nommée comme « Em », « C5 ») dans la plage choisie") end
  else
    chords, bad = parse_progression(P.text, bpb, bpb)
    if #chords == 0 then error("aucun accord reconnu dans « " .. P.text .. " »") end
  end
  local o = { bars = bars, bpb = bpb, intensity = P.intensity, humanize = P.humanize, swing = P.swing, seed = P.seed, chords = chords }
  local dstyle = DRUM_STYLES[P.dstyle + 1][1]
  local drums = drummer({ bars = bars, bpb = bpb, style = dstyle, fills = FILLS[P.fills + 1][1], intensity = P.intensity,
    humanize = P.humanize, swing = P.swing, seed = P.seed }, bpm)
  local kicks = kick_times(drummer({ bars = bars, bpb = bpb, style = dstyle, fills = FILLS[P.fills + 1][1],
    intensity = P.intensity, humanize = 0, swing = 0, seed = P.seed }, bpm))
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local sel = R.GetSelectedTrack(0, 0)
  local idx = sel and math.floor(R.GetMediaTrackInfo_Value(sel, "IP_TRACKNUMBER") + 0.5) or R.CountTracks(0)
  local made = {}
  if P.drums then
    local tr = make_track(idx, "Musiciens - Batterie (" .. DRUM_STYLES[P.dstyle + 1][2]:match("^[^%(]+"):gsub("%s+$", "") .. ")")
    idx = idx + 1
    write_part(tr, t0, qn0, total, drums, 9, "Batterie")
    made[#made + 1] = "batterie"
  end
  if P.bass then
    local bo = {}
    for k, v in pairs(o) do bo[k] = v end
    bo.style, bo.octave = BASS_STYLES[P.bstyle + 1][1], P.boct
    local tr = make_track(idx, "Musiciens - Basse")
    idx = idx + 1
    write_part(tr, t0, qn0, total, bassist(bo, bpm, kicks), 0, "Basse")
    made[#made + 1] = "basse"
  end
  if P.guitar then
    local go = {}
    for k, v in pairs(o) do go[k] = v end
    go.style, go.low = GUITAR_STYLES[P.gstyle + 1][1], LOWS[P.glow + 1][1]
    local tr = make_track(idx, "Musiciens - Guitare")
    write_part(tr, t0, qn0, total, guitarist(go, bpm, kicks), 0, "Guitare")
    made[#made + 1] = "guitare"
  end
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.Undo_EndBlock2(0, "Musiciens", -1)
  R.UpdateArrange()
  local msg = ("%d mesures ajoutées (%s), graine %d."):format(bars, table.concat(made, ", "), P.seed)
  if bad and #bad > 0 then msg = msg .. " Ignoré : " .. table.concat(bad, " ") end
  return msg
end

local ctx = ImGui.CreateContext(TITLE)

local function loop()
  ImGui.SetNextWindowSize(ctx, 600, 560, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, TITLE, true)
  if visible then
    local t0, t1 = insert_range()
    local num, den, bpm = R.TimeMap_GetTimeSigAtTime(0, t0)
    ImGui.Text(ctx, ("Tempo %s BPM, mesure %d/%d. %s"):format(("%.1f"):format(bpm):gsub("%.", ","), num, den,
      t1 and "Sur la sélection temporelle." or "Au curseur d'édition."))
    ImGui.SeparatorText(ctx, "Accords")
    local _, src = ImGui.Combo(ctx, "Source", P.source, items_of(SOURCES))
    P.source = src
    if P.source == 0 then
      ImGui.SetNextItemWidth(ctx, -1)
      local _, tx = ImGui.InputText(ctx, "##prog", P.text)
      P.text = tx
      ImGui.TextDisabled(ctx, "Un accord par mesure, ou « | » entre les mesures : Em | C D | Am - | B5. « - » prolonge.")
    end
    if not t1 then
      ImGui.SetNextItemWidth(ctx, 160)
      local _, b = ImGui.SliderInt(ctx, "Mesures", P.bars, 1, 64)
      P.bars = b
    end
    ImGui.SeparatorText(ctx, "Musiciens")
    local _, d = ImGui.Checkbox(ctx, "Batterie", P.drums); P.drums = d
    if P.drums then
      ImGui.SameLine(ctx, 110); ImGui.SetNextItemWidth(ctx, 360)
      local _, ds = ImGui.Combo(ctx, "##ds", P.dstyle, items_of(DRUM_STYLES)); P.dstyle = ds
      ImGui.Indent(ctx, 110); ImGui.SetNextItemWidth(ctx, 300)
      local _, fl = ImGui.Combo(ctx, "##fills", P.fills, items_of(FILLS)); P.fills = fl
      ImGui.Unindent(ctx, 110)
    end
    local _, b = ImGui.Checkbox(ctx, "Basse", P.bass); P.bass = b
    if P.bass then
      ImGui.SameLine(ctx, 110); ImGui.SetNextItemWidth(ctx, 360)
      local _, bs = ImGui.Combo(ctx, "##bs", P.bstyle, items_of(BASS_STYLES)); P.bstyle = bs
      ImGui.Indent(ctx, 110); ImGui.SetNextItemWidth(ctx, 120)
      local _, bo = ImGui.SliderInt(ctx, "Octave", P.boct, 1, 2); P.boct = bo
      ImGui.Unindent(ctx, 110)
    end
    local _, g = ImGui.Checkbox(ctx, "Guitare", P.guitar); P.guitar = g
    if P.guitar then
      ImGui.SameLine(ctx, 110); ImGui.SetNextItemWidth(ctx, 360)
      local _, gs = ImGui.Combo(ctx, "##gs", P.gstyle, items_of(GUITAR_STYLES)); P.gstyle = gs
      ImGui.Indent(ctx, 110); ImGui.SetNextItemWidth(ctx, 260)
      local _, gl = ImGui.Combo(ctx, "Note la plus grave", P.glow, items_of(LOWS)); P.glow = gl
      ImGui.Unindent(ctx, 110)
    end
    ImGui.SeparatorText(ctx, "Jeu")
    ImGui.SetNextItemWidth(ctx, 200)
    local _, it = ImGui.SliderDouble(ctx, "Intensité", P.intensity, 0, 1, "%.2f"); P.intensity = it
    ImGui.SetNextItemWidth(ctx, 200)
    local _, hu = ImGui.SliderDouble(ctx, "Humanisation", P.humanize, 0, 1, "%.2f"); P.humanize = hu
    ImGui.SetNextItemWidth(ctx, 200)
    local _, sw = ImGui.SliderDouble(ctx, "Swing", P.swing, 0, 1, "%.2f"); P.swing = sw
    ImGui.SetNextItemWidth(ctx, 120)
    local _, sd = ImGui.InputInt(ctx, "Graine", P.seed); P.seed = math.max(1, sd)
    ImGui.Spacing(ctx)
    if ImGui.Button(ctx, "Ajouter au projet", 180, 30) then
      save()
      local okr, msg = pcall(generate)
      note, note_err = okr and msg or tostring(msg), not okr
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Nouvelle version (graine + 1)", 0, 30) then
      P.seed = P.seed + 1
      save()
      local okr, msg = pcall(generate)
      note, note_err = okr and msg or tostring(msg), not okr
    end
    if note ~= "" then
      ImGui.Spacing(ctx)
      if note_err then ImGui.TextColored(ctx, 0xFF7070FF, "Erreur") end
      ImGui.TextWrapped(ctx, note)
    end
    ImGui.End(ctx)
  end
  if open then R.defer(loop) else save() end
end

R.defer(loop)
