-- @noindex
-- grindvince_Assistant mastering (paquet grindvince_AI, voir grindvince_ACE-Step.lua pour la description)
-- Mesure le mix (item sélectionné), le compare à un profil de genre ou à un morceau de référence, propose des
-- réglages et les applique au JSFX « grindvince_Mastering Chain » ; Matchering en nouvelle prise.
-- Règles portées d'AI Music Studio (audio/master/assistant.ts). Licence GPL-3.0.

local R = reaper
local TITLE = "grindvince_Assistant mastering"
local sep = package.config:sub(1, 1)
local dir = (({ R.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local ok, C = pcall(dofile, dir .. sep .. "grindvince_AI" .. sep .. "gv_core.lua")
if not ok or type(C) ~= "table" then
  R.ShowMessageBox("Impossible de charger grindvince_AI/gv_core.lua :\n" .. tostring(C) .. "\n\nRéinstalle le paquet avec ReaPack.", TITLE, 0)
  return
end
local S = "grindvince_MASTER"

local items = C.selected_audio_items()
if #items == 0 then
  if C.installed() then C.engine_menu(TITLE) else C.ensure_engine(TITLE) end
  return
end
if not C.ensure_engine(TITLE) then return end
if #items > 2 then C.msg("Sélectionne l'item du mix, et éventuellement un second item : le morceau de référence.", TITLE) return end
local ImGui = C.imgui(TITLE)
if not ImGui then return end

-- le mix et la référence éventuelle (l'item dont le nom ou la piste contient « ref », sinon le second)
local function is_ref(it)
  local _, tn = R.GetTrackName(R.GetMediaItem_Track(it))
  return (C.item_name(it) .. " " .. (tn or "")):lower():find("r[ée]f") ~= nil
end
local MIX, REF_ITEM = items[1], nil
if #items == 2 then
  if is_ref(items[1]) and not is_ref(items[2]) then MIX, REF_ITEM = items[2], items[1] else REF_ITEM = items[2] end
end
local MIXNAME = C.item_name(MIX)

local PROFILES = { { "rock", "Rock" }, { "pop", "Pop" }, { "hiphop", "Hip-hop" }, { "techno", "Techno / House" },
  { "trance", "Trance / EDM" }, { "soul", "Soul / R&B" }, { "funk", "Funk" }, { "acoustic", "Acoustique" },
  { "podcast", "Podcast / voix" } }
local P = { profile = C.get(S, "profile", 0), ref_file = C.get(S, "ref_file", ""), use_ref = C.get(S, "use_ref", true),
  on_master = C.get(S, "on_master", false) }
local function save() for k, v in pairs(P) do C.set(S, k, v) end end

-- index des réglages du JSFX (numéro de slider - 1)
local PARAMS = { eq_on = 0, hp_freq = 1, ls_freq = 2, ls_gain = 3, p1_freq = 4, p1_gain = 5, p1_q = 6, p2_freq = 7,
  p2_gain = 8, p2_q = 9, p3_freq = 10, p3_gain = 11, p3_q = 12, hs_freq = 13, hs_gain = 14, lp_freq = 15,
  de_on = 16, de_freq = 17, de_q = 18, de_thresh = 19, de_ratio = 20, de_range = 21, ex_on = 22, ex_freq = 23,
  ex_amount = 24, comp_on = 25, comp_thresh = 26, comp_ratio = 27, comp_attack = 28, comp_release = 29,
  comp_knee = 30, comp_makeup = 31, width = 32, mono_below = 33, lim_on = 34, lim_louder = 35, lim_ceiling = 36,
  lim_release = 37 }
-- chaîne par défaut d'AI Music Studio : EQ neutre, compresseur glue -18 dB 2:1, grave mono sous 120 Hz, limiteur -1 dBTP
local DEFAULTS = { eq_on = 1, hp_freq = 0, ls_freq = 100, ls_gain = 0, p1_freq = 250, p1_gain = 0, p1_q = 1,
  p2_freq = 1000, p2_gain = 0, p2_q = 1, p3_freq = 4000, p3_gain = 0, p3_q = 1, hs_freq = 10000, hs_gain = 0,
  lp_freq = 0, de_on = 0, de_freq = 3500, de_q = 1.5, de_thresh = -24, de_ratio = 3, de_range = 6, ex_on = 0,
  ex_freq = 7000, ex_amount = 0, comp_on = 1, comp_thresh = -18, comp_ratio = 2, comp_attack = 30,
  comp_release = 200, comp_knee = 6, comp_makeup = 0, width = 1, mono_below = 120, lim_on = 1, lim_louder = 0,
  lim_ceiling = -1, lim_release = 120 }
local FX_NAMES = { "JS:grindvince/AI/grindvince_Mastering Chain.jsfx", "JS:grindvince_Mastering Chain",
  "grindvince_Mastering Chain" }

local run, result, note, note_err = nil, nil, "", false
local picks = {}

---------------------------------------------------------------------------
local function start_analysis()
  save()
  local job = { kind = "master", input = C.join(C.TMP, "master_mix.wav"), profile = PROFILES[P.profile + 1][1] }
  local exports = {}
  local okx, ex = pcall(C.exporter, MIX, job.input)
  if not okx then note, note_err = "Export impossible : " .. tostring(ex), true return end
  exports[1] = ex
  if P.use_ref and REF_ITEM then
    job.reference = C.join(C.TMP, "master_ref.wav")
    local okr, er = pcall(C.exporter, REF_ITEM, job.reference)
    if not okr then ex:abort(); note, note_err = "Export de la référence impossible : " .. tostring(er), true return end
    exports[2] = er
  elseif P.use_ref and P.ref_file ~= "" then
    if not C.exists(P.ref_file) then note, note_err = "Fichier de référence introuvable : " .. P.ref_file, true return end
    job.reference = P.ref_file
  end
  run = { phase = "export", exports = exports, cur = 1, job = job, name = "master" }
  result, note, note_err = nil, "", false
end

local function start_matchering()
  local ref = result and result.ref_path
  if not ref then note, note_err = "Matchering a besoin d'une référence.", true return end
  local out_dir = C.project_dir("Mastering")
  local out = C.unique_path(C.join(out_dir, C.sanitize(MIXNAME .. " - Matchering")), ".wav")
  local job = { kind = "matchering", input = result.mix_path, reference = ref, output = out, bits = 24 }
  run = { phase = "job", job = job, name = "matchering", handle = C.start_job("matchering", job) }
end

local function update()
  if not run then return end
  if run.phase == "export" then
    local ex = run.exports[run.cur]
    local okx, done = pcall(ex.step, ex)
    if not okx then
      for _, e in ipairs(run.exports) do e:abort() end
      run = nil; note, note_err = "Export impossible : " .. tostring(done), true return
    end
    if done then
      run.cur = run.cur + 1
      if run.cur > #run.exports then run.phase = "job"; run.handle = C.start_job(run.name, run.job) end
    end
    return
  end
  local state, stage, frac, err = run.handle:poll(120, 180)
  run.stage, run.frac = stage, frac
  if state == "done" then
    local res, rerr = run.handle:result_table()
    if not res then note, note_err = "Résultat illisible : " .. tostring(rerr), true
    elseif run.name == "master" then
      result = res
      result.mix_path, result.ref_path = run.job.input, run.job.reference
      picks = {}
      for i, s in ipairs(res.suggestions or {}) do picks[i] = s.on end
    else
      R.Undo_BeginBlock2(0)
      if R.ValidatePtr2(0, MIX, "MediaItem*") then C.add_take(MIX, res.file, MIXNAME .. " - Matchering") end
      R.Undo_EndBlock2(0, "Matchering : " .. MIXNAME, -1)
      R.UpdateArrange()
      note, note_err = "Matchering ajouté en nouvelle prise de l'item (touche T pour comparer avec l'original). " ..
        "Fichier : " .. res.file, false
    end
    run = nil
  elseif state == "error" then
    note, note_err = tostring(err) .. "\n\nJournal : " .. run.handle.log, true
    run = nil
  end
end

---------------------------------------------------------------------------
-- Application au JSFX
---------------------------------------------------------------------------
local function find_or_add_fx(track)
  for i = 0, R.TrackFX_GetCount(track) - 1 do
    local _, name = R.TrackFX_GetFXName(track, i, "")
    if name:find("grindvince_Mastering Chain", 1, true) then return i end
  end
  for _, n in ipairs(FX_NAMES) do
    local i = R.TrackFX_AddByName(track, n, false, -1)
    if i and i >= 0 then return i end
  end
  return -1
end

local function apply()
  local track = P.on_master and R.GetMasterTrack(0) or R.GetMediaItem_Track(MIX)
  R.Undo_BeginBlock2(0)
  local fx = find_or_add_fx(track)
  if fx < 0 then
    R.Undo_EndBlock2(0, "Assistant mastering", -1)
    error("JSFX « grindvince_Mastering Chain » introuvable : installe-le avec ReaPack (paquet du même nom, catégorie AI).")
  end
  local values = {}
  for k, v in pairs(DEFAULTS) do values[k] = v end
  local trims = nil
  for i, s in ipairs(result.suggestions or {}) do
    if picks[i] then
      for k, v in pairs(s.set or {}) do values[k] = v end
      if s.trim then trims = s.trim end
    end
  end
  for k, v in pairs(values) do
    if PARAMS[k] then R.TrackFX_SetParam(track, fx, PARAMS[k], v) end
  end
  local done = "Réglages appliqués au JSFX « grindvince_Mastering Chain » sur la piste " .. (P.on_master and "master" or "du mix") .. "."
  if trims and R.ValidatePtr2(0, MIX, "MediaItem*") then
    local pos = R.GetMediaItemInfo_Value(MIX, "D_POSITION")
    local len = R.GetMediaItemInfo_Value(MIX, "D_LENGTH")
    local take = R.GetActiveTake(MIX)
    local a, b = trims.start or 0, trims["end"] or 0
    if a + b < len - 1 then
      local rate = R.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
      for t = 0, R.CountTakes(MIX) - 1 do
        local tk = R.GetTake(MIX, t)
        R.SetMediaItemTakeInfo_Value(tk, "D_STARTOFFS", R.GetMediaItemTakeInfo_Value(tk, "D_STARTOFFS") + a * rate)
      end
      R.SetMediaItemInfo_Value(MIX, "D_POSITION", pos + a)
      R.SetMediaItemInfo_Value(MIX, "D_LENGTH", len - a - b)
      done = done .. (" Item raccourci : %s s au début, %s s à la fin."):format(C.fmt(a, 2), C.fmt(b, 2))
    end
  end
  R.Undo_EndBlock2(0, "Assistant mastering : " .. MIXNAME, -1)
  R.TrackFX_Show(track, fx, 3)
  R.UpdateArrange()
  return done .. " Pour vérifier : rends le résultat (Apply track FX as new take) et relance l'analyse sur la nouvelle prise."
end

---------------------------------------------------------------------------
-- Fenêtre
---------------------------------------------------------------------------
local ctx = ImGui.CreateContext(TITLE)

local function f1(v, d) return (type(v) == "number" and v == v and v > -1e300 and v < 1e300) and C.fmt(v, d or 1) or "-" end

local function draw_options()
  ImGui.Text(ctx, "Mix analysé : " .. MIXNAME)
  ImGui.SetNextItemWidth(ctx, 240)
  local _, pr = ImGui.Combo(ctx, "Profil de genre", P.profile, C.combo_items(PROFILES))
  P.profile = pr
  ImGui.TextDisabled(ctx, "AI Music Studio n'a pas de profil metal : pour du metal, compare plutôt à une référence.")
  ImGui.SeparatorText(ctx, "Référence")
  local _, u = ImGui.Checkbox(ctx, "Comparer à un morceau de référence (remplace le profil)", P.use_ref)
  P.use_ref = u
  if P.use_ref then
    if REF_ITEM then
      ImGui.Text(ctx, "Référence : item « " .. C.item_name(REF_ITEM) .. " »")
    else
      ImGui.TextWrapped(ctx, "Sélectionne deux items (le mix et la référence), ou choisis un fichier :")
      ImGui.TextWrapped(ctx, P.ref_file ~= "" and P.ref_file or "(aucun fichier)")
      if ImGui.Button(ctx, "Choisir un fichier...") then
        local okf, f = R.GetUserFileNameForRead(P.ref_file, "Morceau de référence", "")
        if okf and f ~= "" then P.ref_file = f end
      end
    end
  end
  ImGui.Spacing(ctx)
  if ImGui.Button(ctx, "Analyser", 160, 30) then start_analysis() end
end

local function draw_result()
  local a, res = result.analysis, result
  ImGui.SeparatorText(ctx, "Mesures")
  ImGui.Text(ctx, ("Loudness intégrée %s LUFS   LRA %s LU   True peak %s dBTP"):format(f1(a.integrated), f1(a.range), f1(a.truePeak)))
  ImGui.Text(ctx, ("RMS %s dBFS   Facteur de crête %s dB   Corrélation %s   Grave large %d %%"):format(
    f1(a.rms), f1(a.crest), f1(a.correlation, 2), math.floor((res.width or 0) * 100 + 0.5)))
  if res.reference then
    local ra = res.reference.analysis
    ImGui.TextDisabled(ctx, ("Référence : %s LUFS, crête %s dB, true peak %s dBTP"):format(f1(ra.integrated), f1(ra.crest), f1(ra.truePeak)))
  end
  ImGui.SeparatorText(ctx, "Équilibre tonal (dB par octave, par rapport à la moyenne)")
  local target = res.reference and res.reference.balance or res.profile.balance
  for _, b in ipairs(res.bands or {}) do
    local v, t = res.balance[b[1]] or 0, target[b[1]] or 0
    local d = v - t
    local col = math.abs(d) > 2 and 0xFFC060FF or 0xC0C0C0FF
    ImGui.TextColored(ctx, col, ("%-13s mix %6s   cible %6s   écart %6s"):format(b[2], f1(v), f1(t), f1(d)))
  end
  ImGui.SeparatorText(ctx, "Propositions (coche ce que tu veux appliquer)")
  for i, s in ipairs(res.suggestions or {}) do
    local _, v = ImGui.Checkbox(ctx, ("[%s] ##s%d"):format(s.area, i), picks[i])
    picks[i] = v
    ImGui.SameLine(ctx)
    ImGui.TextWrapped(ctx, s.text)
  end
  ImGui.Spacing(ctx)
  local _, m = ImGui.Checkbox(ctx, "Mettre le JSFX sur la piste master (sinon sur la piste du mix)", P.on_master)
  P.on_master = m
  if ImGui.Button(ctx, "Appliquer au JSFX", 180, 30) then
    save()
    local oka, msg = pcall(apply)
    note, note_err = oka and msg or tostring(msg), not oka
  end
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, not result.ref_path)
  if ImGui.Button(ctx, "Matchering (nouvelle prise)", 0, 30) then start_matchering() end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, "Nouvelle analyse", 0, 30) then result = nil end
end

local function loop()
  update()
  ImGui.SetNextWindowSize(ctx, 680, 640, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, TITLE, true)
  if visible then
    if run then
      local stage, frac = run.stage or "", run.frac
      if run.phase == "export" then
        stage = (run.cur == 1) and "Export du mix" or "Export de la référence"
        frac = run.exports[run.cur]:fraction()
      end
      ImGui.ProgressBar(ctx, frac or 0, -1, 0, frac and ("%d %%"):format(math.floor(frac * 100 + 0.5)) or "...")
      ImGui.TextWrapped(ctx, stage .. (run.handle and ("  (" .. run.handle:elapsed() .. ")") or ""))
      if ImGui.Button(ctx, "Annuler", 120, 0) then
        for _, e in ipairs(run.exports or {}) do e:abort() end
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
    if R.ShowMessageBox("Un calcul est en cours. Fermer quand même ?", TITLE, 4) == 6 then
      for _, e in ipairs(run.exports or {}) do e:abort() end
      if run.handle then run.handle:cancel() end
      run = nil
    else open = true end
  end
  if open then R.defer(loop) else save() end
end

R.defer(loop)
