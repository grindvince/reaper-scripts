-- @description grindvince_Take active en couleur : prise active à la couleur de la piste, autres prises en gris
-- @version 1.0
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.0 : première version : dans les items à plusieurs prises, la prise active prend la couleur de la
--          piste et les autres passent en gris, mis à jour en direct (script d'arrière-plan, bouton
--          marche/arrêt) ; actions « Installer » (démarrage automatique avec REAPER) et « Desinstaller »
--          (arrêt, démarrage automatique retiré, couleurs d'origine rendues)
-- @provides
--   [main] grindvince_Take active en couleur - Installer.lua
--   [main] grindvince_Take active en couleur - Desinstaller.lua
-- @about
--   Dans les items qui contiennent plusieurs prises, la prise active prend la couleur de la piste
--   et toutes les autres passent en gris : on voit d'un coup d'œil ce qui sera joué.
--
--   - Mise à jour en direct : changement de prise active, nouvelle passe d'enregistrement, split,
--     couleur de piste modifiée, changement d'onglet de projet.
--   - Si la piste n'a pas de couleur, la prise active garde la sienne.
--   - La couleur d'origine de chaque prise est gardée dans le projet : rien n'est perdu.
--
--   Actions du paquet :
--   - grindvince_Take active en couleur : le script, marche/arrêt pour la session (bouton de barre d'outils allumé quand il tourne).
--   - ... - Installer : le lance tout de suite et à chaque démarrage de REAPER (Scripts/__startup.lua).
--   - ... - Desinstaller : l'arrête, retire le démarrage automatique et rend leurs couleurs aux prises.

------------------------------------------------------------------------------------------------
-- Script d'arrière-plan. Le relancer (action ou bouton) l'arrête.
------------------------------------------------------------------------------------------------

---------------------------------------------------------------- RÉGLAGES
local GREY_RGB    = {100, 100, 100} -- gris des prises inactives (R, G, B)
local ACTIVE_MODE = "track"         -- "track"    : la prise active prend la couleur de la piste
                                    -- "original" : la prise active garde sa propre couleur
local RESCAN_SEC  = 2               -- vérification de sécurité périodique (secondes)
------------------------------------------------------------------------

local SECTION     = "ActiveTakeColor"
local KEY_ORIG    = "P_EXT:ATC_orig"     -- couleur d'origine de la prise
local KEY_APPLIED = "P_EXT:ATC_applied"  -- dernière couleur posée par le script
local GREY = reaper.ColorToNative(GREY_RGB[1], GREY_RGB[2], GREY_RGB[3]) | 0x1000000

local function get_ext(take, key)
  local ok, v = reaper.GetSetMediaItemTakeInfo_String(take, key, "", false)
  if ok and v ~= "" then return tonumber(v) end
  return nil
end

local function set_ext(take, key, value)
  reaper.GetSetMediaItemTakeInfo_String(take, key, value and string.format("%d", value) or "", true)
end

local function get_color(take)
  return math.floor(reaper.GetMediaItemTakeInfo_Value(take, "I_CUSTOMCOLOR"))
end

local function set_color(take, c)
  reaper.SetMediaItemTakeInfo_Value(take, "I_CUSTOMCOLOR", c)
end

local function active_color(item, orig)
  if ACTIVE_MODE == "track" then
    local tc = reaper.GetTrackColor(reaper.GetMediaItem_Track(item))
    if tc ~= 0 then return tc end
  end
  return orig
end

local function process(proj)
  local changed = false
  for i = 0, reaper.CountMediaItems(proj) - 1 do
    local item = reaper.GetMediaItem(proj, i)
    local n = reaper.CountTakes(item)

    if n > 1 then
      local active = reaper.GetActiveTake(item)
      for t = 0, n - 1 do
        local take = reaper.GetTake(item, t)
        if take then
          local cur     = get_color(take)
          local orig    = get_ext(take, KEY_ORIG)
          local applied = get_ext(take, KEY_APPLIED)

          -- 1re fois qu'on voit cette prise, ou couleur changée à la main depuis :
          -- la couleur actuelle devient la « vraie » couleur de la prise
          if orig == nil or (applied ~= nil and cur ~= applied) then
            orig = cur
            set_ext(take, KEY_ORIG, orig)
          end

          local want
          if take == active then want = active_color(item, orig) else want = GREY end

          if cur ~= want then set_color(take, want); changed = true end
          if applied ~= want then set_ext(take, KEY_APPLIED, want) end
        end
      end

    elseif n == 1 then
      -- Item redevenu mono-prise (crop, explode, prises supprimées) : on rend sa couleur
      local take = reaper.GetTake(item, 0)
      if take then
        local orig = get_ext(take, KEY_ORIG)
        if orig then
          if get_color(take) ~= orig then set_color(take, orig); changed = true end
          set_ext(take, KEY_ORIG, nil)
          set_ext(take, KEY_APPLIED, nil)
        end
      end
    end
  end
  return changed
end

local last_proj, last_fn, last_count, last_scan = nil, nil, -1, 0

local function loop()
  local proj, fn = reaper.EnumProjects(-1)
  if proj then
    local count = reaper.GetProjectStateChangeCount(proj)
    local now = reaper.time_precise()
    if proj ~= last_proj or fn ~= last_fn or count ~= last_count or now - last_scan > RESCAN_SEC then
      reaper.PreventUIRefresh(1)
      local changed = process(proj)
      reaper.PreventUIRefresh(-1)
      if changed then reaper.UpdateArrange() end
      last_proj, last_fn, last_scan = proj, fn, now
      last_count = reaper.GetProjectStateChangeCount(proj) -- ignore nos propres modifications
    end
  end
  reaper.defer(loop)
end

-- Relancer l'action = l'arrêter (REAPER 7) ; bouton de barre d'outils allumé/éteint
local _, _, section, cmd = reaper.get_action_context()
if reaper.set_action_options then reaper.set_action_options(1) end
reaper.SetToggleCommandState(section, cmd, 1)
reaper.RefreshToolbar2(section, cmd)
reaper.SetExtState(SECTION, "running", "1", false)
reaper.SetExtState(SECTION, "cmd", tostring(cmd), false)

reaper.atexit(function()
  reaper.SetToggleCommandState(section, cmd, 0)
  reaper.RefreshToolbar2(section, cmd)
  reaper.DeleteExtState(SECTION, "running", false)
end)

reaper.defer(loop)
