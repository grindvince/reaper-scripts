-- @noindex
-- grindvince_Audio vers MIDI (paquet grindvince_AI, voir grindvince_ACE-Step.lua pour la description)
-- Pour l'item audio sélectionné : tempo et premier temps fort, tonalité, accords, et parties MIDI (basse,
-- mélodie, batterie). Les résultats sont montrés avant d'être ajoutés au projet. Licence GPL-3.0.

local R = reaper
local TITLE = "grindvince_Audio vers MIDI"
local sep = package.config:sub(1, 1)
local dir = (({ R.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local ok, C = pcall(dofile, dir .. sep .. "grindvince_AI" .. sep .. "gv_core.lua")
if not ok or type(C) ~= "table" then
  R.ShowMessageBox("Impossible de charger grindvince_AI/gv_core.lua :\n" .. tostring(C) .. "\n\nRéinstalle le paquet avec ReaPack.", TITLE, 0)
  return
end
local S = "grindvince_A2M"

local items = C.selected_audio_items()
if #items == 0 then
  if C.installed() then C.engine_menu(TITLE)
  else C.ensure_engine(TITLE) end
  return
end
if not C.ensure_engine(TITLE) then return end
if #items > 1 then C.msg("Sélectionne un seul item audio.", TITLE) return end
local ImGui = C.imgui(TITLE)
if not ImGui then return end

local ITEM = items[1]
local IPOS = R.GetMediaItemInfo_Value(ITEM, "D_POSITION")
local ILEN = R.GetMediaItemInfo_Value(ITEM, "D_LENGTH")
local INAME = C.item_name(ITEM)
local PROJ_BPM, NUM, DEN = C.tempo_at(IPOS)

local TYPES = { { "mix", "Morceau complet (séparation des instruments)" }, { "drums", "Batterie seule" },
  { "bass", "Basse seule" }, { "melody", "Chant ou mélodie seule" } }
local QUALITIES = { { "rapide", "Rapide" }, { "normal", "Normale" }, { "max", "Maximale (lente)" } }
local STEPS = { { 2, "Un accord par demi-mesure" }, { 4, "Un accord par mesure" }, { 1, "Un accord par temps" } }
local GRIDS = { { 0, "Aucune" }, { 1, "Noire" }, { 0.5, "Croche" }, { 0.25, "Double croche" },
  { 0.125, "Triple croche" }, { 1 / 3, "Croche de triolet" }, { 1 / 6, "Double croche de triolet" } }

local P = {
  type = C.get(S, "type", 0), quality = C.get(S, "quality", 1), drums = C.get(S, "drums", true),
  bass = C.get(S, "bass", true), melody = C.get(S, "melody", false), chords = C.get(S, "chords", true),
  key = C.get(S, "key", true), tempo = C.get(S, "tempo", R.CountTempoTimeSigMarkers(0) == 0),
  drumsep = C.get(S, "drumsep", true), tmode = C.get(S, "tmode", 0), tapprox = C.get(S, "tapprox", PROJ_BPM),
  step = C.get(S, "step", 0),
  power = C.get(S, "power", true), grid = C.get(S, "grid", 3), strength = C.get(S, "strength", 1.0),
  qdrums = C.get(S, "qdrums", true),
}
local function save() for k, v in pairs(P) do C.set(S, k, v) end end

local run, result, note, note_err = nil, nil, "", false
local bpm_factor = 1

---------------------------------------------------------------------------
local function start()
  save()
  local t = TYPES[P.type + 1][1]
  local want = { drums = P.drums and (t == "mix" or t == "drums"), bass = P.bass and (t == "mix" or t == "bass"),
                 melody = P.melody and (t == "mix" or t == "melody"), chords = P.chords }
  local job = { kind = "audio2midi", input = C.join(C.TMP, "a2m_input.wav"), input_type = t, want = want,
    quality = QUALITIES[P.quality + 1][1], drum_method = P.drumsep and "drumsep" or "nmf",
    bpm_hint = (P.tmode == 1 and P.tapprox) or (P.tmode == 2 and PROJ_BPM) or nil, hint_exact = (P.tmode == 2),
    beats_per_bar = NUM, chord_step = STEPS[P.step + 1][1],
    power_chords = P.power }
  local okx, ex = pcall(C.exporter, ITEM, job.input)
  if not okx then note, note_err = "Export impossible : " .. tostring(ex), true return end
  run = { phase = "export", exporter = ex, job = job }
  result, note, note_err, bpm_factor = nil, "", false, 1
end

local function update()
  if not run then return end
  if run.phase == "export" then
    local okx, done = pcall(run.exporter.step, run.exporter)
    if not okx then run.exporter:abort(); run = nil; note, note_err = "Export impossible : " .. tostring(done), true return end
    if done then run.phase = "job"; run.handle = C.start_job("a2m", run.job) end
    return
  end
  local state, stage, frac, err = run.handle:poll(120, 180)
  run.stage, run.frac = stage, frac
  if state == "done" then
    local res, rerr = run.handle:result_table()
    if res then result = res else note, note_err = "Résultat illisible : " .. tostring(rerr), true end
    run = nil
  elseif state == "error" then
    note, note_err = tostring(err) .. "\n\nJournal : " .. run.handle.log, true
    run = nil
  end
end

---------------------------------------------------------------------------
-- Création dans le projet
---------------------------------------------------------------------------
local function quantize(n, bpm, first, grid, strength)
  if grid <= 0 or not bpm then return n[2], n[3] end
  local spb = 60 / bpm
  local s = (n[2] - first) / spb
  local e = (n[3] - first) / spb
  local qs = math.floor(s / grid + 0.5) * grid
  local s2 = s + (qs - s) * strength
  local qe = math.max(qs + grid, math.floor(e / grid + 0.5) * grid)
  local e2 = e + (qe - e) * strength
  if e2 <= s2 then e2 = s2 + grid end
  return first + s2 * spb, first + e2 * spb
end

local function create()
  local res = result
  local bpm = res.bpm and res.bpm * bpm_factor or nil
  local first = res.first_bar or res.first_beat or 0
  local grid, strength = GRIDS[P.grid + 1][1], P.strength
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local done = {}
  if P.tempo and bpm then
    R.SetTempoTimeSigMarker(0, -1, IPOS + first, -1, -1, bpm, NUM, DEN, false)
    done[#done + 1] = ("marqueur de tempo %s BPM au premier temps fort"):format(C.fmt(bpm, 2))
  end
  if P.key and res.key then
    R.AddProjectMarker2(0, false, IPOS + first, 0, ("Tonalité : %s (%s)"):format(res.key_fr or res.key, res.key), -1, 0)
    done[#done + 1] = "marqueur de tonalité"
  end
  if P.chords and res.chords and #res.chords > 0 then
    local color = R.ColorToNative(90, 110, 160) | 0x1000000
    for _, c in ipairs(res.chords) do
      local a, b = IPOS + c.start, IPOS + math.min(c["end"], ILEN)
      if b > a then R.AddProjectMarker2(0, true, a, b, c.name, -1, color) end
    end
    done[#done + 1] = #res.chords .. " régions d'accords"
  end
  local src_tr = R.GetMediaItem_Track(ITEM)
  local after = src_tr
  for _, part in ipairs(res.parts or {}) do
    if #part.notes > 0 then
      local tr = C.new_track_below(after, INAME .. " - " .. part.name .. " (MIDI)")
      after = tr
      local it = R.CreateNewMIDIItemInProj(tr, IPOS, IPOS + ILEN, false)
      local take = R.GetActiveTake(it)
      R.GetSetMediaItemTakeInfo_String(take, "P_NAME", INAME .. " - " .. part.name, true)
      local q = (part.kind ~= "drums" or P.qdrums)
      for _, n in ipairs(part.notes) do
        local s, e = n[2], n[3]
        if q then s, e = quantize(n, bpm, first, grid, strength) end
        if s < ILEN then
          local sp = R.MIDI_GetPPQPosFromProjTime(take, IPOS + math.max(0, s))
          local ep = R.MIDI_GetPPQPosFromProjTime(take, IPOS + math.min(ILEN, e))
          if ep <= sp then ep = sp + 10 end
          R.MIDI_InsertNote(take, false, false, sp, ep, part.channel or 0, n[1], n[4], true)
        end
      end
      R.MIDI_Sort(take)
      done[#done + 1] = ("%s : %d notes"):format(part.name, #part.notes)
    end
  end
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.UpdateTimeline()
  R.Undo_EndBlock2(0, "Audio vers MIDI : " .. INAME, -1)
  R.UpdateArrange()
  return "Ajouté : " .. (#done > 0 and table.concat(done, ", ") or "rien") .. "."
end

---------------------------------------------------------------------------
-- Fenêtre
---------------------------------------------------------------------------
local ctx = ImGui.CreateContext(TITLE)
local function combo(label, idx, list)
  local _, v = ImGui.Combo(ctx, label, idx, C.combo_items(list))
  return v
end
local function check(label, v)
  local _, nv = ImGui.Checkbox(ctx, label, v)
  return nv
end

local function draw_options()
  ImGui.Text(ctx, ("Item : %s (%s s)"):format(INAME, C.fmt(ILEN)))
  ImGui.SetNextItemWidth(ctx, 360)
  P.type = combo("Contenu de l'item", P.type, TYPES)
  local t = TYPES[P.type + 1][1]
  ImGui.SeparatorText(ctx, "À créer")
  if t == "mix" or t == "drums" then P.drums = check("Batterie (MIDI, canal 10, notes General MIDI)", P.drums) end
  if t == "mix" or t == "bass" then P.bass = check("Basse (MIDI)", P.bass) end
  if t == "mix" or t == "melody" then P.melody = check("Mélodie du chant (MIDI)", P.melody) end
  P.chords = check("Accords (régions nommées)", P.chords)
  P.key = check("Tonalité (marqueur)", P.key)
  P.tempo = check("Tempo : marqueur de tempo au premier temps fort", P.tempo)
  if P.tempo and R.CountTempoTimeSigMarkers(0) > 0 then
    ImGui.TextColored(ctx, 0xFFC060FF, "Le projet a déjà des marqueurs de tempo : un marqueur de plus change la grille après lui.")
  end
  ImGui.SeparatorText(ctx, "Analyse")
  local tmodes = { "Détection libre", "Environ... (indication)", ("Exactement le tempo du projet (%s BPM)"):format(C.fmt(PROJ_BPM)) }
  ImGui.SetNextItemWidth(ctx, 330)
  P.tmode = combo("Tempo", P.tmode, tmodes)
  if P.tmode == 1 then
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, 110)
    local _, v = ImGui.InputDouble(ctx, "BPM", P.tapprox, 1, 10, "%.0f")
    P.tapprox = math.max(40, math.min(300, v))
  end
  ImGui.TextDisabled(ctx, "Utile en metal rapide : sans indication, le tempo trouvé est souvent la moitié du vrai.")
  if P.drums and (t == "mix" or t == "drums") then
    P.drumsep = check("Batterie précise : séparation des fûts avec DrumSep (kick, caisse claire, toms, cymbales)", P.drumsep)
  end
  if t == "mix" then
    ImGui.SetNextItemWidth(ctx, 200)
    P.quality = combo("Qualité de la séparation", P.quality, QUALITIES)
  end
  if P.chords then
    ImGui.SetNextItemWidth(ctx, 260)
    P.step = combo("Accords", P.step, STEPS)
    P.power = check("Reconnaître les accords de puissance (quinte, « 5 »)", P.power)
  end
  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, "Analyser", 160, 30) then start() end
end

local function draw_result()
  local res = result
  local bpm = res.bpm and res.bpm * bpm_factor or nil
  ImGui.SeparatorText(ctx, "Résultat")
  if bpm then
    ImGui.Text(ctx, ("Tempo : %s BPM"):format(C.fmt(bpm, 2)))
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "x2") then bpm_factor = bpm_factor * 2 end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "/2") then bpm_factor = bpm_factor / 2 end
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, res.steady and "(stable)" or "(instable)")
    ImGui.TextDisabled(ctx, "Écoute : si la grille va deux fois trop vite ou trop lentement, corrige avec x2 ou /2.")
    ImGui.Text(ctx, ("Premier temps fort : %s s après le début de l'item"):format(C.fmt(res.first_bar or 0, 3)))
  else
    ImGui.Text(ctx, "Tempo : non trouvé")
  end
  if res.key then ImGui.Text(ctx, ("Tonalité : %s (%s, confiance %s)"):format(res.key_fr, res.key, C.fmt(res.key_conf or 0, 2))) end
  if res.chords and #res.chords > 0 then
    local names = {}
    for i = 1, math.min(12, #res.chords) do names[i] = res.chords[i].name end
    ImGui.TextWrapped(ctx, ("Accords (%d) : %s%s"):format(#res.chords, table.concat(names, " "), #res.chords > 12 and " ..." or ""))
  end
  for _, part in ipairs(res.parts or {}) do ImGui.Text(ctx, ("%s : %d notes"):format(part.name, #part.notes)) end
  if res.drum_counts then
    local t = {}
    for k, v in pairs(res.drum_counts) do t[#t + 1] = k .. " " .. v end
    table.sort(t)
    ImGui.TextDisabled(ctx, "Coups détectés : " .. table.concat(t, ", "))
  end
  for _, w in ipairs(res.warnings or {}) do ImGui.TextColored(ctx, 0xFFC060FF, w) end
  ImGui.SeparatorText(ctx, "Quantification des notes")
  ImGui.SetNextItemWidth(ctx, 240)
  P.grid = combo("Grille", P.grid, GRIDS)
  if GRIDS[P.grid + 1][1] > 0 then
    ImGui.SetNextItemWidth(ctx, 200)
    local _, s = ImGui.SliderDouble(ctx, "Force", P.strength, 0, 1, "%.2f")
    P.strength = s
    P.qdrums = check("Quantifier aussi la batterie", P.qdrums)
  end
  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, "Créer dans le projet", 200, 30) then
    save()
    local okc, msg = pcall(create)
    note, note_err = okc and msg or ("Création impossible : " .. tostring(msg)), not okc
    if okc then result = nil end
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Recommencer", 0, 30) then result = nil end
end

local function loop()
  update()
  ImGui.SetNextWindowSize(ctx, 600, 560, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, TITLE, true)
  if visible then
    if run then
      local stage = run.phase == "export" and "Export de l'item" or (run.stage or "")
      local frac = run.phase == "export" and run.exporter:fraction() or run.frac
      ImGui.ProgressBar(ctx, frac or 0, -1, 0, frac and ("%d %%"):format(math.floor(frac * 100 + 0.5)) or "...")
      ImGui.TextWrapped(ctx, stage .. (run.handle and ("  (" .. run.handle:elapsed() .. ")") or ""))
      if ImGui.Button(ctx, "Annuler", 120, 0) then
        if run.exporter and not run.exporter.closed then run.exporter:abort() end
        if run.handle then run.handle:cancel() end
        run = nil
      end
    elseif result then
      draw_result()
    else
      draw_options()
    end
    if note ~= "" then
      ImGui.Spacing(ctx)
      if note_err then ImGui.TextColored(ctx, 0xFF7070FF, "Erreur") end
      ImGui.TextWrapped(ctx, note)
    end
    ImGui.End(ctx)
  end
  if not open and run then
    if R.ShowMessageBox("Une analyse est en cours. Fermer quand même ?", TITLE, 4) == 6 then
      if run.exporter and not run.exporter.closed then run.exporter:abort() end
      if run.handle then run.handle:cancel() end
      run = nil
    else open = true end
  end
  if open then R.defer(loop) else save() end
end

R.defer(loop)
