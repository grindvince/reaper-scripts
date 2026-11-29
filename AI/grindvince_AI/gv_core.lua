-- @noindex
-- grindvince_AI - cœur partagé des scripts IA (moteur, installation, tâches, export, JSON, ReaImGui).
-- Chargé par grindvince_ACE-Step.lua, grindvince_Audio vers MIDI.lua et grindvince_Assistant mastering.lua.
-- Licence GPL-3.0.

local M = {}
local R = reaper

M.ACE_COMMIT = "ca1e85fe9430179831e6bc6be790c332190a3866"   -- version figée d'ACE-Step 1.5 (29/08/2026)
M.ACE_PORT   = 8001

---------------------------------------------------------------------------
-- Utilitaires
---------------------------------------------------------------------------
local SEP    = package.config:sub(1, 1)
local IS_WIN = (SEP == "\\")
M.SEP, M.IS_WIN = SEP, IS_WIN

local function join(...) return table.concat({ ... }, SEP) end
M.join = join

function M.exists(p)
  local f = io.open(p, "rb")
  if f then f:close() return true end
  return false
end

function M.read_file(p)
  local f = io.open(p, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

function M.write_file(p, s)
  local f = assert(io.open(p, "wb"))
  f:write(s)
  f:close()
end

local function q(s) return '"' .. s .. '"' end
M.q = q

function M.sanitize(s)
  s = (s or ""):gsub('[\\/:%*%?"<>|]', "_"):gsub("%s+", " ")
  s = s:match("^%s*(.-)%s*$")
  if s == "" then s = "audio" end
  return s
end

function M.unique_path(noext, ext)
  local p, i = noext .. ext, 2
  while M.exists(p) do
    p = noext .. " (" .. i .. ")" .. ext
    i = i + 1
  end
  return p
end

function M.msg(text, title, kind)
  return R.ShowMessageBox(text, title or "grindvince_AI", kind or 0)
end

function M.fmt(v, d)
  return (("%." .. (d or 1) .. "f"):format(v):gsub("%.", ","))
end

---------------------------------------------------------------------------
-- JSON (encodage des tâches, lecture des résultats)
---------------------------------------------------------------------------
local function is_array(t)
  if next(t) == nil then return t.__array == true end
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
    n = n + 1
  end
  return n == #t
end

local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function enc(v, out)
  local t = type(v)
  if t == "nil" then out[#out + 1] = "null"
  elseif t == "boolean" then out[#out + 1] = v and "true" or "false"
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then out[#out + 1] = "null"
    elseif math.type and math.type(v) == "integer" then out[#out + 1] = tostring(v)
    else out[#out + 1] = string.format("%.17g", v) end
  elseif t == "string" then
    out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c) return ESC[c] or string.format("\\u%04x", c:byte()) end) .. '"'
  elseif t == "table" then
    if is_array(v) then
      out[#out + 1] = "["
      for i, x in ipairs(v) do
        if i > 1 then out[#out + 1] = "," end
        enc(x, out)
      end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      local first = true
      for k, x in pairs(v) do
        if k ~= "__array" then
          if not first then out[#out + 1] = "," end
          first = false
          enc(tostring(k), out)
          out[#out + 1] = ":"
          enc(x, out)
        end
      end
      out[#out + 1] = "}"
    end
  else
    error("JSON : type non géré " .. t)
  end
end

function M.json_encode(v)
  local out = {}
  enc(v, out)
  return table.concat(out)
end

local function utf8char(c)
  if c < 0x80 then return string.char(c)
  elseif c < 0x800 then return string.char(0xC0 | (c >> 6), 0x80 | (c & 0x3F))
  elseif c < 0x10000 then return string.char(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F))
  else return string.char(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 0x3F), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F)) end
end

function M.json_decode(s)
  local pos = 1
  local function ws() pos = s:find("[^ \t\r\n]", pos) or (#s + 1) end
  local val
  local function str()
    local out = {}
    pos = pos + 1
    while true do
      local a = s:find('["\\]', pos)
      if not a then error("JSON : chaîne non terminée") end
      out[#out + 1] = s:sub(pos, a - 1)
      if s:sub(a, a) == '"' then pos = a + 1 break end
      local c = s:sub(a + 1, a + 1)
      local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
      if c == "u" then
        local cp = tonumber(s:sub(a + 2, a + 5), 16)
        pos = a + 6
        if cp >= 0xD800 and cp <= 0xDBFF and s:sub(pos, pos + 1) == "\\u" then
          local lo = tonumber(s:sub(pos + 2, pos + 5), 16)
          cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
          pos = pos + 6
        end
        out[#out + 1] = utf8char(cp)
      else
        out[#out + 1] = map[c] or c
        pos = a + 2
      end
    end
    return table.concat(out)
  end
  val = function()
    ws()
    local c = s:sub(pos, pos)
    if c == "{" then
      local t = {}
      pos = pos + 1
      ws()
      if s:sub(pos, pos) == "}" then pos = pos + 1 return t end
      while true do
        ws()
        local k = str()
        ws()
        pos = pos + 1 -- :
        t[k] = val()
        ws()
        local d = s:sub(pos, pos)
        pos = pos + 1
        if d == "}" then return t end
      end
    elseif c == "[" then
      local t = {}
      pos = pos + 1
      ws()
      if s:sub(pos, pos) == "]" then pos = pos + 1 return t end
      while true do
        t[#t + 1] = val()
        ws()
        local d = s:sub(pos, pos)
        pos = pos + 1
        if d == "]" then return t end
      end
    elseif c == '"' then return str()
    elseif s:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
    elseif s:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
    elseif s:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
    elseif s:sub(pos, pos + 7) == "Infinity" then pos = pos + 8 return math.huge
    elseif s:sub(pos, pos + 8) == "-Infinity" then pos = pos + 9 return -math.huge
    elseif s:sub(pos, pos + 2) == "NaN" then pos = pos + 3 return 0 / 0
    else
      local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not num or num == "" then error("JSON : caractère inattendu à la position " .. pos) end
      pos = pos + #num
      return tonumber(num)
    end
  end
  return val()
end

---------------------------------------------------------------------------
-- Chemins
---------------------------------------------------------------------------
local D        = join(R.GetResourcePath(), "Data", "grindvince_AI")
M.D            = D
M.CORE_DIR     = ((debug.getinfo(1, "S").source or ""):gsub("^@", "")):match("^(.*)[/\\]") or "."
M.ENGINE       = join(M.CORE_DIR, "gv_engine.py")
M.MODELS       = join(D, "models")
M.BIN          = join(D, "bin")
M.TMP          = join(D, "tmp")
M.WORK         = join(D, "work")
M.OK_MARK      = join(D, "install.ok")
M.ERR_MARK     = join(D, "install.err")
M.ACE_DIR      = join(D, "ACE-Step-1.5")
M.ACE_OK       = join(D, "ace.ok")
M.ACE_ERR      = join(D, "ace.err")
M.PY           = IS_WIN and join(D, "venv", "Scripts", "python.exe") or join(D, "venv", "bin", "python")
M.PYW          = IS_WIN and join(D, "venv", "Scripts", "pythonw.exe") or M.PY

function M.installed() return M.exists(M.OK_MARK) and M.exists(M.PY) end
function M.ace_installed() return M.exists(M.ACE_OK) end

---------------------------------------------------------------------------
-- Installateurs (Windows : .bat ; macOS : .command). Même principe que DeBleed : uv récupère un Python privé,
-- tout reste dans Data/grindvince_AI, les versions qui marchent sont notées (versions_ok.txt) et réutilisées.
---------------------------------------------------------------------------
local BAT_ENGINE = [==[
@echo off
chcp 65001 >nul
setlocal
title grindvince_AI - installation du moteur
set "D=%~dp0"
set "D0=%D:~0,-1%"
set "UV_PYTHON_INSTALL_DIR=%D%python"
set "UV_CACHE_DIR=%D%cache"
set "UV_LINK_MODE=copy"
set "UV_PYTHON_PREFERENCE=only-managed"
set "BACKEND=@BACKEND@"
@CUDAENV@
del "%D%install.ok" "%D%install.err" 2>nul
echo.
echo  === grindvince_AI : installation du moteur (Audio vers MIDI, Assistant mastering, ACE-Step) ===
echo  Tout est installe dans : %D0%
echo  Version : @LABELTXT@
echo.
if not exist "%D%uv\uv.exe" (
  echo [1/5] Telechargement de uv...
  curl.exe -L --fail -o "%D%uv.zip" "https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-pc-windows-msvc.zip" || goto :err
  if not exist "%D%uv" mkdir "%D%uv"
  tar.exe -xf "%D%uv.zip" -C "%D%uv" || goto :err
  del "%D%uv.zip"
)
set "UV="
for /r "%D%uv" %%F in (uv.exe) do if exist "%%F" set "UV=%%F"
if not defined UV goto :err
echo [2/5] Python 3.12 prive et environnement...
if not exist "%D%venv\Scripts\python.exe" (
  "%UV%" venv --python 3.12 "%D%venv" || goto :err
)
echo [3/5] Separation (audio-separator, PyTorch), Matchering : plusieurs minutes, plusieurs Go si GPU...
set "CONS="
del "%D%constraints.txt" 2>nul
if exist "%D%versions_ok.txt" findstr /v /i /b /c:"torch" /c:"nvidia-" "%D%versions_ok.txt" > "%D%constraints.txt"
if exist "%D%constraints.txt" set CONS=-c "%D%constraints.txt"
if defined CONS echo     versions validees reutilisees : versions_ok.txt
"%UV%" pip install --python "%D%venv\Scripts\python.exe" --torch-backend=%BACKEND% @REINSTALL@ %CONS% "audio-separator[cpu]==0.48.0" "matchering==2.0.6" audioread imageio-ffmpeg || goto :err
echo [4/5] FFmpeg...
if not exist "%D%bin" mkdir "%D%bin"
"%D%venv\Scripts\python.exe" -c "import imageio_ffmpeg,shutil,sys;shutil.copy(imageio_ffmpeg.get_ffmpeg_exe(),sys.argv[1])" "%D%bin\ffmpeg.exe" || goto :err
echo [5/5] Modeles de separation : Demucs htdemucs_ft et DrumSep, environ 800 Mo...
"%D%venv\Scripts\python.exe" "@ENGINE@" --prefetch "%D0%" || goto :err
"%UV%" pip freeze --python "%D%venv\Scripts\python.exe" > "%D%versions_ok.txt" 2>nul
"%UV%" cache clean >nul 2>&1
echo @LABEL@> "%D%backend.txt"
echo ok> "%D%install.ok"
echo.
echo  Installation terminee. Tu peux fermer cette fenetre et relancer l'action dans REAPER.
echo.
pause
exit /b 0
:err
echo erreur> "%D%install.err"
echo.
echo  ERREUR pendant l'installation. Le message ci-dessus indique ce qui a echoue.
echo.
pause
exit /b 1
]==]

local SH_ENGINE = [==[
#!/bin/bash
D="$(cd "$(dirname "$0")" && pwd)"
export UV_PYTHON_INSTALL_DIR="$D/python" UV_CACHE_DIR="$D/cache" UV_LINK_MODE=copy UV_PYTHON_PREFERENCE=only-managed
rm -f "$D/install.ok" "$D/install.err"
fail() { echo "erreur" > "$D/install.err"; echo; echo "ERREUR pendant l'installation (voir ci-dessus)."; read -n 1 -s -r -p "Appuie sur une touche pour fermer"; exit 1; }
echo "=== grindvince_AI : installation du moteur ==="
echo "Tout est installé dans : $D"
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) T=aarch64-apple-darwin ;;
  Darwin-*)     T=x86_64-apple-darwin ;;
  Linux-aarch64) T=aarch64-unknown-linux-gnu ;;
  *)            T=x86_64-unknown-linux-gnu ;;
esac
UV=$(find "$D/uv" -name uv -type f 2>/dev/null | head -1)
if [ -z "$UV" ]; then
  echo "[1/5] Téléchargement de uv..."
  mkdir -p "$D/uv"
  curl -L --fail "https://github.com/astral-sh/uv/releases/latest/download/uv-$T.tar.gz" | tar xz -C "$D/uv" || fail
  UV=$(find "$D/uv" -name uv -type f | head -1)
fi
[ -n "$UV" ] || fail
chmod +x "$UV"
echo "[2/5] Python 3.12 privé et environnement..."
[ -x "$D/venv/bin/python" ] || "$UV" venv --python 3.12 "$D/venv" || fail
echo "[3/5] audio-separator, PyTorch, Matchering (plusieurs minutes)..."
rm -f "$D/constraints.txt"
CONS=()
if [ -f "$D/versions_ok.txt" ]; then
  grep -v -i -E '^(torch|nvidia-)' "$D/versions_ok.txt" > "$D/constraints.txt"
  CONS=(-c "$D/constraints.txt")
fi
"$UV" pip install --python "$D/venv/bin/python" @REINSTALL@ "${CONS[@]}" "audio-separator[cpu]==0.48.0" "matchering==2.0.6" audioread imageio-ffmpeg || fail
echo "[4/5] FFmpeg..."
mkdir -p "$D/bin"
"$D/venv/bin/python" -c "import imageio_ffmpeg,shutil,sys;shutil.copy(imageio_ffmpeg.get_ffmpeg_exe(),sys.argv[1])" "$D/bin/ffmpeg" || fail
chmod +x "$D/bin/ffmpeg"
echo "[5/5] Modèles de séparation (environ 800 Mo)..."
"$D/venv/bin/python" "@ENGINE@" --prefetch "$D" || fail
"$UV" pip freeze --python "$D/venv/bin/python" > "$D/versions_ok.txt" 2>/dev/null
"$UV" cache clean >/dev/null 2>&1
echo @LABEL@ > "$D/backend.txt"
echo ok > "$D/install.ok"
echo
echo "Installation terminée. Tu peux fermer cette fenêtre et relancer l'action dans REAPER."
]==]

local BAT_ACE = [==[
@echo off
chcp 65001 >nul
setlocal
title grindvince_AI - installation d'ACE-Step 1.5
set "D=%~dp0"
set "D0=%D:~0,-1%"
set "A=%D%ACE-Step-1.5"
set "UV_PYTHON_INSTALL_DIR=%D%python"
set "UV_CACHE_DIR=%D%cache"
set "UV_LINK_MODE=copy"
set "UV_PYTHON_PREFERENCE=only-managed"
set "HF_HOME=%D%hf"
set "ACESTEP_CHECKPOINTS_DIR=%A%\checkpoints"
del "%D%ace.ok" "%D%ace.err" 2>nul
echo.
echo  === grindvince_AI : installation d'ACE-Step 1.5 (generation de musique) ===
echo  Dossier : %A%
echo  Il faut une carte NVIDIA et environ 15 Go d'espace disque.
echo.
if not exist "%D%uv\uv.exe" (
  echo [1/4] Telechargement de uv...
  curl.exe -L --fail -o "%D%uv.zip" "https://github.com/astral-sh/uv/releases/latest/download/uv-x86_64-pc-windows-msvc.zip" || goto :err
  if not exist "%D%uv" mkdir "%D%uv"
  tar.exe -xf "%D%uv.zip" -C "%D%uv" || goto :err
  del "%D%uv.zip"
)
set "UV="
for /r "%D%uv" %%F in (uv.exe) do if exist "%%F" set "UV=%%F"
if not defined UV goto :err
if not exist "%A%\pyproject.toml" (
  echo [2/4] Telechargement d'ACE-Step 1.5, version figee @COMMIT@...
  curl.exe -L --fail -o "%D%ace.zip" "https://github.com/ace-step/ACE-Step-1.5/archive/@COMMIT@.zip" || goto :err
  tar.exe -xf "%D%ace.zip" -C "%D0%" || goto :err
  move "%D%ACE-Step-1.5-@COMMIT@" "%A%" >nul || goto :err
  del "%D%ace.zip"
)
echo [3/4] Environnement Python et PyTorch CUDA : plusieurs minutes, environ 5 Go...
cd /d "%A%"
"%UV%" sync || goto :err
echo [4/4] Modeles : turbo, modele de langage, decodeur audio, environ 10 Go...
"%A%\.venv\Scripts\python.exe" -m acestep.model_downloader || goto :err
"%UV%" cache clean >nul 2>&1
echo ok> "%D%ace.ok"
echo.
echo  ACE-Step est installe. Le modele « base » (ajouter, completer, extraire une piste) sera
echo  telecharge automatiquement la premiere fois qu'il sera demande (environ 5 Go).
echo  Tu peux fermer cette fenetre et relancer l'action dans REAPER.
echo.
pause
exit /b 0
:err
echo erreur> "%D%ace.err"
echo.
echo  ERREUR pendant l'installation d'ACE-Step. Le message ci-dessus indique ce qui a echoue.
echo.
pause
exit /b 1
]==]

local SH_ACE = [==[
#!/bin/bash
D="$(cd "$(dirname "$0")" && pwd)"
A="$D/ACE-Step-1.5"
export UV_PYTHON_INSTALL_DIR="$D/python" UV_CACHE_DIR="$D/cache" UV_LINK_MODE=copy UV_PYTHON_PREFERENCE=only-managed
export HF_HOME="$D/hf" ACESTEP_CHECKPOINTS_DIR="$A/checkpoints"
rm -f "$D/ace.ok" "$D/ace.err"
fail() { echo "erreur" > "$D/ace.err"; echo; echo "ERREUR pendant l'installation d'ACE-Step (voir ci-dessus)."; read -n 1 -s -r -p "Appuie sur une touche pour fermer"; exit 1; }
echo "=== grindvince_AI : installation d'ACE-Step 1.5 ==="
UV=$(find "$D/uv" -name uv -type f 2>/dev/null | head -1)
[ -n "$UV" ] || { echo "Installe d'abord le moteur grindvince_AI."; fail; }
if [ ! -f "$A/pyproject.toml" ]; then
  echo "[1/3] Téléchargement d'ACE-Step 1.5 (version figée @COMMIT@)..."
  curl -L --fail "https://github.com/ace-step/ACE-Step-1.5/archive/@COMMIT@.tar.gz" | tar xz -C "$D" || fail
  mv "$D/ACE-Step-1.5-@COMMIT@" "$A" || fail
fi
echo "[2/3] Environnement Python..."
cd "$A" && "$UV" sync || fail
echo "[3/3] Modèles (environ 10 Go)..."
"$A/.venv/bin/python" -m acestep.model_downloader || fail
"$UV" cache clean >/dev/null 2>&1
echo ok > "$D/ace.ok"
echo "ACE-Step est installé. Tu peux fermer cette fenêtre et relancer l'action dans REAPER."
]==]

function M.current_backend()
  local s = M.read_file(join(D, "backend.txt")) or ""
  return s:find("gpu") and "gpu" or "cpu"
end

function M.detect_nvidia()
  if not IS_WIN then return nil end
  local out = R.ExecProcess("nvidia-smi -L", 5000)
  local name = out and out:match("GPU %d+: ([^\r\n%(]+)")
  if name then return (name:gsub("%s+$", "")) end
  out = R.ExecProcess('powershell -NoProfile -Command "Get-CimInstance Win32_VideoController | ' ..
                      'Select-Object -ExpandProperty Name"', 20000)
  for line in (out or ""):gmatch("[^\r\n]+") do
    if line:find("NVIDIA") then return (line:gsub("^%s+", ""):gsub("%s+$", "")) end
  end
  return nil
end

function M.choose_backend(gpu_name, title)
  if not IS_WIN then return "cpu" end
  if gpu_name then
    local r = M.msg("Carte graphique NVIDIA détectée : " .. gpu_name .. "\n\n" ..
      "Oui : version GPU (recommandé : beaucoup plus rapide, environ 4 à 5 Go)\n" ..
      "Non : version processeur / CPU (environ 1,5 Go)\n" ..
      "Annuler : ne rien installer", title, 3)
    if r == 6 then return "gpu" elseif r == 7 then return "cpu" end
    return nil
  end
  local r = M.msg("Aucune carte graphique NVIDIA détectée sur ce PC.\n\n" ..
    "Oui : version processeur / CPU (recommandé, environ 1,5 Go)\n" ..
    "Non : version GPU NVIDIA quand même (environ 4 à 5 Go ; en attendant une carte, elle utilisera le processeur)\n" ..
    "Annuler : ne rien installer", title, 3)
  if r == 6 then return "cpu" elseif r == 7 then return "gpu_forced" end
  return nil
end

local function launch_window(path, code_win, code_sh)
  R.RecursiveCreateDirectory(D, 0)
  if IS_WIN then
    M.write_file(path .. ".bat", (code_win:gsub("\r?\n", "\r\n")))
    R.ExecProcess('cmd.exe /C start "" ' .. q(path .. ".bat"), -1)
  else
    M.write_file(path .. ".command", code_sh)
    os.execute("chmod +x " .. q(path .. ".command"))
    R.ExecProcess("/usr/bin/open " .. q(path .. ".command"), -1)
  end
end

function M.start_install(mode, switching)
  local label    = (mode == "cpu") and "cpu" or "gpu"
  local labeltxt = (label == "gpu") and "GPU NVIDIA (CUDA)" or "processeur (CPU)"
  local backend  = (label == "gpu") and "auto" or "cpu"
  local cudaenv  = (mode == "gpu_forced") and 'set "UV_CUDA_DRIVER_VERSION=580.95.05"' or ""
  local reinst   = switching and "--reinstall-package torch" or ""
  os.remove(M.OK_MARK)
  os.remove(M.ERR_MARK)
  local function sub(code)
    return (code:gsub("@BACKEND@", backend):gsub("@CUDAENV@", cudaenv):gsub("@REINSTALL@", reinst)
                :gsub("@LABELTXT@", labeltxt):gsub("@LABEL@", label)
                :gsub("@ENGINE@", function() return M.ENGINE end))
  end
  launch_window(join(D, "installer_moteur"), sub(BAT_ENGINE), sub(SH_ENGINE))
end

function M.start_ace_install()
  os.remove(M.ACE_OK)
  os.remove(M.ACE_ERR)
  local function sub(code) return (code:gsub("@COMMIT@", M.ACE_COMMIT)) end
  launch_window(join(D, "installer_ace"), sub(BAT_ACE), sub(SH_ACE))
end

-- Petite fenêtre d'attente pendant une installation (elle continue si on ferme la fenêtre)
function M.wait_install(ok_mark, err_mark, title, done_text)
  gfx.init(title, 560, 96)
  local t0, last = R.time_precise(), 0
  local function loop()
    local ch = gfx.getchar()
    if ch == -1 or ch == 27 then gfx.quit() return end
    local now = R.time_precise()
    if now - last > 1 then
      last = now
      if M.exists(ok_mark) then
        gfx.quit()
        M.msg(done_text or "Installation terminée.\n\nRelance l'action.", title)
        return
      elseif M.exists(err_mark) then
        gfx.quit()
        M.msg("L'installation a échoué.\n\nLe message d'erreur est affiché dans la fenêtre d'installation.\n" ..
              "Tu peux relancer l'action pour réessayer.", title)
        return
      end
    end
    gfx.set(0.13, 0.13, 0.13); gfx.rect(0, 0, gfx.w, gfx.h, 1)
    gfx.setfont(1, "Arial", 15)
    gfx.set(1, 1, 1); gfx.x, gfx.y = 12, 12
    gfx.drawstr(("Installation en cours... %d min %02d s"):format((now - t0) // 60, math.floor(now - t0) % 60))
    gfx.set(0.75, 0.75, 0.75); gfx.x, gfx.y = 12, 38
    gfx.drawstr("La progression s'affiche dans la fenêtre d'installation.")
    gfx.x, gfx.y = 12, 62
    gfx.drawstr("Tu peux fermer cette fenêtre : l'installation continue.")
    gfx.update()
    R.defer(loop)
  end
  R.defer(loop)
end

-- Propose d'installer le moteur ; renvoie true si le moteur est déjà là
function M.ensure_engine(title)
  if not M.exists(M.ENGINE) then
    M.msg("Fichier du moteur introuvable :\n" .. M.ENGINE .. "\n\nRéinstalle le paquet avec ReaPack.", title)
    return false
  end
  if M.installed() then return true end
  local r = M.msg("Le moteur grindvince_AI n'est pas encore installé.\n\n" ..
    "Il sera installé dans :\n" .. D .. "\n\n" ..
    "uv récupère un Python privé, puis PyTorch, audio-separator (Demucs, DrumSep), Matchering, FFmpeg et les " ..
    "modèles de séparation. Rien n'est installé dans Windows ; pour tout désinstaller, il suffit de supprimer " ..
    "ce dossier. Il faut une connexion Internet, une seule fois.\n\nInstaller maintenant ?", title, 4)
  if r ~= 6 then return false end
  local mode = M.choose_backend(M.detect_nvidia(), title)
  if not mode then return false end
  M.start_install(mode, false)
  M.wait_install(M.OK_MARK, M.ERR_MARK, title .. " - installation du moteur")
  return false
end

function M.ensure_ace(title)
  if not M.ensure_engine(title) then return false end
  if M.ace_installed() then return true end
  if not IS_WIN and not R.GetOS():find("OSX") and not R.GetOS():find("mac") then
    M.msg("ACE-Step n'est prévu ici que pour Windows et macOS.", title)
    return false
  end
  local r = M.msg("ACE-Step 1.5 (génération de musique) n'est pas encore installé.\n\n" ..
    "Il sera installé dans :\n" .. M.ACE_DIR .. "\n\n" ..
    "Il faut une carte NVIDIA (ta RTX convient) et environ 15 Go d'espace disque : PyTorch CUDA (environ 5 Go) " ..
    "et les modèles (environ 10 Go). Le modèle « base », utilisé pour ajouter, compléter ou extraire une piste, " ..
    "sera téléchargé la première fois (environ 5 Go de plus).\n\n" ..
    "Licence : code et poids d'ACE-Step 1.5 sous licence MIT, usage commercial des morceaux générés autorisé " ..
    "par ses auteurs.\n\nInstaller maintenant ?", title, 4)
  if r ~= 6 then return false end
  M.start_ace_install()
  M.wait_install(M.ACE_OK, M.ACE_ERR, title .. " - installation d'ACE-Step",
    "ACE-Step est installé.\n\nRelance l'action. Le premier lancement charge les modèles (une à deux minutes).")
  return false
end

---------------------------------------------------------------------------
-- Tâches du moteur
---------------------------------------------------------------------------
local Job = {}
Job.__index = Job

-- fields : table de la tâche (kind obligatoire). Renvoie un objet Job déjà lancé.
function M.start_job(name, fields)
  R.RecursiveCreateDirectory(M.WORK, 0)
  R.RecursiveCreateDirectory(M.TMP, 0)
  local j = setmetatable({ name = name, t0 = R.time_precise() }, Job)
  j.status = join(M.WORK, name .. "_status.txt")
  j.result = join(M.WORK, name .. "_result.json")
  j.log    = join(D, name .. "_dernier_traitement.log")
  j.file   = join(M.WORK, name .. "_job.json")
  os.remove(j.status)
  os.remove(j.result)
  fields.status, fields.result, fields.log = j.status, j.result, j.log
  fields.models_dir = fields.models_dir or M.MODELS
  fields.tmp_dir    = fields.tmp_dir or join(M.TMP, name)
  fields.bin_dir    = M.BIN
  fields.data_dir   = D
  fields.ace_dir    = M.ACE_DIR
  fields.port       = fields.port or M.ACE_PORT
  M.write_file(j.file, M.json_encode(fields))
  local py = (IS_WIN and M.exists(M.PYW)) and M.PYW or M.PY
  local cmd = q(py) .. " " .. q(M.ENGINE) .. " " .. q(j.file)
  R.ExecProcess(cmd, (IS_WIN and py ~= M.PYW) and -2 or -1)
  return j
end

function Job:read_status()
  local s = M.read_file(self.status)
  if not s then return nil end
  local st = {}
  for line in s:gmatch("[^\r\n]+") do
    local k, v = line:match("^([%w_]+)=(.*)$")
    if k then st[k] = v end
  end
  return st
end

-- Renvoie state ("starting" | "running" | "done" | "error"), stage, fraction (0..1 ou nil), message d'erreur
function Job:poll(start_timeout, beat_timeout)
  local st = self:read_status()
  local now = R.time_precise()
  if not st then
    if now - self.t0 > (start_timeout or 120) then
      return "error", "", nil, "le moteur ne démarre pas (voir " .. self.log .. ")"
    end
    return "starting", "Démarrage du moteur", nil
  end
  self.pid = st.pid
  local prog = tonumber(st.progress or "")
  local frac = prog and math.max(0, math.min(1, prog / 100)) or nil
  if st.state == "done" then return "done", st.stage or "", 1 end
  if st.state == "error" then return "error", st.stage or "", frac, st.error or "erreur inconnue" end
  local beat = tonumber(st.beat or "")
  if beat and os.time() - beat > (beat_timeout or 60) then
    return "error", st.stage or "", frac, "le moteur ne donne plus signe de vie"
  end
  return "running", st.stage or "", frac
end

function Job:result_table()
  local s = M.read_file(self.result)
  if not s then return nil, "résultat introuvable" end
  local ok, v = pcall(M.json_decode, s)
  if not ok then return nil, "résultat illisible : " .. tostring(v) end
  return v
end

function Job:cancel()
  local pid = self.pid and tostring(self.pid):match("^%s*(%d+)%s*$")
  if not pid then return end
  if IS_WIN then R.ExecProcess("taskkill /PID " .. pid .. " /T /F", 5000)
  else os.execute("kill -TERM " .. pid) end
end

function Job:elapsed()
  local t = R.time_precise() - self.t0
  return ("%d min %02d s"):format(t // 60, math.floor(t) % 60)
end

function M.stop_ace_server()
  local p = join(D, "ace_server.pid")
  local pid = (M.read_file(p) or ""):match("(%d+)")
  if not pid then return false end
  if IS_WIN then R.ExecProcess("taskkill /PID " .. pid .. " /T /F", 8000)
  else os.execute("kill -TERM " .. pid) end
  os.remove(p)
  return true
end

---------------------------------------------------------------------------
-- Export d'un item en WAV 32 bits flottant (repris de DeBleed), par blocs pour ne pas bloquer REAPER
---------------------------------------------------------------------------
local BLOCK, BLOCKS_PER_FRAME = 8192, 24

function M.take_channels(take)
  local cm = R.GetMediaItemTakeInfo_Value(take, "I_CHANMODE")
  if cm >= 2 and cm <= 66 then return 1 end
  if cm >= 67 then return 2 end
  local n = R.GetMediaSourceNumChannels(R.GetMediaItemTake_Source(take))
  return (n <= 1) and 1 or 2
end

function M.source_rate(take)
  local src = R.GetMediaItemTake_Source(take)
  local sr = src and R.GetMediaSourceSampleRate(src) or 0
  if (not sr or sr <= 0) and src then
    local parent = R.GetMediaSourceParent(src)
    if parent then sr = R.GetMediaSourceSampleRate(parent) end
  end
  sr = math.floor((sr or 0) + 0.5)
  if sr < 8000 then sr = 44100 end
  return sr
end

local function wav_header(nch, sr, data_bytes)
  return string.pack("<c4I4c4c4I4I2I2I4I4I2I2c4I4",
    "RIFF", 36 + data_bytes, "WAVE", "fmt ", 16, 3, nch, sr, sr * nch * 4, nch * 4, 32, "data", data_bytes)
end

local FMT = {}
local function packf(t)
  local n = #t
  FMT[n] = FMT[n] or ("<" .. string.rep("f", n))
  return string.pack(FMT[n], table.unpack(t))
end

local Exporter = {}
Exporter.__index = Exporter

-- Exporte la prise active de l'item (tout l'item, ou de t0 à t1 en secondes depuis le début de l'item)
function M.exporter(item, path, t0, t1)
  local take = R.GetActiveTake(item)
  if not take or R.TakeIsMIDI(take) then error("l'item n'a pas de prise audio") end
  local e = setmetatable({ take = take, path = path }, Exporter)
  e.sr = M.source_rate(take)
  e.nch = M.take_channels(take)
  e.acc = R.CreateTakeAudioAccessor(take)
  local a0 = R.GetAudioAccessorStartTime(e.acc)
  local a1 = R.GetAudioAccessorEndTime(e.acc)
  e.t0 = a0 + (t0 or 0)
  local stop = t1 and math.min(a1, a0 + t1) or a1
  if stop - e.t0 < 0.1 then
    R.DestroyAudioAccessor(e.acc)
    error("item trop court (moins de 0,1 s)")
  end
  e.f = assert(io.open(path, "wb"))
  e.f:write(wav_header(e.nch, e.sr, 0))
  e.pos, e.bytes = 0, 0
  e.total = math.floor((stop - e.t0) * e.sr + 0.5)
  e.buf = R.new_array(BLOCK * e.nch)
  return e
end

-- Avance d'un pas ; renvoie true quand c'est fini (le fichier est alors fermé)
function Exporter:step()
  for _ = 1, BLOCKS_PER_FRAME do
    local n = math.min(BLOCK, self.total - self.pos)
    if n <= 0 then break end
    self.buf.clear()
    R.GetAudioAccessorSamples(self.acc, self.sr, self.nch, self.t0 + self.pos / self.sr, n, self.buf)
    local t = self.buf.table(1, n * self.nch)
    self.f:write(packf(t))
    self.bytes = self.bytes + #t * 4
    self.pos = self.pos + n
  end
  if self.pos >= self.total then
    R.DestroyAudioAccessor(self.acc)
    self.f:seek("set", 0)
    self.f:write(wav_header(self.nch, self.sr, self.bytes))
    self.f:close()
    self.closed = true
    return true
  end
  return false
end

function Exporter:fraction() return self.total > 0 and self.pos / self.total or 1 end

function Exporter:abort()
  if self.closed then return end
  pcall(R.DestroyAudioAccessor, self.acc)
  pcall(function() self.f:close() end)
  os.remove(self.path)
  self.closed = true
end

---------------------------------------------------------------------------
-- Projet, pistes, prises
---------------------------------------------------------------------------
function M.project_dir(sub)
  local p = R.GetProjectPath()
  if not p or p == "" then p = join(R.GetResourcePath(), "Data", "grindvince_AI", "sans projet") end
  if sub then p = join(p, sub) end
  R.RecursiveCreateDirectory(p, 0)
  return p
end

function M.selected_audio_items()
  local list = {}
  for i = 0, R.CountSelectedMediaItems(0) - 1 do
    local item = R.GetSelectedMediaItem(0, i)
    local take = R.GetActiveTake(item)
    if take and not R.TakeIsMIDI(take) then list[#list + 1] = item end
  end
  return list
end

function M.item_name(item)
  local take = R.GetActiveTake(item)
  local _, n = R.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
  n = (n or ""):gsub("%.[%w]+$", "")
  if n == "" then
    local _, tn = R.GetTrackName(R.GetMediaItem_Track(item))
    n = tn or "item"
  end
  return n
end

function M.time_selection()
  local a, b = R.GetSet_LoopTimeRange(false, false, 0, 0, false)
  if b - a > 0.01 then return a, b end
  return nil
end

-- Tempo et signature à l'instant t : bpm, numérateur, dénominateur
function M.tempo_at(t)
  local num, den, bpm = R.TimeMap_GetTimeSigAtTime(0, t)
  return bpm or 120, math.floor((num or 4) + 0.5), math.floor((den or 4) + 0.5)
end

-- Nouvelle piste juste sous `after` (ou à la fin)
function M.new_track_below(after, name)
  local idx = after and math.floor(R.GetMediaTrackInfo_Value(after, "IP_TRACKNUMBER") + 0.5) or R.CountTracks(0)
  R.InsertTrackAtIndex(idx, true)
  local tr = R.GetTrack(0, idx)
  R.GetSetMediaTrackInfo_String(tr, "P_NAME", name, true)
  return tr
end

function M.add_take(item, path, name)
  local take = R.AddTakeToMediaItem(item)
  R.SetMediaItemTake_Source(take, R.PCM_Source_CreateFromFile(path))
  R.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", 0)
  R.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", 1)
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME", name, true)
  R.SetActiveTake(take)
  return take
end

function M.new_item(track, path, pos, len, name)
  local it = R.AddMediaItemToTrack(track)
  R.SetMediaItemInfo_Value(it, "D_POSITION", pos)
  local take = M.add_take(it, path, name)
  if not len then
    local src = R.GetMediaItemTake_Source(take)
    len = R.GetMediaSourceLength(src)
  end
  R.SetMediaItemInfo_Value(it, "D_LENGTH", len)
  return it, take
end

---------------------------------------------------------------------------
-- ReaImGui
---------------------------------------------------------------------------
function M.imgui(title)
  if not R.ImGui_GetBuiltinPath then
    M.msg("Ce script a besoin de l'extension ReaImGui.\n\n" ..
      "Extensions > ReaPack > Browse packages, cherche « ReaImGui », clic droit > Install, puis Apply, et " ..
      "redémarre REAPER.", title)
    return nil
  end
  package.path = R.ImGui_GetBuiltinPath() .. "/?.lua;" .. package.path
  local ok, ImGui = pcall(function() return require("imgui")("0.9") end)
  if not ok then
    M.msg("ReaImGui est trop ancien (il faut la version 0.9 ou plus récente) :\n" .. tostring(ImGui) ..
      "\n\nMets-le à jour avec ReaPack (Extensions > ReaPack > Synchronize packages).", title)
    return nil
  end
  return ImGui
end

-- Liste pour ImGui.Combo : éléments séparés par \0
function M.combo_items(list)
  local t = {}
  for i, v in ipairs(list) do t[i] = (type(v) == "table") and v[2] or v end
  return table.concat(t, "\0") .. "\0"
end

---------------------------------------------------------------------------
-- Réglages mémorisés (ExtState)
---------------------------------------------------------------------------
function M.get(section, key, default)
  local v = R.GetExtState(section, key)
  if v == nil or v == "" then return default end
  if type(default) == "number" then return tonumber(v) or default end
  if type(default) == "boolean" then return v == "1" end
  return v
end

function M.set(section, key, value)
  if type(value) == "boolean" then value = value and "1" or "0" end
  R.SetExtState(section, key, tostring(value), true)
end

---------------------------------------------------------------------------
-- Menu du moteur (actions lancées sans rien de sélectionné)
---------------------------------------------------------------------------
function M.engine_menu(title)
  local inst = M.installed()
  local back = inst and M.current_backend() or nil
  local lines = { "Moteur grindvince_AI : " .. (inst and ("installé, version " .. (back == "gpu" and "GPU" or "CPU")) or "non installé"),
    "ACE-Step 1.5 : " .. (M.ace_installed() and "installé" or "non installé"),
    "Dossier : " .. D, "" }
  local r = M.msg(table.concat(lines, "\n") ..
    "\nOui : (ré)installer ou réparer le moteur" ..
    "\nNon : arrêter le serveur ACE-Step (libère la mémoire de la carte graphique)" ..
    "\nAnnuler : fermer", title, 3)
  if r == 6 then
    local mode = M.choose_backend(M.detect_nvidia(), title)
    if mode then
      M.start_install(mode, inst and ((mode == "cpu") ~= (back == "cpu")))
      M.wait_install(M.OK_MARK, M.ERR_MARK, title .. " - installation du moteur")
    end
  elseif r == 7 then
    if M.stop_ace_server() then M.msg("Serveur ACE-Step arrêté.", title)
    else M.msg("Le serveur ACE-Step ne tournait pas (ou a été lancé autrement).", title) end
  end
end

return M
