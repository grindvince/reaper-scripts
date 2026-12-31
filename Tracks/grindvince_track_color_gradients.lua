-- @description grindvince_track_color_gradients : un bouton par famille d'instruments pour colorer les pistes en dégradé
-- @version 1.2
-- @author Vincent (grindvince)
-- @link https://github.com/grindvince/reaper-scripts
-- @changelog
--   v1.2 : renommé (avant : grindvince_Palette degrades) ; couleurs et position de fenêtre conservées
--   v1.1 : nouvelles couleurs par défaut : effets en bleu ciel azur (#80E5FF → #80CAFF),
--          synthés en jaune fluo acidulé (#EEFF00 → #BFFF00)
--   v1.0 : première version : fenêtre à 6 boutons (batterie, basse, guitares, chants, effets, synthés)
--          à la couleur centrale de leur dégradé ; clic = dégradé sur les pistes sélectionnées,
--          clic droit = couleurs de début et de fin (mémorisées), fenêtre ancrable
-- @about
--   Petite fenêtre avec un bouton par famille d'instruments, à la couleur centrale de son dégradé
--   (une bande en bas du bouton montre le dégradé complet).
--
--   - Clic : applique le dégradé (début → fin) aux pistes sélectionnées, dans l'ordre du projet
--     (même calcul que « SWS: Set selected tracks to color gradient »). Annulable avec Ctrl+Z.
--   - Clic droit sur un bouton : choisir la couleur de début, puis celle de fin. Les couleurs sont mémorisées.
--   - Clic droit sur la barre du bas : ancrer / détacher la fenêtre (position mémorisée).
--   - Échap : fermer. Sur un bouton de barre d'outils, le bouton s'allume tant que la fenêtre est ouverte.
--
--   Couleurs par défaut : batterie #FF0080 → #FF00FF, basse #00FF99 → #00FFE5, guitares #00E5FF → #0099FF,
--   chants #6600FF → #BF00FF, effets #80E5FF → #80CAFF, synthés #EEFF00 → #BFFF00.

----------------------------------------------------------------------
-- COULEURS PAR DÉFAUT (modifiables ensuite au clic droit)
----------------------------------------------------------------------
local FAMILLES = {
  { nom = "Batterie", debut = "#FF0080", fin = "#FF00FF" },
  { nom = "Basse",    debut = "#00FF99", fin = "#00FFE5" },
  { nom = "Guitares", debut = "#00E5FF", fin = "#0099FF" },
  { nom = "Chants",   debut = "#6600FF", fin = "#BF00FF" },
  { nom = "Effets",   debut = "#80E5FF", fin = "#80CAFF" },
  { nom = "Synthés",  debut = "#EEFF00", fin = "#BFFF00" },
}

local TITRE   = "grindvince_track_color_gradients"
local SECTION = "grindvince_PaletteDegrades"   -- ancien nom gardé exprès : réglages déjà enregistrés
local COLS, PAD, BH, BARRE = 3, 8, 42, 22
local AIDE = "Clic : appliquer   ·   Clic droit : changer les couleurs"

----------------------------------------------------------------------
-- OUTILS COULEUR
----------------------------------------------------------------------
local function hex_rgb(h)
  h = h:gsub("#", "")
  return tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16)
end

local function rgb_hex(r, g, b)
  return string.format("#%02X%02X%02X", r, g, b)
end

local function melange(f, t)
  local r1, g1, b1 = hex_rgb(f.debut)
  local r2, g2, b2 = hex_rgb(f.fin)
  local function m(a, b) return math.floor(a + (b - a) * t + 0.5) end
  return m(r1, r2), m(g1, g2), m(b1, b2)
end

local function couleur(r, g, b) gfx.set(r / 255, g / 255, b / 255, 1) end

----------------------------------------------------------------------
-- MÉMOIRE DES COULEURS
----------------------------------------------------------------------
for i, f in ipairs(FAMILLES) do
  local d = reaper.GetExtState(SECTION, "debut" .. i)
  local e = reaper.GetExtState(SECTION, "fin" .. i)
  if d:match("^#%x%x%x%x%x%x$") then f.debut = d end
  if e:match("^#%x%x%x%x%x%x$") then f.fin = e end
end

local function sauver(i)
  reaper.SetExtState(SECTION, "debut" .. i, FAMILLES[i].debut, true)
  reaper.SetExtState(SECTION, "fin" .. i, FAMILLES[i].fin, true)
end

----------------------------------------------------------------------
-- ACTIONS
----------------------------------------------------------------------
local statut = AIDE

local function appliquer(f)
  local n = reaper.CountSelectedTracks(0)
  if n == 0 then statut = "Sélectionne d'abord des pistes" return end
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  for i = 0, n - 1 do
    local t = (n > 1) and i / (n - 1) or 0
    local r, g, b = melange(f, t)
    reaper.SetMediaTrackInfo_Value(reaper.GetSelectedTrack(0, i), "I_CUSTOMCOLOR",
      reaper.ColorToNative(r, g, b) | 0x1000000)
  end
  reaper.PreventUIRefresh(-1)
  reaper.TrackList_AdjustWindows(false)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock("Dégradé " .. f.nom, -1)
  statut = f.nom .. " appliqué sur " .. n .. (n > 1 and " pistes" or " piste")
end

local function choisir(i)
  local f, hwnd = FAMILLES[i], reaper.GetMainHwnd()
  local ok, c = reaper.GR_SelectColor(hwnd, reaper.ColorToNative(hex_rgb(f.debut)))
  if ok == 0 then statut = AIDE return end
  f.debut = rgb_hex(reaper.ColorFromNative(c))
  ok, c = reaper.GR_SelectColor(hwnd, reaper.ColorToNative(hex_rgb(f.fin)))
  if ok ~= 0 then f.fin = rgb_hex(reaper.ColorFromNative(c)) end
  sauver(i)
  statut = f.nom .. " : " .. f.debut .. " → " .. f.fin
end

----------------------------------------------------------------------
-- INTERFACE
----------------------------------------------------------------------
local lignes = math.ceil(#FAMILLES / COLS)

local function boutons()
  local bw = (gfx.w - PAD * (COLS + 1)) / COLS
  local bh = math.max(24, math.min(BH * 1.6, (gfx.h - BARRE - PAD * (lignes + 1)) / lignes))
  local res = {}
  for i = 1, #FAMILLES do
    local c, l = (i - 1) % COLS, (i - 1) // COLS
    res[i] = { x = math.floor(PAD + c * (bw + PAD)), y = math.floor(PAD + l * (bh + PAD)),
               w = math.floor(bw), h = math.floor(bh) }
  end
  return res
end

local function sous_souris(b)
  local mx, my = gfx.mouse_x, gfx.mouse_y
  for i, r in ipairs(b) do
    if mx >= r.x and mx < r.x + r.w and my >= r.y and my < r.y + r.h then return i end
  end
end

local function dessiner(b, survol)
  gfx.clear = 0x2C2A2A -- fond gris foncé (format BBGGRR)
  for i, f in ipairs(FAMILLES) do
    local r = b[i]
    local cr, cg, cb = melange(f, 0.5)
    couleur(cr, cg, cb)
    gfx.rect(r.x, r.y, r.w, r.h, 1)
    -- bande de dégradé en bas du bouton
    for px = 0, r.w - 1 do
      couleur(melange(f, px / math.max(1, r.w - 1)))
      gfx.rect(r.x + px, r.y + r.h - 5, 1, 5, 1)
    end
    -- texte clair ou foncé selon la luminosité
    local lum = 0.2126 * cr + 0.7152 * cg + 0.0722 * cb
    if lum > 120 then gfx.set(0.08, 0.08, 0.1) else gfx.set(1, 1, 1) end
    gfx.setfont(1)
    local tw, th = gfx.measurestr(f.nom)
    gfx.x, gfx.y = r.x + (r.w - tw) / 2, r.y + (r.h - 5 - th) / 2
    gfx.drawstr(f.nom)
    if survol == i then
      gfx.set(1, 1, 1, 0.9)
      gfx.rect(r.x, r.y, r.w, r.h, 0)
      gfx.rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2, 0)
    end
  end
  gfx.setfont(2)
  gfx.set(0.75, 0.75, 0.78)
  local txt = statut
  if survol and statut == AIDE then
    txt = FAMILLES[survol].nom .. " : " .. FAMILLES[survol].debut .. " → " .. FAMILLES[survol].fin
  end
  gfx.x, gfx.y = PAD, gfx.h - BARRE + 4
  gfx.drawstr(txt)
end

----------------------------------------------------------------------
-- FENÊTRE
----------------------------------------------------------------------
local W = PAD + COLS * (120 + PAD)
local H = PAD + lignes * (BH + PAD) + BARRE
local dock = tonumber(reaper.GetExtState(SECTION, "dock")) or 0
local wx = tonumber(reaper.GetExtState(SECTION, "x")) or 200
local wy = tonumber(reaper.GetExtState(SECTION, "y")) or 200
gfx.init(TITRE, W, H, dock, wx, wy)
gfx.setfont(1, "Arial", 16)
gfx.setfont(2, "Arial", 13)

-- état "allumé" du bouton de barre d'outils, si le script y est placé
local _, _, sec, cmd = reaper.get_action_context()
reaper.SetToggleCommandState(sec, cmd, 1)
reaper.RefreshToolbar2(sec, cmd)

reaper.atexit(function()
  local d, x, y = gfx.dock(-1, 0, 0, 0, 0)
  reaper.SetExtState(SECTION, "dock", tostring(d), true)
  reaper.SetExtState(SECTION, "x", tostring(x), true)
  reaper.SetExtState(SECTION, "y", tostring(y), true)
  reaper.SetToggleCommandState(sec, cmd, 0)
  reaper.RefreshToolbar2(sec, cmd)
  gfx.quit()
end)

local cap_prec, appui = 0, nil

local function boucle()
  local ch = gfx.getchar()
  if ch == -1 or ch == 27 then return end

  local b = boutons()
  local survol = sous_souris(b)
  local cap = gfx.mouse_cap

  -- appui
  if cap & 3 ~= 0 and cap_prec & 3 == 0 then
    appui = { bouton = survol, droit = (cap & 2) ~= 0, barre = gfx.mouse_y >= gfx.h - BARRE }
  end
  -- relâchement
  if cap & 3 == 0 and cap_prec & 3 ~= 0 and appui then
    if appui.bouton and appui.bouton == survol then
      if appui.droit then choisir(survol) else appliquer(FAMILLES[survol]) end
    elseif appui.droit and appui.barre then
      local d = gfx.dock(-1)
      if d & 1 == 1 then gfx.dock(0) else gfx.dock(d | 1) end
    end
    appui = nil
    cap = gfx.mouse_cap
  end
  cap_prec = cap

  dessiner(b, survol)
  gfx.update()
  reaper.defer(boucle)
end

boucle()
