-- @noindex
-- grindvince_take_active_color_uninstall : arrête le script, retire son démarrage automatique
-- de Scripts/__startup.lua et rend à chaque prise sa couleur d'origine dans tous les projets ouverts.
-- Pour un autre projet : l'ouvrir et relancer cette action. Annulable projet par projet (Ctrl+Z).
-- Les fichiers du paquet se suppriment ensuite avec ReaPack (Browse packages > Uninstall).
-- Fait partie du paquet « grindvince_take_active_color ».

local TITLE        = "grindvince_take_active_color"
local SECTION      = "ActiveTakeColor"
local KEY_ORIG     = "P_EXT:ATC_orig"
local KEY_APPLIED  = "P_EXT:ATC_applied"
local KEY_IORIG    = "P_EXT:ATC_item_orig"     -- items grisés à cause d'une prise vide (v1.1)
local KEY_IAPPLIED = "P_EXT:ATC_item_applied"
local MARK_START   = "-- >>> grindvince_take_active_color"
local MARK_END     = "-- <<< grindvince_take_active_color <<<"
-- Bloc de démarrage écrit sous l'ancien nom du paquet (v1.1 et avant)
local OLD_START    = "-- >>> grindvince_Take active en couleur"
local OLD_END      = "-- <<< grindvince_Take active en couleur <<<"
local LEGACY_START = "-- >>> ActiveTake_Couleur_InactiveGris"
local LEGACY_END   = "-- <<< ActiveTake_Couleur_InactiveGris <<<"
local LEGACY_FILES = { "ActiveTake_Couleur_InactiveGris.lua", "ActiveTake_RetourArriere.lua" }

local sep     = package.config:sub(1, 1)
local startup = reaper.GetResourcePath() .. sep .. "Scripts" .. sep .. "__startup.lua"
local dir     = (({ reaper.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."

local function remove_autostart()
  local f = io.open(startup, "rb")
  if not f then return false end
  local txt = f:read("a"); f:close()
  local removed = false
  for _, m in ipairs({ { MARK_START, MARK_END }, { OLD_START, OLD_END }, { LEGACY_START, LEGACY_END } }) do
    while true do
      local s = txt:find(m[1], 1, true)
      local _, e = txt:find(m[2], 1, true)
      if not s or not e or e < s then break end
      local after = txt:sub(e + 1):gsub("^\r?\n", "")
      txt = txt:sub(1, s - 1) .. after
      removed = true
    end
  end
  if removed then
    f = io.open(startup, "wb")
    if f then f:write(txt); f:close() else removed = false end
  end
  return removed
end

local function remove_legacy_files()
  for _, name in ipairs(LEGACY_FILES) do
    local p = dir .. sep .. name
    if reaper.file_exists(p) then
      reaper.AddRemoveReaScript(false, 0, p, true)
      os.remove(p)
    end
  end
end

local function restore_project(proj)
  local n_takes, n_items, started = 0, 0, false
  local function begin()
    if not started then reaper.Undo_BeginBlock2(proj); started = true end
  end
  for i = 0, reaper.CountMediaItems(proj) - 1 do
    local item = reaper.GetMediaItem(proj, i)
    local ok, v = reaper.GetSetMediaItemInfo_String(item, KEY_IORIG, "", false)
    if ok and v ~= "" then
      begin()
      reaper.SetMediaItemInfo_Value(item, "I_CUSTOMCOLOR", tonumber(v))
      reaper.GetSetMediaItemInfo_String(item, KEY_IORIG, "", true)
      reaper.GetSetMediaItemInfo_String(item, KEY_IAPPLIED, "", true)
      n_items = n_items + 1
    end
    for t = 0, reaper.CountTakes(item) - 1 do
      local take = reaper.GetTake(item, t)
      if take then
        ok, v = reaper.GetSetMediaItemTakeInfo_String(take, KEY_ORIG, "", false)
        if ok and v ~= "" then
          begin()
          reaper.SetMediaItemTakeInfo_Value(take, "I_CUSTOMCOLOR", tonumber(v))
          reaper.GetSetMediaItemTakeInfo_String(take, KEY_ORIG, "", true)
          reaper.GetSetMediaItemTakeInfo_String(take, KEY_APPLIED, "", true)
          n_takes = n_takes + 1
        end
      end
    end
  end
  if started then reaper.Undo_EndBlock2(proj, "Couleurs d'origine des prises restaurées", -1) end
  return n_takes, n_items
end

local function uninstall()
  local removed = remove_autostart()
  remove_legacy_files()
  local takes, items, projects, i = 0, 0, 0, 0
  reaper.PreventUIRefresh(1)
  while true do
    local proj = reaper.EnumProjects(i)
    if not proj then break end
    local nt, ni = restore_project(proj)
    if nt + ni > 0 then takes = takes + nt; items = items + ni; projects = projects + 1 end
    i = i + 1
  end
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.MB(
    "Script arrêté. " .. (removed and "Démarrage automatique retiré." or "Démarrage automatique : déjà retiré.") .. "\n"
    .. takes .. " prise(s) et " .. items .. " item(s) remis à leur couleur d'origine dans " .. projects .. " projet(s) ouvert(s).\n\n"
    .. "Pense à enregistrer. Pour un autre projet : ouvre-le et relance cette action.\n"
    .. "Pour réactiver : action « " .. TITLE .. "_install ».",
    TITLE, 0)
end

-- Arrêter d'abord le script s'il tourne (relancer = arrêter), puis attendre qu'il soit vraiment arrêté
if reaper.GetExtState(SECTION, "running") == "1" then
  local cmd = tonumber(reaper.GetExtState(SECTION, "cmd"))
  if cmd and cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end
end

local t0 = reaper.time_precise()
local function wait_then_uninstall()
  if reaper.GetExtState(SECTION, "running") == "1" then
    if reaper.time_precise() - t0 < 3 then reaper.defer(wait_then_uninstall)
    else reaper.MB("Le script tourne encore : arrête-le (relance son action ou son bouton), puis relance celle-ci.", TITLE, 0) end
    return
  end
  uninstall()
end
wait_then_uninstall()
