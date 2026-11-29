# Moteur grindvince_AI - lancé par les scripts REAPER « grindvince_ACE-Step », « grindvince_Audio vers MIDI »
# et « grindvince_Assistant mastering ». Licence GPL-3.0 (voir gv_dsp.py pour les portages d'AI Music Studio).
#
#   python gv_engine.py <job.json>          exécute une tâche (le type est dans job["kind"])
#   python gv_engine.py --prefetch <D>      installation : vérifie les bibliothèques, télécharge les modèles
#
# Communication avec REAPER (comme DeBleed) : un fichier d'état « clé=valeur » réécrit en continu
# (state, stage, progress, beat...) et un fichier résultat JSON écrit à la fin.
import json
import os
import re
import sys
import threading
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

DRUMSEP = "MDX23C-DrumSep-aufr33-jarredou.ckpt"
DEMUCS = "htdemucs_ft.yaml"
SEP_SR = 44100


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
    """Journal + progression des barres tqdm (séparation) transmise à REAPER."""
    PAT = re.compile(r"(\d+)/(\d+) \[")
    encoding = "utf-8"

    def __init__(self, log, st, lo=0, hi=100):
        self.log, self.st, self.last, self.lo, self.hi = log, st, 0.0, lo, hi

    def write(self, s):
        self.log.write(s)
        m = None
        for m in self.PAT.finditer(s):
            pass
        if m and time.time() - self.last > 1:
            self.last = time.time()
            done, total = int(m.group(1)), int(m.group(2))
            if total > 0:
                self.st.set(progress=int(self.lo + (self.hi - self.lo) * done / total))
        return len(s)

    def flush(self):
        self.log.flush()

    def isatty(self):
        return False


def no_console_windows():
    if os.name != "nt":
        return
    import subprocess
    base = subprocess.Popen

    class NoWindowPopen(base):
        def __init__(self, *a, **kw):
            kw.setdefault("creationflags", 0x08000000)
            super().__init__(*a, **kw)

    subprocess.Popen = NoWindowPopen


def add_bin(bin_dir):
    if bin_dir:
        os.environ["PATH"] = bin_dir + os.pathsep + os.environ.get("PATH", "")


def write_json(path, obj):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False)
    os.replace(tmp, path)


def category(name):
    n = re.sub(r"[^a-z]", "", name.lower())
    for key, cat in (("kick", "kick"), ("snare", "snare"), ("tom", "toms"), ("ride", "ride"), ("crash", "crash")):
        if key in n:
            return cat
    if n in ("hh", "hihat", "hihats") or "hat" in n:
        return "hihat"
    if "cymbal" in n:
        return "crash"
    for key in ("vocals", "drums", "bass", "other", "guitar", "piano", "instrumental"):
        if key in n:
            return key
    return n


# --------------------------------------------------------------------------------------------- séparation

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


class Separation:
    """audio-separator (Demucs htdemucs_ft, DrumSep). Les modèles ne sont chargés qu'une fois par tâche."""

    def __init__(self, models_dir, tmp_dir, quality="normal"):
        self.models_dir, self.tmp, self.quality = models_dir, tmp_dir, quality
        self.sep = None
        self.loaded = None

    def _get(self, model):
        from audio_separator.separator import Separator
        if self.sep is None:
            shifts = {"rapide": 1, "normal": 2, "max": 4}.get(self.quality, 2)
            overlap = {"rapide": 2, "normal": 4, "max": 8}.get(self.quality, 4)
            self.sep = Separator(model_file_dir=self.models_dir, output_dir=self.tmp, output_format="WAV",
                                 normalization_threshold=1.0, use_soundfile=True,
                                 demucs_params={"segment_size": "Default", "shifts": shifts, "overlap": 0.25,
                                                "segments_enabled": True},
                                 mdxc_params={"segment_size": 256, "override_model_segment_size": False,
                                              "batch_size": 1, "overlap": overlap, "pitch_shift": 0})
        if self.loaded != model:
            self.sep.load_model(model_filename=model)
            self.loaded = model
        return self.sep

    def run(self, model, x, sr, tag):
        """x : (n, ch) à la fréquence sr. Renvoie {catégorie: tableau (n, ch) à sr}."""
        import numpy as np
        import gv_dsp as D
        os.makedirs(self.tmp, exist_ok=True)
        if x.shape[1] == 1:
            x = np.repeat(x, 2, axis=1)
        p = os.path.join(self.tmp, "%s_in.wav" % tag)
        D.write_wav(p, D.resample(x, sr, SEP_SR), SEP_SR)
        files = self._get(model).separate(p)
        out = {}
        for f in files:
            if not os.path.isabs(f):
                f = os.path.join(self.tmp, f)
            m = re.search(r"_\(([^()]+)\)", os.path.basename(f))
            if not m:
                continue
            y, ysr = D.read_wav(f)
            out[category(m.group(1))] = D.fit_length(D.resample(y, ysr, sr), len(x))
            try:
                os.remove(f)
            except OSError:
                pass
        try:
            os.remove(p)
        except OSError:
            pass
        return out


# --------------------------------------------------------------------------------------------- Audio vers MIDI

def _progress_range(lo, hi):
    if isinstance(sys.stderr, LogProgress):
        sys.stderr.lo, sys.stderr.hi = lo, hi


def job_audio2midi(job, st):
    import numpy as np
    import gv_dsp as D
    x, sr = D.read_wav(job["input"])
    kind = job.get("input_type", "mix")
    want = job.get("want", {})
    warnings = []
    stems = {}
    sep = Separation(job["models_dir"], job["tmp_dir"], job.get("quality", "normal"))
    need_sep = kind == "mix" and (want.get("drums") or want.get("bass") or want.get("melody"))
    if need_sep:
        st.set(stage="Séparation des instruments (Demucs)", progress=2, device=detect_device())
        _progress_range(2, 45)
        try:
            stems = sep.run(DEMUCS, x, sr, "mix")
        except Exception as e:
            traceback.print_exc()
            warnings.append("Séparation impossible (%s) : analyse du mélange seul." % e)
    elif kind in ("drums", "bass", "melody"):
        stems = {{"melody": "vocals"}.get(kind, kind): x}
    y22 = D.resample(D.mono(x), sr, 22050)
    res = {"warnings": warnings, "parts": [], "chords": []}
    st.set(stage="Tempo et premier temps", progress=50)
    grid_src = stems.get("drums") if stems.get("drums") is not None else x
    hint = job.get("bpm_hint") or None
    # indication exacte (le morceau est au tempo du projet) : prise telle quelle à 4 % près ;
    # indication approximative : sert seulement à choisir entre la moitié et le double
    g = D.beat_grid(D.resample(D.mono(grid_src), sr, 22050), 22050, hint=hint,
                    snap=0.04 if job.get("hint_exact", True) else 0.0)
    bpm = g.get("bpm")
    if not bpm and hint:
        bpm, g["first_beat"], g["downbeat"] = float(hint), 0.0, 0.0
        warnings.append("Pas de pulsation nette : le tempo du projet est utilisé.")
    res.update({"bpm": bpm, "first_beat": g.get("first_beat"), "steady": g.get("steady", True)})
    if not g.get("steady", True):
        warnings.append("Le tempo n'est pas stable (jeu live ?) : une seule grille ne peut pas suivre partout. "
                        "Vérifie à l'oreille ; ReaBeat peut construire une carte de tempo variable.")
    bass_notes = []
    if want.get("bass") and stems.get("bass") is not None:
        st.set(stage="Basse : hauteurs (YIN)", progress=58)
        bass_notes = D.f0_notes(D.resample(D.mono(stems["bass"]), sr, 22050), 22050, "bass")
    first_bar = g.get("first_beat") or 0.0
    if bpm:
        spb = 60.0 / bpm
        harm_src = None
        if stems:
            parts = [stems[k] for k in ("bass", "other", "guitar", "piano") if stems.get(k) is not None]
            if parts:
                harm_src = sum(parts)
        if harm_src is None and kind == "mix":
            harm_src = x
        if harm_src is not None:
            st.set(stage="Tonalité et accords", progress=64)
            h22 = D.resample(D.mono(harm_src), sr, 22050)
            S = D.stft_mag(h22, 8192, 1024)
            C = D.chroma_from_mag(D.harmonic_mag(S), 22050, 8192)
            ct = D.frames_to_time(np.arange(C.shape[1]), 22050, 1024)
            r, mode, kc = D.key_of(C.sum(axis=1))
            nb = int((len(h22) / 22050.0 - first_bar) / spb)
            if job.get("find_downbeat", True) and nb >= 8:
                ph = D.downbeat_choice(g.get("low_phase_score", [0, 0, 0, 0]), C, ct, first_bar, spb, nb)
                first_bar = first_bar + ph * spb
                nb -= ph
            res.update({"key": D.KEY_NAMES[r] + ("m" if mode == "minor" else ""),
                        "key_fr": "%s %s" % (D.KEY_NAMES_FR[r], "mineur" if mode == "minor" else "majeur"),
                        "key_conf": round(kc, 2)})
            if want.get("chords", True):
                step = max(1, int(job.get("chord_step", 2)))
                ch = D.chords_of(C, ct, first_bar, spb, nb, step=step, power_chords=job.get("power_chords", True),
                                 bass_notes=bass_notes)
                res["chords"] = [{"start": round(first_bar + c["beat"] * spb, 4),
                                  "end": round(first_bar + (c["beat"] + c["beats"]) * spb, 4),
                                  "name": c["name"], "confidence": c["confidence"]} for c in ch]
    res["first_bar"] = round(first_bar, 4)
    res["measured_bpm"] = g.get("bpm")

    # les notes sont rendues sans quantification : REAPER la fait au moment de l'insertion, sur le tempo choisi
    def add_part(name, kind_, channel, notes, program=None):
        res["parts"].append({"name": name, "kind": kind_, "channel": channel, "program": program,
                             "notes": [[int(n["pitch"]), round(n["start"], 5), round(n["end"], 5), int(n["velocity"])]
                                       for n in notes]})

    if want.get("bass") and bass_notes:
        add_part("Basse", "bass", 0, bass_notes, 33)
    elif want.get("bass") and stems.get("bass") is None:
        warnings.append("Pas de stem de basse : basse non transcrite.")
    if want.get("melody") and stems.get("vocals") is not None:
        st.set(stage="Mélodie : hauteurs (YIN)", progress=70)
        mel = D.f0_notes(D.resample(D.mono(stems["vocals"]), sr, 22050), 22050, "melody")
        if mel:
            add_part("Mélodie", "melody", 0, mel, 73)
    if want.get("drums") and stems.get("drums") is not None:
        dstem = stems["drums"]
        notes, levels = [], {}
        if job.get("drum_method", "drumsep") == "drumsep":
            st.set(stage="Batterie : séparation des fûts (DrumSep)", progress=74)
            _progress_range(74, 92)
            try:
                parts = sep.run(DRUMSEP, dstem, sr, "drums")
                parts22 = {k: D.resample(D.mono(v), sr, 22050) for k, v in parts.items()}
                st.set(stage="Batterie : détection des coups", progress=93)
                notes, levels = D.drum_notes_from_stems(parts22, 22050)
            except Exception as e:
                traceback.print_exc()
                warnings.append("DrumSep indisponible (%s) : détection simple kick / caisse claire / charleston." % e)
        if not notes:
            st.set(stage="Batterie : détection simple (NMF)", progress=93)
            notes = D.nmf_drums(D.resample(D.mono(dstem), sr, 44100), 44100)
        add_part("Batterie", "drums", 9, notes, None)
        res["drum_counts"] = levels
    st.set(stage="Écriture", progress=98)
    return res


# --------------------------------------------------------------------------------------------- mastering

def read_any(path, tmp_dir):
    """WAV directement ; sinon soundfile (FLAC, OGG, MP3...), sinon conversion par FFmpeg."""
    import gv_dsp as D
    try:
        return D.read_wav(path)
    except Exception:
        pass
    try:
        import soundfile as sf
        x, sr = sf.read(path, dtype="float32", always_2d=True)
        return x, int(sr)
    except Exception:
        pass
    import subprocess
    out = os.path.join(tmp_dir, "ref_decoded.wav")
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", path, "-c:a", "pcm_f32le", out], check=True)
    return D.read_wav(out)


def job_master(job, st):
    import gv_dsp as D
    st.set(stage="Lecture", progress=5)
    x, sr = D.read_wav(job["input"])
    st.set(stage="Loudness, crêtes, dynamique", progress=20)
    a = D.loudness_analysis(x, sr)
    st.set(stage="Équilibre tonal", progress=55)
    bal = D.measure_balance(x, sr)
    width = D.bass_width(x, sr)
    sil = D.silence_at_edges(x, sr)
    ref = None
    if job.get("reference"):
        st.set(stage="Morceau de référence", progress=70)
        rx, rsr = read_any(job["reference"], job.get("tmp_dir") or os.path.dirname(job["result"]))
        ra = D.loudness_analysis(rx, rsr)
        ref = {"balance": D.measure_balance(rx, rsr), "integrated": ra["integrated"], "crest": ra["crest"],
               "analysis": ra, "width": D.bass_width(rx, rsr)}
    prof = D.profile(job.get("profile", "rock"))
    sug = D.suggest(a, bal, width, prof, ref, sil)
    return {"analysis": a, "balance": bal, "width": width, "silence": sil, "profile": prof,
            "reference": ref, "suggestions": sug, "bands": [[b[0], b[1]] for b in D.BANDS]}


def job_matchering(job, st):
    import matchering as mg
    st.set(stage="Matchering : comparaison avec la référence", progress=10)
    bits = int(job.get("bits", 24))
    out = job["output"]
    res = mg.pcm16(out) if bits == 16 else mg.pcm24(out)
    mg.log(print)
    mg.process(target=job["input"], reference=job["reference"], results=[res])
    if not os.path.exists(out):
        raise RuntimeError("Matchering n'a rien écrit")
    return {"file": out}


# --------------------------------------------------------------------------------------------- ACE-Step

def _http(method, url, body=None, timeout=30):
    import urllib.request
    data = None
    headers = {}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def _healthy(base):
    try:
        _http("GET", base + "/health", timeout=3)
        return True
    except Exception:
        return False


def _tail(path, n=4000):
    try:
        with open(path, "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - n))
            return f.read().decode("utf-8", "replace")
    except OSError:
        return ""


def ace_server_cmd(ace_dir):
    if os.name == "nt":
        exe = os.path.join(ace_dir, ".venv", "Scripts", "acestep-api.exe")
        py = os.path.join(ace_dir, ".venv", "Scripts", "python.exe")
    else:
        exe = os.path.join(ace_dir, ".venv", "bin", "acestep-api")
        py = os.path.join(ace_dir, ".venv", "bin", "python")
    if os.path.exists(exe):
        return [exe]
    if os.path.exists(py):
        return [py, "-m", "acestep.api_server"]
    raise RuntimeError("ACE-Step n'est pas installé (%s)" % ace_dir)


def ace_start_server(job, st):
    """Démarre le serveur ACE-Step en arrière-plan (il reste ouvert après la tâche) et attend qu'il réponde."""
    import subprocess
    port = int(job.get("port", 8001))
    base = "http://127.0.0.1:%d" % port
    if _healthy(base):
        return base
    ace_dir = job["ace_dir"]
    env = dict(os.environ)
    env.update({
        "ACESTEP_API_HOST": "127.0.0.1", "ACESTEP_API_PORT": str(port),
        "ACESTEP_ON_DEMAND_MODEL_LOAD": "true",
        "ACESTEP_CHECKPOINTS_DIR": os.path.join(ace_dir, "checkpoints"),
        "ACESTEP_CONFIG_PATH": job.get("start_model", "acestep-v15-turbo"),
        "HF_HOME": os.path.join(job["data_dir"], "hf"),
        "PYTHONUTF8": "1",
    })
    if job.get("lm_model"):
        env["ACESTEP_LM_MODEL_PATH"] = job["lm_model"]
    env.pop("PYTHONPATH", None)
    log_path = os.path.join(job["data_dir"], "ace_server.log")
    log = open(log_path, "ab")
    kw = {"cwd": ace_dir, "env": env, "stdout": log, "stderr": subprocess.STDOUT, "stdin": subprocess.DEVNULL}
    if os.name == "nt":
        kw["creationflags"] = 0x00000008 | 0x00000200 | 0x08000000  # DETACHED, NEW_GROUP, NO_WINDOW
    else:
        kw["start_new_session"] = True
    p = subprocess.Popen(ace_server_cmd(ace_dir), **kw)
    with open(os.path.join(job["data_dir"], "ace_server.pid"), "w") as f:
        f.write(str(p.pid))
    t0 = time.time()
    limit = float(job.get("start_timeout", 3600))
    while time.time() - t0 < limit:
        if p.poll() is not None:
            raise RuntimeError("le serveur ACE-Step s'est arrêté au démarrage. Fin du journal :\n" + _tail(log_path, 1500))
        if _healthy(base):
            return base
        tail = _tail(log_path, 600)
        if "Download" in tail or "download" in tail:
            st.set(stage="ACE-Step : téléchargement des modèles (la première fois, plusieurs Go)")
        else:
            st.set(stage="ACE-Step : démarrage du serveur (%d s)" % (time.time() - t0))
        time.sleep(2)
    raise RuntimeError("le serveur ACE-Step ne répond pas après %d s" % limit)


def ace_stop_server(data_dir):
    pid_path = os.path.join(data_dir, "ace_server.pid")
    try:
        pid = int(open(pid_path).read().strip())
    except Exception:
        return False
    try:
        if os.name == "nt":
            import subprocess
            subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True)
        else:
            os.kill(pid, 15)
    except Exception:
        pass
    try:
        os.remove(pid_path)
    except OSError:
        pass
    return True


def _find_lag(ref, out, sr, max_ms=20.0):
    """Décalage (échantillons) de out par rapport à ref, sur la zone la plus chargée (repris de DeBleed)."""
    import numpy as np
    n = min(len(ref), len(out))
    maxlag = max(1, int(sr * max_ms / 1000))
    win = min(n, int(sr) * 20)
    if win <= 4 * maxlag:
        return 0
    s0, best_e = 0, -1.0
    if n > win:
        for s in range(0, n - win + 1, win // 2):
            e = float(np.dot(out[s:s + win], out[s:s + win]))
            if e > best_e:
                best_e, s0 = e, s
    a = ref[s0:s0 + win].astype("float64")
    b = out[s0:s0 + win].astype("float64")
    import numpy.fft as F
    m = 1 << int(np.ceil(np.log2(2 * win)))
    c = F.irfft(F.rfft(b, m) * np.conj(F.rfft(a, m)), m)
    lags = np.concatenate([np.arange(0, maxlag + 1), np.arange(-maxlag, 0)])
    vals = np.concatenate([c[:maxlag + 1], c[-maxlag:]])
    k = int(np.argmax(vals))
    if vals[k] <= 0 or vals[k] < 1.05 * c[0]:
        return 0
    return int(lags[k])


def _shift(x, d):
    import numpy as np
    if d == 0:
        return x
    y = np.zeros_like(x)
    if d > 0:
        y[:len(x) - d] = x[d:]
    else:
        y[-d:] = x[:len(x) + d]
    return y


def job_ace(job, st):
    import tempfile
    import urllib.parse
    import numpy as np
    import gv_dsp as D
    mode = job["mode"]
    st.set(stage="ACE-Step : connexion au serveur", progress=1)
    base = ace_start_server(job, st)
    req = {
        "prompt": job.get("prompt", ""), "lyrics": job.get("lyrics", ""),
        "audio_format": "wav32", "batch_size": int(job.get("batch", 1)),
        "vocal_language": job.get("language", "en") or "en",
        "thinking": bool(job.get("thinking", mode in ("text2music", "loop"))), "use_format": False,
    }
    model = "acestep-v15-base" if mode in ("lego", "extract", "complete") else job.get("model", "acestep-v15-turbo")
    req["model"] = model
    if job.get("steps"):
        req["inference_steps"] = int(job["steps"])
    elif model == "acestep-v15-base":
        req["inference_steps"] = 50
    seed = job.get("seed")
    if seed is not None and int(seed) >= 0:
        req["use_random_seed"], req["seed"] = False, int(seed)
    if job.get("instrumental") and mode in ("text2music", "loop"):
        req["lyrics"] = "[Instrumental]"
    if job.get("bpm"):
        req["bpm"] = int(round(float(job["bpm"])))
    if job.get("key"):
        req["key_scale"] = job["key"]
    if job.get("time_signature"):
        req["time_signature"] = str(job["time_signature"])
    tmpd = os.path.join(tempfile.gettempdir(), "grindvince_ace")
    os.makedirs(tmpd, exist_ok=True)
    src = None
    x = sr = None
    ctx = (0, 0)
    if mode == "loop":
        req["task_type"] = "text2music"
        req["audio_duration"] = float(D.needed_seconds(int(job["bars"]), int(job.get("beats_per_bar", 4)), float(job["bpm"])))
    elif mode == "text2music":
        req["task_type"] = "text2music"
        req["audio_duration"] = max(10.0, min(600.0, float(job.get("duration", 60))))
    else:
        x, sr = D.read_wav(job["input"])
        n = len(x)
        y = x
        if mode == "repaint":
            a, b = float(job["repaint_start"]), float(job["repaint_end"])
            c0 = max(0.0, a - float(job.get("context", 20.0)))
            c1 = min(n / sr, b + float(job.get("context", 20.0)))
            ctx = (int(c0 * sr), int(c1 * sr))
            y = x[ctx[0]:ctx[1]]
            req["repainting_start"] = round(a - c0, 3)
            req["repainting_end"] = round(b - c0, 3)
            req["repaint_mode"] = job.get("repaint_mode", "balanced")
            req["repaint_strength"] = float(job.get("repaint_strength", 0.5))
        if len(y) / sr > 600:
            raise RuntimeError("l'audio envoyé dépasse 10 minutes (limite d'ACE-Step)")
        src = os.path.join(tmpd, "src_%d.wav" % os.getpid())
        D.write_wav(src, D.resample(y, sr, 48000), 48000)
        req["src_audio_path"] = src
        req["task_type"] = mode
        req["audio_duration"] = round(len(y) / sr, 3)
        if mode == "cover":
            req["audio_cover_strength"] = float(job.get("cover_strength", 0.6))
        if mode in ("lego", "extract"):
            req["track_name"] = job["track"]
        if mode == "complete":
            req["track_classes"] = job.get("tracks") or []
    try:
        st.set(stage="ACE-Step : envoi de la demande", progress=3)
        r = json.loads(_http("POST", base + "/release_task", req, timeout=60))
        data = r.get("data") or {}
        tid = data.get("task_id")
        if not tid:
            raise RuntimeError("réponse inattendue du serveur : %s" % str(r)[:300])
        t0 = time.time()
        limit = float(job.get("timeout", 3600))
        items = None
        while time.time() - t0 < limit:
            time.sleep(1.0)
            q = json.loads(_http("POST", base + "/query_result", {"task_id_list": [tid]}, timeout=30))
            lst = q.get("data") or []
            if not lst:
                continue
            it = lst[0]
            status = int(it.get("status", 0))
            try:
                res = json.loads(it.get("result") or "[]")
            except Exception:
                res = []
            if status == 1:
                items = res
                break
            if status == 2:
                err = (res[0].get("error") if res and isinstance(res[0], dict) else None) or it.get("progress_text") or "échec"
                raise RuntimeError("ACE-Step : %s" % err)
            prog = res[0].get("progress") if res and isinstance(res[0], dict) else None
            stage = (res[0].get("stage") if res and isinstance(res[0], dict) else "") or ""
            txt = it.get("progress_text") or stage or "génération"
            pct = int(5 + 85 * float(prog)) if isinstance(prog, (int, float)) and prog <= 1 else None
            if pct is not None:
                st.set(stage="ACE-Step : %s" % str(txt)[:120], progress=pct)
            else:
                st.set(stage="ACE-Step : %s" % str(txt)[:120])
        if items is None:
            raise RuntimeError("ACE-Step : pas de résultat après %d s" % limit)
    finally:
        if src:
            try:
                os.remove(src)
            except OSError:
                pass
    st.set(stage="Récupération et calage", progress=92)
    out_dir = job["out_dir"]
    os.makedirs(out_dir, exist_ok=True)
    files, infos = [], []
    for k, it in enumerate(items):
        f = it.get("file") or ""
        if not f:
            continue
        raw = os.path.join(tmpd, "res_%d_%d.wav" % (os.getpid(), k))
        if f.startswith("/v1/audio") or f.startswith("http"):
            url = f if f.startswith("http") else base + f
        elif os.path.exists(f):
            url = None
            import shutil
            shutil.copyfile(f, raw)
        else:
            url = base + "/v1/audio?path=" + urllib.parse.quote(f)
        if url:
            with open(raw, "wb") as fh:
                fh.write(_http("GET", url, timeout=120))
        y, ysr = D.read_wav(raw)
        os.remove(raw)
        info = {"metas": it.get("metas") or {}, "seed": it.get("seed_value")}
        if mode == "text2music":
            y, ai = D.align_start(y, ysr, hint=float(job["bpm"]) if job.get("bpm") else None)
            info.update(ai)
        elif mode == "loop":
            y, li = D.make_loop(y, ysr, int(job["bars"]), int(job.get("beats_per_bar", 4)), float(job["bpm"]))
            info.update(li)
        else:
            z = D.resample(y, ysr, sr)
            if mode == "repaint":
                seg = D.fit_length(z, ctx[1] - ctx[0])
                if seg.shape[1] != x.shape[1]:
                    seg = seg.mean(axis=1, keepdims=True) if x.shape[1] == 1 else np.repeat(seg[:, :1], x.shape[1], axis=1)
                lag = _find_lag(D.mono(x[ctx[0]:ctx[1]]), D.mono(seg), sr)
                seg = _shift(seg, lag)
                full = x.copy()
                a, b = ctx
                full[a:b] = seg
                fade = min(int(0.05 * sr), (b - a) // 4)
                if fade > 1:                  # fondus de 50 ms dans le contexte (zone non repeinte)
                    t = np.linspace(0.0, 1.0, fade, dtype=np.float32)[:, None]
                    if a > 0:
                        full[a:a + fade] = x[a:a + fade] * (1 - t) + seg[:fade] * t
                    if b < len(x):
                        full[b - fade:b] = seg[-fade:] * (1 - t) + x[b - fade:b] * t
                y, info["lag"] = full, lag
            else:
                z = D.fit_length(z, len(x))
                if mode in ("cover", "complete", "extract"):
                    lag = _find_lag(D.mono(x), D.mono(z), sr)
                    z = _shift(z, lag)
                    info["lag"] = lag
                y = z
            ysr = sr
            info["samples"] = len(y)
        path = os.path.join(out_dir, "%s - %d.wav" % (job.get("base_name", "ACE-Step"), k + 1))
        i = 2
        while os.path.exists(path):
            path = os.path.join(out_dir, "%s - %d (%d).wav" % (job.get("base_name", "ACE-Step"), k + 1, i))
            i += 1
        D.write_wav(path, y, ysr)
        info["sr"] = ysr
        files.append(path)
        infos.append(info)
    if not files:
        raise RuntimeError("ACE-Step n'a renvoyé aucun fichier")
    return {"files": files, "infos": infos}


def job_ace_stop(job, st):
    return {"stopped": ace_stop_server(job["data_dir"])}


# --------------------------------------------------------------------------------------------- lancement

KINDS = {"audio2midi": job_audio2midi, "master": job_master, "matchering": job_matchering, "ace": job_ace,
         "ace_stop": job_ace_stop}


def run(job_path):
    no_console_windows()
    with open(job_path, encoding="utf-8") as f:
        job = json.load(f)
    st = Status(job["status"])
    st.set(state="running", stage="Démarrage", progress=0)
    st.heartbeat()
    log = open(job["log"], "w", encoding="utf-8", buffering=1)
    sys.stdout = log
    sys.stderr = LogProgress(log, st)
    try:
        add_bin(job.get("bin_dir"))
        if job.get("tmp_dir"):
            os.makedirs(job["tmp_dir"], exist_ok=True)
        res = KINDS[job["kind"]](job, st)
        write_json(job["result"], res)
        st.set(state="done", stage="Terminé", progress=100)
    except Exception as e:
        traceback.print_exc()
        st.set(state="error", error="%s: %s" % (type(e).__name__, e))
    finally:
        log.flush()


def prefetch(base):
    models = os.path.join(base, "models")
    tmp = os.path.join(base, "tmp")
    os.makedirs(models, exist_ok=True)
    os.makedirs(tmp, exist_ok=True)
    add_bin(os.path.join(base, "bin"))
    import numpy, scipy  # noqa: F401
    import matchering  # noqa: F401
    import gv_dsp  # noqa: F401
    sep = Separation(models, tmp)
    for m in (DEMUCS, DRUMSEP):
        print("Chargement du modele :", m)
        sep._get(m)
    try:
        import torch
        print("PyTorch", torch.__version__, "- GPU CUDA :", torch.cuda.is_available())
    except Exception:
        pass
    print("OK")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--prefetch":
        prefetch(sys.argv[2])
    else:
        run(sys.argv[1])
