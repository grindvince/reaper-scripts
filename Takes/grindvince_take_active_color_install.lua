-- @noindex
-- grindvince_take_active_color_install : lance le script tout de suite et à chaque démarrage
-- de REAPER. Ajoute un bloc, entre deux repères, à la fin de Scripts/__startup.lua (le reste du fichier
-- n'est pas touché). Relançable sans risque. Fait partie du paquet « grindvince_take_active_color ».

local TITLE      = "grindvince_take_active_color"
local SECTION    = "ActiveTakeColor"
local MAIN_NAME  = "grindvince_take_active_color.lua"
local MARK_START = "-- >>> grindvince_take_active_color"
local MARK_END   = "-- <<< grindvince_take_active_color <<<"
-- Bloc de démarrage écrit sous l'ancien nom du paquet (v1.1 et avant) : remplacé
local OLD_START  = "-- >>> grindvince_Take active en couleur"
local OLD_END    = "-- <<< grindvince_Take active en couleur <<<"
-- Ancienne installation manuelle (avant le paquet ReaPack) : nettoyée au passage
local LEGACY_START = "-- >>> ActiveTake_Couleur_InactiveGris"
local LEGACY_END   = "-- <<< ActiveTake_Couleur_InactiveGris <<<"
local LEGACY_FILES = { "ActiveTake_Couleur_InactiveGris.lua", "ActiveTake_RetourArriere.lua" }

local sep       = package.config:sub(1, 1)
local startup   = reaper.GetResourcePath() .. sep .. "Scripts" .. sep .. "__startup.lua"
local dir       = (({ reaper.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local main_path = dir .. sep .. MAIN_NAME

local function read_file(p)
  local f = io.open(p, "rb"); if not f then return nil end
  local s = f:read("a"); f:close(); return s
end

local function write_file(p, s)
  local f = io.open(p, "wb"); if not f then return false end
  f:write(s); f:close(); return true
end

local function strip_block(txt, s_mark, e_mark)
  while true do
    local s = txt:find(s_mark, 1, true)
    local _, e = txt:find(e_mark, 1, true)
    if not s or not e or e < s then return txt end
    local after = txt:sub(e + 1):gsub("^\r?\n", "")
    txt = txt:sub(1, s - 1) .. after
  end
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

local function startup_block()
  return MARK_START .. " : démarrage automatique (ajouté par l'action _install, retiré par _uninstall) >>>\n"
    .. "do\n"
    .. "  local path = " .. string.format("%q", main_path) .. "\n"
    .. "  if reaper.file_exists(path) then\n"
    .. "    local cmd = reaper.AddRemoveReaScript(true, 0, path, true)\n"
    .. "    if cmd and cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end\n"
    .. "  end\n"
    .. "end\n"
    .. MARK_END .. "\n"
end

local function install(new_cmd)
  local txt = read_file(startup) or ""
  txt = strip_block(txt, MARK_START, MARK_END)
  txt = strip_block(txt, OLD_START, OLD_END)
  txt = strip_block(txt, LEGACY_START, LEGACY_END)
  if txt ~= "" and not txt:find("\n$") then txt = txt .. "\n" end
  if not write_file(startup, txt .. startup_block()) then
    reaper.MB("Impossible d'écrire :\n" .. startup, TITLE, 0)
    return
  end
  remove_legacy_files()
  if reaper.GetExtState(SECTION, "running") ~= "1" then reaper.Main_OnCommand(new_cmd, 0) end
  reaper.MB("Installé : le script tourne et démarrera avec REAPER.\n\n"
    .. "Dans les items à plusieurs prises : prise active = couleur de la piste, autres prises en gris.\n\n"
    .. "Pour revenir en arrière : action « " .. TITLE .. "_uninstall ».", TITLE, 0)
end

if not reaper.file_exists(main_path) then
  reaper.MB("Script principal introuvable :\n" .. main_path .. "\n\nRéinstalle le paquet avec ReaPack.", TITLE, 0)
  return
end

local new_cmd = reaper.AddRemoveReaScript(true, 0, main_path, true)

-- Une autre version tourne (ancienne installation manuelle) : l'arrêter avant de lancer celle-ci
local running_cmd = tonumber(reaper.GetExtState(SECTION, "cmd"))
if reaper.GetExtState(SECTION, "running") == "1" and running_cmd and running_cmd ~= new_cmd then
  reaper.Main_OnCommand(running_cmd, 0) -- relancer = arrêter
end

local t0 = reaper.time_precise()
local function wait_then_install()
  local running_other = reaper.GetExtState(SECTION, "running") == "1"
    and tonumber(reaper.GetExtState(SECTION, "cmd")) ~= new_cmd
  if running_other then
    if reaper.time_precise() - t0 < 3 then reaper.defer(wait_then_install)
    else reaper.MB("Une ancienne version tourne encore : redémarre REAPER, puis relance cette action.", TITLE, 0) end
    return
  end
  install(new_cmd)
end
wait_then_install()
