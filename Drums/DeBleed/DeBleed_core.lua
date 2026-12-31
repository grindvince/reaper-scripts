-- @noindex
-- DeBleed - cœur partagé (moteur, installation, export, traitement par lot).
-- Ce fichier n'est pas une action : il est chargé par
--   « grindvince_audio_drum_debleed_mics.lua »       -> M.run("mic")
--   « grindvince_audio_drum_debleed_overheads.lua »  -> M.run("overheads")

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
# Moteur DeBleed - généré par le script REAPER "grindvince_audio_drum_debleed_mics"
# Séparation DrumSep (MDX23C) via audio-separator, en lot : le modèle n'est chargé qu'une fois.
# Pour chaque micro : rééchantillonnage en phase linéaire vers 44,1 kHz, séparation,
# retour à la fréquence d'origine, contrôle d'alignement, mono si la source est mono.
import sys, os, json, time, re, glob, threading, traceback
from math import gcd

DEFAULT_MODEL = "MDX23C-DrumSep-aufr33-jarredou.ckpt"
MODEL_SR = 44100
MAX_LAG_MS = 1.0     # recherche d'un décalage éventuel sur +/- 1 ms

# Modèle « 5 pistes » : MDX23C DrumSep de jarredou (kick, snare, toms, hh, cymbals).
# Son auteur ne le diffuse plus ; on télécharge une copie publique, acceptée seulement si son
# empreinte SHA-256 est exactement celle publiée à l'identique par deux dépôts indépendants.
M5_CKPT = "drumsep_5stems_mdx23c_jarredou.ckpt"
M5_YAML = "config_drumsep_5stems_mdx23c_jarredou.yaml"
M5_NAME = "MDX23C Model: DrumSep 5 stems by jarredou"
M5_SIZE = 437648758
M5_SHA256 = "1f8e636fb674b88a52c8399fde9a4ebe2b72b065ca07eed4e03ab1c9f0bfb2e0"
M5_URLS = [
    "https://huggingface.co/xavriley/source_separation_mirror/resolve/main/" + M5_CKPT,
    "https://media.githubusercontent.com/media/EverlastEngineering/DrumToMIDI/"
    "96d63f7faa3f6f9e218483d647a15310ef87a0e1/mdx_models/" + M5_CKPT,
]
# configuration d'origine du modèle (fichier CRLF de 1284 octets, SHA-256 d2962f43...)
M5_YAML_SHA256 = "d2962f43d6682e8ea84e77fb50a2680e4641ba1749ee95f8ea6e96bba3278944"
M5_YAML_TEXT = """audio:
  chunk_size: 523776
  dim_f: 1024
  dim_t: 1024
  hop_length: 512
  n_fft: 2048
  num_channels: 2
  sample_rate: 44100
  min_mean_abs: 0.000

model:
  act: gelu
  bottleneck_factor: 4
  growth: 128
  norm: InstanceNorm
  num_blocks_per_scale: 2
  num_channels: 128
  num_scales: 5
  num_subbands: 4
  scale:
  - 2
  - 2

training:
  batch_size: 2
  gradient_accumulation_steps: 4
  grad_clip: 0
  instruments:
  - kick
  - snare
  - toms
  - hh
  - cymbals
  lr: 1.0
  patience: 200
  reduce_factor: 0.95
  target_instrument: null
  num_epochs: 1000
  num_steps: 1533
  q: 0.95
  coarse_loss_clip: true
  ema_momentum: 0.999
  optimizer: prodigy
  other_fix: false # it's needed for checking on multisong dataset if other is actually instrumental
  use_amp: true # enable or disable usage of mixed precision (float16) - usually it must be true

loss_multistft:
  fft_sizes:
  - 2048
  hop_sizes:
  - 1024
  win_lengths:
  - 2048
  window: "hann_window"
  sample_rate: 44100
  perceptual_weighting: false
  scale: "mel"
  n_bins: 128
  w_sc: 0.0
  w_log_mag: 1.0
  w_lin_mag: 0.0
  w_phs: 0.0
  mag_distance: "L1"

inference:
  extension: flac
  batch_size: 2
  dim_t: 512
  num_overlap: 4
  normalize: false"""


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


def sha256_file(path):
    import hashlib
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def fmt_eta(sec):
    sec = max(0, int(sec))
    return "%d:%02d" % (sec // 60, sec % 60)


def download_verified(urls, dest, size, sha, st, label="modèle 5 pistes"):
    """Télécharge dest depuis la première adresse qui fournit exactement le fichier attendu."""
    import hashlib
    import requests
    part = dest + ".part"
    errors = []
    for url in urls:
        try:
            print("Telechargement :", url)
            h = hashlib.sha256()
            got, t0, last = 0, time.time(), 0.0
            with requests.get(url, stream=True, timeout=(20, 120)) as r:
                r.raise_for_status()
                with open(part, "wb") as f:
                    for chunk in r.iter_content(chunk_size=1 << 20):
                        if not chunk:
                            continue
                        f.write(chunk)
                        h.update(chunk)
                        got += len(chunk)
                        if got > size:
                            raise RuntimeError("fichier plus gros que prévu")
                        now = time.time()
                        if now - last > 1:
                            last = now
                            rate = got / max(now - t0, 0.001)
                            st.set(stage="Téléchargement", progress=int(100 * got / size),
                                   eta=fmt_eta((size - got) / max(rate, 1)))
            if got != size:
                raise RuntimeError("taille %d au lieu de %d" % (got, size))
            if h.hexdigest() != sha:
                raise RuntimeError("empreinte SHA-256 différente")
            os.replace(part, dest)
            print("Telechargement verifie (SHA-256)")
            return
        except Exception as e:
            print("Echec :", e)
            errors.append("%s : %s" % (url.split("/")[2], e))
            try:
                os.remove(part)
            except OSError:
                pass
    raise RuntimeError("%s : téléchargement impossible (%s)" % (label, " ; ".join(errors)))


def ensure_verified(path, size, sha, urls, label, st):
    """Fichier de poids téléchargé et vérifié (SHA-256) une seule fois ; ensuite reconnu par un tampon."""
    stamp = path + ".ok"

    def stamp_text():
        s = os.stat(path)
        return "%d %d %s" % (s.st_size, s.st_mtime_ns, sha)

    ok = False
    if os.path.isfile(path):
        try:
            with open(stamp, encoding="utf-8") as f:
                ok = f.read().strip() == stamp_text()
        except OSError:
            ok = False
        if not ok and os.path.getsize(path) == size:
            st.set(stage="Vérification du " + label)
            ok = sha256_file(path) == sha
    if not ok:
        st.set(stage="Téléchargement", progress=0, eta="?")
        download_verified(urls, path, size, sha, st, label)
    with open(stamp, "w", encoding="utf-8") as f:
        f.write(stamp_text())


def ensure_model5(models_dir, st):
    """Met en place le modèle 5 pistes (téléchargé et vérifié une seule fois) et sa configuration."""
    import hashlib
    os.makedirs(models_dir, exist_ok=True)
    ckpt = os.path.join(models_dir, M5_CKPT)
    ensure_verified(ckpt, M5_SIZE, M5_SHA256, M5_URLS, "modèle 5 pistes", st)
    data = M5_YAML_TEXT.replace("\n", "\r\n").encode("utf-8")
    if hashlib.sha256(data).hexdigest() != M5_YAML_SHA256:
        raise RuntimeError("configuration du modèle 5 pistes altérée")
    yp = os.path.join(models_dir, M5_YAML)
    try:
        with open(yp, "rb") as f:
            same = f.read() == data
    except OSError:
        same = False
    if not same:
        with open(yp, "wb") as f:
            f.write(data)


def register_model5(sep):
    """audio-separator ne connaît que les modèles de sa liste : on y ajoute le 5 pistes (fichiers déjà en place)."""
    orig = sep.list_supported_model_files

    def patched():
        d = orig()
        d.setdefault("MDXC", {})[M5_NAME] = {
            "filename": M5_CKPT, "scores": {}, "stems": ["kick", "snare", "toms", "hh", "cymbals"],
            "target_stem": None, "download_files": [M5_CKPT, M5_YAML]}
        return d

    sep.list_supported_model_files = patched


# Modèle « HTRoFormer » de Sucial (kick, snare, hihat, tom, cymbal, other) : architecture hybride
# (branche spectrale BS-RoFormer + petit U-Net temporel), que audio-separator ne sait pas charger.
# Poids et code du modèle sont téléchargés au premier usage depuis Hugging Face, figés sur une version
# précise du dépôt, et acceptés seulement si leurs empreintes sont les bonnes (SHA-256 des poids,
# empreinte git de chaque fichier de code). L'auteur en réserve l'usage au non commercial.
HT_REV = "717af2bab57222c354545bea8772961a4ade345b"
HT_BASE = "https://huggingface.co/Sucial/drumsep-ht-roformer/resolve/" + HT_REV + "/"
HT_DIR = "ht_roformer"
HT_CKPT = "drumsep_ht_roformer.ckpt"
HT_SIZE = 746878931
HT_SHA256 = "23e34eaffef9960df0ab7269aa219a80ddbd3acabf68c1cd868337dbe918b96f"
HT_CODE = [   # (chemin dans le dépôt, taille, empreinte git)
    ("infer/bs_roformer/__init__.py", 580, "8ff6f879fdd08eb8684685f063a753c050d5afc9"),
    ("infer/bs_roformer/attend.py", 1292, "589535b97d1e8ae72263a4b0cba2bc7768cb6c60"),
    ("infer/bs_roformer/bs_roformer.py", 6873, "f0fbfffe8229ecfb09989fc7b0743c9288bdd54a"),
    ("infer/bs_roformer/ht_roformer.py", 15637, "c83a4634b7ddc05054437a53a11c89e05abfa78f"),
]
HT_STEMS = ("kick", "snare", "hihat", "tom", "cymbal", "other")   # ordre de sortie du modèle
HT_CHUNK = 266240    # 260 x 1024 échantillons (environ 6 s), comme le script d'inférence de l'auteur


def git_blob_sha1(data):
    import hashlib
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def ensure_ht(models_dir, st):
    """Met en place HTRoFormer (code + poids, vérifiés). Renvoie (fichier des poids, dossier du code)."""
    import requests
    base = os.path.join(models_dir, HT_DIR)
    code = os.path.join(base, "code")
    for rel, size, oid in HT_CODE:
        dest = os.path.join(code, *rel.split("/")[1:])          # code/bs_roformer/...
        try:
            with open(dest, "rb") as f:
                if git_blob_sha1(f.read()) == oid:
                    continue
        except OSError:
            pass
        st.set(stage="Téléchargement du code HTRoFormer")
        print("Telechargement :", HT_BASE + rel)
        r = requests.get(HT_BASE + rel, timeout=(20, 60))
        r.raise_for_status()
        data = r.content
        if len(data) != size or git_blob_sha1(data) != oid:
            raise RuntimeError("HTRoFormer : %s n'est pas la version attendue (empreinte différente)" % rel)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb") as f:
            f.write(data)
    ckpt = os.path.join(base, HT_CKPT)
    ensure_verified(ckpt, HT_SIZE, HT_SHA256, [HT_BASE + HT_CKPT], "modèle HTRoFormer", st)
    return ckpt, code


class HTSeparator:
    """Remplace le Separator d'audio-separator pour HTRoFormer : separate() écrit « <nom>_(<stem>).wav »."""

    def __init__(self, models_dir, out_dir, overlap, st):
        import torch
        ckpt, code = ensure_ht(models_dir, st)
        st.set(stage="Chargement du modèle", progress=0)
        # le code du modèle se nomme « bs_roformer » : on charge toujours la copie vérifiée
        for k in [k for k in sys.modules if k == "bs_roformer" or k.startswith("bs_roformer.")]:
            del sys.modules[k]
        sys.path.insert(0, code)
        from bs_roformer.ht_roformer import HybridTransformerRoFormer
        if torch.cuda.is_available():
            dev = "cuda"
        elif getattr(torch.backends, "mps", None) is not None and torch.backends.mps.is_available():
            dev = "mps"
        else:
            dev = "cpu"
        model = HybridTransformerRoFormer()
        try:
            sd = torch.load(ckpt, map_location="cpu", weights_only=True)
        except Exception as e:
            print("HTRoFormer : chargement restreint impossible (%s) ; fichier verifie par SHA-256, chargement complet" % e)
            sd = torch.load(ckpt, map_location="cpu", weights_only=False)
        if isinstance(sd, dict) and isinstance(sd.get("state_dict"), dict):
            sd = sd["state_dict"]
        model.load_state_dict(sd)
        self.torch = torch
        self.device = torch.device(dev)
        self.model = model.to(self.device).eval()
        self.out_dir, self.st = out_dir, st
        # qualité : Normal = réglage de l'auteur (2 passages par échantillon), Rapide = 1, Max = 4
        self.overlap = max(1, int(overlap or 4) // 2)
        print("HTRoFormer :", dev, "- recouvrement", self.overlap)

    def separate(self, path):
        import numpy as np
        import soundfile as sf
        torch = self.torch
        x, sr = sf.read(path, dtype="float32", always_2d=True)       # déjà à 44,1 kHz
        nch = x.shape[1]
        w = x[:, :2] if nch >= 2 else np.repeat(x, 2, axis=1)       # le modèle travaille en stéréo
        wav = torch.from_numpy(np.ascontiguousarray(w.T))           # (2, T)
        n = wav.shape[1]
        size = HT_CHUNK
        # morceaux de 6 s fondus entre eux (comme le script de l'auteur) ; en Rapide, 10 % de recouvrement
        step = size // self.overlap if self.overlap >= 2 else size - size // 10
        fade = min(size // 10, size - step)
        if n <= size:
            starts = [0]
        else:
            starts = list(range(0, n - size + 1, step))
            if starts[-1] != n - size:
                starts.append(n - size)
        total = max(starts[-1] + size, n)
        if total > n:
            wav = torch.nn.functional.pad(wav, (0, total - n))
        result = torch.zeros(len(HT_STEMS), 2, total)
        counter = torch.zeros(total)
        ramp = torch.linspace(0.0, 1.0, fade) if fade > 0 else None
        t0, last = time.time(), 0.0
        with torch.inference_mode():
            for k, s in enumerate(starts):
                out = self.model(wav[:, s:s + size].unsqueeze(0).to(self.device))[0].float().cpu()   # (6, 2, size)
                wgt = torch.ones(size)
                if ramp is not None:
                    if s > 0:
                        wgt[:fade] = ramp
                    if s + size < total:
                        wgt[-fade:] = ramp.flip(0)
                result[:, :, s:s + size] += out * wgt
                counter[s:s + size] += wgt
                now = time.time()
                if now - last > 1 or k + 1 == len(starts):
                    last = now
                    per = (now - t0) / (k + 1)
                    self.st.set(progress=int(100 * (k + 1) / len(starts)),
                                eta=fmt_eta(per * (len(starts) - k - 1)))
        y = (result / counter.clamp_min(1e-8))[..., :n].numpy()     # (6, 2, T)
        base = os.path.splitext(os.path.basename(path))[0]
        files = []
        for i, stem in enumerate(HT_STEMS):
            ys = y[i].T
            if nch == 1:
                ys = ys.mean(axis=1, keepdims=True)
            p = os.path.join(self.out_dir, "%s_(%s).wav" % (base, stem))
            sf.write(p, ys, MODEL_SR, subtype="FLOAT")
            files.append(p)
        return files


class ConsoleStatus:
    """Progression affichée dans la fenêtre d'installation (à la place du fichier d'état de REAPER)."""
    def __init__(self):
        self.last = -10

    def set(self, **kw):
        p = kw.get("progress")
        if kw.get("stage") == "Téléchargement" and isinstance(p, int) and p >= self.last + 10:
            self.last = p - p % 10
            print("  %d %%  (reste environ %s)" % (p, kw.get("eta", "?")))
            sys.stdout.flush()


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
    # modèle par défaut DrumSep 5 stems : téléchargé dès l'installation (sinon au premier usage)
    try:
        print("Modele DrumSep 5 stems (438 Mo)...")
        ensure_model5(models, ConsoleStatus())
        print("Modele DrumSep 5 stems : OK")
    except Exception as e:
        print("Modele DrumSep 5 stems non telecharge (il le sera au premier usage) :", e)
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


# ---------------------------------------------------------------- porte guidée par l'IA

def lowpass_zp(x, sr, fc):
    """Passe-bas à phase nulle (aller-retour) : aucun décalage, et x - lowpass(x) = passe-haut complémentaire."""
    from scipy.signal import butter, sosfiltfilt
    fc = min(float(fc), 0.45 * sr)
    sos = butter(2, fc / (sr / 2.0), btype="low", output="sos")
    return sosfiltfilt(sos, x, axis=0)


def env_db(sig, sr, env_ms):
    """Enveloppe d'énergie lissée aller-retour (aucun retard), en dB."""
    import numpy as np
    from scipy.signal import lfilter
    a = np.exp(-1.0 / (max(float(env_ms), 0.1) * 1e-3 * sr))
    e = lfilter([1 - a], [1, -a], sig.astype("float64") ** 2)
    e = lfilter([1 - a], [1, -a], e[::-1])[::-1]
    return 10.0 * np.log10(np.maximum(e, 1e-20))


def gate_levels(dk, dx, ons, others, sr):
    """Niveaux sur une enveloppe de clé dk (et de l'original dx) : crête de chaque coup, référence (médiane des
    coups à moins de 10 dB du plus fort) et résidu de repisse (niveau de la clé juste après les coups des AUTRES
    éléments, quand l'IA les a retirés : au moins 6 dB de plus que sur l'élément lui-même ; 80e centile)."""
    import numpy as np
    n = len(dk)
    look, w20 = max(1, int(0.03 * sr)), int(0.02 * sr)
    pkp = np.array([o + int(np.argmax(dk[o:min(n, o + look)])) for o in ons], dtype=np.int64)
    pk = dk[pkp]
    strong = pk >= pk.max() - 10.0                         # coups forts : l'élément domine sa propre piste IA
    ref = float(np.median(pk[strong]))
    # ce que l'IA retire d'habitude sur l'élément (souvent ~0 dB) : la repisse, c'est au moins 6 dB de plus
    base = float(np.median([float(dx[o:min(n, o + w20)].max()) - float(dk[o:min(n, o + w20)].max())
                            for o in np.asarray(ons)[strong]]))
    r = []
    for o in others:
        kr = float(dk[o:min(n, o + w20)].max())
        if float(dx[o:min(n, o + w20)].max()) - kr >= base + 6.0:
            r.append(kr)
    residual = float(np.percentile(r, 80)) if len(r) >= 4 else None
    return pkp, pk, ref, residual, base


def gate_gain(key, sr, p, orig, band_hz=0):
    """Porte en sidechain sur l'élément isolé par l'IA (key, mono) : gain 0..1 à appliquer au son d'origine.
    - coups : même détecteur que le rendu Spike, sur la clé pleine bande ; un vrai coup est un endroit où l'IA
      garde le niveau d'origine comme sur les coups forts ; il ouvre la porte s'il monte à moins de « onset_db » des coups
      forts et nettement au-dessus de la repisse ;
    - fermeture au premier des deux : la clé passe sous un seuil placé automatiquement juste au-dessus du résidu
      de repisse laissé par l'IA (borné entre 12 dB et « tail_db » sous les coups forts), ou la queue ne domine
      plus ce que capte le micro (elle passe à plus de « mask_db » sous l'original : couverte par la repisse,
      on ne l'entend plus) ; puis hold et release courts ;
    - band_hz > 0 (rendu hybride) : la fermeture suit les aigus de la clé (au-dessus de band_hz) : les aigus
      d'origine ne restent ouverts que tant que l'élément a lui-même des aigus (attaque, timbre), pas pendant sa queue grave ;
    - pré-ouverture (attack_ms) : rien n'est coupé de l'attaque (traitement hors temps réel).
    Renvoie (gain, part du temps ouverte, seuil de fermeture en dB sous les coups forts)."""
    import numpy as np
    n = len(key)
    floor = 10.0 ** (-float(p.get("range_db", 60)) / 20.0)
    closed = (np.full(n, floor), 0.0, 0.0)
    env_ms = float(p.get("env_ms", 5))
    tail = float(p.get("tail_db", 35))
    margin = float(p.get("margin_db", 6))
    dkf = env_db(key, sr, env_ms)
    if float(dkf.max()) < -100:
        return closed
    # coups candidats sans la confirmation par les aigus : la porte gère elle-même les queues (seuil, repisse)
    hits = detect_hits(key, sr, dict(p, spike_conf_hz=0))
    if not hits:
        return closed
    cand = np.array([o for o, _ in hits], dtype=np.int64)
    dxf = env_db(orig, sr, env_ms)
    # vrai coup de l'élément : l'IA garde le niveau d'origine comme sur les coups forts (à 6 dB près) ;
    # sinon c'est un reste de repisse laissé par l'IA, qui sert à mesurer le résidu
    w20 = int(0.02 * sr)
    kpk = np.array([float(dkf[o:min(n, o + w20)].max()) for o in cand])
    removed = np.array([float(dxf[o:min(n, o + w20)].max()) for o in cand]) - kpk
    lim = float(np.median(removed[kpk >= kpk.max() - 10.0])) + 6.0
    ons = cand[removed < lim]
    if len(ons) == 0:
        return closed
    others = list(cand[removed >= lim])
    oh = detect_hits(orig, sr, {"onset_db": 50, "spike_rise_db": 6, "spike_gap_ms": 20,
                                "spike_hp_hz": 150, "spike_win_ms": 5})
    tol = int(0.012 * sr)
    for o, _ in oh:                                        # coups de l'original qui ne sont pas l'élément
        j = int(np.searchsorted(cand, o))
        if not ((j < len(cand) and cand[j] - o <= tol) or (j > 0 and o - cand[j - 1] <= tol)):
            others.append(o)
    others.sort()

    def thresholds(ref, residual):
        t_close = ref - tail if residual is None else residual + margin
        t_close = min(max(t_close, ref - tail), ref - 12.0)
        res_floor = (residual if residual is not None else ref - tail - margin) + 3.0
        return t_close, res_floor

    # acceptation des coups : pleine bande (la plus fiable)
    pkp, pk, ref, residual, base = gate_levels(dkf, dxf, ons, others, sr)
    t_close_f, res_floor_f = thresholds(ref, residual)
    t_hit = max(ref - float(p.get("onset_db", 30)), res_floor_f + 5.0)
    ok = pk >= t_hit
    if not ok.any():
        return closed
    ons = ons[ok]
    depth = ref - t_close_f
    # fermeture : pleine bande (porte) ou aigus de la clé (hybride)
    if band_hz and band_hz > 0:
        from scipy.signal import butter, sosfiltfilt
        sos = butter(2, min(float(band_hz), 0.45 * sr) / (sr / 2.0), btype="high", output="sos")
        dk = env_db(sosfiltfilt(sos, key.astype("float64")), sr, env_ms)
        dx = env_db(sosfiltfilt(sos, orig.astype("float64")), sr, env_ms)
        pkp, pk, ref_c, residual_c, _ = gate_levels(dk, dx, ons, others, sr)
        t_close, res_floor = thresholds(ref_c, residual_c)
        depth = ref_c - t_close
    else:
        dk, dx = dkf, dxf
        pkp, pk = pkp[ok], pk[ok]
        t_close, res_floor = t_close_f, res_floor_f
    # part de l'élément dans ce que capte le micro à chaque instant (0 dB : l'élément seul ; corrigé du gain de
    # l'IA sur l'élément, mesuré en pleine bande sur les coups forts). Sous -mask_db, la queue est couverte par
    # la repisse, on ne l'entend plus : on ferme.
    useful = (dk - dx + base) > -float(p.get("mask_db", 6))
    is_open = (dkf > max(t_close_f + 6.0, t_hit)) & (dk > t_close + 6.0) & useful   # coup non détecté mais net
    for i in range(len(ons)):
        stop = int(ons[i + 1]) if i + 1 < len(ons) else n
        c = max(min(t_close, float(pk[i]) - 10.0), res_floor)
        start = max(int(pkp[i]), int(ons[i]))
        below = np.flatnonzero((dk[start:stop] < c) | ~useful[start:stop]) if stop > start else np.array([0])
        end = start + (int(below[0]) if len(below) else stop - start)
        is_open[ons[i]:max(end, int(ons[i]) + 1)] = True
    idx = np.arange(n)
    last = np.maximum.accumulate(np.where(is_open, idx, -1))
    since = np.where(last >= 0, idx - last, np.inf)        # temps depuis la dernière ouverture
    nxt = np.where(is_open, idx, 4 * n)
    nxt = np.minimum.accumulate(nxt[::-1])[::-1]
    until = (nxt - idx).astype("float64")                  # temps avant la prochaine ouverture
    hold = float(p.get("hold_ms", 15)) * 1e-3 * sr
    rel = max(float(p.get("release_ms", 40)) * 1e-3 * sr, 1.0)
    with np.errstate(over="ignore", invalid="ignore"):
        g_rel = np.where(since <= hold, 1.0, np.exp(-(since - hold) / rel))
    att = max(float(p.get("attack_ms", 2)) * 1e-3 * sr, 1.0)
    g_att = np.clip(1.0 - until / att, 0.0, 1.0)
    g = np.nan_to_num(np.maximum(g_rel, g_att))
    return floor + (1.0 - floor) * g, float(np.mean(g > 0.5)), depth


LAST_INFO = ""   # dernier indice d'attaque retenu par detect_hits (pour le journal)


def conf_split(jumps):
    """Sauts d'attaque des candidats : deux familles (remontées / vrais coups), séparées par la méthode d'Otsu.
    Renvoie (moyenne basse, moyenne haute) si les deux familles sont nettement séparées (au moins 12 dB entre
    elles, au moins 3 candidats et 1 % dans la famille haute : quelques coups de tom parmi beaucoup de
    remontées comptent), sinon None (une seule famille, ou trop peu de candidats)."""
    import numpy as np
    j = np.sort(np.clip(np.asarray(jumps, dtype="float64"), -20.0, 60.0))
    n = len(j)
    if n < 12:
        return None
    cs = np.cumsum(j)
    k = np.arange(1, n)
    w1 = k / float(n)
    m1 = cs[:-1] / k
    m2 = (cs[-1] - cs[:-1]) / (n - k)
    best = int(np.argmax(w1 * (1.0 - w1) * (m2 - m1) ** 2))
    lo, hi, wlo = float(m1[best]), float(m2[best]), float(w1[best])
    if hi - lo < 12.0 or wlo < 0.05 or wlo > 0.99 or n - best - 1 < 3:
        return None
    return lo, hi


def detect_hits(key, sr, p, others=None):
    """Coups de l'élément isolé : liste de (échantillon de départ, niveau crête).
    - passe-haut à phase nulle (« spike_hp_hz ») avant toute détection : retire le corps grave qui s'étale
      d'un coup à l'autre (roulements, doubles grosses caisses) et garde l'attaque, sans décalage dans le temps ;
    - enveloppe : énergie lissée sur 0,5 ms puis crête glissante sur « spike_win_ms » (5 ms pour les fûts :
      suit les roulements serrés ; 12 ms pour les cymbales) ;
    - un nouveau coup = montée d'au moins « spike_rise_db » en 4 ms, à moins de « onset_db » du coup le plus fort,
      au moins « spike_gap_ms » après le précédent ;
    - départ précis à l'échantillon : premier point où le signal filtré dépasse le niveau des 6 ms précédentes
      de 30 % de la hauteur du nouveau coup ; la crête (dynamique du spike) est lue sur le signal filtré ;
    - 20 ms de silence ajoutés devant : un coup pile au début de l'item (item coupé juste avant) est détecté ;
    - fûts : confirmation de l'attaque (saut d'énergie des aigus, ou de la bande si les aigus ne suffisent pas),
      seuil adapté à la piste : les remontées de la résonance dans la queue ne sont plus prises pour des coups ;
    - others : départs des autres fûts du même micro (séparés par l'IA), contre la vibration par sympathie."""
    import numpy as np
    from scipy import ndimage
    from scipy.signal import butter, sosfiltfilt, lfilter
    pad = int(0.02 * sr)
    k = np.concatenate([np.zeros(pad), key.astype("float64")])
    hp = float(p.get("spike_hp_hz", 0) or 0)
    if hp > 0:
        sos = butter(2, min(hp, 0.45 * sr) / (sr / 2.0), btype="high", output="sos")
        k = sosfiltfilt(sos, k)
    n = len(k)
    ak = np.abs(k)
    a = np.exp(-1.0 / (0.0005 * sr))
    rms = np.sqrt(np.maximum(lfilter([1.0 - a], [1.0, -a], k * k), 0.0))
    S = max(3, int(float(p.get("spike_win_ms", 12) or 12) * 1e-3 * sr))
    env = ndimage.maximum_filter1d(rms, size=S, origin=(S - 1) // 2)  # crête sur la fenêtre passée
    db = 20.0 * np.log10(np.maximum(env, 1e-10))
    top = float(db.max())
    if top < -100:
        return []
    w = max(1, int(0.004 * sr))
    rise = np.zeros(n)
    rise[w:] = db[w:] - db[:-w]
    cand = np.flatnonzero((rise > float(p.get("spike_rise_db", 6))) & (db > top - float(p.get("onset_db", 40))))
    if len(cand) == 0:
        return []
    gap = int(float(p.get("spike_gap_ms", 30)) * 1e-3 * sr)
    starts = cand[np.concatenate([[True], np.diff(cand) > w])]      # début de chaque montée
    look = int(0.02 * sr)
    pre_n = int(0.006 * sr)
    # 1er passage : chaque montée donne un départ précis et une crête
    cands = []
    for st in starts:
        a0 = max(0, st - w)
        pre = ak[max(0, a0 - pre_n):a0]
        tail = float(pre.max()) if len(pre) else 0.0               # niveau juste avant la montée
        seg = ak[a0:min(n, st + look)]
        if len(seg) == 0:
            continue
        pk_i = int(np.argmax(seg))
        pk = float(seg[pk_i])
        if pk <= tail:
            continue
        above = np.flatnonzero(seg[:pk_i + 1] >= tail + 0.3 * (pk - tail))
        cands.append((a0 + (int(above[0]) if len(above) else pk_i), pk))
    # Confirmation de l'attaque (« spike_conf_hz ») : un vrai coup = attaque (baguette, batte) ; une remontée de
    # la résonance (modes du fût qui battent, 2e grande oscillation du fût juste après l'attaque, piste IA qui
    # « pompe ») n'en est pas une. Deux indices, mesurés sur chaque candidat :
    #   aigus : énergie au-dessus de spike_conf_hz, 2 ms après le départ / 3 ms avant (le plus sûr) ;
    #   bande : énergie de la bande détectée (au-dessus de spike_hp_hz), 5 ms après / 10 ms avant ; il sert
    #           quand les aigus ne séparent pas les familles (caisse claire dessous : le timbre frise en continu).
    # Seuil adapté à la piste : au tiers de l'écart entre la famille des remontées et celle des vrais coups.
    global LAST_INFO
    LAST_INFO = ""
    conf_hz = float(p.get("spike_conf_hz", 0) or 0)
    jumps, thr, near_thr, lvl_floor, by_band = None, 0.0, 0.0, 0.0, False
    if conf_hz > 0 and cands:
        base = float(p.get("spike_conf_db", 4))
        sos_h = butter(2, min(conf_hz, 0.45 * sr) / (sr / 2.0), btype="high", output="sos")
        kh2 = sosfiltfilt(sos_h, k) ** 2
        kl2 = k * k
        c2, c3, c5, c10, c05 = (max(1, int(x * sr)) for x in (0.002, 0.003, 0.005, 0.010, 0.0005))

        def jump(e2, onset, after, before):
            ea = float(np.mean(e2[onset:min(n, onset + after)])) if onset < n else 0.0
            b0, b1 = max(0, onset - before), max(0, onset - c05)
            eb = float(np.mean(e2[b0:b1])) if b1 > b0 else 0.0
            return 10.0 * np.log10((ea + 1e-20) / (eb + 1e-20))
        h_top = 10.0 * np.log10(max(float(ndimage.maximum_filter1d(kh2, size=max(3, c2)).max()), 1e-20))
        h_ok = h_top >= 20.0 * np.log10(max(float(rms.max()), 1e-10)) - 45.0   # la piste a des aigus
        h_floor = h_top - float(p.get("onset_db", 40)) - 10.0
        jh, jl = [], []
        for onset, _ in cands:
            e_h = float(np.mean(kh2[onset:min(n, onset + c2)])) if onset < n else 0.0
            jh.append(jump(kh2, onset, c2, c3) if h_ok and 10.0 * np.log10(e_h + 1e-20) >= h_floor else -99.0)
            jl.append(jump(kl2, onset, c5, c10))
        jh, jl = np.array(jh), np.array(jl)
        # familles mesurées sur les candidats espacés de l'écart minimal (comme le serait la détection seule)
        prov, lp = [], -10 * gap
        for i, (onset, _) in enumerate(cands):
            if onset - lp >= gap:
                prov.append(i)
                lp = onset
        jhp = jh[prov]
        jhv = jhp[jhp > -90.0]
        sh = conf_split(jhv)
        # sans deux familles dans les aigus : soit presque tous les candidats ont une attaque nette (roulement,
        # doubles : seuil fixe), soit les aigus ne marquent pas les coups (caisse claire dessous) : indice « bande »
        clear = len(jhv) > 0 and float(np.mean(jhv >= base)) >= 0.5
        sl = conf_split(jl[prov]) if (sh is None and not clear) else None
        if sh is not None:
            jumps, thr = jh, min(max(base, sh[0] + 0.35 * (sh[1] - sh[0])), 12.0)
            LAST_INFO = "attaque par les aigus, seuil %.1f dB" % thr
        elif sl is not None:
            jumps, thr, by_band = jl, min(max(base, sl[0] + 0.35 * (sl[1] - sl[0])), 15.0), True
            # indice moins précis : on écarte aussi ce qui est à plus de 15 dB sous les coups forts (le timbre
            # qui frise sous un autre élément ressemble à une ghost note)
            lvl_floor = float(np.percentile([pk for _, pk in cands], 90)) * 10.0 ** (-15.0 / 20.0)
            LAST_INFO = "attaque par la bande, seuil %.1f dB" % thr
        elif h_ok:
            jumps, thr = jh, base
            LAST_INFO = "attaque par les aigus, seuil fixe %.1f dB" % thr
        near_thr = max(thr, base + 4.0)
    # 2e passage : écart minimal entre deux coups ; dans les 10 ms qui suivent l'écart minimal, là où tombent
    # les doubles détections (2e grande oscillation du fût), il faut au moins le seuil fixe + 4 dB
    hits, last = [], -10 * gap
    for i, (onset, pk) in enumerate(cands):
        if onset - last < gap:                                     # même coup détecté deux fois
            continue
        if jumps is not None:
            need = near_thr if onset - last < gap + int(0.010 * sr) else thr
            if jumps[i] < need or pk < lvl_floor:
                continue                                           # remontée de la queue, pas un coup
        hits.append((max(0, onset - pad), pk))
        last = onset
    floor_db = float(p.get("spike_floor_db", 0) or 0)
    if floor_db > 0 and hits:
        # plancher de niveau : sur un micro de tom, les coups du tom voisin arrivent par la repisse (l'IA range
        # tous les toms ensemble) bien plus bas que les coups du tom du micro
        lim = float(np.percentile([pk for _, pk in hits], 90)) * 10.0 ** (-floor_db / 20.0)
        hits = [(o, pk) for o, pk in hits if pk >= lim]
    weak_db = float(p.get("spike_weak_db", 0) or 0)
    if by_band and others is not None and len(others) and weak_db > 0 and len(hits) >= 4:
        # vibration par sympathie (timbre de la caisse claire qui frise quand la grosse caisse ou un tom frappe) :
        # un coup faible (plus de « spike_weak_db » sous les coups forts) qui tombe avec un coup d'un autre fût
        # du même micro (à 12 ms près) n'est pas un coup de l'élément. Seulement avec l'indice « bande » (caisse
        # dessous) : avec les aigus, l'attaque de la baguette suffit, et l'IA laisse parfois un peu de l'attaque
        # de la caisse dans la piste des autres fûts (un vrai coup faible serait alors écarté)
        lim = float(np.percentile([pk for _, pk in hits], 90)) * 10.0 ** (-weak_db / 20.0)
        oth = np.sort(np.asarray(others, dtype=np.int64))
        tol = int(0.012 * sr)
        kept = []
        for o, pk in hits:
            if pk < lim:
                j = int(np.searchsorted(oth, o))
                if (j < len(oth) and oth[j] - o <= tol) or (j > 0 and o - oth[j - 1] <= tol):
                    continue
            kept.append((o, pk))
        hits = kept
    return hits


def spike_track(hits, n, sr):
    """Impulsions brèves (0,5 ms) au départ de chaque coup ; amplitude proportionnelle à la crête du coup,
    le coup le plus fort à -1 dBFS : la dynamique est conservée pour une porte ou un déclencheur (Trigger 2)."""
    import numpy as np
    y = np.zeros(n, dtype="float32")
    if not hits:
        return y
    ref = max(pk for _, pk in hits)
    L = max(2, int(0.0005 * sr))
    pulse = np.sin(np.pi * np.arange(L) / L).astype("float32")
    for onset, pk in hits:
        m = min(L, n - onset)
        if m > 0:
            y[onset:onset + m] += pulse[:m] * (0.891 * pk / ref)
    return y


def write_midi_hits(path, hits, sr):
    """Coups pour la piste MIDI : une ligne « départ en secondes, vélocité » par coup. La vélocité suit la
    courbe standard des samplers (niveau = 40·log10(v/127) dB) : rejouée, la note retrouve la dynamique
    enregistrée. Référence = coups forts (98e centile), pour qu'un coup isolé hors norme n'écrase pas les autres."""
    import numpy as np
    lines = []
    if hits:
        pks = np.array([pk for _, pk in hits], dtype="float64")
        ref = float(np.percentile(pks, 98)) if len(pks) >= 20 else float(pks.max())
        for onset, pk in hits:
            v = int(round(127.0 * min(1.0, pk / max(ref, 1e-12)) ** 0.5))
            lines.append("%.6f %d" % (onset / float(sr), max(1, min(127, v))))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + ("\n" if lines else ""))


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
        if not picked and set(o["targets"]) & {"ride", "crash"}:
            # modèle 5 pistes : ride et crash sortent ensemble (« cymbals »)
            picked = [p for c, p in stems if c == "cymbals"]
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
    render = t.get("render") or "ia"
    open_pct, nhits, depth, nmidi = -1, -1, 0, -1
    hits = None
    if len(ys) == 1 and (t.get("spike") or t.get("midi")):
        # coups détectés sur l'élément isolé par l'IA (avant tout rendu) : servent au Spike et au MIDI ;
        # les autres fûts du même micro (grosse caisse, caisse claire, toms) servent contre la vibration par sympathie
        targets = set(t["outputs"][0]["targets"])
        drums = [p_ for c, p_ in stems if c in ("kick", "snare", "toms") and c not in targets]
        others = None
        if drums:
            other = None
            for p_ in drums:
                other = load(p_).copy() if other is None else other + load(p_)
            if lag:
                other = shift(other, lag)
            others = [o for o, _ in detect_hits(other.mean(axis=1), sr, {"onset_db": 40, "spike_rise_db": 6,
                                                "spike_gap_ms": 20, "spike_hp_hz": 150, "spike_win_ms": 5})]
        hits = detect_hits(ys[0].mean(axis=1), sr, t.get("gate") or {}, others)
        print("Piste %d : coups, %s" % (i, LAST_INFO or "sans confirmation"))
    if t.get("midi") and hits is not None:
        write_midi_hits(t["midi"], hits, sr)
        nmidi = len(hits)
        print("Piste %d : piste MIDI, %d notes" % (i, nmidi))
    if render in ("hybride", "porte") and len(ys) == 1:
        fc = float(t.get("xover") or 1500)
        g, opened, depth = gate_gain(ys[0].mean(axis=1), sr, t.get("gate") or {}, x.mean(axis=1),
                                     fc if render == "hybride" else 0)
        open_pct = int(round(100 * opened))
        if render == "porte":
            # 100 % porte : le son d'origine, ouvert et fermé par l'élément isolé
            ys[0] = (x * g[:, None]).astype("float32")
        else:
            # hybride : graves/médiums de l'IA + aigus d'origine, ouverts tant que l'élément a des aigus
            ys[0] = (lowpass_zp(ys[0], sr, fc) + g[:, None] * (x - lowpass_zp(x, sr, fc))).astype("float32")
        print("Piste %d : rendu %s, porte ouverte %d %% du temps, seuil auto %.0f dB sous les coups forts"
              % (i, render, open_pct, depth))
    subtype = output_subtype(t)
    clipped = 0
    if t.get("spike") and hits is not None:
        # option Spike : une impulsion par coup, dans son propre fichier (piste « <nom> - Spike »)
        nhits = len(hits)
        clipped |= write_audio(t["spike"], spike_track(hits, n, sr), sr, subtype)
        print("Piste %d : piste spike, %d coups detectes" % (i, nhits))
    # rendu « none » : pas de nouvelle prise (seulement Spike et/ou MIDI)
    outs = [] if render == "none" else list(zip([o["output"] for o in t["outputs"]], ys))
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
    return "%d|%d|%d|%d|%d|%d|%d" % (lag, 1 if verified else 0, clipped, open_pct, nhits, int(round(depth)), nmidi)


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
        model = str(job.get("model") or "6")
        if model == "ht":
            print("Modele : HTRoFormer (Sucial), version", HT_REV)
            sep = HTSeparator(job["models_dir"], tmp, job.get("overlap"), st)
        else:
            sep = make_separator(job["models_dir"], tmp, job.get("overlap"))
            if model == "5":
                ensure_model5(job["models_dir"], st)
                register_model5(sep)
                name = M5_CKPT
            else:
                name = chosen_model(job["models_dir"])
            print("Modele :", name)
            st.set(stage="Chargement du modèle", progress=0)
            sep.load_model(model_filename=name)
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
      "Oui : version GPU (recommandé : beaucoup plus rapide, environ 4,5 à 5,5 Go)\n" ..
      "Non : version processeur / CPU (environ 2 Go)\n" ..
      "Annuler : ne rien installer", 3)
    if r == 6 then return "gpu" elseif r == 7 then return "cpu" end
    return nil
  end
  local r = msg("Aucune carte graphique NVIDIA détectée sur ce PC.\n\n" ..
    "Oui : version processeur / CPU (recommandé, environ 2 Go)\n" ..
    "Non : version GPU NVIDIA quand même (pour une carte installée plus tard, environ 4,5 à 5,5 Go ;\n" ..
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

local RENDER_KEY = "P_EXT:DeBleed_render" -- rendu mémorisé dans chaque piste du projet

-- Rendus du mode micro (nouvelle prise sur l'item ; recliquer sur le rendu actif le désactive : pas de prise)
--   ia      : l'élément isolé par l'IA seul
--   hybride : graves/médiums de l'IA + aigus d'origine, ouverts seulement sur les coups
--   porte   : le son d'origine sur tout le spectre, ouvert et fermé par l'élément isolé
--   none    : pas de nouvelle prise
-- Options, indépendantes du rendu :
--   Spike : une piste « Spike » sous la piste : une impulsion par coup (dynamique conservée),
--           envoyée sur les entrées 3/4 de la piste pour piloter une porte ou un déclencheur en sidechain
--   MIDI  : une piste « MIDI » sous la piste : une note par coup (voir plus bas)
local RENDERS = { { key = "ia", txt = "DeBleed" }, { key = "hybride", txt = "Hybride" }, { key = "porte", txt = "Porte" } }
local RENDER_TXT = { ia = "DeBleed", hybride = "Hybride", porte = "Porte", none = "sans rendu" }
local SPIKE_KEY = "P_EXT:DeBleed_spike"  -- option Spike mémorisée dans chaque piste (« 1 » / « 0 »)
local DEFAULT_RENDER = { kick = "hybride", snare = "hybride", toms = "hybride",
                         hihat = "ia", ride = "ia", crash = "ia", cymbals = "ia" }

-- Porte guidée par l'IA, par élément (modifiable ici). Elle ne garde que le signal utile : elle se ferme dès que
-- la queue passe sous la repisse que l'IA a laissée (seuil automatique, borné entre 12 dB et « tail_db » sous les
-- coups forts) ou dès qu'elle est couverte par la repisse présente sur le micro à ce moment-là (« mask_db »).
--   onset_db   : un coup ouvre la porte s'il monte à moins de X dB des coups forts (ghost notes comprises)
--   tail_db    : profondeur maximale de queue gardée sous les coups forts (résonances des fûts)
--   margin_db  : marge du seuil de fermeture au-dessus de la repisse mesurée (plus haut = porte plus serrée)
--   mask_db    : la porte se ferme aussi dès que la queue passe à plus de X dB sous ce que capte le micro
--                (couverte par la repisse, on ne l'entend plus) ; plus bas = queues plus courtes
--   hold_ms    : maintien après la fin de la queue ; release_ms : fermeture progressive (exponentielle)
--   attack_ms  : pré-ouverture avant le coup ; range_db : atténuation porte fermée
--   xover      : fréquence de partage du rendu hybride (Hz) : en dessous l'IA, au-dessus l'original porté
--                (en hybride, la porte suit les aigus de l'élément isolé)
--   spike_rise_db / spike_gap_ms : rendu Spike, montée minimale (dB en 4 ms) et écart minimal entre deux coups
--   spike_hp_hz : rendu Spike, passe-haut appliqué avant la détection (retire le corps grave : roulements nets)
--   spike_win_ms : rendu Spike, fenêtre de l'enveloppe de détection (courte = suit les roulements serrés)
--   spike_conf_hz / spike_conf_db : rendus Spike et MIDI, confirmation de l'attaque par le saut d'énergie des
--                aigus (au-dessus de X Hz), ou de la bande si les aigus ne suffisent pas ; seuil adapté à chaque
--                piste, au moins Y dB : élimine les faux coups dans les queues (0 = désactivée)
--   spike_weak_db : rendus Spike et MIDI, avec l'indice « bande » (caisse claire dessous) : un coup à plus de
--                X dB sous les coups forts qui tombe avec un coup d'un autre fût du même micro est ignoré
--                (timbre qui frise sur la grosse caisse ; 0 = désactivé)
--   spike_floor_db : rendus Spike et MIDI, coups ignorés à plus de X dB sous les coups forts (toms : le tom
--                voisin, que l'IA range avec les toms, arrive par la repisse ; 0 = désactivé)
local GATE_PARAMS = {
  kick    = { onset_db = 25, tail_db = 35, margin_db = 6, mask_db = 6, hold_ms = 5, release_ms = 15, attack_ms = 2, range_db = 60, env_ms = 5, xover = 1500, spike_rise_db = 6, spike_gap_ms = 25, spike_hp_hz = 200, spike_win_ms = 5, spike_conf_hz = 1500, spike_conf_db = 2, spike_weak_db = 0, spike_floor_db = 0 },
  snare   = { onset_db = 30, tail_db = 35, margin_db = 6, mask_db = 8, hold_ms = 10, release_ms = 20, attack_ms = 2, range_db = 60, env_ms = 5, xover = 2000, spike_rise_db = 4, spike_gap_ms = 20, spike_hp_hz = 200, spike_win_ms = 5, spike_conf_hz = 1500, spike_conf_db = 4, spike_weak_db = 12, spike_floor_db = 0 },
  toms    = { onset_db = 25, tail_db = 45, margin_db = 6, mask_db = 6, hold_ms = 15, release_ms = 30, attack_ms = 2, range_db = 60, env_ms = 5, xover = 1500, spike_rise_db = 5, spike_gap_ms = 30, spike_hp_hz = 200, spike_win_ms = 5, spike_conf_hz = 1500, spike_conf_db = 2, spike_weak_db = 0, spike_floor_db = 18 },
  hihat   = { onset_db = 30, tail_db = 30, margin_db = 6, mask_db = 6, hold_ms = 5, release_ms = 15, attack_ms = 2, range_db = 60, env_ms = 5, xover = 5000, spike_rise_db = 4, spike_gap_ms = 20, spike_hp_hz = 1000, spike_win_ms = 5, spike_conf_hz = 0, spike_conf_db = 4, spike_weak_db = 0, spike_floor_db = 0 },
  ride    = { onset_db = 30, tail_db = 40, margin_db = 6, mask_db = 6, hold_ms = 15, release_ms = 40, attack_ms = 2, range_db = 60, env_ms = 5, xover = 4000, spike_rise_db = 4, spike_gap_ms = 40, spike_hp_hz = 1000, spike_win_ms = 12, spike_conf_hz = 0, spike_conf_db = 4, spike_weak_db = 0, spike_floor_db = 0 },
  crash   = { onset_db = 30, tail_db = 40, margin_db = 6, mask_db = 6, hold_ms = 15, release_ms = 40, attack_ms = 2, range_db = 60, env_ms = 5, xover = 4000, spike_rise_db = 4, spike_gap_ms = 40, spike_hp_hz = 1000, spike_win_ms = 12, spike_conf_hz = 0, spike_conf_db = 4, spike_weak_db = 0, spike_floor_db = 0 },
  cymbals = { onset_db = 30, tail_db = 40, margin_db = 6, mask_db = 6, hold_ms = 15, release_ms = 40, attack_ms = 2, range_db = 60, env_ms = 5, xover = 4000, spike_rise_db = 4, spike_gap_ms = 40, spike_hp_hz = 1000, spike_win_ms = 12, spike_conf_hz = 0, spike_conf_db = 4, spike_weak_db = 0, spike_floor_db = 0 },
}

-- Option MIDI du mode micro : piste « <nom> - MIDI » sous la piste, une note par coup (vélocité = force du
-- coup), canal 10. Mémorisée dans chaque piste : « 1:36 » (activée, note 36) ou « 0:36 » (désactivée).
local MIDI_KEY = "P_EXT:DeBleed_midi"
local MIDI_CHAN = 9                       -- canal 10 (General MIDI batterie)
-- Notes General MIDI, lues par EZdrummer, Superior Drummer, Addictive Drums, MT Power Drum Kit...
local GM_NOTES = {
  { 36, "Grosse caisse" }, { 35, "Grosse caisse 2" }, { 38, "Caisse claire" }, { 40, "Caisse claire 2" },
  { 37, "Cercle (side stick)" }, { 50, "Tom aigu" }, { 48, "Tom médium aigu" }, { 47, "Tom médium" },
  { 45, "Tom grave" }, { 43, "Tom basse" }, { 41, "Tom basse grave" }, { 42, "Charley fermé" },
  { 44, "Charley pied" }, { 46, "Charley ouvert" }, { 51, "Ride" }, { 53, "Cloche du ride" },
  { 49, "Crash" }, { 57, "Crash 2" }, { 52, "China" }, { 55, "Splash" },
}
local GM_NAME = {}
for _, g in ipairs(GM_NOTES) do GM_NAME[g[1]] = g[2] end

local function note_label(n)
  return GM_NAME[n] and (n .. " " .. GM_NAME[n]) or ("Note " .. n)
end

-- Note proposée d'après l'élément ; pour les toms, d'après le nom de la piste (Tom 1 = aigu ... floor = basse)
local function default_note(key, name)
  if key == "toms" then
    local low = (name or ""):lower()
    if low:find("floor", 1, true) or low:find("basse", 1, true) or low:find("%f[%a]ft%f[%A]") then return 43 end
    local d = low:match("(%d)")
    return ({ ["1"] = 48, ["2"] = 45, ["3"] = 43, ["4"] = 41 })[d or ""] or 47
  end
  return ({ kick = 36, snare = 38, hihat = 42, ride = 51, crash = 49, cymbals = 49 })[key] or 36
end

local function stored_midi(track)
  local ok, v = R.GetSetMediaTrackInfo_String(track, MIDI_KEY, "", false)
  if not ok then return nil end
  local on, note = v:match("^([01]):(%d+)$")
  if not on then return nil end
  return on == "1", math.max(0, math.min(127, tonumber(note)))
end

local function stored_spike(track)
  local ok, v = R.GetSetMediaTrackInfo_String(track, SPIKE_KEY, "", false)
  if ok and v == "1" then return true end
  if ok and v == "0" then return false end
  return nil
end

local function stored_render(track)
  local ok, v = R.GetSetMediaTrackInfo_String(track, RENDER_KEY, "", false)
  if ok and (RENDER_TXT[v] or v == "spike") then return v end   -- « spike » : rendu des versions 4.3 à 4.13
  return nil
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
local function gate_json(g)
  if not g then return "null" end
  local parts = {}
  for _, k in ipairs({ "onset_db", "tail_db", "margin_db", "mask_db", "hold_ms", "release_ms", "attack_ms", "range_db", "env_ms",
                        "spike_rise_db", "spike_gap_ms", "spike_hp_hz", "spike_win_ms", "spike_conf_hz", "spike_conf_db", "spike_weak_db", "spike_floor_db" }) do
    parts[#parts + 1] = ('"%s": %s'):format(k, string.format("%g", g[k]))
  end
  return "{" .. table.concat(parts, ", ") .. "}"
end

local function job_json(tasks, overlap, model)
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
      '"render": ' .. jstr(j.render or "ia"),
      '"xover": ' .. string.format("%g", (j.gate and j.gate.xover) or 1500),
      '"gate": ' .. gate_json(j.gate),
      '"midi": ' .. (j.midi_file and jstr(j.midi_file) or "null"),
      '"spike": ' .. (j.spike_file and jstr(j.spike_file) or "null"),
    }, ", ") .. "}"
  end
  return "{" .. table.concat({
    '"models_dir": ' .. jstr(MODELS),
    '"tmp_dir": ' .. jstr(TMP),
    '"bin_dir": ' .. jstr(BIN),
    '"log": ' .. jstr(LOG),
    '"status": ' .. jstr(STATUS),
    '"overlap": ' .. overlap,
    '"model": ' .. jstr(model or "6"),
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
  local rtag = (j.render and j.render ~= "ia") and (" " .. RENDER_TXT[j.render]) or ""
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME",
    j.base_name .. " - " .. j.elem.disp .. rtag .. (j.mtag or "") .. ((j.nch == 1) and " (mono)" or ""), true)
  R.SetActiveTake(take)
  R.Undo_EndBlock2(0, "DeBleed : " .. j.tname .. " -> " .. j.elem.disp, -1)
  R.UpdateArrange()
end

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

-- Rendu Spike : piste « <nom> - Spike » sous la piste, sans envoi vers le master, envoyée sur 3/4
local function track_by_name(name)
  for i = 0, R.CountTracks(0) - 1 do
    local tr = R.GetTrack(0, i)
    local _, n = R.GetTrackName(tr)
    if n == name then return tr end
  end
  return nil
end

local function insert_track_after(src, name)
  local idx = math.floor(R.GetMediaTrackInfo_Value(src, "IP_TRACKNUMBER") + 0.5) -- base 0 de la piste suivante
  local depth = math.floor(R.GetMediaTrackInfo_Value(src, "I_FOLDERDEPTH") + 0.5)
  R.InsertTrackAtIndex(idx, true)
  local tr = R.GetTrack(0, idx)
  R.GetSetMediaTrackInfo_String(tr, "P_NAME", name, true)
  if depth < 0 then                       -- la piste fermait un dossier : la nouvelle prend le relais
    R.SetMediaTrackInfo_Value(src, "I_FOLDERDEPTH", 0)
    R.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", depth)
  else
    R.SetMediaTrackInfo_Value(tr, "I_FOLDERDEPTH", 0)
  end
  return tr
end

local function import_spike(j)
  if not R.ValidatePtr2(0, j.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local src = R.GetMediaItem_Track(j.item)
  local _, pname = R.GetTrackName(src)
  local name = pname .. " - Spike"
  local tr = track_by_name(name)
  if not tr then
    tr = insert_track_after(src, name)
    R.SetMediaTrackInfo_Value(tr, "B_MAINSEND", 0)            -- on ne l'entend pas : elle ne sert qu'à piloter
    if R.GetMediaTrackInfo_Value(src, "I_NCHAN") < 4 then
      R.SetMediaTrackInfo_Value(src, "I_NCHAN", 4)
    end
    local s_idx = R.CreateTrackSend(tr, src)
    if s_idx >= 0 then
      R.SetTrackSendInfo_Value(tr, 0, s_idx, "I_SRCCHAN", 0)  -- 1/2 ...
      R.SetTrackSendInfo_Value(tr, 0, s_idx, "I_DSTCHAN", 2)  -- ... vers 3/4 (entrées sidechain)
    end
  end
  local pos = R.GetMediaItemInfo_Value(j.item, "D_POSITION")
  local len = R.GetMediaItemInfo_Value(j.item, "D_LENGTH")
  local it = same_item(tr, pos, len)
  if not it then
    it = R.AddMediaItemToTrack(tr)
    R.SetMediaItemInfo_Value(it, "D_POSITION", pos)
    R.SetMediaItemInfo_Value(it, "D_LENGTH", len)
  end
  local take = R.AddTakeToMediaItem(it)
  R.SetMediaItemTake_Source(take, R.PCM_Source_CreateFromFile(j.spike_file))
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME", j.base_name .. " - " .. j.elem.disp .. " Spike" .. (j.mtag or ""), true)
  R.SetActiveTake(take)
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.Undo_EndBlock2(0, "DeBleed : piste spike de " .. j.tname, -1)
  R.UpdateArrange()
end

-- Option MIDI : piste « <nom> - MIDI » sous la piste, un item MIDI à la place de l'item d'origine
local function read_hits(path)
  local f = io.open(path, "r")
  if not f then error("liste des coups introuvable") end
  local hits = {}
  for line in f:lines() do
    local t, v = line:match("^([%d%.eE%-]+)%s+(%d+)")
    if t then hits[#hits + 1] = { tonumber(t), tonumber(v) } end
  end
  f:close()
  return hits
end

-- Éditeur MIDI en losanges (mode batterie) pour cet item : REAPER garde le mode d'affichage de chaque item
-- dans le champ 6 de la ligne CFGEDIT (vue : 0 piano roll, 1 notes nommées... ; +8 triangles, +16 losanges)
local function set_diamonds(item)
  local ok, chunk = R.GetItemStateChunk(item, "", false)
  if not ok or not chunk then return end
  local changed = false
  local new = chunk:gsub("(\n%s*CFGEDIT )([^\n]*)", function(head, rest)
    local f = {}
    for v in rest:gmatch("%S+") do f[#f + 1] = v end
    local view = tonumber(f[6])
    if not view then return nil end
    f[6] = tostring(math.floor(view) % 8 + 16)
    changed = true
    return head .. table.concat(f, " ")
  end)
  if changed then R.SetItemStateChunk(item, new, false) end
end

local function import_midi(j)
  if not R.ValidatePtr2(0, j.item, "MediaItem*") then error("l'item a été supprimé pendant le traitement") end
  local hits = read_hits(j.midi_file)
  os.remove(j.midi_file)
  R.Undo_BeginBlock2(0)
  R.PreventUIRefresh(1)
  local src = R.GetMediaItem_Track(j.item)
  local _, pname = R.GetTrackName(src)
  local name = pname .. " - MIDI"
  local tr = track_by_name(name) or insert_track_after(src, name)
  local pos = R.GetMediaItemInfo_Value(j.item, "D_POSITION")
  local len = R.GetMediaItemInfo_Value(j.item, "D_LENGTH")
  local it = same_item(tr, pos, len)
  local take = it and R.GetActiveTake(it)
  if take and R.TakeIsMIDI(take) then
    -- même item déjà traité : ses notes sont remplacées par la nouvelle détection
    local _, nn = R.MIDI_CountEvts(take)
    for k = nn - 1, 0, -1 do R.MIDI_DeleteNote(take, k) end
  else
    it = R.CreateNewMIDIItemInProj(tr, pos, pos + len, false)
    take = R.GetActiveTake(it)
  end
  local n = 0
  for k, h in ipairs(hits) do
    if h[1] < len then
      -- des impacts : notes d'une quadruple croche (1/64), finies avant le coup suivant
      local p0 = math.floor(R.MIDI_GetPPQPosFromProjTime(take, pos + h[1]) + 0.5)
      local p1 = R.MIDI_GetPPQPosFromProjQN(take, R.MIDI_GetProjQNFromPPQPos(take, p0) + 0.0625)
      if hits[k + 1] then p1 = math.min(p1, R.MIDI_GetPPQPosFromProjTime(take, pos + hits[k + 1][1]) - 1) end
      p1 = math.max(math.floor(p1 + 0.5), p0 + 1)
      R.MIDI_InsertNote(take, false, false, p0, p1, MIDI_CHAN, j.midi_note, h[2], true)
      n = n + 1
    end
  end
  R.MIDI_Sort(take)
  R.GetSetMediaItemTakeInfo_String(take, "P_NAME", j.base_name .. " - " .. j.elem.disp .. " MIDI", true)
  set_diamonds(it)
  -- nom de la note sur la piste MIDI (visible dans l'éditeur), sans écraser un nom déjà donné
  local gm = GM_NAME[j.midi_note]
  local cur = gm and R.GetTrackMIDINoteNameEx(0, tr, j.midi_note, MIDI_CHAN)
  if gm and (cur == nil or cur == "") then R.SetTrackMIDINoteNameEx(0, tr, j.midi_note, -1, gm) end
  R.PreventUIRefresh(-1)
  R.TrackList_AdjustWindows(false)
  R.Undo_EndBlock2(0, "DeBleed : piste MIDI de " .. j.tname, -1)
  R.UpdateArrange()
  j.nmidi = n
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
  local suffix = (j.mtag or "") .. ((j.nch == 1) and " (mono)" or "")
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
local model_choice = "5"   -- "5" : DrumSep 5 stems (jarredou, par défaut), "6" : DrumSep 6 stems (aufr33 & jarredou),
                           -- "ht" : HTRoFormer (Sucial, à l'essai)
-- mention ajoutée aux noms des prises et fichiers, pour comparer les modèles sur le même item (le défaut n'en a pas)
local MODEL_TAG = { ["6"] = " 6 pistes", ht = " HTRoFormer" }
local MODEL_DL  = { ["5"] = "DrumSep 5 stems : téléchargement unique (438 Mo)",
                    ht    = "HTRoFormer : téléchargement unique (747 Mo)" }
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
  for _, j in ipairs(jobs) do
    if j.input then os.remove(j.input) end
    if j.midi_file then os.remove(j.midi_file) end
  end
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
    lines[#lines + 1] = done_count .. " micro(s) traité(s) (nouvelle prise sur l'item, pistes Spike et MIDI)."
  end
  if format_txt ~= "" then lines[#lines + 1] = "Format des nouveaux fichiers : " .. format_txt end
  if model_choice == "6" then
    lines[#lines + 1] = "Modèle : DrumSep 6 stems (aufr33 & jarredou) ; prises et fichiers marqués « 6 pistes »."
  elseif model_choice == "ht" then
    lines[#lines + 1] = "Modèle : HTRoFormer (Sucial, usage non commercial) ; prises et fichiers marqués « HTRoFormer »."
  end
  local gated = {}
  for _, j in ipairs(tasks) do
    if j.open_pct and j.open_pct >= 0 then
      if (j.depth or 0) > 0 then
        gated[#gated + 1] = ("- %s : %s, porte ouverte %d %% du temps (seuil auto : %d dB sous les coups forts)"):format(
          j.tname, RENDER_TXT[j.render], j.open_pct, j.depth)
      else
        gated[#gated + 1] = ("- %s : %s, aucun coup de l'élément trouvé : porte fermée"):format(j.tname, RENDER_TXT[j.render])
      end
    end
  end
  for _, j in ipairs(tasks) do
    if j.nhits and j.nhits >= 0 then
      gated[#gated + 1] = ("- %s : piste « %s - Spike », %d coups, envoyée sur les entrées 3/4"):format(
        j.tname, j.tname, j.nhits)
    end
  end
  for _, j in ipairs(tasks) do
    if j.nmidi then
      gated[#gated + 1] = ("- %s : piste « %s - MIDI », %d notes %s (canal 10)"):format(
        j.tname, j.tname, j.nmidi, note_label(j.midi_note))
    end
  end
  if #gated > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Porte, spike et MIDI guidés par l'IA :"
    for _, gtxt in ipairs(gated) do lines[#lines + 1] = gtxt end
  end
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
        local lag, _, clip, openp, nh, dep = d:match("^(%-?%d+)|(%d)|(%d)|?(%-?%d*)|?(%-?%d*)|?(%-?%d*)")
        j.open_pct, j.nhits, j.depth = tonumber(openp), tonumber(nh), tonumber(dep)
        local ok, err = true, nil
        if mode == "overheads" then
          ok, err = pcall(import_oh, j)
        elseif j.render ~= "none" then
          ok, err = pcall(import_mic, j)                         -- nouvelle prise sur l'item
        end
        for _, opt in ipairs({ { j.spike_file, import_spike, "piste Spike" }, { j.midi_file, import_midi, "piste MIDI" } }) do
          if ok and opt[1] then
            local oko, erro = pcall(opt[2], j)
            if not oko then
              failures[#failures + 1] = j.tname .. " (" .. opt[3] .. ") : " .. (tostring(erro):gsub("^.-:%d+: ", ""))
            end
          end
        end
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
      write_file(JOBFILE, job_json(tasks, overlap, model_choice))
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
    elseif st.stage == "Téléchargement" then
      ui.l1 = "Premier usage du modèle " .. (MODEL_DL[model_choice] or MODEL_DL["5"])
      ui.l2 = ("Téléchargement... %d %%   (reste environ %s)"):format(p, st.eta or "?")
    else
      ui.l2 = ("%s...  (%s)"):format(st.stage or "Démarrage", st.device or "?")
      if st.stage ~= "Écriture" then p = 0 end
    end
    ui.frac = 0.05 + 0.95 * ((i - 1) + p / 100) / math.max(#tasks, 1)
    if st.stage == "Téléchargement" then ui.frac = 0.05 * p / 100 end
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
        "Installer quand même la version GPU (environ 4,5 à 5,5 Go) ?\n" ..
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
  it.mtag = MODEL_TAG[model_choice] or ""
  local suffix = it.mtag .. ((it.nch == 1) and " (mono)" or "")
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
    it.render  = it.render or "ia"
    it.gate    = GATE_PARAMS[it.elem_key]
    local parts = {}
    if it.render ~= "none" then parts[#parts + 1] = RENDER_TXT[it.render] end
    if it.spike_on then parts[#parts + 1] = "Spike" end
    if it.midi_note then parts[#parts + 1] = "MIDI" end
    it.label   = it.elem.disp .. " (" .. table.concat(parts, " + ") .. ")"
    local rtag = (it.render ~= "ia") and (" " .. RENDER_TXT[it.render]) or ""
    -- la sortie porte toujours les catégories de l'élément (la détection des coups en a besoin), même sans rendu
    it.outputs = { { targets = it.elem.targets, output = (it.render ~= "none") and path(it.elem.disp .. rtag) or "" } }
    if it.spike_on then
      it.spike_file = unique_path(join(out_dir, it.base_name .. " - " .. it.elem.disp .. " Spike" .. it.mtag), ".wav", reserved)
    end
    if it.midi_note then
      it.midi_file = join(WORK, ("midi_%03d.txt"):format(#jobs + 1))
    end
  end
  jobs[#jobs + 1] = it
end

---------------------------------------------------------------------------
-- Fenêtre de réglages à boutons
--   with_rows = true  : qualité, modèle + pour chaque micro l'élément (menu), le rendu et les options
--   with_rows = false : qualité et modèle seuls (action overheads)
---------------------------------------------------------------------------
local ELEM_MENU  = { "-", "kick", "snare", "toms", "hihat", "ride", "crash", "cymbals" }
local QUAL_ORDER = { { "rapide", "Rapide" }, { "normal", "Normal" }, { "max", "Max" } }
local QUAL_HINT  = { rapide = "2 fois plus rapide", normal = "réglage prévu par le modèle", max = "2 fois plus lent" }
-- boutons dans l'ordre : 1 = modèle principal (par défaut), 2 = ancien modèle, 3 = modèle à l'essai
local MODEL_ORDER = { { "5", "DrumSep 5 stems (jarredou)", 204 }, { "6", "DrumSep 6 stems (aufr33 & jarredou)", 266 },
                      { "ht", "HTRoFormer (Sucial)", 160 } }
local M5_FILE = join(MODELS, "drumsep_5stems_mdx23c_jarredou.ckpt")
local HT_FILE = join(MODELS, "ht_roformer", "drumsep_ht_roformer.ckpt")

local function elem_label(key)
  if key == "-" then return "- ignorer -" end
  return ELEMENTS[key].disp
end

local function settings_dialog(list, with_rows, on_done)
  local q0 = R.GetExtState("DeBleed", "quality")
  -- le modèle s'ouvre toujours sur DrumSep 5 stems (1er bouton) ; les autres se choisissent pour un lancement
  local st = { quality = QUALITIES[q0] and q0 or "normal", model = "5" }
  local m5_ready, ht_ready = exists(M5_FILE), exists(HT_FILE)
  local W, ROW_H, TOP = 1080, 32, 142
  local H = with_rows and (TOP + 28 + #list * ROW_H + 70) or 234
  local mx, my = R.GetMousePosition()
  gfx.init(with_rows and "grindvince_audio_drum_debleed_mics" or "grindvince_audio_drum_debleed_overheads",
           W, H, 0, math.max(0, mx - W // 2), math.max(0, my - 80))
  local prev_down, closed = true, false

  local function close(ok)
    if closed then return end
    closed = true
    gfx.quit()
    R.SetExtState("DeBleed", "quality", st.quality, true)
    overlap = QUALITIES[st.quality]
    model_choice = st.model
    on_done(ok)
  end

  local function frame()
    if closed then return end
    local ch = gfx.getchar()
    if ch == -1 or ch == 27 then close(false) return end
    if ch == 13 then close(true) return end
    local down = (gfx.mouse_cap & 1) == 1
    local click = down and not prev_down
    prev_down = down
    local mx2, my2 = gfx.mouse_x, gfx.mouse_y

    local function inside(x, y, w, h) return mx2 >= x and mx2 < x + w and my2 >= y and my2 < y + h end
    local function text(x, y, str, r, g, b)
      gfx.set(r or 0.85, g or 0.85, b or 0.85); gfx.x, gfx.y = x, y; gfx.drawstr(str)
    end
    local function button(x, y, w, h, label, active, disabled)
      local hover = (not disabled) and inside(x, y, w, h)
      if disabled then gfx.set(0.17, 0.17, 0.17)
      elseif active then gfx.set(0.95, 0.55, 0.1)
      elseif hover then gfx.set(0.34, 0.34, 0.34)
      else gfx.set(0.23, 0.23, 0.23) end
      gfx.rect(x, y, w, h, 1)
      if disabled then gfx.set(0.4, 0.4, 0.4) elseif active then gfx.set(0.08, 0.08, 0.08) else gfx.set(0.92, 0.92, 0.92) end
      local tw, th = gfx.measurestr(label)
      gfx.x, gfx.y = x + math.floor((w - tw) / 2), y + math.floor((h - th) / 2)
      gfx.drawstr(label)
      return click and hover
    end
    local function fit(str, w)
      if gfx.measurestr(str) <= w then return str end
      while #str > 1 and gfx.measurestr(str .. "...") > w do str = str:sub(1, -2) end
      return str .. "..."
    end

    gfx.set(0.13, 0.13, 0.13); gfx.rect(0, 0, gfx.w, gfx.h, 1)
    gfx.setfont(1, "Arial", 15)

    -- Qualité
    text(16, 22, "Qualité")
    for k, qq in ipairs(QUAL_ORDER) do
      if button(100 + (k - 1) * 94, 16, 88, 28, qq[2], st.quality == qq[1]) then st.quality = qq[1] end
    end
    text(390, 22, QUAL_HINT[st.quality], 0.55, 0.55, 0.55)

    -- Modèle (pour tout le lot, comme la qualité)
    text(16, 56, "Modèle")
    local bx = 100
    for _, mm in ipairs(MODEL_ORDER) do
      if button(bx, 50, mm[3], 28, mm[2], st.model == mm[1]) then st.model = mm[1] end
      bx = bx + mm[3] + 6
    end
    bx = bx + 8
    if st.model == "5" then
      text(bx, 48, "kick, caisse claire et toms plus propres", 0.55, 0.55, 0.55)
      text(bx, 65, "ride et crash ensemble" .. (m5_ready and "" or " ; 438 Mo à télécharger"), 0.55, 0.55, 0.55)
    elseif st.model == "ht" then
      text(bx, 48, "à l'essai, aucun score publié", 0.55, 0.55, 0.55)
      text(bx, 65, "ride et crash ensemble" .. (ht_ready and "" or " ; 747 Mo à télécharger"), 0.55, 0.55, 0.55)
    else
      text(bx, 48, "ride et crash séparés", 0.55, 0.55, 0.55)
      text(bx, 65, "kick, caisse claire et toms moins propres", 0.55, 0.55, 0.55)
    end

    if with_rows then
      text(16, 92, "Rendu (nouvelle prise) : DeBleed = élément isolé par l'IA, Hybride = graves IA + aigus d'origine, Porte = son d'origine ouvert par l'IA", 0.6, 0.6, 0.6)
      text(16, 112, "Options : Spike = piste de déclenchement (sidechain 3/4)     MIDI = piste MIDI, une note par coup (vélocité = force du coup)", 0.6, 0.6, 0.6)
      local y = TOP
      text(16, y, "Piste", 0.7, 0.7, 0.7); text(246, y, "Élément", 0.7, 0.7, 0.7); text(396, y, "Rendu   (recliquer = aucun)", 0.7, 0.7, 0.7)
      text(660, y, "Spike", 0.7, 0.7, 0.7); text(726, y, "MIDI", 0.7, 0.7, 0.7); text(788, y, "Note", 0.7, 0.7, 0.7)
      y = y + 26
      for _, it in ipairs(list) do
        local idle = it.sel_elem ~= "-" and it.sel_render == "none" and not it.sel_spike and not it.sel_midi
        if idle then   -- ni rendu ni option : la piste sera ignorée
          text(16, y + 7, fit(it.tname ~= "" and it.tname or it.takename, 220), 0.45, 0.45, 0.45)
        else
          text(16, y + 7, fit(it.tname ~= "" and it.tname or it.takename, 220))
        end
        if button(246, y + 2, 136, 26, elem_label(it.sel_elem), false) then
          local items = {}
          for k, key in ipairs(ELEM_MENU) do items[k] = ((key == it.sel_elem) and "!" or "") .. elem_label(key) end
          gfx.x, gfx.y = 246, y + 28
          local choice = gfx.showmenu(table.concat(items, "|"))
          if choice and choice > 0 then
            local key = ELEM_MENU[choice]
            if key ~= it.sel_elem and key ~= "-" and not it.render_set then
              it.sel_render = DEFAULT_RENDER[key] or "ia"
            end
            if key ~= it.sel_elem and key ~= "-" then
              it.sel_note = default_note(key, it.tname ~= "" and it.tname or it.takename)
            end
            it.sel_elem = key
          end
          prev_down = true
        end
        local off = (it.sel_elem == "-")
        for k, r in ipairs(RENDERS) do
          if button(396 + (k - 1) * 84, y + 2, 80, 26, r.txt, (not off) and it.sel_render == r.key, off) then
            -- recliquer sur le rendu actif le désactive (pas de nouvelle prise)
            it.sel_render = (it.sel_render == r.key) and "none" or r.key
            it.render_set = true
          end
        end
        if button(660, y + 2, 60, 26, "Spike", (not off) and it.sel_spike, off) then it.sel_spike = not it.sel_spike end
        if button(726, y + 2, 56, 26, "MIDI", (not off) and it.sel_midi, off) then it.sel_midi = not it.sel_midi end
        if button(788, y + 2, 124, 26, fit(note_label(it.sel_note), 116), false, off or not it.sel_midi) then
          local items = {}
          for k, g in ipairs(GM_NOTES) do items[k] = ((g[1] == it.sel_note) and "!" or "") .. g[1] .. " " .. g[2] end
          items[#items + 1] = (GM_NAME[it.sel_note] and "" or "!") .. "Autre note..."
          gfx.x, gfx.y = 788, y + 28
          local choice = gfx.showmenu(table.concat(items, "|"))
          if choice and GM_NOTES[choice] then
            it.sel_note = GM_NOTES[choice][1]
          elseif choice == #GM_NOTES + 1 then
            local okn, v = R.GetUserInputs("grindvince_audio_drum_debleed : note MIDI", 1, "Numéro de note (0 à 127) :", tostring(it.sel_note))
            local nv = okn and tonumber(v)
            if nv then it.sel_note = math.max(0, math.min(127, math.floor(nv + 0.5))) end
          end
          prev_down = true
        end
        y = y + ROW_H
      end
    else
      local names = {}
      for _, it in ipairs(list) do names[#names + 1] = it.tname end
      text(16, 96, #list .. " item(s) à séparer en Kick, Snare, Toms, Cymbales et Reste :")
      text(16, 118, fit(table.concat(names, ", "), W - 32), 0.6, 0.6, 0.6)
    end

    text(16, H - 40, "Entrée = lancer, Échap = annuler", 0.5, 0.5, 0.5)
    if button(W - 250, H - 48, 110, 32, "Annuler", false) then close(false) return end
    if button(W - 128, H - 48, 112, 32, "Lancer", true) then close(true) return end
    gfx.update()
    R.defer(frame)
  end
  R.defer(frame)
end

local function start_processing()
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
  gfx.init((mode == "overheads") and "grindvince_audio_drum_debleed_overheads" or "grindvince_audio_drum_debleed_mics", 600, 104)
  R.defer(loop)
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
      D .. "\n\nTaille : environ 2 Go (4,5 à 5,5 Go en version GPU). Durée : quelques minutes.\n\n" ..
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
    settings_dialog(list, false, function(ok)
      if not ok then return end
      for _, it in ipairs(list) do prepare_job(it, psub, out_dir, reserved) end
      start_processing()
    end)
    return
  end

  -- valeurs proposées : celles mémorisées dans la piste, sinon devinées d'après le nom
  for _, it in ipairs(list) do
    local stored = stored_element(it.track)
    local key
    if stored == "-" then key = nil
    elseif stored then key = guess_element(stored)
    else key = guess_element(it.tname) or guess_element(it.takename) end
    it.sel_elem = key or "-"
    local r0 = stored_render(it.track)
    if r0 == "spike" then   -- ancien rendu Spike : sans rendu + option Spike
      it.sel_render, it.sel_spike = "none", true
    else
      it.sel_render = r0 or (key and DEFAULT_RENDER[key]) or "ia"
      it.sel_spike = stored_spike(it.track) == true
    end
    it.render_set = r0 ~= nil
    local m_on, m_note = stored_midi(it.track)
    it.sel_midi = m_on == true
    it.sel_note = m_note or default_note(key, it.tname ~= "" and it.tname or it.takename)
  end
  settings_dialog(list, true, function(ok)
    if not ok then return end
    for _, it in ipairs(list) do
      local key = (it.sel_elem ~= "-") and it.sel_elem or nil
      -- mémorise les choix dans la piste (proposés par défaut la prochaine fois)
      R.GetSetMediaTrackInfo_String(it.track, TRACK_KEY, key and ELEMENTS[key].disp or "-", true)
      if key then
        R.GetSetMediaTrackInfo_String(it.track, RENDER_KEY, it.sel_render, true)
        R.GetSetMediaTrackInfo_String(it.track, SPIKE_KEY, it.sel_spike and "1" or "0", true)
        R.GetSetMediaTrackInfo_String(it.track, MIDI_KEY, (it.sel_midi and "1:" or "0:") .. it.sel_note, true)
        if it.sel_render ~= "none" or it.sel_spike or it.sel_midi then   -- sinon : rien à faire pour cette piste
          it.elem, it.elem_key, it.render = ELEMENTS[key], key, it.sel_render
          it.spike_on = it.sel_spike
          it.midi_note = it.sel_midi and it.sel_note or nil
          prepare_job(it, psub, out_dir, reserved)
        end
      end
    end
    if #jobs == 0 then
      msg("Rien à traiter : choisis un rendu, Spike ou MIDI pour au moins une piste.")
      return
    end
    start_processing()
  end)
end

return M
