-- @noindex
-- DeBleed - cœur partagé (moteur, installation, export, traitement par lot).
-- Ce fichier n'est pas une action : il est chargé par
--   « grindvince_DeBleed micro batterie (mono).lua »  -> M.run("mic")
--   « grindvince_DeBleed overheads.lua »              -> M.run("overheads")

local M = {}
local R = reaper

---------------------------------------------------------------------------
-- Réglages
---------------------------------------------------------------------------
local OUT_SUBDIR       = "Stems DeBleed"  -- sous-dossier créé dans le dossier média du projet
local BLOCK            = 8192             -- échantillons par bloc lors de l'export
local BLOCKS_PER_FRAME = 24
local START_TIMEOUT    = 120              -- s pour que le moteur démarre
local BEAT_TIMEOUT     = 60               -- s sans signe de vie du moteur avant abandon
local MAX_ITEMS        = 15               -- limite de la boîte de dialogue REAPER (16 champs dont la qualité)

---------------------------------------------------------------------------
-- Utilitaires
---------------------------------------------------------------------------
local SEP    = package.config:sub(1, 1)
local IS_WIN = (SEP == "\\")

local function join(...) return table.concat({ ... }, SEP) end

local function exists(p)
  local f = io.open(p, "rb")
  if f then f:close() return true end
  return false
end

local function read_file(p)
  local f = io.open(p, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function write_file(p, s)
  local f = assert(io.open(p, "wb"))
  f:write(s)
  f:close()
end

local function q(s) return '"' .. s .. '"' end

local function jstr(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"')
  return '"' .. s .. '"'
end

local function sanitize(s)
  s = (s or ""):gsub('[\\/:%*%?"<>|]', "_"):gsub("%s+", " ")
  s = s:match("^%s*(.-)%s*$")
  if s == "" then s = "piste" end
  return s
end

-- Chemin libre : ni sur le disque, ni déjà réservé par un autre micro du même lot
local function unique_path(noext, ext, reserved)
  local p, i = noext .. ext, 2
  while exists(p) or (reserved and reserved[p]) do
    p = noext .. " (" .. i .. ")" .. ext
    i = i + 1
  end
  if reserved then reserved[p] = true end
  return p
end

local function msg(text, kind)
  return R.ShowMessageBox(text, "DeBleed mono", kind or 0)
end

---------------------------------------------------------------------------
-- Chemins
---------------------------------------------------------------------------
local D        = join(R.GetResourcePath(), "Data", "DeBleed")
local ENGINE   = join(D, "debleed_engine.py")
local MODELS   = join(D, "models")
local BIN      = join(D, "bin")
local TMP      = join(D, "tmp")
local WORK     = join(D, "work")
local JOBFILE  = join(WORK, "job.json")
local STATUS   = join(WORK, "status.txt")
local LOG      = join(D, "dernier_traitement.log")
local OK_MARK  = join(D, "install.ok")
local ERR_MARK = join(D, "install.err")
local PY       = IS_WIN and join(D, "venv", "Scripts", "python.exe") or join(D, "venv", "bin", "python")
local PYW      = IS_WIN and join(D, "venv", "Scripts", "pythonw.exe") or PY

---------------------------------------------------------------------------
-- Moteur Python (écrit dans Data/DeBleed à chaque lancement)
---------------------------------------------------------------------------
local ENGINE_CODE = [==[
# Moteur DeBleed - généré par le script REAPER "grindvince_DeBleed micro batterie (mono)"
# Séparation DrumSep (MDX23C) via audio-separator, en lot : le modèle n'est chargé qu'une fois.
# Pour chaque micro : rééchantillonnage en phase linéaire vers 44,1 kHz, séparation,
# retour à la fréquence d'origine, contrôle d'alignement, mono si la source est mono.
import sys, os, json, time, re, glob, threading, traceback
from math import gcd

DEFAULT_MODEL = "MDX23C-DrumSep-aufr33-jarredou.ckpt"
MODEL_SR = 44100
MAX_LAG_MS = 1.0     # recherche d'un décalage éventuel sur +/- 1 ms


class Status:
    def __init__(self, path):
        self.path = path
        self.d = {"pid": os.getpid()}
        self.lock = threading.Lock()

    def set(self, **kw):
        with self.lock:
            self.d.update(kw)
            self.d["beat"] = int(time.time())
            tmp = self.path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                for k, v in self.d.items():
                    f.write("%s=%s\n" % (k, str(v).replace("\r", " ").replace("\n", " ")))
            for _ in range(50):
                try:
                    os.replace(tmp, self.path)
                    break
                except PermissionError:
                    time.sleep(0.05)

    def heartbeat(self):
        def run():
            while True:
                time.sleep(2)
                self.set()
        threading.Thread(target=run, daemon=True).start()


class LogProgress:
    """Écrit dans le journal et transmet à REAPER la progression affichée par tqdm."""
    PAT = re.compile(r"(\d+)/(\d+) \[[0-9:]+<([0-9:]+)")
    encoding = "utf-8"

    def __init__(self, log, st):
        self.log, self.st, self.last = log, st, 0.0

    def write(self, s):
        self.log.write(s)
        m = None
        for m in self.PAT.finditer(s):
            pass
        if m and time.time() - self.last > 1:
            self.last = time.time()
            done, total = int(m.group(1)), int(m.group(2))
            if total > 0:
                self.st.set(progress=int(100 * done / total), eta=m.group(3))
        return len(s)

    def flush(self):
        self.log.flush()

    def isatty(self):
        return False


def add_bin(bin_dir):
    os.environ["PATH"] = bin_dir + os.pathsep + os.environ.get("PATH", "")


def no_console_windows():
    # Lancé via pythonw : évite qu'un appel à ffmpeg ouvre une fenêtre de console
    if os.name != "nt":
        return
    import subprocess
    base = subprocess.Popen

    class NoWindowPopen(base):
        def __init__(self, *a, **kw):
            kw.setdefault("creationflags", 0x08000000)  # CREATE_NO_WINDOW
            super().__init__(*a, **kw)

    subprocess.Popen = NoWindowPopen


def clean_dir(d):
    for p in glob.glob(os.path.join(d, "*")):
        try:
            os.remove(p)
        except OSError:
            pass


def category(name):
    n = re.sub(r"[^a-z]", "", name.lower())
    if "kick" in n or "bombo" in n or n == "bd":
        return "kick"
    if "snare" in n or "redoblante" in n or n == "sd":
        return "snare"
    if "tom" in n:
        return "toms"
    if n in ("hh", "hihat", "hihats") or "hat" in n:
        return "hihat"
    if "ride" in n:
        return "ride"
    if "crash" in n:
        return "crash"
    if "cymbal" in n or "platillo" in n:
        return "cymbals"
    return n


def detect_device():
    try:
        import torch
        if torch.cuda.is_available():
            return "GPU"
        if getattr(torch.backends, "mps", None) is not None and torch.backends.mps.is_available():
            return "GPU Apple"
        return "CPU"
    except Exception:
        return "?"


def make_separator(models_dir, out_dir, overlap=None):
    from audio_separator.separator import Separator
    mdxc = {"segment_size": 256, "override_model_segment_size": False,
            "batch_size": None, "overlap": overlap, "pitch_shift": 0}
    return Separator(model_file_dir=models_dir, output_dir=out_dir, output_format="WAV",
                     normalization_threshold=1.0, use_soundfile=True, mdxc_params=mdxc)


def drumsep_candidates(sep):
    found = []

    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                walk(k)
                walk(v)
        elif isinstance(x, (list, tuple)):
            for v in x:
                walk(v)
        elif isinstance(x, str):
            s = x.lower()
            if "drumsep" in s and s.endswith((".ckpt", ".th", ".pth", ".onnx")) and x not in found:
                found.append(x)

    try:
        walk(sep.list_supported_model_files())
    except Exception:
        traceback.print_exc()
    found.sort(key=lambda s: (0 if "mdx23c" in s.lower() else 1, s))
    return found


def chosen_model(models_dir):
    p = os.path.join(models_dir, "model.txt")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            name = f.read().strip()
            if name:
                return name
    return DEFAULT_MODEL


def prefetch(base):
    models = os.path.join(base, "models")
    tmp = os.path.join(base, "tmp")
    os.makedirs(models, exist_ok=True)
    os.makedirs(tmp, exist_ok=True)
    add_bin(os.path.join(base, "bin"))
    sep = make_separator(models, tmp)
    tried = [DEFAULT_MODEL] + [m for m in drumsep_candidates(sep) if m != DEFAULT_MODEL]
    last = None
    for name in tried:
        try:
            print("Chargement du modele :", name)
            sep.load_model(model_filename=name)
            with open(os.path.join(models, "model.txt"), "w", encoding="utf-8") as f:
                f.write(name)
            break
        except Exception as e:
            last = e
            traceback.print_exc()
    else:
        raise RuntimeError("Aucun modele DrumSep disponible : %s" % last)
    try:
        import torch
        print("PyTorch", torch.__version__, "- GPU CUDA :", torch.cuda.is_available())
    except Exception:
        pass
    print("OK")


# ---------------------------------------------------------------- traitement audio

def resample(x, sr_in, sr_out):
    """Rééchantillonnage en phase linéaire (sans décalage temporel)."""
    if int(sr_in) == int(sr_out):
        return x.astype("float32", copy=False)
    from scipy.signal import resample_poly
    g = gcd(int(sr_in), int(sr_out))
    return resample_poly(x, int(sr_out) // g, int(sr_in) // g, axis=0).astype("float32")


def fit_length(x, n):
    import numpy as np
    if len(x) >= n:
        return x[:n]
    pad = np.zeros((n - len(x),) + x.shape[1:], dtype=x.dtype)
    return np.concatenate([x, pad], axis=0)


def find_lag(ref, out, sr):
    """Décalage (en échantillons) de 'out' par rapport à 'ref', sur la zone la plus chargée.
    Renvoie (decalage, verifie). Un décalage positif = 'out' est en retard."""
    import numpy as np
    n = min(len(ref), len(out))
    maxlag = max(1, int(sr * MAX_LAG_MS / 1000))
    win = min(n, int(sr) * 20)
    if win <= 4 * maxlag:
        return 0, False
    s0 = 0
    if n > win:
        best_e = -1.0
        for s in range(0, n - win + 1, win // 2):
            seg = out[s:s + win]
            e = float(np.dot(seg, seg))
            if e > best_e:
                best_e, s0 = e, s
    a = ref[s0:s0 + win].astype("float64")
    b = out[s0:s0 + win].astype("float64")
    m = len(a)
    cs = {}
    for lag in range(-maxlag, maxlag + 1):
        if lag >= 0:
            cs[lag] = float(np.dot(a[:m - lag], b[lag:]))
        else:
            cs[lag] = float(np.dot(a[-lag:], b[:m + lag]))
    best = max(cs, key=cs.get)
    if cs[best] <= 0:
        return 0, False          # pas de corrélation exploitable (piste quasi vide)
    c0 = cs[0]
    if best != 0 and (c0 <= 0 or cs[best] > 1.01 * c0):
        return best, True
    return 0, True


def shift(x, d):
    """Avance (d > 0) ou retarde (d < 0) le signal de |d| échantillons."""
    import numpy as np
    if d == 0:
        return x
    y = np.zeros_like(x)
    if d > 0:
        y[:len(x) - d] = x[d:]
    else:
        y[-d:] = x[:len(x) + d]
    return y


SUBTYPES_OK = ("PCM_U8", "PCM_16", "PCM_24", "PCM_32", "FLOAT", "DOUBLE")


def output_subtype(t):
    """Format demandé par REAPER (format du projet), sinon celui du fichier d'origine, sinon 24 bits."""
    st = t.get("subtype")
    if st in SUBTYPES_OK:
        return st
    try:
        import soundfile as sf
        info = sf.info(t.get("source") or "")
        if info.subtype in SUBTYPES_OK:
            return info.subtype
    except Exception:
        pass
    return "PCM_24"


def write_audio(path, y, sr, subtype):
    """Écrit le fichier ; en format entier, écrête au lieu de laisser le signal « boucler ». Renvoie 1 si écrêté."""
    import numpy as np
    import soundfile as sf
    clipped = 0
    if subtype not in ("FLOAT", "DOUBLE"):
        peak = float(np.max(np.abs(y))) if y.size else 0.0
        if peak > 1.0:
            clipped = 1
            y = np.clip(y, -1.0, 1.0)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sf.write(path, y, sr, subtype=subtype)
    return clipped


def process_task(sep, t, i, tmp, st):
    """Une séparation, plusieurs sorties (chacune = somme de catégories), + piste Reste optionnelle."""
    import numpy as np
    import soundfile as sf
    x, sr = sf.read(t["input"], dtype="float32", always_2d=True)
    n = len(x)
    p44 = os.path.join(tmp, "in_%03d.wav" % i)
    sf.write(p44, resample(x, sr, MODEL_SR), MODEL_SR, subtype="FLOAT")
    st.set(stage="Séparation", progress=0, eta="?")
    t0 = time.time()
    files = sep.separate(p44)
    print("Piste %d : separation en %.1f s" % (i, time.time() - t0))
    print(files)
    stems = []                       # (catégorie, chemin)
    for p in files:
        if not os.path.isabs(p):
            p = os.path.join(tmp, p)
        m = re.search(r"_\(([^()]+)\)", os.path.basename(p))
        if m:
            stems.append((category(m.group(1)), p))
    names = ", ".join(c for c, _ in stems)
    st.set(stage="Écriture")
    cache = {}

    def load(p):
        if p not in cache:
            d, _ = sf.read(p, dtype="float32", always_2d=True)
            cache[p] = fit_length(resample(d, MODEL_SR, sr), n)
        return cache[p]

    ys = []
    for o in t["outputs"]:
        picked = [p for c, p in stems if c in set(o["targets"])]
        if not picked:
            raise RuntimeError("élément absent du résultat (stems : %s)" % names)
        y = None
        for p in picked:
            y = load(p).copy() if y is None else y + load(p)
        ys.append(y)
    # même correction de décalage pour toutes les sorties (elles restent cohérentes entre elles)
    total = ys[0].copy()
    for y in ys[1:]:
        total = total + y
    lag, verified = find_lag(x.mean(axis=1), total.mean(axis=1), sr)
    if lag:
        ys = [shift(y, lag) for y in ys]
    subtype = output_subtype(t)
    clipped = 0
    outs = list(zip([o["output"] for o in t["outputs"]], ys))
    if t.get("residual"):
        # Reste = original - somme des sorties : éléments + Reste redonnent exactement l'original
        total = ys[0].copy()
        for y in ys[1:]:
            total = total + y
        outs.append((t["residual"], x - total))
    for path, y in outs:
        if t.get("mono") and y.ndim > 1 and y.shape[1] > 1:
            y = y.mean(axis=1)
        clipped |= write_audio(path, y, sr, subtype)
    print("Piste %d : %d Hz, %s, %d fichier(s), decalage corrige %+d echantillon(s), alignement %s%s"
          % (i, sr, subtype, len(outs), lag, "verifie" if verified else "non verifiable (piste quasi vide)",
             ", ECRETAGE au-dessus de 0 dBFS" if clipped else ""))
    return "%d|%d|%d" % (lag, 1 if verified else 0, clipped)


def run_batch(job_path):
    no_console_windows()
    with open(job_path, encoding="utf-8") as f:
        job = json.load(f)
    tasks = job["tasks"]
    st = Status(job["status"])
    st.set(state="running", stage="Démarrage", task=1, total=len(tasks))
    st.heartbeat()
    log = open(job["log"], "w", encoding="utf-8", buffering=1)
    sys.stdout = log
    sys.stderr = LogProgress(log, st)
    tmp = job["tmp_dir"]
    try:
        add_bin(job["bin_dir"])
        os.makedirs(tmp, exist_ok=True)
        clean_dir(tmp)
        st.set(stage="Chargement du modèle", device=detect_device())
        sep = make_separator(job["models_dir"], tmp, job.get("overlap"))
        sep.load_model(model_filename=chosen_model(job["models_dir"]))
        for i, t in enumerate(tasks, 1):
            st.set(task=i, stage="Préparation", progress=0, eta="?")
            try:
                st.set(**{"done_%d" % i: process_task(sep, t, i, tmp, st)})
            except Exception as e:
                traceback.print_exc()
                st.set(**{"fail_%d" % i: "%s: %s" % (type(e).__name__, e)})
            finally:
                clean_dir(tmp)
                try:
                    os.remove(t["input"])
                except OSError:
                    pass
        st.set(state="done", stage="Terminé")
    except Exception as e:
        traceback.print_exc()
        st.set(state="error", error="%s: %s" % (type(e).__name__, e))
    finally:
        for t in tasks:
            try:
                os.remove(t["input"])
            except OSError:
                pass
        log.flush()


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--prefetch":
        prefetch(sys.argv[2])
    else:
        run_batch(sys.argv[1])
]==]

---------------------------------------------------------------------------
-- Installateurs (Windows : .bat ; macOS : .command)
-- audio-separator est figé sur une version validée. Après chaque installation réussie,
-- la liste exacte des versions est enregistrée (versions_ok.txt) et réutilisée lors
-- des réparations et changements CPU/GPU, pour ne jamais casser une installation qui marche.
---------------------------------------------------------------------------
local BAT_CODE = [==[
@echo off
chcp 65001 >nul
setlocal
title DeBleed - installation du moteur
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
echo  === DeBleed : installation du moteur de separation ===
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
echo [3/5] audio-separator et PyTorch : plusieurs minutes, plusieurs Go si GPU...
set "CONS="
del "%D%constraints.txt" 2>nul
if exist "%D%versions_ok.txt" findstr /v /i /b /c:"torch" /c:"nvidia-" "%D%versions_ok.txt" > "%D%constraints.txt"
if exist "%D%constraints.txt" set CONS=-c "%D%constraints.txt"
if defined CONS echo     versions validees reutilisees : versions_ok.txt
"%UV%" pip install --python "%D%venv\Scripts\python.exe" --torch-backend=%BACKEND% @REINSTALL@ %CONS% "audio-separator[cpu]==0.48.0" audioread imageio-ffmpeg || goto :err
echo [4/5] FFmpeg...
if not exist "%D%bin" mkdir "%D%bin"
"%D%venv\Scripts\python.exe" -c "import imageio_ffmpeg,shutil,sys;shutil.copy(imageio_ffmpeg.get_ffmpeg_exe(),sys.argv[1])" "%D%bin\ffmpeg.exe" || goto :err
echo [5/5] Modele DrumSep, environ 450 Mo...
"%D%venv\Scripts\python.exe" "%D%debleed_engine.py" --prefetch "%D0%" || goto :err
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

local SH_CODE = [==[
#!/bin/bash
D="$(cd "$(dirname "$0")" && pwd)"
export UV_PYTHON_INSTALL_DIR="$D/python" UV_CACHE_DIR="$D/cache" UV_LINK_MODE=copy UV_PYTHON_PREFERENCE=only-managed
rm -f "$D/install.ok" "$D/install.err"
fail() { echo "erreur" > "$D/install.err"; echo; echo "ERREUR pendant l'installation (voir ci-dessus)."; read -n 1 -s -r -p "Appuie sur une touche pour fermer"; exit 1; }
echo "=== DeBleed : installation du moteur de séparation ==="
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
echo "[3/5] audio-separator et PyTorch (plusieurs minutes)..."
rm -f "$D/constraints.txt"
CONS=()
if [ -f "$D/versions_ok.txt" ]; then
  grep -v -i -E '^(torch|nvidia-)' "$D/versions_ok.txt" > "$D/constraints.txt"
  CONS=(-c "$D/constraints.txt")
  echo "    versions validées réutilisées : versions_ok.txt"
fi
"$UV" pip install --python "$D/venv/bin/python" @REINSTALL@ "${CONS[@]}" "audio-separator[cpu]==0.48.0" audioread imageio-ffmpeg || fail
echo "[4/5] FFmpeg..."
mkdir -p "$D/bin"
"$D/venv/bin/python" -c "import imageio_ffmpeg,shutil,sys;shutil.copy(imageio_ffmpeg.get_ffmpeg_exe(),sys.argv[1])" "$D/bin/ffmpeg" || fail
chmod +x "$D/bin/ffmpeg"
echo "[5/5] Modèle DrumSep (environ 450 Mo)..."
"$D/venv/bin/python" "$D/debleed_engine.py" --prefetch "$D" || fail
"$UV" pip freeze --python "$D/venv/bin/python" > "$D/versions_ok.txt" 2>/dev/null
"$UV" cache clean >/dev/null 2>&1
echo @LABEL@ > "$D/backend.txt"
echo ok > "$D/install.ok"
echo
echo "Installation terminée. Tu peux fermer cette fenêtre et relancer l'action dans REAPER."
]==]

local function installed()
  return exists(OK_MARK) and exists(PY)
end

-- Version installée : "gpu" ou "cpu" (écrit par l'installateur dans backend.txt)
local function current_backend()
  local s = read_file(join(D, "backend.txt")) or ""
  return s:find("gpu") and "gpu" or "cpu"
end

-- Nom de la carte NVIDIA si elle est présente, sinon nil (Windows uniquement)
local function detect_nvidia()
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

-- Demande la version à installer. Renvoie "cpu", "gpu", "gpu_forced" (GPU sans carte détectée) ou nil
local function choose_backend(gpu_name)
  if not IS_WIN then return "cpu" end -- macOS : accélération Apple automatique, pas de choix à faire
  if gpu_name then
    local r = msg("Carte graphique NVIDIA détectée : " .. gpu_name .. "\n\n" ..
      "Oui : version GPU (recommandé : beaucoup plus rapide, environ 4 à 5 Go)\n" ..
      "Non : version processeur / CPU (environ 1,5 Go)\n" ..
      "Annuler : ne rien installer", 3)
    if r == 6 then return "gpu" elseif r == 7 then return "cpu" end
    return nil
  end
  local r = msg("Aucune carte graphique NVIDIA détectée sur ce PC.\n\n" ..
    "Oui : version processeur / CPU (recommandé, environ 1,5 Go)\n" ..
    "Non : version GPU NVIDIA quand même (pour une carte installée plus tard, environ 4 à 5 Go ;\n" ..
    "        en attendant, elle fonctionnera sur le processeur)\n" ..
    "Annuler : ne rien installer", 3)
  if r == 6 then return "cpu" elseif r == 7 then return "gpu_forced" end
  return nil
end

-- Lance l'installateur dans sa propre fenêtre. switching = changement de version (réinstalle PyTorch)
local function start_install(mode, switching)
  local label    = (mode == "cpu") and "cpu" or "gpu"
  local labeltxt = (label == "gpu") and "GPU NVIDIA (CUDA)" or "processeur (CPU)"
  local backend  = (label == "gpu") and "auto" or "cpu"
  -- sans carte détectée, uv choisit la version CUDA comme si un pilote NVIDIA récent était présent
  local cudaenv  = (mode == "gpu_forced") and 'set "UV_CUDA_DRIVER_VERSION=580.95.05"' or ""
  local reinst   = switching and "--reinstall-package torch" or ""
  R.RecursiveCreateDirectory(D, 0)
  os.remove(OK_MARK)
  os.remove(ERR_MARK)
  if IS_WIN then
    local bat = join(D, "installer_moteur.bat")
    local code = BAT_CODE:gsub("@BACKEND@", backend):gsub("@CUDAENV@", cudaenv):gsub("@REINSTALL@", reinst)
                         :gsub("@LABELTXT@", labeltxt):gsub("@LABEL@", label)
    write_file(bat, (code:gsub("\r?\n", "\r\n")))
    R.ExecProcess('cmd.exe /C start "" ' .. q(bat), -1)
  else
    local sh = join(D, "installer_moteur.command")
    write_file(sh, (SH_CODE:gsub("@REINSTALL@", reinst):gsub("@LABEL@", "cpu")))
    os.execute("chmod +x " .. q(sh))
    R.ExecProcess("/usr/bin/open " .. q(sh), -1)
  end
  return true
end

local function wait_install()
  gfx.init("DeBleed - installation du moteur", 520, 96)
  local t0, last = R.time_precise(), 0
  local function loop()
    local ch = gfx.getchar()
    if ch == -1 or ch == 27 then gfx.quit() return end -- l'installation continue dans sa fenêtre
    local now = R.time_precise()
    if now - last > 1 then
      last = now
      if exists(OK_MARK) then
        gfx.quit()
        msg("Moteur installé.\n\nRelance l'action pour traiter tes pistes.")
        return
      elseif exists(ERR_MARK) then
        gfx.quit()
        msg("L'installation a échoué.\n\nLe message d'erreur est affiché dans la fenêtre d'installation.\n" ..
            "Tu peux relancer l'action pour réessayer.")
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

---------------------------------------------------------------------------
-- Reconnaissance de l'élément d'après le nom de la piste
---------------------------------------------------------------------------
local ELEMENTS = {
  kick    = { disp = "Kick",    targets = { "kick" } },
  snare   = { disp = "Snare",   targets = { "snare" } },
  toms    = { disp = "Toms",    targets = { "toms" } },
  hihat   = { disp = "Hi-Hat",  targets = { "hihat" } },
  ride    = { disp = "Ride",    targets = { "ride" } },
  crash   = { disp = "Crash",   targets = { "crash" } },
  cymbals = { disp = "Cymbales", targets = { "hihat", "ride", "crash", "cymbals" } },
}

local PHRASES = { -- cherchées dans le nom en minuscules, sans espaces ni ponctuation
  { "grossecaisse", "kick" }, { "bassdrum", "kick" }, { "caisseclaire", "snare" },
  { "hihat", "hihat" }, { "charley", "hihat" }, { "charleston", "hihat" },
  { "floortom", "toms" }, { "overhead", "cymbals" },
}

local WORDS = { -- mots exacts
  kick = "kick", kik = "kick", kck = "kick", bd = "kick", gc = "kick", bombo = "kick",
  snare = "snare", snr = "snare", sn = "snare", sd = "snare", cc = "snare",
  tom = "toms", toms = "toms", floor = "toms", ft = "toms", rack = "toms", tt = "toms",
  hh = "hihat", hat = "hihat", hats = "hihat",
  ride = "ride", crash = "crash",
  cym = "cymbals", cymb = "cymbals", cymbal = "cymbals", cymbals = "cymbals",
  cymbale = "cymbals", cymbales = "cymbals", oh = "cymbals",
}

local PREFIXES = { -- début de mot ("kickin", "tom1"...)
  { "kick", "kick" }, { "snare", "snare" }, { "tom", "toms" }, { "floor", "toms" },
  { "ride", "ride" }, { "crash", "crash" }, { "cymb", "cymbals" }, { "hihat", "hihat" },
}

local function guess_element(name)
  local low = (name or ""):lower()
  local compact = low:gsub("[^%a]", "")
  for _, p in ipairs(PHRASES) do
    if compact:find(p[1], 1, true) then return p[2] end
  end
  for w in low:gmatch("%a+") do
    if WORDS[w] then return WORDS[w] end
  end
  for w in low:gmatch("%a+") do
    for _, p in ipairs(PREFIXES) do
      if w:sub(1, #p[1]) == p[1] then return p[2] end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Sélection et boîte de dialogue
---------------------------------------------------------------------------
local function take_channels(take)
  local cm = R.GetMediaItemTakeInfo_Value(take, "I_CHANMODE")
  if cm >= 2 and cm <= 66 then return 1 end   -- mode mono (somme, gauche, droite, canal N)
  if cm >= 67 then return 2 end               -- paire de canaux
  local n = R.GetMediaSourceNumChannels(R.GetMediaItemTake_Source(take))
  return (n <= 1) and 1 or 2
end

-- Fréquence d'échantillonnage du fichier d'origine de la prise
local function source_rate(take)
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

local function collect_items()
  local list = {}
  for i = 0, R.CountSelectedMediaItems(0) - 1 do
    local item = R.GetSelectedMediaItem(0, i)
    local take = R.GetActiveTake(item)
    if take and not R.TakeIsMIDI(take) then
      local track = R.GetMediaItem_Track(item)
      local _, tname = R.GetTrackName(track)
      local _, takename = R.GetSetMediaItemTakeInfo_String(take, "P_NAME", "", false)
      list[#list + 1] = { item = item, take = take, track = track, tname = tname or "", takename = takename or "" }
    end
  end
  return list
end

-- Qualité = nombre de recouvrements des fenêtres d'analyse (le temps de calcul est proportionnel)
local QUALITIES = { rapide = 2, normal = 4, max = 8 }
local TRACK_KEY = "P_EXT:DeBleed_elem"   -- élément mémorisé dans chaque piste du projet

local function stored_element(track)
  local ok, v = R.GetSetMediaTrackInfo_String(track, TRACK_KEY, "", false)
  if ok and v ~= "" then return v end
  return nil
end

local function ask(list)
  local q0 = R.GetExtState("DeBleed", "quality")
  if not QUALITIES[q0] then q0 = "normal" end
  local caps, vals, seen = { "Qualité (rapide / normal / max)" }, { q0 }, {}
  for _, j in ipairs(list) do
    local label = j.tname:gsub(",", " ")
    seen[label] = (seen[label] or 0) + 1
    if seen[label] > 1 then label = label .. " #" .. seen[label] end
    if #label > 32 then label = label:sub(1, 32) end
    caps[#caps + 1] = label
    local default = stored_element(j.track)
    if not default then
      local g = guess_element(j.tname) or guess_element(j.takename)
      default = g and ELEMENTS[g].disp or "-"
    end
    vals[#vals + 1] = default:gsub(",", " ")
  end
  local ok, csv = R.GetUserInputs("DeBleed mono : élément de chaque micro (- = ignorer)",
    #caps, table.concat(caps, ",") .. ",extrawidth=120", table.concat(vals, ","))
  if not ok then return nil end
  local out = {}
  for v in (csv .. ","):gmatch("([^,]*),") do out[#out + 1] = v end
  return out
end

---------------------------------------------------------------------------
-- Résolution des nouvelles prises = format utilisé par REAPER pour « Appliquer les FX / Coller /
-- Geler » (réglages du projet, onglet Media), qui par défaut est le format d'enregistrement.
---------------------------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64decode(s)
  local out, bits, nbits = {}, 0, 0
  for ch in (s or ""):gmatch("[%w%+/]") do
    bits = (bits << 6) | (B64:find(ch, 1, true) - 1)
    nbits = nbits + 6
    if nbits >= 8 then
      nbits = nbits - 8
      out[#out + 1] = string.char((bits >> nbits) & 0xFF)
      bits = bits & ((1 << nbits) - 1)
    end
  end
  return table.concat(out)
end

local WAV_SUBTYPES = { [8] = "PCM_U8", [16] = "PCM_16", [24] = "PCM_24", [32] = "FLOAT", [64] = "DOUBLE" }
local SUBTYPE_TXT  = { PCM_U8 = "8 bits", PCM_16 = "16 bits", PCM_24 = "24 bits", PCM_32 = "32 bits",
                       FLOAT = "32 bits flottant", DOUBLE = "64 bits flottant" }

-- Renvoie le format soundfile (ex. "PCM_24") ou nil si le projet n'utilise pas du WAV
local function project_subtype()
  local _, idx = R.GetSetProjectInfo_String(0, "OPENCOPY_CFGIDX", "", false)
  local keys = (tonumber(idx) == 1) and { "APPLYFX_FORMAT", "RECORD_FORMAT" } or { "RECORD_FORMAT" }
  for _, key in ipairs(keys) do
    local ok, cfg = R.GetSetProjectInfo_String(0, key, "", false)
    if ok and cfg and cfg ~= "" then
      local raw = b64decode(cfg)
      if raw:sub(1, 4) == "evaw" and #raw >= 5 then
        return WAV_SUBTYPES[raw:byte(5)]
      end
      return nil
    end
  end
  return nil
end

local function source_file(take)
  local src = R.GetMediaItemTake_Source(take)
  if not src then return "" end
  local f = R.GetMediaSourceFileName(src)
  if (not f or f == "") then
    local parent = R.GetMediaSourceParent(src)
    if parent then f = R.GetMediaSourceFileName(parent) end
  end
  return f or ""
end

---------------------------------------------------------------------------
-- Export de l'item : WAV stéréo 32 bits flottant à la fréquence du fichier d'origine
-- (une source mono est dupliquée sur L et R ; le moteur la rendra en mono)
---------------------------------------------------------------------------
local function wav_header(nch, sr, data_bytes)
  return string.pack("<c4I4c4c4I4I2I2I4I4I2I2c4I4",
    "RIFF", 36 + data_bytes, "WAVE", "fmt ", 16, 3, nch, sr, sr * nch * 4, nch * 4, 32,
    "data", data_bytes)
end

local FMT = {}
local function packf(t)
  local n = #t
  FMT[n] = FMT[n] or ("<" .. string.rep("f", n))
  return string.pack(FMT[n], table.unpack(t))
end

local function export_begin(j)
  local acc = R.CreateTakeAudioAccessor(j.take)
  local t0 = R.GetAudioAccessorStartTime(acc)
  local t1 = R.GetAudioAccessorEndTime(acc)
  if t1 - t0 < 0.1 then
    R.DestroyAudioAccessor(acc)
    error("item trop court (moins de 0,1 s)")
  end
  local f = assert(io.open(j.input, "wb"))
  f:write(wav_header(2, j.sr, 0))
  j.exp = { acc = acc, f = f, t0 = t0, pos = 0, bytes = 0,
            total = math.floor((t1 - t0) * j.sr + 0.5), buf = R.new_array(BLOCK * j.nch) }
end

local function export_step(j)
  local e = j.exp
  for _ = 1, BLOCKS_PER_FRAME do
    local n = math.min(BLOCK, e.total - e.pos)
    if n <= 0 then return true end
    e.buf.clear()
    R.GetAudioAccessorSamples(e.acc, j.sr, j.nch, e.t0 + e.pos / j.sr, n, e.buf)
    local t = e.buf.table(1, n * j.nch)
    if j.nch == 1 then
      local st = {}
      for k = 1, n do
        local v = t[k]
        st[2 * k - 1] = v
        st[2 * k] = v
      end
      t = st
    end
    e.f:write(packf(t))
    e.bytes = e.bytes + #t * 4
    e.pos = e.pos + n
  end
  return e.pos >= e.total
end

local function export_end(j)
  local e = j.exp
  R.DestroyAudioAccessor(e.acc)
  e.f:seek("set", 0)
  e.f:write(wav_header(2, j.sr, e.bytes))
  e.f:close()
  j.exp = nil
end

local function export_abort(j)
  if not j or not j.exp then return end
  pcall(R.DestroyAudioAccessor, j.exp.acc)
  pcall(function() j.exp.f:close() end)
  j.exp = nil
end

---------------------------------------------------------------------------
-- Moteur : un seul processus pour tous les micros
---------------------------------------------------------------------------
local function job_json(tasks, overlap)
  local parts = {}
  for _, j in ipairs(tasks) do
    local outs = {}
    for _, o in ipairs(j.outputs) do
      local tg = {}
      for _, t in ipairs(o.targets) do tg[#tg + 1] = jstr(t) end
      outs[#outs + 1] = '{"targets": [' .. table.concat(tg, ", ") .. '], "output": ' .. jstr(o.output) .. "}"
    end
    parts[#parts + 1] = "{" .. table.concat({
      '"input": ' .. jstr(j.input),
      '"outputs": [' .. table.concat(outs, ", ") .. "]",
      '"residual": ' .. (j.residual and jstr(j.residual) or "null"),
      '"mono": ' .. ((j.nch == 1) and "true" or "false"),
      '"subtype": ' .. (j.subtype and jstr(j.subtype) or "null"),
      '"source": ' .. jstr(j.source or ""),
    }, ", ") .. "}"
  end
  return "{" .. table.concat({
    '"models_dir": ' .. jstr(MODELS),
    '"tmp_dir": ' .. jstr(TMP),
    '"bin_dir": ' .. jstr(BIN),
    '"log": ' .. jstr(LOG),
    '"status": ' .. jstr(STATUS),
    '"overlap": ' .. overlap,
    '"tasks": [' .. table.concat(parts, ", ") .. "]",
  }, ", ") .. "}"
end

local function launch_engine()
  os.remove(STATUS)
  if IS_WIN and exists(PYW) then
    R.ExecProcess(q(PYW) .. " " .. q(ENGINE) .. " " .. q(JOBFILE), -1)
  elseif IS_WIN then
    R.ExecProcess(q(PY) .. " " .. q(ENGINE) .. " " .. q(JOBFILE), -2) -- sans pythonw.exe : fenêtre réduite
  else
    R.ExecProcess(q(PY) .. " " .. q(ENGINE) .. " " .. q(JOBFILE), -1)
  end
end

local function read_status()
  local s = read_file(STATUS)
  if not s then return nil end
  local st = {}
  for line in s:gmatch("[^\r\n]+") do
    local k, v = line:match("^([%w_]+)=(.*)$")
    if k then st[k] = v end
  end
  return st
end

local function kill(pid)
  pid = pid and tostring(pid):match("^%s*(%d+)%s*$")
  if not pid then return end
  if IS_WIN then R.ExecProcess("taskkill /PID " .. pid .. " /T /F", 5000)
  else os.execute("kill -TERM " .. pid) end
end

-- Le son lu par le script contient-il déjà le volume (et la polarité) de la prise ?
-- REAPER lit la prise avant ses effets, et le volume de prise s'applique après : normalement non.
-- On le vérifie sur place en relisant un passage avec le volume de prise neutralisé.
local function accessor_has_takevol(take, sr, nch)
  local vol = R.GetMediaItemTakeInfo_Value(take, "D_VOL")
  if math.abs(vol - 1) < 1e-9 then return false end
  local n = 4096
  local function read_block(t)
    local acc = R.CreateTakeAudioAccessor(take)
    local buf = R.new_array(n * nch)
    buf.clear()
    R.GetAudioAccessorSamples(acc, sr, nch, t, n, buf)
    R.DestroyAudioAccessor(acc)
    return buf.table(1, n * nch)
  end
  local acc = R.CreateTakeAudioAccessor(take)
  local t0, t1 = R.GetAudioAccessorStartTime(acc), R.GetAudioAccessorEndTime(acc)
  R.DestroyAudioAccessor(acc)
  local tpos, a
  local t = t0
  while t < math.min(t1, t0 + 60) do          -- premier passage non silencieux
    local blk = read_block(t)
    for k = 1, #blk do
      if math.abs(blk[k]) > 1e-4 then tpos, a = t, blk break end
    end
    if tpos then break end
    t = t + 0.5
  end
  if not tpos then return nil end
  R.SetMediaItemTakeInfo_Value(take, "D_VOL", 1)
  local ok, b = pcall(read_block, tpos)
  R.SetMediaItemTakeInfo_Value(take, "D_VOL", vol)
  if not ok then return nil end
  local sab, sbb = 0, 0
  for k = 1, #a do
    sab = sab + a[k] * b[k]
    sbb = sbb + b[k] * b[k]
  end
  if sbb == 0 then return nil end
  local ratio = sab / sbb                      -- ≈ vol si le volume est inclus, ≈ 1 sinon
  return math.abs(ratio - vol) < math.abs(ratio - 1)
end

-- Reporte sur la nouvelle prise les réglages de la prise d'origine
local function copy_take_settings(j, dst)
  local src = j.take
  if not R.ValidatePtr2(0, src, "MediaItem_Take*") then return end
  if not j.vol_baked then  -- volume + polarité (le signe du volume indique l'inversion de polarité)
    R.SetMediaItemTakeInfo_Value(dst, "D_VOL", R.GetMediaItemTakeInfo_Value(src, "D_VOL"))
  end
  R.SetMediaItemTakeInfo_Value(dst, "D_PAN", R.GetMediaItemTakeInfo_Value(src, "D_PAN"))
  R.SetMediaItemTakeInfo_Value(dst, "D_PANLAW", R.GetMediaItemTakeInfo_Value(src, "D_PANLAW"))
  for i = 0, R.TakeFX_GetCount(src) - 1 do
    R.TakeFX_CopyToTake(src, i, dst, i, false)
  end
end

-- Mode micro : l'élément devient une nouvelle prise du même item
local function import_mic(j)
  if not R.ValidatePtr2(0, j.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
  R.Undo_BeginBlock2(0)
  local take = R.AddTakeToMediaItem(j.item)
  R.SetMediaItemTake_Source(take, R.PCM_Source_CreateFromFile(j.outputs[1].output))
  R.SetMediaItemTakeInfo_Value(take, "D_STARTOFFS", 0)
  R.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", 1)
  R.SetMediaItemTakeInfo_Value(take, "I_CHANMODE", 0)
  copy_take_settings(j, take)
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME",
    j.base_name .. " - " .. j.elem.disp .. ((j.nch == 1) and " (mono)" or ""), true)
  R.SetActiveTake(take)
  R.Undo_EndBlock2(0, "DeBleed : " .. j.tname .. " -> " .. j.elem.disp, -1)
  R.UpdateArrange()
end

-- Mode overheads : la piste devient un dossier, chaque élément va dans une piste enfant
local OH_PARTS = {
  { name = "Kick",     targets = { "kick" } },
  { name = "Snare",    targets = { "snare" } },
  { name = "Toms",     targets = { "toms" } },
  { name = "Cymbales", targets = { "hihat", "ride", "crash", "cymbals" } },
}
local OH_REST = "Reste"

local function child_track(parent, name)
  for i = 0, R.CountTracks(0) - 1 do
    local tr = R.GetTrack(0, i)
    if R.GetParentTrack(tr) == parent then
      local _, n = R.GetTrackName(tr)
      if n == name then return tr end
    end
  end
  return nil
end

-- Renvoie les pistes enfants demandées, en créant celles qui manquent juste sous la piste parente
local function ensure_children(parent, names)
  local out, missing = {}, {}
  for _, nm in ipairs(names) do
    out[nm] = child_track(parent, nm)
    if not out[nm] then missing[#missing + 1] = nm end
  end
  if #missing == 0 then return out end
  local pidx  = math.floor(R.GetMediaTrackInfo_Value(parent, "IP_TRACKNUMBER") + 0.5) -- 1 = première piste
  local depth = math.floor(R.GetMediaTrackInfo_Value(parent, "I_FOLDERDEPTH") + 0.5)
  for k, nm in ipairs(missing) do
    local idx = pidx + k - 1                -- index (base 0) juste après la parente
    R.InsertTrackAtIndex(idx, true)
    local tr = R.GetTrack(0, idx)
    R.GetSetMediaTrackInfo_String(tr, "P_NAME", nm, true)
    R.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", 0)
    out[nm] = tr
  end
  if depth < 1 then                          -- la piste n'était pas un dossier : elle le devient
    R.SetMediaTrackInfo_Value(parent, "I_FOLDERDEPTH", 1)
    R.SetMediaTrackInfo_Value(out[missing[#missing]], "I_FOLDERDEPTH", depth - 1)
  end
  return out
end

local ITEM_KEYS = { "D_VOL", "D_SNAPOFFSET", "D_FADEINLEN", "D_FADEOUTLEN", "C_FADEINSHAPE",
                    "C_FADEOUTSHAPE", "D_FADEINDIR", "D_FADEOUTDIR" }

-- Item déjà présent au même endroit (traitement précédent du même item) : on y ajoute une prise
local function same_item(track, pos, len)
  for i = 0, R.CountTrackMediaItems(track) - 1 do
    local it = R.GetTrackMediaItem(track, i)
    if math.abs(R.GetMediaItemInfo_Value(it, "D_POSITION") - pos) < 1e-6
       and math.abs(R.GetMediaItemInfo_Value(it, "D_LENGTH") - len) < 1e-6 then
      return it
    end
  end
  return nil
end

local function add_stem_item(track, j, path, label)
  local pos = R.GetMediaItemInfo_Value(j.item, "D_POSITION")
  local len = R.GetMediaItemInfo_Value(j.item, "D_LENGTH")
  local it = same_item(track, pos, len)
  if not it then
    it = R.AddMediaItemToTrack(track)
    R.SetMediaItemInfo_Value(it, "D_POSITION", pos)
    R.SetMediaItemInfo_Value(it, "D_LENGTH", len)
    for _, k in ipairs(ITEM_KEYS) do
      R.SetMediaItemInfo_Value(it, k, R.GetMediaItemInfo_Value(j.item, k))
    end
  end
  local take = R.AddTakeToMediaItem(it)
  R.SetMediaItemTake_Source(take, R.PCM_Source_CreateFromFile(path))
  copy_take_settings(j, take)
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME", label, true)
  R.SetActiveTake(take)
  return it
end

local function import_oh(j)
  if not R.ValidatePtr2(0, j.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local parent = R.GetMediaItem_Track(j.item)
  local _, pname = R.GetTrackName(parent)
  local names = {}
  for _, part in ipairs(OH_PARTS) do names[#names + 1] = pname .. " - " .. part.name end
  names[#names + 1] = pname .. " - " .. OH_REST
  local tracks = ensure_children(parent, names)
  local suffix = (j.nch == 1) and " (mono)" or ""
  for k, part in ipairs(OH_PARTS) do
    add_stem_item(tracks[names[k]], j, j.outputs[k].output, j.base_name .. " - " .. part.name .. suffix)
  end
  add_stem_item(tracks[names[#names]], j, j.residual, j.base_name .. " - " .. OH_REST .. suffix)
  R.SetMediaItemInfo_Value(j.item, "B_MUTE", 1)  -- l'original reste là, muet, pour comparer
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.Undo_EndBlock2(0, "DeBleed : séparation de " .. j.tname, -1)
  R.UpdateArrange()
end

---------------------------------------------------------------------------
-- Boucle principale (fenêtre de progression)
--   phase "export" : chaque item est écrit en WAV, l'un après l'autre
--   phase "wait"   : le moteur traite tous les micros ; chaque résultat est importé dès qu'il est prêt
---------------------------------------------------------------------------
local jobs, tasks = {}, {}
local mode = "mic"
local phase, cur, overlap = "export", 0, 4
local engine_pid, t_launch, last_poll = nil, 0, 0
local done_count, failures, corrections, clipped, cancelled = 0, {}, {}, {}, false
local format_txt = ""
local ui = { l1 = "", l2 = "", frac = 0 }

local function fail_job(j, err)
  if j.closed then return end
  j.closed = true
  failures[#failures + 1] = j.tname .. " : " .. tostring(err):gsub("^.-:%d+: ", "")
end

local function remove_inputs()
  for _, j in ipairs(jobs) do if j.input then os.remove(j.input) end end
end

local function finish()
  gfx.quit()
  R.Main_OnCommand(40047, 0) -- Peaks : construire les crêtes manquantes
  local lines = {}
  if cancelled then lines[#lines + 1] = "Annulé." end
  if mode == "overheads" then
    lines[#lines + 1] = done_count .. " piste(s) séparée(s) : pistes Kick, Snare, Toms, Cymbales et Reste" ..
      " créées dans le dossier de chaque piste (item d'origine rendu muet)."
  else
    lines[#lines + 1] = done_count .. " micro(s) traité(s) : nouvelle prise ajoutée sur chaque item."
  end
  if format_txt ~= "" then lines[#lines + 1] = "Format des nouveaux fichiers : " .. format_txt end
  if #clipped > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Attention, pics au-dessus de 0 dBFS écrêtés (format entier du projet) :"
    for _, c in ipairs(clipped) do lines[#lines + 1] = "- " .. c end
    lines[#lines + 1] = "Pour l'éviter : format 32 bits flottant dans les réglages du projet (onglet Media)."
  end
  if #corrections > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Alignement corrigé automatiquement :"
    for _, c in ipairs(corrections) do lines[#lines + 1] = "- " .. c end
  end
  if #failures > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Échecs :"
    for _, f in ipairs(failures) do lines[#lines + 1] = "- " .. f end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Journal du moteur : " .. LOG
  end
  msg(table.concat(lines, "\n"))
end

local function handle_results(st)
  for i, j in ipairs(tasks) do
    if not j.closed then
      local d, f = st["done_" .. i], st["fail_" .. i]
      if d then
        j.closed = true
        local lag, _, clip = d:match("^(%-?%d+)|(%d)|(%d)$")
        local ok, err = pcall(mode == "overheads" and import_oh or import_mic, j)
        if ok then
          done_count = done_count + 1
          lag = tonumber(lag) or 0
          if lag ~= 0 then
            corrections[#corrections + 1] = ("%s : %+d échantillon(s)"):format(j.tname, lag)
          end
          if clip == "1" then clipped[#clipped + 1] = j.tname end
        else
          j.closed = false
          fail_job(j, err)
        end
      elseif f then
        fail_job(j, f)
      end
    end
  end
end

local function update()
  if phase == "export" then
    local j = jobs[cur]
    if not j then
      -- tout est exporté : lancement du moteur
      if #tasks == 0 then phase = "end" return end
      write_file(JOBFILE, job_json(tasks, overlap))
      launch_engine()
      t_launch = R.time_precise()
      phase = "wait"
      ui.l1, ui.l2 = ("%d piste(s) à traiter"):format(#tasks), "Lancement du moteur..."
      return
    end
    ui.l1 = ("Préparation %d/%d : %s"):format(cur, #jobs, j.tname)
    ui.l2 = "Export de l'audio..."
    local ok, err = pcall(function()
      if not j.exp then export_begin(j) end
      if export_step(j) then
        export_end(j)
        tasks[#tasks + 1] = j
        cur = cur + 1
      end
    end)
    if not ok then
      export_abort(j)
      fail_job(j, err)
      cur = cur + 1
    end
    ui.frac = 0.05 * (cur - 1) / math.max(#jobs, 1)

  elseif phase == "wait" then
    local now = R.time_precise()
    if now - last_poll < 0.3 then return end
    last_poll = now
    local st = read_status()
    if not st then
      if now - t_launch > START_TIMEOUT then
        for _, j in ipairs(tasks) do fail_job(j, "le moteur ne démarre pas") end
        phase = "end"
      end
      return
    end
    engine_pid = st.pid or engine_pid
    handle_results(st)
    local beat = tonumber(st.beat)
    if st.state == "running" and beat and os.time() - beat > BEAT_TIMEOUT then
      kill(engine_pid)
      for _, j in ipairs(tasks) do fail_job(j, "le moteur s'est arrêté sans répondre") end
      phase = "end"
      return
    end
    local i = tonumber(st.task) or 1
    local j = tasks[i]
    if j then ui.l1 = ("Piste %d/%d : %s  ->  %s"):format(i, #tasks, j.tname, j.label) end
    local p = tonumber(st.progress) or 0
    if st.stage == "Séparation" then
      ui.l2 = ("Séparation (%s)... %d %%   (reste environ %s)"):format(st.device or "?", p, st.eta or "?")
    else
      ui.l2 = ("%s...  (%s)"):format(st.stage or "Démarrage", st.device or "?")
      if st.stage ~= "Écriture" then p = 0 end
    end
    ui.frac = 0.05 + 0.95 * ((i - 1) + p / 100) / math.max(#tasks, 1)
    if st.state == "done" or st.state == "error" then
      handle_results(st)
      for _, t in ipairs(tasks) do
        if not t.closed then fail_job(t, st.error or "aucun résultat du moteur") end
      end
      phase = "end"
    end
  end
end

local function draw()
  gfx.set(0.13, 0.13, 0.13); gfx.rect(0, 0, gfx.w, gfx.h, 1)
  gfx.setfont(1, "Arial", 15)
  gfx.set(1, 1, 1); gfx.x, gfx.y = 12, 10
  gfx.drawstr(ui.l1)
  gfx.set(0.75, 0.75, 0.75); gfx.x, gfx.y = 12, 32
  gfx.drawstr(ui.l2)
  local w = gfx.w - 24
  gfx.set(0.25, 0.25, 0.25); gfx.rect(12, 58, w, 12, 1)
  gfx.set(0.95, 0.55, 0.1); gfx.rect(12, 58, math.floor(w * math.max(0, math.min(1, ui.frac))), 12, 1)
  gfx.set(0.55, 0.55, 0.55); gfx.x, gfx.y = 12, 78
  gfx.drawstr("Échap ou fermer la fenêtre pour annuler")
  gfx.update()
end

local function cancel_all()
  cancelled = true
  export_abort(jobs[cur])
  if phase == "wait" then
    local st = read_status()
    kill((st and st.pid) or engine_pid)
  end
  remove_inputs()
  phase = "end"
end

local function loop()
  local ch = gfx.getchar()
  if ch == -1 or ch == 27 then
    cancel_all()
    finish()
    return
  end
  local ok, err = pcall(update)
  if not ok then
    for _, j in ipairs(jobs) do fail_job(j, err) end
    cancel_all()
    cancelled = false
  end
  if phase == "end" then
    remove_inputs()
    finish()
    return
  end
  draw()
  R.defer(loop)
end
---------------------------------------------------------------------------
-- Réglages du moteur (action lancée sans aucun item sélectionné)
---------------------------------------------------------------------------
local function engine_menu()
  local cur = current_backend()
  local gpu = detect_nvidia()
  local cur_txt = (cur == "gpu") and "GPU NVIDIA (CUDA)" or "processeur (CPU)"
  local hw_txt
  if not IS_WIN then
    hw_txt = "macOS : l'accélération Apple est utilisée automatiquement si elle est disponible."
  else
    hw_txt = gpu and ("Carte NVIDIA détectée : " .. gpu) or "Aucune carte NVIDIA détectée sur ce PC."
  end
  local other = (cur == "gpu") and "cpu" or "gpu"
  local other_txt = (other == "gpu") and "GPU NVIDIA" or "processeur (CPU)"

  local text = "Aucun item sélectionné : réglages du moteur DeBleed.\n\n" ..
    "Version installée : " .. cur_txt .. "\n" .. hw_txt .. "\n\n"
  if cur == "gpu" and IS_WIN and not gpu then
    text = text .. "Sans carte NVIDIA, la version GPU fonctionne quand même, mais sur le processeur.\n\n"
  elseif cur == "cpu" and gpu then
    text = text .. "Conseil : passe en version GPU pour une séparation beaucoup plus rapide.\n\n"
  end

  local r
  if IS_WIN then
    r = msg(text .. "Oui : passer en version " .. other_txt .. "\n" ..
      "Non : réparer (réinstaller la version actuelle)\n" ..
      "Annuler : fermer\n\n" ..
      "(Pour traiter des pistes, sélectionne d'abord leurs items puis relance l'action.)", 3)
  else
    r = msg(text .. "Oui : réparer (réinstaller le moteur)\nNon : fermer", 4)
    if r == 6 then r = 7 else r = 2 end
  end

  local mode
  if r == 6 then
    if other == "gpu" and not gpu then
      if msg("Aucune carte NVIDIA n'est détectée sur ce PC.\n\n" ..
        "Installer quand même la version GPU (environ 4 à 5 Go) ?\n" ..
        "En attendant une carte NVIDIA, elle fonctionnera sur le processeur.", 4) ~= 6 then return end
      mode = "gpu_forced"
    else
      mode = other
    end
  elseif r == 7 then
    if cur == "gpu" then mode = gpu and "gpu" or "gpu_forced" else mode = "cpu" end
  else
    return
  end
  if start_install(mode, true) then wait_install() end
end

---------------------------------------------------------------------------
-- Démarrage
---------------------------------------------------------------------------
-- Prépare les fichiers d'un item (commun aux deux modes)
local function prepare_job(it, psub, out_dir, reserved)
  it.nch       = take_channels(it.take)
  it.sr        = source_rate(it.take)
  it.subtype   = psub
  it.source    = source_file(it.take)
  local okp, baked = pcall(accessor_has_takevol, it.take, it.sr, it.nch)
  it.vol_baked = okp and baked == true
  it.base_name = sanitize(it.tname ~= "" and it.tname or it.takename)
  it.input     = join(WORK, ("in_%03d.wav"):format(#jobs + 1))
  local suffix = (it.nch == 1) and " (mono)" or ""
  local function path(label)
    return unique_path(join(out_dir, it.base_name .. " - " .. label .. suffix), ".wav", reserved)
  end
  if mode == "overheads" then
    it.label, it.outputs = "Kick, Snare, Toms, Cymbales + Reste", {}
    for _, part in ipairs(OH_PARTS) do
      it.outputs[#it.outputs + 1] = { targets = part.targets, output = path(part.name) }
    end
    it.residual = path(OH_REST)
  else
    it.label   = it.elem.disp
    it.outputs = { { targets = it.elem.targets, output = path(it.elem.disp) } }
  end
  jobs[#jobs + 1] = it
end

local function ask_quality(title, extra_caps, extra_vals)
  local q0 = R.GetExtState("DeBleed", "quality")
  if not QUALITIES[q0] then q0 = "normal" end
  local caps = { "Qualité (rapide / normal / max)" }
  local vals = { q0 }
  for k = 1, #(extra_caps or {}) do caps[#caps + 1] = extra_caps[k]; vals[#vals + 1] = extra_vals[k] end
  local ok, csv = R.GetUserInputs(title, #caps, table.concat(caps, ",") .. ",extrawidth=120", table.concat(vals, ","))
  if not ok then return nil end
  local out = {}
  for v in (csv .. ","):gmatch("([^,]*),") do out[#out + 1] = v end
  local qname = (out[1] or ""):lower():match("^%s*(.-)%s*$")
  if not QUALITIES[qname] then qname = "normal" end
  R.SetExtState("DeBleed", "quality", qname, true)
  overlap = QUALITIES[qname]
  return out
end

---------------------------------------------------------------------------
-- Démarrage : m = "mic" (un élément par micro, en nouvelle prise)
--                 "overheads" (tous les éléments, en pistes enfants)
---------------------------------------------------------------------------
function M.run(m)
  mode = (m == "overheads") and "overheads" or "mic"
  R.RecursiveCreateDirectory(D, 0)
  write_file(ENGINE, ENGINE_CODE)

  if not installed() then
    if exists(join(D, "installer_moteur.bat")) or exists(join(D, "installer_moteur.command")) then
      if not exists(ERR_MARK) and not exists(OK_MARK) then
        local r = msg("Une installation du moteur semble déjà en cours.\n\n" ..
          "Oui : attendre la fin\nNon : relancer l'installation", 3)
        if r == 2 then return end
        if r == 6 then wait_install() return end
      end
    end
    local r = msg("Le moteur de séparation n'est pas encore installé.\n\n" ..
      "Il sera téléchargé automatiquement (aucune installation de Python nécessaire) dans :\n" ..
      D .. "\n\nTaille : environ 1,5 Go (4 à 5 Go en version GPU). Durée : quelques minutes.\n\n" ..
      "Installer maintenant ?", 4)
    if r ~= 6 then return end
    local backend = choose_backend(detect_nvidia())
    if not backend then return end
    -- environnement déjà présent (installation interrompue) : on réinstalle PyTorch dans la version choisie
    if start_install(backend, exists(PY)) then wait_install() end
    return
  end

  local list = collect_items()
  if #list == 0 then engine_menu() return end
  local max_items = (mode == "overheads") and 32 or MAX_ITEMS
  if #list > max_items then msg("Maximum " .. max_items .. " items à la fois.") return end

  local out_dir = join(R.GetProjectPath(), OUT_SUBDIR)
  local reserved = {}
  local psub = project_subtype()
  format_txt = psub and ("WAV " .. SUBTYPE_TXT[psub] .. ", comme le projet")
                     or "même résolution que chaque fichier d'origine"
  R.RecursiveCreateDirectory(WORK, 0)
  R.RecursiveCreateDirectory(TMP, 0)
  R.RecursiveCreateDirectory(out_dir, 0)

  if mode == "overheads" then
    local names = {}
    for _, it in ipairs(list) do names[#names + 1] = it.tname end
    if not ask_quality("DeBleed overheads : " .. #list .. " item(s) - " .. table.concat(names, ", "):sub(1, 60)) then
      return
    end
    for _, it in ipairs(list) do prepare_job(it, psub, out_dir, reserved) end
  else
    local answers = ask(list)
    if not answers then return end
    local qname = (answers[1] or ""):lower():match("^%s*(.-)%s*$")
    if not QUALITIES[qname] then qname = "normal" end
    R.SetExtState("DeBleed", "quality", qname, true)
    overlap = QUALITIES[qname]
    for i, it in ipairs(list) do
      local key = guess_element(answers[i + 1])
      -- mémorise le choix dans la piste (proposé par défaut la prochaine fois)
      R.GetSetMediaTrackInfo_String(it.track, TRACK_KEY, key and ELEMENTS[key].disp or "-", true)
      if key then
        it.elem = ELEMENTS[key]
        prepare_job(it, psub, out_dir, reserved)
      end
    end
  end
  if #jobs == 0 then return end

  cur = 1
  R.atexit(function()
    if phase == "wait" then
      local st = read_status()
      kill((st and st.pid) or engine_pid)
    end
    if phase ~= "end" then
      export_abort(jobs[cur])
      remove_inputs()
    end
  end)
  gfx.init((mode == "overheads") and "DeBleed overheads" or "DeBleed micro", 600, 104)
  R.defer(loop)
end

return M
