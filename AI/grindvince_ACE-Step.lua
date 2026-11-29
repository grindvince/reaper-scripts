-- @description grindvince_AI : ACE-Step (génération), Audio vers MIDI, Assistant mastering
-- @version 1.0
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.0 : première version : ACE-Step 1.5 dans REAPER (morceau, boucle, repeindre la sélection, reprise,
--          ajouter / compléter / extraire une piste), Audio vers MIDI (tempo, tonalité, accords, basse, batterie),
--          Assistant mastering (mesures, règles d'AI Music Studio, Matchering) ; moteur commun grindvince_AI
-- @provides
--   [main] grindvince_Audio vers MIDI.lua
--   [main] grindvince_Assistant mastering.lua
--   grindvince_AI/gv_core.lua
--   grindvince_AI/gv_engine.py
--   grindvince_AI/gv_dsp.py
-- @about
--   Trois actions basées sur un moteur Python privé installé au premier lancement dans
--   <ressources REAPER>/Data/grindvince_AI (aucune installation de Python nécessaire) :
--
--   « grindvince_ACE-Step » : génère de la musique avec ACE-Step 1.5 (MIT) depuis REAPER : un morceau ou
--   une boucle de N mesures au tempo du projet, régénère le passage de la sélection temporelle d'un item,
--   fait une reprise d'un item dans un autre style, ajoute, complète ou extrait une piste (batterie, basse,
--   guitare...). Les résultats arrivent en nouvelles prises ou sur une nouvelle piste.
--
--   « grindvince_Audio vers MIDI » : tempo et premier temps (marqueur de tempo), tonalité, accords (régions),
--   ligne de basse et batterie en MIDI (DrumSep : kick, caisse claire, toms, charleston, ride, crash).
--
--   « grindvince_Assistant mastering » : mesure loudness, crêtes, dynamique, équilibre en 8 bandes et
--   stéréo d'un mix, compare à un profil ou à un morceau de référence, propose des réglages appliqués au
--   JSFX « grindvince_Mastering Chain » ; mastering par référence avec Matchering en nouvelle prise.
--
--   Réglages du moteur (CPU <-> GPU, réparer, arrêter le serveur ACE-Step) : bouton « Moteur... » de la
--   fenêtre ACE-Step, ou lancer Audio vers MIDI / Assistant mastering sans item sélectionné.
--   Nécessite ReaImGui. Code sous GPL-3.0 (portages d'AI Music Studio).

local R = reaper
local TITLE = "grindvince_ACE-Step"
local dir = (({ R.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local ok, C = pcall(dofile, dir .. package.config:sub(1, 1) .. "grindvince_AI" .. package.config:sub(1, 1) .. "gv_core.lua")
if not ok or type(C) ~= "table" then
  R.ShowMessageBox("Impossible de charger grindvince_AI/gv_core.lua :\n" .. tostring(C) .. "\n\nRéinstalle le paquet avec ReaPack.", TITLE, 0)
  return
end
local S = "grindvince_ACE"

if not C.ensure_ace(TITLE) then return end
local ImGui = C.imgui(TITLE)
if not ImGui then return end

---------------------------------------------------------------------------
-- Listes
---------------------------------------------------------------------------
local MODES = {
  { "text2music", "Morceau" }, { "loop", "Boucle" }, { "repaint", "Repeindre" }, { "cover", "Reprise" },
  { "lego", "Ajouter une piste" }, { "complete", "Compléter" }, { "extract", "Extraire" },
}
local TRACKS = {
  { "drums", "Batterie" }, { "bass", "Basse" }, { "guitar", "Guitare" }, { "vocals", "Chant" },
  { "backing_vocals", "Chœurs" }, { "keyboard", "Claviers" }, { "synth", "Synthé" }, { "strings", "Cordes" },
  { "brass", "Cuivres" }, { "woodwinds", "Bois" }, { "percussion", "Percussions" }, { "fx", "Effets" },
}
local LANGS = { { "en", "Anglais" }, { "fr", "Français" }, { "de", "Allemand" }, { "es", "Espagnol" },
  { "it", "Italien" }, { "pt", "Portugais" }, { "ja", "Japonais" }, { "unknown", "Autre / inconnue" } }
local NOTES = { { "C", "Do" }, { "C#", "Do#" }, { "D", "Ré" }, { "Eb", "Mib" }, { "E", "Mi" }, { "F", "Fa" },
  { "F#", "Fa#" }, { "G", "Sol" }, { "Ab", "Lab" }, { "A", "La" }, { "Bb", "Sib" }, { "B", "Si" } }
local KEYS = { { "", "Auto (le modèle choisit)" } }
for _, mode in ipairs({ { "minor", "mineur" }, { "major", "majeur" } }) do
  for _, n in ipairs(NOTES) do KEYS[#KEYS + 1] = { n[1] .. " " .. mode[1], n[2] .. " " .. mode[2] } end
end
local BARS = { 1, 2, 4, 8, 16 }
local REPAINT_MODES = { { "conservative", "Conservateur (garde le plus de l'original)" },
  { "balanced", "Équilibré" }, { "aggressive", "Agressif (tout neuf)" } }

---------------------------------------------------------------------------
-- Réglages (mémorisés entre deux lancements)
---------------------------------------------------------------------------
local P = {
  mode = C.get(S, "mode", 0), prompt = C.get(S, "prompt", "thrash metal, fast double bass drums, palm-muted riffs, aggressive"),
  lyrics = C.get(S, "lyrics", ""), instrumental = C.get(S, "instrumental", true), lang = C.get(S, "lang", 0),
  duration = C.get(S, "duration", 60.0), use_proj_bpm = C.get(S, "use_proj_bpm", true), bpm = C.get(S, "bpm", 150.0),
  key = C.get(S, "key", 0), batch = C.get(S, "batch", 2), seed = C.get(S, "seed", -1), thinking = C.get(S, "thinking", true),
  bars = C.get(S, "bars", 2), strength = C.get(S, "strength", 0.5), rmode = C.get(S, "rmode", 1),
  cover = C.get(S, "cover", 0.6), track = C.get(S, "track", 1), context = C.get(S, "context", 20.0),
}
local COMPLETE = {}
for i, t in ipairs(TRACKS) do COMPLETE[i] = C.get(S, "complete_" .. t[1], t[1] == "bass") end

local function save()
  for k, v in pairs(P) do C.set(S, k, v) end
  for i, t in ipairs(TRACKS) do C.set(S, "complete_" .. t[1], COMPLETE[i]) end
end

---------------------------------------------------------------------------
-- Préparation et import
---------------------------------------------------------------------------
local run = nil       -- tâche en cours : { phase, exporter, job, ctx }
local note = ""       -- dernier message affiché
local note_err = false

local function short(s, n)
  s = (s or ""):gsub("[\r\n]+", " ")
  if #s > n then s = s:sub(1, n) .. "..." end
  return s
end

local function insert_pos()
  local a = C.time_selection()
  return a or R.GetCursorPosition()
end

local function target_item()
  local items = C.selected_audio_items()
  if #items == 0 then return nil, "Sélectionne l'item audio à traiter." end
  if #items > 1 then return nil, "Sélectionne un seul item audio." end
  return items[1]
end

local function prepare()
  local mode = MODES[P.mode + 1][1]
  local job = { kind = "ace", mode = mode, prompt = P.prompt, lyrics = P.instrumental and "" or P.lyrics,
    instrumental = P.instrumental, language = LANGS[P.lang + 1][1], batch = P.batch,
    seed = (P.seed >= 0) and P.seed or nil, thinking = P.thinking, key = KEYS[P.key + 1][1] }
  local ctx = { mode = mode }
  if mode == "text2music" or mode == "loop" then
    local pos = insert_pos()
    local bpm, num = C.tempo_at(pos)
    ctx.pos, ctx.proj_bpm, ctx.num = pos, bpm, num
    job.bpm = P.use_proj_bpm and bpm or P.bpm
    if num == 2 or num == 3 or num == 4 or num == 6 then job.time_signature = num end
    if mode == "text2music" then
      local a, b = C.time_selection()
      job.duration = (a and b - a >= 10) and (b - a) or P.duration
    else
      job.bars, job.beats_per_bar = BARS[P.bars + 1], num
    end
    ctx.track = R.GetSelectedTrack(0, 0)
  else
    local item, err = target_item()
    if not item then return nil, err end
    local take = R.GetActiveTake(item)
    if math.abs(R.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE") - 1) > 1e-6 then
      return nil, "L'item est étiré (vitesse de lecture différente de 1) : ce cas n'est pas géré. Applique d'abord le rendu de la prise."
    end
    local ipos = R.GetMediaItemInfo_Value(item, "D_POSITION")
    local ilen = R.GetMediaItemInfo_Value(item, "D_LENGTH")
    if ilen > 600 then return nil, "L'item dépasse 10 minutes, la limite d'ACE-Step." end
    ctx.item, ctx.ipos, ctx.ilen = item, ipos, ilen
    ctx.name = C.item_name(item)
    if mode == "repaint" then
      local a, b = C.time_selection()
      if not a then return nil, "Fais une sélection temporelle sur le passage à repeindre." end
      a, b = math.max(a, ipos), math.min(b, ipos + ilen)
      if b - a < 1 then return nil, "La sélection temporelle doit recouvrir l'item sur au moins une seconde." end
      job.repaint_start, job.repaint_end = a - ipos, b - ipos
      job.repaint_mode, job.repaint_strength = REPAINT_MODES[P.rmode + 1][1], P.strength
      job.context = P.context
      ctx.sel = { a, b }
    elseif mode == "cover" then
      job.cover_strength = P.cover
    elseif mode == "lego" or mode == "extract" then
      job.track = TRACKS[P.track + 1][1]
      ctx.track_label = TRACKS[P.track + 1][2]
    elseif mode == "complete" then
      job.tracks = {}
      local labels = {}
      for i, t in ipairs(TRACKS) do
        if COMPLETE[i] then job.tracks[#job.tracks + 1] = t[1]; labels[#labels + 1] = t[2] end
      end
      if #job.tracks == 0 then return nil, "Coche au moins un instrument à ajouter." end
      ctx.track_label = table.concat(labels, ", ")
    end
    ctx.input = C.join(C.TMP, "ace_input.wav")
  end
  local label = ({ text2music = "Morceau", loop = "Boucle" })[mode] or (ctx.name .. " - " .. MODES[P.mode + 1][2])
  job.base_name = C.sanitize(label .. " - " .. short(P.prompt, 40))
  job.out_dir = C.project_dir("ACE-Step")
  job.input = ctx.input
  return job, ctx
end

local function import(res, ctx)
  local files, infos = res.files or {}, res.infos or {}
  if #files == 0 then error("aucun fichier reçu") end
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local mode = ctx.mode
  local label = MODES[P.mode + 1][2]
  if mode == "text2music" or mode == "loop" then
    local tr = C.new_track_below(ctx.track, "ACE-Step - " .. short(P.prompt, 30))
    local item
    for k, f in ipairs(files) do
      local info = infos[k] or {}
      local name = ("%s %d - %s"):format(label, k, short(P.prompt, 40))
      if mode == "loop" then
        local bars = info.bars or BARS[P.bars + 1]
        local len = bars * ctx.num * 60 / ctx.proj_bpm
        local take
        if not item then
          item, take = C.new_item(tr, f, ctx.pos, len, name)
          R.SetMediaItemInfo_Value(item, "B_LOOPSRC", 1)
        else
          take = C.add_take(item, f, name)
        end
        local flen = R.GetMediaSourceLength(R.GetMediaItemTake_Source(take))
        R.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", flen / len)
        R.SetMediaItemTakeInfo_Value(take, "B_PPITCH", 1)
      else
        local down = tonumber(info.downbeat) or 0
        local take
        if not item then
          local pos = ctx.pos
          if down > 0 and pos - down >= 0 then pos = pos - down end
          item, take = C.new_item(tr, f, pos, nil, name)
          ctx.down0 = down
        else
          take = C.add_take(item, f, name)
          local offs = down - (ctx.down0 or 0)
          if offs > 0 then R.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", offs) end
          local flen = R.GetMediaSourceLength(R.GetMediaItemTake_Source(take))
          if flen > R.GetMediaItemInfo_Value(item, "D_LENGTH") then R.SetMediaItemInfo_Value(item, "D_LENGTH", flen) end
        end
      end
    end
    if item then
      R.SetActiveTake(R.GetTake(item, 0))
      R.SetMediaItemSelected(item, true)
    end
  elseif mode == "repaint" or mode == "cover" then
    if not R.ValidatePtr2(0, ctx.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
    for k, f in ipairs(files) do
      local extra = (mode == "repaint") and (" (%s - %s)"):format(C.fmt(ctx.sel[1] - ctx.ipos), C.fmt(ctx.sel[2] - ctx.ipos)) or ""
      C.add_take(ctx.item, f, ("%s - %s %d%s"):format(ctx.name, label, k, extra))
    end
  else
    if not R.ValidatePtr2(0, ctx.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
    local src_tr = R.GetMediaItem_Track(ctx.item)
    local tname = (mode == "complete") and ("Complété (" .. ctx.track_label .. ")") or ctx.track_label
    local tr = C.new_track_below(src_tr, ctx.name .. " - " .. tname)
    local item
    for k, f in ipairs(files) do
      local name = ("%s - %s %d"):format(ctx.name, tname, k)
      if not item then item = C.new_item(tr, f, ctx.ipos, ctx.ilen, name)
      else C.add_take(item, f, name) end
    end
    if item then R.SetActiveTake(R.GetTake(item, 0)) end
  end
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.Undo_EndBlock2(0, "ACE-Step : " .. label, -1)
  R.UpdateArrange()
  local extra = ""
  if mode == "text2music" and infos[1] and infos[1].bpm then
    extra = (" Tempo mesuré : %s BPM."):format(C.fmt(infos[1].bpm))
  end
  return ("%d résultat(s) ajouté(s) en %s.%s"):format(#files,
    (mode == "repaint" or mode == "cover") and "nouvelles prises (touche T pour passer d'une prise à l'autre)" or "nouvelle piste", extra)
end

local function start()
  local job, ctx = prepare()
  if not job then note, note_err = ctx, true return end
  save()
  note, note_err = "", false
  run = { phase = "export", job = job, ctx = ctx }
  if ctx.item then
    local okx, ex = pcall(C.exporter, ctx.item, ctx.input)
    if not okx then run = nil; note, note_err = "Export impossible : " .. tostring(ex), true return end
    run.exporter = ex
  else
    run.phase = "job"
    run.handle = C.start_job("ace", job)
  end
end

local function update()
  if not run then return end
  if run.phase == "export" then
    local okx, done = pcall(run.exporter.step, run.exporter)
    if not okx then run.exporter:abort(); run = nil; note, note_err = "Export impossible : " .. tostring(done), true return end
    if done then
      run.phase = "job"
      run.handle = C.start_job("ace", run.job)
    end
    return
  end
  local state, stage, frac, err = run.handle:poll(120, 120)
  run.stage, run.frac = stage, frac
  if state == "done" then
    local res, rerr = run.handle:result_table()
    if not res then note, note_err = "Résultat illisible : " .. tostring(rerr), true
    else
      local oki, msg = pcall(import, res, run.ctx)
      if oki then note, note_err = msg, false else note, note_err = "Import impossible : " .. tostring(msg), true end
    end
    run = nil
  elseif state == "error" then
    note, note_err = tostring(err) .. "\n\nJournal : " .. run.handle.log, true
    run = nil
  end
end

---------------------------------------------------------------------------
-- Fenêtre
---------------------------------------------------------------------------
local ctx = ImGui.CreateContext(TITLE)

local function combo(label, idx, list)
  local _, v = ImGui.Combo(ctx, label, idx, C.combo_items(list))
  return v
end

local function style_fields(with_lyrics)
  ImGui.Text(ctx, "Style, instruments, ambiance (en anglais de préférence) :")
  local _, v = ImGui.InputTextMultiline(ctx, "##prompt", P.prompt, -1, 54)
  P.prompt = v
  if with_lyrics then
    local _, ins = ImGui.Checkbox(ctx, "Instrumental", P.instrumental)
    P.instrumental = ins
    if not P.instrumental then
      ImGui.Text(ctx, "Paroles ([verse], [chorus]... pour la structure) :")
      local _, l = ImGui.InputTextMultiline(ctx, "##lyrics", P.lyrics, -1, 110)
      P.lyrics = l
      ImGui.SetNextItemWidth(ctx, 200)
      P.lang = combo("Langue du chant", P.lang, LANGS)
    end
  end
end

local function common_gen()
  local pos = insert_pos()
  local bpm = C.tempo_at(pos)
  local _, u = ImGui.Checkbox(ctx, ("Tempo du projet (%s BPM)"):format(C.fmt(bpm)), P.use_proj_bpm)
  P.use_proj_bpm = u
  if not P.use_proj_bpm then
    ImGui.SameLine(ctx)
    ImGui.SetNextItemWidth(ctx, 120)
    local _, b = ImGui.InputDouble(ctx, "BPM", P.bpm, 1, 10, "%.1f")
    P.bpm = math.max(40, math.min(300, b))
  end
  ImGui.SetNextItemWidth(ctx, 260)
  P.key = combo("Tonalité", P.key, KEYS)
  local _, th = ImGui.Checkbox(ctx, "Planification par le modèle de langage (meilleure structure, un peu plus lent)", P.thinking)
  P.thinking = th
end

local function takes_fields()
  ImGui.SetNextItemWidth(ctx, 120)
  local _, b = ImGui.SliderInt(ctx, "Prises", P.batch, 1, 4)
  P.batch = b
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 120)
  local _, sd = ImGui.InputInt(ctx, "Graine (-1 = au hasard)", P.seed)
  P.seed = math.max(-1, sd)
end

local function tab_body(mode)
  if mode == "text2music" then
    style_fields(true)
    local a, b = C.time_selection()
    if a and b - a >= 10 then
      ImGui.Text(ctx, ("Durée : celle de la sélection temporelle (%s s)"):format(C.fmt(b - a)))
    else
      ImGui.SetNextItemWidth(ctx, 160)
      local _, d = ImGui.SliderDouble(ctx, "Durée (s)", P.duration, 10, 600, "%.0f")
      P.duration = d
    end
    common_gen()
    takes_fields()
    ImGui.TextDisabled(ctx, "Inséré sur une nouvelle piste, au début de la sélection temporelle ou au curseur ; le départ est calé sur le premier temps.")
  elseif mode == "loop" then
    style_fields(false)
    ImGui.SetNextItemWidth(ctx, 120)
    local labels = {}
    for i, b in ipairs(BARS) do labels[i] = b .. (b == 1 and " mesure" or " mesures") end
    P.bars = combo("Longueur", P.bars, labels)
    common_gen()
    takes_fields()
    ImGui.TextDisabled(ctx, "Boucle sans raccord de N mesures exactes, ajustée au tempo du projet (hauteur conservée).")
  elseif mode == "repaint" then
    ImGui.TextWrapped(ctx, "Sélectionne un item audio et fais une sélection temporelle sur le passage à refaire. Le reste de l'item ne change pas.")
    style_fields(true)
    ImGui.SetNextItemWidth(ctx, 330)
    P.rmode = combo("Mode", P.rmode, REPAINT_MODES)
    if P.rmode == 1 then
      ImGui.SetNextItemWidth(ctx, 200)
      local _, s = ImGui.SliderDouble(ctx, "Intensité", P.strength, 0, 1, "%.2f")
      P.strength = s
    end
    ImGui.SetNextItemWidth(ctx, 200)
    local _, c = ImGui.SliderDouble(ctx, "Contexte envoyé autour (s)", P.context, 5, 60, "%.0f")
    P.context = c
    takes_fields()
  elseif mode == "cover" then
    ImGui.TextWrapped(ctx, "Sélectionne un item audio : ACE-Step en fait une reprise dans le style décrit, en gardant sa structure.")
    style_fields(true)
    ImGui.SetNextItemWidth(ctx, 200)
    local _, c = ImGui.SliderDouble(ctx, "Fidélité à l'original", P.cover, 0.1, 1.0, "%.2f")
    P.cover = c
    takes_fields()
  elseif mode == "lego" or mode == "extract" then
    if mode == "lego" then
      ImGui.TextWrapped(ctx, "Sélectionne un item audio : ACE-Step génère l'instrument choisi par-dessus (par exemple une basse sur ta batterie). Le résultat arrive sur une nouvelle piste.")
    else
      ImGui.TextWrapped(ctx, "Sélectionne un item audio : ACE-Step isole l'instrument choisi. Le résultat arrive sur une nouvelle piste.")
    end
    ImGui.SetNextItemWidth(ctx, 200)
    P.track = combo("Instrument", P.track, TRACKS)
    if mode == "lego" then style_fields(false) end
    takes_fields()
    ImGui.TextDisabled(ctx, "Utilise le modèle « base » (téléchargé la première fois, environ 5 Go).")
  elseif mode == "complete" then
    ImGui.TextWrapped(ctx, "Sélectionne un item audio : ACE-Step ajoute les instruments cochés pour compléter le morceau. Le résultat arrive sur une nouvelle piste.")
    for i, t in ipairs(TRACKS) do
      local _, v = ImGui.Checkbox(ctx, t[2], COMPLETE[i])
      COMPLETE[i] = v
      if i % 4 ~= 0 then ImGui.SameLine(ctx, ((i % 4)) * 130) end
    end
    style_fields(false)
    takes_fields()
    ImGui.TextDisabled(ctx, "Utilise le modèle « base » (téléchargé la première fois, environ 5 Go).")
  end
end

local function draw()
  if ImGui.BeginTabBar(ctx, "modes") then
    for i, m in ipairs(MODES) do
      if ImGui.BeginTabItem(ctx, m[2]) then
        if not run then P.mode = i - 1 end
        ImGui.Spacing(ctx)
        ImGui.BeginDisabled(ctx, run ~= nil)
        tab_body(m[1])
        ImGui.EndDisabled(ctx)
        ImGui.EndTabItem(ctx)
      end
    end
    ImGui.EndTabBar(ctx)
  end
  ImGui.Separator(ctx)
  if run then
    local stage = run.phase == "export" and "Export de l'item" or (run.stage or "")
    local frac = run.phase == "export" and run.exporter:fraction() or run.frac
    ImGui.ProgressBar(ctx, frac or 0, -1, 0, frac and ("%d %%"):format(math.floor(frac * 100 + 0.5)) or "...")
    ImGui.TextWrapped(ctx, stage .. (run.handle and ("  (" .. run.handle:elapsed() .. ")") or ""))
    if ImGui.Button(ctx, "Annuler", 120, 0) then
      if run.exporter and not run.exporter.closed then run.exporter:abort() end
      if run.handle then run.handle:cancel() end
      run = nil
      note, note_err = "Annulé. Le serveur ACE-Step peut finir la tâche en cours avant de répondre à la suivante.", false
    end
  else
    if ImGui.Button(ctx, "Lancer", 160, 30) then start() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Arrêter le serveur ACE-Step", 0, 30) then
      note, note_err = C.stop_ace_server() and "Serveur arrêté : la mémoire de la carte graphique est libérée." or
        "Le serveur ne tournait pas.", false
    end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, "Moteur...", 0, 30) then C.engine_menu(TITLE) end
  end
  if note ~= "" then
    ImGui.Spacing(ctx)
    if note_err then ImGui.TextColored(ctx, 0xFF7070FF, "Erreur") end
    ImGui.TextWrapped(ctx, note)
  end
end

local function loop()
  update()
  ImGui.SetNextWindowSize(ctx, 640, 600, ImGui.Cond_FirstUseEver)
  local visible, open = ImGui.Begin(ctx, TITLE, true)
  if visible then
    draw()
    ImGui.End(ctx)
  end
  if not open and run then
    local r = R.ShowMessageBox("Un calcul est en cours. Fermer quand même ?\n\nLe résultat ne sera pas importé.", TITLE, 4)
    if r == 6 then
      if run.exporter and not run.exporter.closed then run.exporter:abort() end
      if run.handle then run.handle:cancel() end
      run = nil
    else
      open = true
    end
  end
  if open then
    R.defer(loop)
  else
    save()
  end
end

R.defer(loop)
