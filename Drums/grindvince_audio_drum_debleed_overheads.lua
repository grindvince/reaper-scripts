-- @noindex
-- grindvince_audio_drum_debleed_overheads : sépare chaque item sélectionné (overheads, room...) en pistes enfants
-- Kick, Snare, Toms, Cymbales et Reste. Fait partie du paquet « DeBleed » (voir
-- « grindvince_audio_drum_debleed_mics.lua »).

local sep = package.config:sub(1, 1)
local dir = (({ reaper.get_action_context() })[2] or ""):match("^(.*)[/\\]") or "."
local core = dir .. sep .. "DeBleed" .. sep .. "DeBleed_core.lua"
local ok, M = pcall(dofile, core)
if not ok or type(M) ~= "table" then
  reaper.ShowMessageBox("Impossible de charger le cœur de DeBleed :\n" .. core .. "\n\n" .. tostring(M) ..
    "\n\nRéinstalle le paquet avec ReaPack.", "DeBleed", 0)
  return
end
M.run("overheads")
