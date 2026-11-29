# gv_dsp.py - traitement du signal du moteur grindvince_AI (numpy + scipy uniquement)
#
# Licence GPL-3.0. Ce fichier contient des portages d'AI Music Studio v1.0.3 (pierrecinema, GPL-3.0,
# https://github.com/pierrecinema/ai-music-studio) :
#   - services/samples.py : analyze()            -> beat_grid()
#   - services/transcribe.py                     -> key_of, chords_of, merge_fragments, monophonic, nmf_drums
#   - services/loopmake.py, services/startalign.py
#   - audio/master/dsp.ts (mesures BS.1770, true peak, crossovers) et audio/master/assistant.ts (règles)
# et des réimplémentations en numpy d'algorithmes de librosa (ISC) : onset_strength, tempo, beat_track,
# peak_pick, onset_detect. Le reste (YIN, notes, batterie par stems DrumSep) est écrit pour ce projet.
import math

import numpy as np
from scipy import signal
from scipy.ndimage import maximum_filter1d, uniform_filter1d, median_filter

TINY = 1e-12

# --------------------------------------------------------------------------------------------- fichiers

def read_wav(path):
    """(données float32 (n, ch), fréquence). WAV entier ou flottant."""
    from scipy.io import wavfile
    sr, x = wavfile.read(path)
    if x.dtype == np.int16:
        x = x.astype(np.float32) / 32768.0
    elif x.dtype == np.int32:
        x = x.astype(np.float32) / 2147483648.0
    elif x.dtype == np.uint8:
        x = (x.astype(np.float32) - 128.0) / 128.0
    else:
        x = x.astype(np.float32)
    if x.ndim == 1:
        x = x[:, None]
    return x, int(sr)


def write_wav(path, x, sr):
    """WAV 32 bits flottant."""
    from scipy.io import wavfile
    x = np.asarray(x, dtype=np.float32)
    wavfile.write(path, int(sr), x)


def mono(x):
    return x if x.ndim == 1 else x.mean(axis=1)


def resample(x, sr_in, sr_out):
    """Rééchantillonnage en phase linéaire (sans décalage temporel)."""
    if int(sr_in) == int(sr_out):
        return np.asarray(x, dtype=np.float32)
    g = math.gcd(int(sr_in), int(sr_out))
    return signal.resample_poly(x, int(sr_out) // g, int(sr_in) // g, axis=0).astype(np.float32)


def fit_length(x, n):
    if len(x) >= n:
        return x[:n]
    pad = np.zeros((n - len(x),) + x.shape[1:], dtype=x.dtype)
    return np.concatenate([x, pad], axis=0)


# --------------------------------------------------------------------------------------------- spectres

def _frames(y, n_fft, hop, center=True):
    y = np.asarray(y, dtype=np.float32)
    if center:
        mode = "reflect" if len(y) > n_fft // 2 else "constant"
        y = np.pad(y, n_fft // 2, mode=mode)
    if len(y) < n_fft:
        y = np.pad(y, (0, n_fft - len(y)))
    return np.lib.stride_tricks.sliding_window_view(y, n_fft)[::hop]


def stft_mag(y, n_fft=2048, hop=512, center=True, chunk=2048):
    """|STFT| (bins, trames), fenêtre de Hann, trames centrées comme librosa."""
    fr = _frames(y, n_fft, hop, center)
    win = signal.get_window("hann", n_fft).astype(np.float32)
    out = np.empty((n_fft // 2 + 1, len(fr)), dtype=np.float32)
    for i in range(0, len(fr), chunk):
        out[:, i:i + chunk] = np.abs(np.fft.rfft(fr[i:i + chunk] * win, axis=1)).T
    return out


def fft_frequencies(sr, n_fft):
    return np.fft.rfftfreq(n_fft, 1.0 / sr)


def _hz_to_mel(f):
    f = np.asarray(f, dtype=np.float64)
    f_sp, min_log_hz = 200.0 / 3, 1000.0
    min_log_mel, logstep = min_log_hz / f_sp, math.log(6.4) / 27.0
    m = f / f_sp
    return np.where(f >= min_log_hz, min_log_mel + np.log(np.maximum(f, TINY) / min_log_hz) / logstep, m)


def _mel_to_hz(m):
    m = np.asarray(m, dtype=np.float64)
    f_sp, min_log_hz = 200.0 / 3, 1000.0
    min_log_mel, logstep = min_log_hz / f_sp, math.log(6.4) / 27.0
    return np.where(m >= min_log_mel, min_log_hz * np.exp(logstep * (m - min_log_mel)), f_sp * m)


def mel_frequencies(n_mels, fmin=0.0, fmax=11025.0):
    return _mel_to_hz(np.linspace(_hz_to_mel(fmin), _hz_to_mel(fmax), n_mels))


def mel_filter(sr, n_fft, n_mels=128, fmin=0.0, fmax=None):
    """Banc de filtres mel (Slaney, normalisé en aire), comme librosa.filters.mel."""
    fmax = sr / 2.0 if fmax is None else fmax
    fftfreqs = fft_frequencies(sr, n_fft)
    mel_f = mel_frequencies(n_mels + 2, fmin, fmax)
    fdiff = np.diff(mel_f)
    ramps = mel_f[:, None] - fftfreqs[None, :]
    lower = -ramps[:-2] / fdiff[:-1, None]
    upper = ramps[2:] / fdiff[1:, None]
    w = np.maximum(0, np.minimum(lower, upper))
    w *= (2.0 / (mel_f[2:n_mels + 2] - mel_f[:n_mels]))[:, None]
    return w.astype(np.float32)


def onset_strength(y=None, sr=22050, hop=512, n_fft=2048, n_mels=128, fmax=None, power=None):
    """Force d'attaque (flux spectral mel en dB), alignée comme librosa.onset.onset_strength."""
    if power is None:
        power = stft_mag(y, n_fft, hop) ** 2
    M = mel_filter(sr, n_fft, n_mels, fmax=fmax) @ power
    db = 10.0 * np.log10(np.maximum(1e-10, M))
    db = np.maximum(db, db.max() - 80.0)
    d = np.maximum(0.0, db[:, 1:] - db[:, :-1]).mean(axis=0)
    pad = 1 + n_fft // (2 * hop)
    env = np.concatenate([np.zeros(pad), d])[:M.shape[1]]
    if len(env) < M.shape[1]:
        env = np.pad(env, (0, M.shape[1] - len(env)))
    return env.astype(np.float64)


def frames_to_time(f, sr, hop):
    return np.asarray(f, dtype=np.float64) * hop / float(sr)


def time_to_frames(t, sr, hop):
    return np.floor(np.asarray(t, dtype=np.float64) * sr / hop).astype(int)


# --------------------------------------------------------------------------------------------- pics, tempo, temps

def peak_pick(x, pre_max, post_max, pre_avg, post_avg, delta, wait):
    """Maxima locaux au-dessus de la moyenne locale + delta (librosa.util.peak_pick)."""
    x = np.asarray(x, dtype=np.float64)
    if len(x) == 0:
        return np.array([], dtype=int)
    max_len = int(pre_max + post_max)
    max_origin = int(math.ceil(0.5 * (pre_max - post_max)))
    mov_max = maximum_filter1d(x, max(1, max_len), mode="constant", origin=max_origin, cval=x.min())
    avg_len = int(pre_avg + post_avg)
    avg_origin = int(math.ceil(0.5 * (pre_avg - post_avg)))
    mov_avg = uniform_filter1d(x, max(1, avg_len), mode="nearest", origin=avg_origin)
    n = 0
    while n - pre_avg < 0 and n < len(x):
        mov_avg[n] = np.mean(x[max(0, n - pre_avg):n + post_avg])
        n += 1
    n = max(0, len(x) - post_avg)
    while n < len(x):
        mov_avg[n] = np.mean(x[max(0, n - pre_avg):n + post_avg])
        n += 1
    det = x * (x == mov_max)
    det = det * (det >= mov_avg + delta)
    peaks, last = [], -np.inf
    for i in np.flatnonzero(det):
        if i > last + wait:
            peaks.append(i)
            last = i
    return np.array(peaks, dtype=int)


def onset_detect(env, sr, hop):
    """Images des attaques (librosa.onset.onset_detect, sans retour en arrière)."""
    e = np.asarray(env, dtype=np.float64)
    if len(e) == 0:
        return np.array([], dtype=int)
    e = e - e.min()
    m = e.max()
    if m <= 0:
        return np.array([], dtype=int)
    e = e / m
    return peak_pick(e, int(0.03 * sr // hop), int(0.0 * sr // hop + 1), int(0.10 * sr // hop),
                     int(0.10 * sr // hop + 1), 0.07, int(0.03 * sr // hop))


def tempo_estimate(env, sr, hop, start_bpm=120.0, std_bpm=1.0, ac_size=8.0, max_tempo=320.0):
    """Tempo global : autocorrélation de la force d'attaque, a priori log-normal (librosa.feature.tempo)."""
    win = int(ac_size * sr // hop)
    e = np.pad(np.asarray(env, dtype=np.float64), (win // 2, win // 2), mode="linear_ramp", end_values=(0, 0))
    fr = np.lib.stride_tricks.sliding_window_view(e, win)[::4]
    fr = fr * signal.get_window("hann", win)
    n = 1 << int(math.ceil(math.log2(2 * win - 1)))
    acc = np.zeros(win)
    for i in range(0, len(fr), 512):
        F = np.fft.rfft(fr[i:i + 512], n=n, axis=1)
        ac = np.fft.irfft(F * np.conj(F), n=n, axis=1)[:, :win]
        mx = np.max(np.abs(ac), axis=1, keepdims=True)
        acc += np.sum(ac / np.maximum(mx, TINY), axis=0)
    tg = acc / max(1, len(fr))
    with np.errstate(divide="ignore"):
        bpms = 60.0 * sr / (hop * np.arange(win, dtype=np.float64))
        logprior = -0.5 * ((np.log2(bpms) - np.log2(start_bpm)) / std_bpm) ** 2
    logprior[~np.isfinite(bpms)] = -np.inf
    logprior[bpms > max_tempo] = -np.inf
    best = int(np.argmax(np.log1p(1e6 * np.maximum(tg, 0)) + logprior))
    return float(bpms[best])


def beat_track(env, sr, hop, start_bpm=120.0, tightness=100.0, trim=True):
    """Suivi des temps par programmation dynamique (Ellis 2007, comme librosa.beat.beat_track).
    Renvoie (tempo, images des temps)."""
    env = np.asarray(env, dtype=np.float64)
    if not env.any() or len(env) < 8:
        return 0.0, np.array([], dtype=int)
    bpm = tempo_estimate(env, sr, hop, start_bpm)
    period = int(round(60.0 * sr / hop / bpm))
    if period < 2:
        return bpm, np.array([], dtype=int)
    onset = env / (env.std(ddof=1) + TINY)
    w = np.exp(-0.5 * (np.arange(-period, period + 1) * 32.0 / period) ** 2)
    local = signal.convolve(onset, w, mode="same")
    n = len(local)
    backlink = np.full(n, -1, dtype=int)
    cum = np.zeros(n)
    window = np.arange(-2 * period, -int(round(period / 2.0)) + 1)
    txwt = -tightness * np.log(-window / float(period)) ** 2
    first, lmax = True, local.max()
    for i in range(n):
        z = max(0, min(-window[0], len(window)))
        cand = txwt.copy()
        cand[z:] = cand[z:] + cum[window[z:]]
        b = int(np.argmax(cand))
        cum[i] = local[i] + cand[b]
        if first and local[i] < 0.01 * lmax:
            backlink[i] = -1
        else:
            backlink[i] = window[b]
            first = False
        window = window + 1
    pad = np.pad(cum, 1, mode="edge")
    maxes = (cum > pad[:-2]) & (cum >= pad[2:])
    if not maxes.any():
        return bpm, np.array([], dtype=int)
    med = np.median(cum[maxes])
    cand_tail = np.flatnonzero(cum * maxes * 2 > med)
    if len(cand_tail) == 0:
        return bpm, np.array([], dtype=int)
    beats = [int(cand_tail.max())]
    while backlink[beats[-1]] >= 0:
        beats.append(int(backlink[beats[-1]]))
    beats = np.array(beats[::-1], dtype=int)
    if len(beats):
        smooth = signal.convolve(local[beats], signal.get_window("hann", 5, fftbins=False), mode="same")
        th = 0.5 * float(np.sqrt(np.mean(smooth ** 2))) if trim else 0.0
        valid = np.flatnonzero(smooth > th)
        beats = beats[valid.min():valid.max()] if len(valid) else beats[:0]
    return bpm, beats


# --------------------------------------------------------------------------------------------- grille de tempo

def beat_grid(y, sr=22050, max_s=240.0, hint=None, snap=0.04):
    """Tempo, premier temps et premier temps fort (portage de AMS services/samples.py analyze()).
    y : mono. hint : tempo attendu (projet, demande) ; le tempo mesuré est alors seulement doublé ou divisé par
    deux pour s'en approcher (les trackers trouvent souvent la moitié en metal), et pris tel quel s'il est à
    moins de `snap` (4 %). Renvoie {bpm, first_beat, downbeat, steady, ...} ou bpm=None."""
    hop = 256
    y = np.asarray(y, dtype=np.float32)[:int(max_s * sr)]
    if len(y) < sr:
        return {"bpm": None, "first_beat": None, "note": "Trop court pour avoir un tempo."}
    power = stft_mag(y, 2048, hop) ** 2
    env = onset_strength(sr=sr, hop=hop, n_fft=2048, power=power)
    tempo, beats = beat_track(env, sr, hop, start_bpm=float(hint) if hint else 120.0)
    times = frames_to_time(beats, sr, hop)
    guess = float(tempo)
    if len(times) < 3 or guess <= 0:
        return {"bpm": None, "first_beat": None, "note": "Pas de pulsation régulière trouvée."}
    bpm = guess
    if len(times) >= 6:
        k = np.arange(len(times))
        slope, icpt = np.polyfit(k, times, 1)
        res = times - (icpt + slope * k)
        keep = np.abs(res) < max(0.03, 2 * float(np.std(res)))
        if keep.sum() >= 5:
            slope, icpt = np.polyfit(k[keep], times[keep], 1)
        if slope > 0 and abs(60.0 / slope - guess) / guess < 0.08:
            bpm = 60.0 / slope
    while bpm < 70:
        bpm *= 2
    while bpm > 180:
        bpm /= 2
    locked = False
    if hint:
        bpm = fold_tempo(bpm, float(hint))
        if snap > 0 and abs(bpm - hint) / hint < snap:
            bpm, locked = float(hint), True
    ft = frames_to_time(np.arange(len(env)), sr, hop)
    e = np.maximum(env - np.median(env), 0)
    best, best_r = bpm, -1.0
    for cand in ([] if locked else np.arange(bpm * 0.985, bpm * 1.015, 0.01)):
        r = abs(np.sum(e * np.exp(2j * np.pi * ft * cand / 60.0)))
        if r > best_r:
            best, best_r = float(cand), r
    bpm = best
    low = onset_strength(sr=sr, hop=hop, n_fft=2048, n_mels=32, fmax=160, power=power)
    hits = frames_to_time(onset_detect(low, sr, hop), sr, hop)
    if len(hits) < 16:
        hits = frames_to_time(onset_detect(env, sr, hop), sr, hop)

    def grid_error(b):
        iv = 60.0 / b
        if len(hits) < 8:
            return 0.0
        z = np.sum(np.exp(2j * np.pi * (hits % iv) / iv))
        ph = (np.angle(z) % (2 * np.pi)) / (2 * np.pi) * iv
        d = np.abs((hits - ph + iv / 2) % iv - iv / 2)
        near = d[d < iv / 6]
        return float(np.median(near)) if len(near) >= 8 else 0.0

    fitted_err = grid_error(bpm)
    for step in (() if locked else (1.0, 0.5)):
        r = round(bpm / step) * step
        if abs(r - bpm) <= 0.1 and grid_error(r) <= fitted_err + 0.003:
            bpm = float(r)
            break
    interval = 60.0 / bpm

    def circ(t, w):
        z = np.sum(w * np.exp(2j * np.pi * (t % interval) / interval))
        return float((np.angle(z) % (2 * np.pi)) / (2 * np.pi) * interval) if abs(z) > 1e-9 else None

    phase = circ(times, np.ones(len(times)))
    if phase is None:
        phase = float(times[0] % interval)

    def low_at(ph):
        grid = ph + np.arange(int((len(y) / sr - ph) / interval)) * interval
        idx = np.clip(time_to_frames(grid, sr, hop), 0, len(low) - 1)
        return float(np.mean([low[max(0, j - 2):j + 3].max() for j in idx])) if len(idx) else 0.0

    if low_at((phase + interval / 2) % interval) > 1.25 * low_at(phase):
        phase = (phase + interval / 2) % interval
    peaks = onset_detect(env, sr, hop)
    if len(peaks) >= 4:
        pt = frames_to_time(peaks, sr, hop)
        d = (pt - phase + interval / 2) % interval - interval / 2
        near = np.abs(d) < interval / 6
        if near.sum() >= 4:
            w = env[peaks][near]
            if w.sum() > 0:
                phase = (phase + float(np.sum(w * d[near]) / np.sum(w))) % interval
    # calage fin : AMS recule la grille d'une trame (retard mesuré de l'enveloppe de librosa). Ici on mesure
    # directement le début des attaques graves (enveloppe d'énergie à 2,9 ms, filtre passe-bas sans déphasage)
    sos = signal.butter(4, 200.0, btype="low", fs=sr, output="sos")
    lowsig = signal.sosfiltfilt(sos, y.astype(np.float64))
    ah = np.array([h[0] for h in stem_hits(lowsig, sr, rise=6.0, floor=30.0, wait=interval * 0.4)])
    fine = False
    if len(ah) >= 8:
        d = (ah - phase + interval / 2) % interval - interval / 2
        near = np.abs(d) < interval / 8
        if near.sum() >= 8:
            phase = (phase + float(np.median(d[near]))) % interval
            fine = True
    if not fine:
        phase = (phase - hop / sr) % interval
    first = phase
    downbeat, lowscore = first, np.zeros(4)
    n_beats = int((len(y) / sr - first) / interval)
    if n_beats >= 8:
        grid = first + np.arange(n_beats) * interval
        idx = np.clip(time_to_frames(grid, sr, hop), 0, len(low) - 1)
        strength = np.array([low[max(0, j - 2):j + 3].max() for j in idx])
        lowscore = np.array([strength[b::4].mean() for b in range(4)])
        downbeat = first + int(np.argmax(lowscore)) * interval
    steady = True
    pk = onset_detect(low, sr, hop)
    if len(pk) >= 24:
        w = low[pk]
        ht = frames_to_time(pk, sr, hop)[w > np.percentile(w, 60)]
        sd = (ht - first + interval / 2) % interval - interval / 2
        on = np.abs(sd) < 0.06
        thirds = [sd[on & (ht >= a * ht.max()) & (ht < b * ht.max())] for a, b in ((0, 1 / 3), (1 / 3, 2 / 3), (2 / 3, 1.01))]
        meds = [float(np.median(x)) for x in thirds if len(x) >= 6]
        if (len(meds) >= 2 and max(meds) - min(meds) > 0.02) or float(np.mean(np.abs(sd) < 0.03)) < 0.5:
            steady = False
    return {"bpm": round(float(bpm), 3), "locked": locked, "first_beat": round(max(0.0, float(first)), 4),
            "downbeat": round(max(0.0, float(downbeat)), 4), "steady": steady,
            "low_phase_score": [float(v) for v in lowscore], "beats": int(len(times))}


# --------------------------------------------------------------------------------------------- tonalité, accords

KEY_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
KEY_NAMES_FR = ["Do", "Do#", "Ré", "Ré#", "Mi", "Fa", "Fa#", "Sol", "Sol#", "La", "La#", "Si"]
_MAJ = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
_MIN = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
QUAL_PENALTY = {"": 0.0, "m": 0.0, "5": 0.02, "7": 0.07, "maj7": 0.07, "m7": 0.07, "dim": 0.04, "sus4": 0.04}
_QUAL = {"": [0, 4, 7], "m": [0, 3, 7], "7": [0, 4, 7, 10], "maj7": [0, 4, 7, 11], "m7": [0, 3, 7, 10],
         "dim": [0, 3, 6], "sus4": [0, 5, 7], "5": [0, 7]}


def harmonic_mag(S, kernel=17):
    """Partie harmonique d'un |STFT| (HPSS par filtres médians, masque doux), comme librosa.effects.harmonic."""
    H = median_filter(S, size=(1, kernel), mode="reflect")
    P = median_filter(S, size=(kernel, 1), mode="reflect")
    mask = H ** 2 / (H ** 2 + P ** 2 + TINY)
    return S * mask


def chroma_from_mag(S, sr, n_fft, fmin=55.0, fmax=2500.0):
    """Chroma (12, trames) : chaque case de fréquence va à sa classe de hauteur, pondérée selon sa
    distance au demi-ton ; normalisée par trame (max = 1)."""
    f = fft_frequencies(sr, n_fft)
    sel = (f >= fmin) & (f <= fmax)
    midi = 69 + 12 * np.log2(f[sel] / 440.0)
    near = np.round(midi)
    w = np.exp(-0.5 * ((midi - near) / 0.35) ** 2)
    pc = (near.astype(int) % 12)
    C = np.zeros((12, sel.sum()), dtype=np.float32)
    C[pc, np.arange(sel.sum())] = w
    ch = C @ S[sel]
    mx = ch.max(axis=0, keepdims=True)
    return ch / np.maximum(mx, 1e-9)


def key_of(chroma_sum):
    """Krumhansl-Schmuckler : (fondamentale 0..11, 'major' | 'minor', corrélation)."""
    best = (0, "major", -2.0)
    for r in range(12):
        for prof, mode in ((_MAJ, "major"), (_MIN, "minor")):
            c = float(np.corrcoef(np.roll(prof, r), chroma_sum)[0, 1])
            if c > best[2]:
                best = (r, mode, c)
    return best


def bass_classes(bass_notes, a, b):
    """Classes de hauteur jouées par la basse entre a et b (s), pondérées par la durée."""
    w = np.zeros(12)
    for n in bass_notes or ():
        o = min(b, n["end"]) - max(a, n["start"])
        if o > 0:
            w[n["pitch"] % 12] += o
    return w


def chords_of(chroma, times, first_bar, spb, beats, step=2, power_chords=True, bass_notes=None):
    """L'accord de chaque demi-mesure (gabarits sur le chroma), fusionné tant qu'il ne change pas.
    power_chords : ajoute les accords de quinte (« 5 »), fréquents en metal.
    bass_notes : notes de basse transcrites ; la note que la basse tient le plus est le plus souvent la
    fondamentale (même règle que la détection d'accords MIDI d'AMS, band.ts)."""
    qual = dict(_QUAL)
    if not power_chords:
        qual.pop("5")
    temps = []
    for r in range(12):
        for q, iv in qual.items():
            v = np.zeros(12)
            v[[(r + i) % 12 for i in iv]] = 1
            v[r] += 0.3
            temps.append((KEY_NAMES[r] + q, r, q, v / np.linalg.norm(v)))
    out = []
    for k in range(0, max(0, beats), step):
        a, b = first_bar + k * spb, first_bar + (k + step) * spb
        sel = (times >= a) & (times < b)
        if not sel.any():
            break
        c = chroma[:, sel].mean(axis=1)
        if c.max() < 1e-3:
            continue
        c = c / (np.linalg.norm(c) + 1e-9)
        bw = bass_classes(bass_notes, a, b)
        bonus = np.zeros(12)
        if bw.sum() > 0:
            bonus[int(np.argmax(bw))] = 0.12 * float(bw.max() / bw.sum())
        # les accords à 4 notes sont pénalisés plus que dans AMS : la 3e harmonique de la tierce et de la quinte
        # d'une guitare saturée ressemble sinon à une septième
        scores = [(float(np.dot(c, v)) - QUAL_PENALTY.get(q, 0.03) + bonus[r], n, r, q) for n, r, q, v in temps]
        s, name, r, q = max(scores)
        if out and out[-1]["name"] == name:
            out[-1]["beats"] += step
        else:
            out.append({"beat": k, "beats": step, "name": name, "root": r, "quality": q, "confidence": round(s, 2)})
    return out


def downbeat_choice(low_score, chroma, ctimes, first, spb, n_beats):
    """Premier temps fort : attaques graves par phase (AMS samples) + changements d'harmonie par phase
    (AMS transcribe.analyze_song). Renvoie l'indice de phase 0..3."""
    change = np.zeros(4)
    prev = None
    for k in range(n_beats):
        sel = (ctimes >= first + k * spb) & (ctimes < first + (k + 1) * spb)
        if not sel.any():
            continue
        c = chroma[:, sel].mean(axis=1)
        c = c / (np.linalg.norm(c) + 1e-9)
        if prev is not None:
            change[k % 4] += 1 - float(np.dot(c, prev))
        prev = c
    ls = np.asarray(low_score, dtype=np.float64)
    score = ls / (ls.sum() + 1e-9) + change / (change.sum() + 1e-9)
    return int(np.argmax(score))


# --------------------------------------------------------------------------------------------- notes (une voix)

def merge_fragments(notes, gap=0.03, ratio=0.85):
    """Portage AMS : une note qui recommence sur la même hauteur sans attaque plus forte prolonge la précédente."""
    out, last = [], {}
    for n in sorted(notes, key=lambda n: n["start"]):
        p = last.get(n["pitch"])
        if p is not None and n["start"] <= p["end"] + gap and n["velocity"] < ratio * p["velocity"] + 8:
            p["end"] = max(p["end"], n["end"])
            continue
        m = dict(n)
        out.append(m)
        last[n["pitch"]] = m
    return out


def monophonic(notes, kind="melody", lo=None, hi=None, merge=True):
    """Portage AMS : une seule voix (basse : la plus grave sauf si une plus aiguë est bien plus forte),
    sans harmoniques ni « blips », chaque note finit où commence la suivante."""
    if lo is None:
        lo, hi = (23, 67) if kind == "bass" else (36, 96)
    src = merge_fragments(notes) if merge else [dict(n) for n in notes]
    ns = sorted((n for n in src if lo <= n["pitch"] <= hi), key=lambda n: (n["start"], -n["velocity"]))
    groups = []
    for n in ns:
        if groups and n["start"] - groups[-1][0]["start"] < 0.05:
            groups[-1].append(n)
        else:
            groups.append([n])
    line = []
    for g in groups:
        if kind == "bass":
            low = min(g, key=lambda n: n["pitch"])
            loud = max(g, key=lambda n: n["velocity"])
            pick = low if low["velocity"] >= 0.5 * loud["velocity"] else loud
        else:
            pick = max(g, key=lambda n: (n["velocity"], -n["pitch"]))
        p = line[-1] if line else None
        if p and pick["start"] < p["end"] - 0.03:
            if (pick["pitch"] - p["pitch"]) in (12, 19, 24) and pick["velocity"] < 1.2 * p["velocity"]:
                continue
            if kind == "bass" and pick["start"] - p["start"] > 0.06 and pick["end"] - pick["start"] < 0.2 \
                    and pick["velocity"] < 1.1 * p["velocity"]:
                continue
        line.append(dict(pick))
    for a, b in zip(line, line[1:]):
        if a["end"] > b["start"]:
            a["end"] = max(a["start"] + 0.03, b["start"])
    return line


def yin(y, sr, fmin, fmax, frame=2048, hop=256, thresh=0.15, chunk=1024):
    """Hauteur fondamentale par YIN (de Cheveigné & Kawahara 2002). Renvoie (f0 Hz ou 0, confiance, rms)."""
    W = frame // 2
    tau_min = max(2, int(sr / fmax))
    tau_max = min(W - 1, int(math.ceil(sr / fmin)))
    fr = _frames(y, frame, hop, center=True)
    nfr = len(fr)
    f0 = np.zeros(nfr)
    conf = np.zeros(nfr)
    rms = np.sqrt(np.mean(fr[:, W // 2:W // 2 + W] ** 2, axis=1)) if nfr else np.zeros(0)
    n = 1 << int(math.ceil(math.log2(frame + W)))
    taus = np.arange(tau_max + 1)
    for i in range(0, nfr, chunk):
        x = fr[i:i + chunk].astype(np.float64)
        a = x[:, :W]
        Fa = np.fft.rfft(a, n=n, axis=1)
        Fx = np.fft.rfft(x, n=n, axis=1)
        r = np.fft.irfft(np.conj(Fa) * Fx, n=n, axis=1)[:, :tau_max + 1]
        cs = np.concatenate([np.zeros((len(x), 1)), np.cumsum(x ** 2, axis=1)], axis=1)
        e0 = cs[:, W][:, None]
        et = cs[:, taus + W] - cs[:, taus]
        d = np.maximum(e0 + et - 2 * r, 0)
        d[:, 0] = 0
        cm = np.cumsum(d[:, 1:], axis=1)
        cmn = np.ones_like(d)
        cmn[:, 1:] = d[:, 1:] * np.arange(1, tau_max + 1) / np.maximum(cm, TINY)
        for j in range(len(x)):
            c = cmn[j]
            below = np.flatnonzero(c[tau_min:tau_max] < thresh)
            if len(below):
                t = tau_min + below[0]
                while t + 1 < tau_max and c[t + 1] < c[t]:
                    t += 1
            else:
                t = tau_min + int(np.argmin(c[tau_min:tau_max]))
                if c[t] > 0.35:
                    continue
            if 1 <= t < tau_max:
                a0, b0, c0 = c[t - 1], c[t], c[t + 1]
                den = a0 - 2 * b0 + c0
                tf = t + (0.5 * (a0 - c0) / den if abs(den) > TINY else 0.0)
            else:
                tf = float(t)
            if tf > 0:
                f0[i + j] = sr / tf
                conf[i + j] = 1.0 - min(1.0, c[t])
    return f0, conf, rms


def f0_notes(y, sr, kind="bass", hop=256):
    """Notes d'une ligne monophonique (basse ou mélodie) : YIN, découpe aux changements de hauteur et aux
    attaques, puis nettoyage AMS (monophonic). Notes en secondes depuis le début du fichier."""
    if kind == "bass":
        fmin, fmax, lo, hi, frame = 28.0, 420.0, 23, 67, 2048
    else:
        fmin, fmax, lo, hi, frame = 65.0, 1300.0, 36, 96, 1024
    f0, conf, rms = yin(y, sr, fmin, fmax, frame=frame, hop=hop)
    if len(f0) == 0:
        return []
    gate = max(float(rms.max()) * 10 ** (-42 / 20.0), 1e-5)
    voiced = (f0 > 0) & (rms > gate) & (conf > 0.5)
    midi = np.full(len(f0), np.nan)
    midi[voiced] = 69 + 12 * np.log2(f0[voiced] / 440.0)
    # lissage médian dans les passages voisés (supprime les sauts d'une trame)
    filled = np.where(voiced, midi, 0.0)
    sm = median_filter(filled, size=5, mode="nearest")
    midi = np.where(voiced, np.where(np.abs(sm - filled) < 0.8, filled, sm), np.nan)
    env = onset_strength(y, sr, hop, n_fft=1024, n_mels=64)
    onsets = set(int(v) for v in onset_detect(env, sr, hop))
    notes, cur = [], None
    dt = hop / float(sr)

    def close(c):
        if c and len(c["m"]) * dt >= 0.05:
            p = int(round(float(np.median(c["m"]))))
            notes.append({"pitch": p, "start": c["s"] * dt, "end": (c["e"] + 1) * dt, "amp": float(max(c["a"])),
                          "conf": float(np.mean(c["c"]))})

    run_off = 0
    for t in range(len(midi)):
        m = midi[t]
        if np.isnan(m):
            run_off += 1
            if cur and run_off >= 2:
                close(cur)
                cur = None
            continue
        run_off = 0
        if cur is None:
            cur = {"s": t, "e": t, "m": [m], "a": [rms[t]], "c": [conf[t]], "away": 0}
            continue
        ref = float(np.median(cur["m"][-8:]))
        new_note = False
        if abs(m - ref) > 0.6:
            cur["away"] += 1
            if cur["away"] >= 3:
                new_note = True
        else:
            cur["away"] = 0
        if t in onsets and t - cur["s"] >= 3:
            new_note = True
        if new_note:
            back = cur["away"] if cur["away"] >= 3 else 0
            if back:
                cur["m"] = cur["m"][:-back] or cur["m"]
                cur["e"] = max(cur["s"], t - back - 1)
            close(cur)
            s = t - back if back else t
            cur = {"s": s, "e": t, "m": list(midi[s:t + 1][~np.isnan(midi[s:t + 1])]) or [m],
                   "a": [rms[t]], "c": [conf[t]], "away": 0}
            continue
        cur["e"] = t
        cur["m"].append(m)
        cur["a"].append(rms[t])
        cur["c"].append(conf[t])
    close(cur)
    if not notes:
        return []
    top = float(np.percentile([n["amp"] for n in notes], 95)) or 1e-6
    out = []
    for n in notes:
        r = min(1.0, n["amp"] / top)
        out.append({"pitch": n["pitch"], "start": round(n["start"], 4), "end": round(n["end"], 4),
                    "velocity": int(np.clip(round(127 * math.sqrt(r)), 1, 127)), "confidence": round(n["conf"], 2)})
    return monophonic(out, "bass" if kind == "bass" else "melody", lo, hi)


# --------------------------------------------------------------------------------------------- batterie

def nmf_drums(y, sr=44100, iters=60):
    """Portage AMS (Dittmar & Gaertner 2014) : NMF semi-adaptative kick / caisse claire / charleston.
    Utilisé seulement si la séparation DrumSep n'est pas disponible."""
    hop = 256
    power = stft_mag(y, 2048, hop)
    M = mel_filter(sr, 2048, 64, fmin=20, fmax=16000) @ power
    fr = mel_frequencies(64, 20, 16000)
    W0 = np.stack([
        np.exp(-((np.log2(fr / 60.0)) ** 2) / 0.8),
        np.exp(-((np.log2(fr / 220.0)) ** 2) / 1.2) + 0.5 * np.exp(-((np.log2(fr / 3000.0)) ** 2) / 2.0),
        np.exp(-((np.log2(fr / 10000.0)) ** 2) / 1.0),
    ], axis=1) + 1e-3
    W0 /= W0.sum(axis=0, keepdims=True)
    W = W0.copy()
    V = M + 1e-9
    H = np.full((3, V.shape[1]), float(V.mean()))
    for it in range(iters):
        WH = W @ H + 1e-9
        H *= (W.T @ (V / WH)) / (W.sum(axis=0)[:, None] + 1e-9)
        WH = W @ H + 1e-9
        Wn = W * ((V / WH) @ H.T) / (H.sum(axis=1)[None, :] + 1e-9)
        a = min(1.0, it / iters)
        W = (1 - 0.5 * a) * W0 + 0.5 * a * (Wn / (Wn.sum(axis=0, keepdims=True) + 1e-9))
    K = [4.0, 5.0, 2.0]
    out = []
    wait = int(0.035 * sr / hop)
    for row, pitch in ((0, 36), (1, 38), (2, 42)):
        h = np.log1p(H[row] / (np.percentile(H[row], 99) + 1e-9) * 100)
        d = np.maximum(0, h - np.concatenate([[0.0, 0.0], h[:-2]]))
        th = max(0.25, float(d.mean() + K[row] * d.std()))
        for i in peak_pick(d, 2, 2, 10, 3, th * 0.3, wait):
            if d[i] >= th:
                out.append({"pitch": pitch, "start": float(i * hop / sr), "level": float(h[min(len(h) - 1, i + 1)])})
    res = []
    for p in (36, 38, 42):
        hs = [x for x in out if x["pitch"] == p]
        if not hs:
            continue
        lv = np.array([x["level"] for x in hs])
        lo, hi = float(np.percentile(lv, 5)), float(lv.max())
        for x in hs:
            res.append({"pitch": p, "start": round(x["start"], 4), "end": round(x["start"] + 0.1, 4),
                        "velocity": int(np.clip(round(45 + 82 * (x["level"] - lo) / max(1e-6, hi - lo)), 1, 127))})
    snares = [x["start"] for x in res if x["pitch"] == 38]
    res = [x for x in res if not (x["pitch"] == 36 and x["velocity"] < 70 and any(abs(x["start"] - t) < 0.03 for t in snares))]
    return sorted(res, key=lambda n: (n["start"], n["pitch"]))


# réglages par élément pour les stems DrumSep : montée d'énergie (dB), plancher sous le maximum du stem (dB),
# écart mini entre deux coups (s), durée de la note MIDI (s)
DRUM_DETECT = {
    "kick":  {"rise": 7.0, "floor": 30.0, "wait": 0.035, "note": 36},
    "snare": {"rise": 7.0, "floor": 30.0, "wait": 0.040, "note": 38},
    "toms":  {"rise": 8.0, "floor": 26.0, "wait": 0.050, "note": 47},
    "hihat": {"rise": 5.0, "floor": 32.0, "wait": 0.030, "note": 42},
    "ride":  {"rise": 5.0, "floor": 30.0, "wait": 0.045, "note": 51},
    "crash": {"rise": 6.0, "floor": 24.0, "wait": 0.120, "note": 49},
}


def stem_hits(y, sr, rise=7.0, floor=30.0, wait=0.035):
    """Coups d'un stem de batterie isolé : montée brusque d'énergie (enveloppe 5,8 ms), au-dessus d'un plancher
    relatif au coup le plus fort. Renvoie [(temps s, niveau dB)]."""
    hop = max(1, int(round(sr * 0.0029)))
    win = hop * 2
    y = np.asarray(y, dtype=np.float64)
    if len(y) < win * 4:
        return []
    fr = _frames(y, win, hop, center=True)
    e = 10 * np.log10(np.mean(fr ** 2, axis=1) + 1e-12)
    top = float(np.percentile(e, 99.9))
    # énergie la plus basse des 5 trames qui précèdent (de i-6 à i-2) : référence de la montée
    padded = np.concatenate([np.full(6, e[0]), e])
    prev = np.lib.stride_tricks.sliding_window_view(padded, 5)[:len(e)].min(axis=1)
    rs = e - prev
    gate = top - floor
    hits, last = [], -1e9
    w = max(1, int(round(wait * sr / hop)))
    i = 1
    n = len(e)
    while i < n - 1:
        if rs[i] >= rise and e[i] > gate:
            # sommet local de l'énergie dans les 25 ms suivantes
            j_end = min(n, i + int(0.025 * sr / hop) + 1)
            j = i + int(np.argmax(e[i:j_end]))
            if i - last >= w:
                hits.append((i * hop / float(sr), float(e[j])))
                last = i
            i = j_end
            continue
        i += 1
    return hits


def tom_pitches(y, sr, times, nmax=4):
    """Hauteur de chaque coup de tom (pic spectral 50-400 Hz) puis regroupement en fûts, du plus aigu au plus
    grave. Renvoie les notes GM pour chaque coup."""
    freqs = []
    n = int(0.12 * sr)
    for t in times:
        a = int(t * sr)
        seg = y[a:a + n]
        if len(seg) < n // 2:
            freqs.append(0.0)
            continue
        seg = seg * np.hanning(len(seg))
        sp = np.abs(np.fft.rfft(seg, 16384))
        f = np.fft.rfftfreq(16384, 1.0 / sr)
        sel = (f >= 50) & (f <= 400)
        freqs.append(float(f[sel][np.argmax(sp[sel])]) if sel.any() else 0.0)
    fr = np.array(freqs)
    good = fr > 0
    if not good.any():
        return [47] * len(times)
    order = np.sort(np.unique(np.round(np.log2(fr[good]) * 12)))  # demi-tons
    # groupes : un écart de plus de 2 demi-tons sépare deux fûts
    groups = [[order[0]]]
    for v in order[1:]:
        if v - groups[-1][-1] > 2:
            groups.append([v])
        else:
            groups[-1].append(v)
    while len(groups) > nmax:  # fusionne les deux groupes les plus proches
        gaps = [groups[k + 1][0] - groups[k][-1] for k in range(len(groups) - 1)]
        k = int(np.argmin(gaps))
        groups[k] = groups[k] + groups.pop(k + 1)
    centers = [float(np.mean(g)) for g in groups]           # du plus grave au plus aigu
    gm = {1: [47], 2: [43, 48], 3: [43, 45, 48], 4: [41, 45, 47, 50]}[len(centers)]
    out = []
    for f in fr:
        if f <= 0:
            out.append(gm[-1])
            continue
        v = np.log2(f) * 12
        k = int(np.argmin([abs(v - c) for c in centers]))
        out.append(gm[k])
    return out


def drum_notes_from_stems(stems, sr):
    """stems : {catégorie: signal mono}. Notes GM de batterie (canal 10) en secondes."""
    notes = []
    levels = {}
    for cat, y in stems.items():
        cfg = DRUM_DETECT.get(cat)
        if not cfg:
            continue
        hits = stem_hits(y, sr, cfg["rise"], cfg["floor"], cfg["wait"])
        if not hits:
            continue
        times = [h[0] for h in hits]
        lv = np.array([h[1] for h in hits])
        lo, hi = float(np.percentile(lv, 5)), float(lv.max())
        pitches = tom_pitches(y, sr, times) if cat == "toms" else [cfg["note"]] * len(times)
        levels[cat] = len(hits)
        for (t, l), p in zip(hits, pitches):
            v = int(np.clip(round(45 + 82 * (l - lo) / max(1e-6, hi - lo)), 1, 127))
            notes.append({"pitch": int(p), "start": round(t, 4), "end": round(t + 0.1, 4), "velocity": v})
    notes.sort(key=lambda n: (n["start"], n["pitch"]))
    return notes, levels


def quantize_notes(notes, bpm, first_beat, grid=0.25, strength=1.0):
    """Portage AMS to_beats, mais en secondes : début et fin rapprochés de la grille (en temps) selon la force."""
    if grid <= 0 or not bpm:
        return [dict(n) for n in notes]
    spb = 60.0 / bpm
    out = []
    for n in notes:
        s = (n["start"] - first_beat) / spb
        e = (n["end"] - first_beat) / spb
        qs = round(s / grid) * grid
        s2 = s + (qs - s) * strength
        qe = max(qs + grid, round(e / grid) * grid)
        e2 = e + (qe - e) * strength
        if e2 <= s2:
            e2 = s2 + grid
        m = dict(n)
        m["start"] = round(first_beat + s2 * spb, 5)
        m["end"] = round(first_beat + e2 * spb, 5)
        out.append(m)
    return out


# --------------------------------------------------------------------------------------------- boucles et départ

SEAM_MAX = 0.25
SEAM_BEATS = 0.5
MAX_TRIM, MIN_TRIM, FADE = 6.0, 0.012, 0.004


def fold_tempo(measured, wanted):
    """Portage AMS loopmake.fold_tempo : seules les erreurs d'octave (x0,5 ou x2) sont corrigées."""
    if not measured or measured <= 0:
        return float(wanted)
    best = measured
    for f in (0.5, 2.0):
        if abs(math.log(measured * f / wanted)) < abs(math.log(best / wanted)):
            best = measured * f
    return float(best)


def loop_seconds(bars, bpb, bpm):
    return bars * bpb * 60.0 / bpm


def needed_seconds(bars, bpb, bpm):
    bar = bpb * 60.0 / bpm
    return int(math.ceil(loop_seconds(bars, bpb, bpm) + 2 * bar + 3.0))


def seamless(data, start, length, seam):
    loop = data[start:start + length].astype(np.float32, copy=True)
    tail = data[start + length:start + length + seam]
    n = min(seam, len(tail))
    if n > 1:
        t = np.linspace(0.0, 1.0, n, dtype=np.float32)
        fin, fout = np.sin(t * np.pi / 2), np.cos(t * np.pi / 2)
        if loop.ndim > 1:
            fin, fout = fin[:, None], fout[:, None]
        loop[:n] = loop[:n] * fin + tail[:n] * fout
    return loop


def make_loop(data, sr, bars, bpb, wanted_bpm):
    """Portage AMS loopmake.make_loop sur un tableau. Renvoie (boucle, infos)."""
    r = beat_grid(mono(data) if sr == 22050 else resample(mono(data), sr, 22050), 22050, hint=wanted_bpm, snap=0.015)
    bpm = fold_tempo(r.get("bpm"), wanted_bpm)
    beat = 60.0 / bpm
    first = float(r.get("first_beat") or 0.0)
    loop_len = loop_seconds(bars, bpb, bpm)
    seam_s = min(SEAM_MAX, SEAM_BEATS * beat)
    total = len(data) / float(sr)
    bar = bpb * beat
    start_s = first
    for k in (bpb, 0):
        cand = first + k * beat
        if cand + loop_len + seam_s <= total:
            start_s = cand
            break
    note = ""
    if start_s + loop_len > total:
        fit = int((total - start_s - seam_s) // bar)
        if fit < 1:
            raise RuntimeError("Le morceau généré est trop court pour une boucle : moins de mesures ou un tempo plus lent.")
        note = "Seules %d mesures sur %d tenaient dans le morceau généré." % (fit, bars)
        bars = fit
        loop_len = loop_seconds(bars, bpb, bpm)
    start = int(round(start_s * sr))
    length = int(round(loop_len * sr))
    out = seamless(data, start, length, int(round(seam_s * sr)))
    exact = bars * bpb * 60.0 / (length / float(sr))
    return out, {"bpm": round(exact, 3), "measured_bpm": r.get("bpm"), "bars": bars,
                 "seconds": round(length / float(sr), 4), "note": note}


def _silence_start(data, sr, limit=3.0):
    m = np.abs(mono(data))
    n = min(len(m), int(limit * sr))
    above = np.flatnonzero(m[:n] > 0.005)
    if len(above) == 0:
        return 0.0
    return max(0.0, above[0] / sr - 0.005)


def align_start(data, sr, hint=None):
    """Portage AMS startalign.align_start sur un tableau : coupe l'amorce avant le premier temps.
    Renvoie (données, {bpm, first_beat, trimmed})."""
    r = beat_grid(resample(mono(data), sr, 22050), 22050, hint=hint, snap=0.015)
    bpm, first = r.get("bpm"), r.get("first_beat")
    cut = 0.0
    if bpm and first is not None and first <= MAX_TRIM:
        beat = 60.0 / float(bpm)
        # des temps entiers de silence avant la musique : le départ avance d'autant (reste sur la grille)
        s0 = _silence_start(data, sr, limit=MAX_TRIM)
        while first + beat <= s0 + 0.03 and first + beat <= MAX_TRIM:
            first += beat
        silent_until = _silence_start(data, sr, limit=float(first) + 0.05)
        if first >= MIN_TRIM and (float(first) < 0.75 * beat or silent_until >= float(first) - 0.03):
            cut = float(first)
    elif not bpm:
        cut = _silence_start(data, sr)
        cut = cut if MIN_TRIM <= cut <= MAX_TRIM else 0.0
    info = {"bpm": bpm, "first_beat": first, "trimmed": 0.0, "downbeat": r.get("downbeat")}
    if cut > 0:
        i = int(round(cut * sr))
        if i < len(data) - sr:
            data = data[i:].copy()
            fade = int(FADE * sr)
            if fade > 1:
                ramp = np.linspace(0.0, 1.0, fade, dtype=np.float32)
                data[:fade] = data[:fade] * (ramp if data.ndim == 1 else ramp[:, None])
            info["trimmed"] = round(cut, 4)
            info["first_beat"] = 0.0 if bpm else None
            if info["downbeat"] is not None:
                info["downbeat"] = max(0.0, float(info["downbeat"]) - cut)
    return data, info


# --------------------------------------------------------------------------------------------- mesures (mastering)

def k_weighting(sr):
    """Les deux filtres de pondération K de BS.1770 (formules de libebur128, portage AMS dsp.ts)."""
    f0, G, Q = 1681.974450955533, 3.999843853973347, 0.7071752369554196
    K = math.tan(math.pi * f0 / sr)
    Vh = 10 ** (G / 20)
    Vb = Vh ** 0.4996667741545416
    a0 = 1 + K / Q + K * K
    shelf = ([(Vh + Vb * K / Q + K * K) / a0, 2 * (K * K - Vh) / a0, (Vh - Vb * K / Q + K * K) / a0],
             [1.0, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0])
    f0, Q = 38.13547087602444, 0.5003270373238773
    K = math.tan(math.pi * f0 / sr)
    a0 = 1 + K / Q + K * K
    hp = ([1.0, -2.0, 1.0], [1.0, 2 * (K * K - 1) / a0, (1 - K / Q + K * K) / a0])
    return shelf, hp


def true_peak_taps():
    """Suréchantillonnage x4 pour le true peak : 3 phases intermédiaires, 12 coefficients (sinus cardinal fenêtré)."""
    taps, phases, out = 12, 4, []
    for p in range(1, phases):
        row = []
        for t in range(taps):
            x = t - (taps / 2 - 1) - p / phases
            sinc = 1.0 if x == 0 else math.sin(math.pi * x) / (math.pi * x)
            w = 0.5 + 0.5 * math.cos(math.pi * x / (taps / 2))
            row.append(sinc * w)
        s = sum(row)
        out.append([v / s for v in row])
    return out


def crossover(sr, f):
    """Linkwitz-Riley 4 (deux Butterworth du 2e ordre en série) : coefficients (b, a) bas et haut."""
    w = 2 * math.pi * min(f, sr * 0.45) / sr
    cs, al = math.cos(w), math.sin(w) / (2 * math.sqrt(0.5))
    a0 = 1 + al
    a = [1.0, -2 * cs / a0, (1 - al) / a0]
    low = ([(1 - cs) / 2 / a0, (1 - cs) / a0, (1 - cs) / 2 / a0], a)
    high = ([(1 + cs) / 2 / a0, -(1 + cs) / a0, (1 + cs) / 2 / a0], a)
    return low, high


def _lf(ba, x):
    return signal.lfilter(ba[0], ba[1], x)


def loudness_analysis(x, sr):
    """Mesures d'un fichier entier comme le vumètre d'AMS : LUFS intégré, LRA, true peak, crête, RMS,
    facteur de crête, corrélation, écrêtages. x : (n, ch)."""
    x = np.asarray(x, dtype=np.float64)
    if x.ndim == 1:
        x = x[:, None]
    ch = x[:, :2]
    two = ch.shape[1] > 1
    shelf, hp = k_weighting(sr)
    kw = [_lf(hp, _lf(shelf, ch[:, c])) for c in range(ch.shape[1])]
    e = sum(k ** 2 for k in kw)
    if not two:
        e = e * 2
    hop = int(round(sr / 10))
    nsub = len(e) // hop
    if nsub < 4:
        raise RuntimeError("fichier trop court pour une mesure de loudness")
    sub = e[:nsub * hop].reshape(nsub, hop).mean(axis=1)

    def lufs(p):
        return -0.691 + 10 * np.log10(np.maximum(p, 1e-20))

    blocks = np.convolve(sub, np.ones(4) / 4, mode="valid")          # 400 ms, toutes les 100 ms
    bl = lufs(blocks)
    g1 = blocks[bl > -70]
    integrated = -np.inf
    if len(g1):
        gate = lufs(g1.mean()) - 10
        g2 = blocks[(bl > -70) & (bl > gate)]
        integrated = float(lufs(g2.mean())) if len(g2) else -np.inf
    st = np.array([sub[max(0, i - 29):i + 1].mean() for i in range(nsub)])  # 3 s glissantes
    st_l = lufs(st)
    mom_l = lufs(np.array([sub[max(0, i - 3):i + 1].mean() for i in range(nsub)]))
    stv = st_l[29:] if nsub > 30 else st_l
    absv = stv[stv > -70]
    lra = 0.0
    if len(absv) > 1:
        meanl = -0.691 + 10 * math.log10(np.mean(10 ** ((absv + 0.691) / 10)))
        rel = np.sort(absv[absv > meanl - 20])
        if len(rel) > 1:
            q = lambda p: rel[min(len(rel) - 1, max(0, int(round(p * (len(rel) - 1)))))]
            lra = float(q(0.95) - q(0.1))
    # true peak : suréchantillonnage x4 (filtre polyphase de scipy, plus précis que les 12 coefficients d'AMS,
    # qui sous-estimaient les crêtes d'environ 0,4 dB), par blocs de 10 s
    tp = 0.0
    blk, ov = int(10 * sr), 64
    for c in range(ch.shape[1]):
        v = ch[:, c]
        tp = max(tp, float(np.max(np.abs(v))))
        for a in range(0, len(v), blk):
            seg = v[max(0, a - ov):a + blk + ov]
            tp = max(tp, float(np.max(np.abs(signal.resample_poly(seg, 4, 1)))))
    peak = float(np.max(np.abs(ch)))
    nch = ch.shape[1]
    rms = float(np.sqrt(np.sum(ch ** 2) / max(1, len(ch) * nch)))
    db = lambda v: 20 * math.log10(v) if v > 0 else -math.inf
    L = ch[:, 0]
    R = ch[:, 1] if two else ch[:, 0]
    n = nsub * hop
    ll = (L[:n] ** 2).reshape(nsub, hop).sum(axis=1)
    rr = (R[:n] ** 2).reshape(nsub, hop).sum(axis=1)
    lr = (L[:n] * R[:n]).reshape(nsub, hop).sum(axis=1)
    sq = ((L[:n] ** 2 + R[:n] ** 2) / 2).reshape(nsub, hop).mean(axis=1)
    k3 = np.ones(3)
    ll3, rr3, lr3 = (np.convolve(a, k3, mode="full")[:nsub] for a in (ll, rr, lr))
    sq3 = np.array([sq[max(0, i - 2):i + 1].mean() for i in range(nsub)])
    ok = (10 * np.log10(np.maximum(sq3, 1e-20)) > -60) & (ll3 > 1e-12) & (rr3 > 1e-12)
    corr = float(np.mean(lr3[ok] / np.sqrt(ll3[ok] * rr3[ok]))) if ok.any() else 1.0
    clips = []
    for c in range(nch):
        idx = np.flatnonzero(np.abs(ch[:, c]) >= 0.99999)
        last = -1e9
        for i in idx:
            if i - last > sr * 0.05:
                clips.append(i / sr)
                last = i
            if len(clips) >= 400:
                break
    return {"duration": len(ch) / sr, "integrated": integrated, "range": lra, "truePeak": db(tp),
            "samplePeak": db(peak), "rms": db(rms), "crest": db(peak) - db(rms),
            "shortTermMax": float(np.max(st_l)), "momentaryMax": float(np.max(mom_l)),
            "correlation": corr, "clips": len(clips)}


BANDS = [("sub", "Sub-basses", 20, 60), ("bass", "Basses", 60, 150), ("lowmid", "Bas-médiums", 150, 400),
         ("mid", "Médiums", 400, 1000), ("upmid", "Haut-médiums", 1000, 3000), ("presence", "Présence", 3000, 6000),
         ("brilliance", "Brillance", 6000, 12000), ("air", "Air", 12000, 20000)]


def measure_balance(x, sr):
    """Portage AMS : énergie par octave de 8 bandes (crossovers LR4 sur le signal mid), en dB par rapport à
    leur moyenne (une droite = bruit rose)."""
    x = np.asarray(x, dtype=np.float64)
    mid = x[:, 0] if x.shape[1] == 1 else (x[:, 0] + x[:, 1]) * 0.5
    edges = [b[2] for b in BANDS[1:]]
    _, hp20 = crossover(sr, 20)
    rest = _lf(hp20, _lf(hp20, mid))
    energy = []
    for f in edges:
        lo, hi = crossover(sr, f)
        low = _lf(lo, _lf(lo, rest))
        rest = _lf(hi, _lf(hi, rest))
        energy.append(float(np.sum(low ** 2)))
    energy.append(float(np.sum(rest ** 2)))
    per = []
    for k, (bid, _, lo_f, hi_f) in enumerate(BANDS):
        top = sr / 2 if k == len(BANDS) - 1 else hi_f
        octv = math.log2(top / lo_f)
        per.append(10 * math.log10(max(energy[k], 1e-12) / octv))
    mean = sum(per) / len(per)
    return {b[0]: round(per[k] - mean, 1) for k, b in enumerate(BANDS)}


def bass_width(x, sr):
    """Portage AMS : part de signal latéral sous 150 Hz (0 = basse mono, 1 = autant de côtés que de centre)."""
    x = np.asarray(x, dtype=np.float64)
    if x.shape[1] < 2:
        return 0.0
    lo, _ = crossover(sr, 150)
    m = _lf(lo, (x[:, 0] + x[:, 1]) * 0.5)
    s = _lf(lo, (x[:, 0] - x[:, 1]) * 0.5)
    em, es = float(np.sum(m ** 2)), float(np.sum(s ** 2))
    return math.sqrt(es / em) if em > 0 else 0.0


def silence_at_edges(x, sr, threshold_db=-60.0):
    thr = 10 ** (threshold_db / 20)
    loud = np.flatnonzero(np.max(np.abs(x), axis=1) > thr)
    if len(loud) == 0:
        return {"start": len(x) / sr, "end": 0.0}
    return {"start": loud[0] / sr, "end": (len(x) - 1 - loud[-1]) / sr}


# Profils de genre (AMS assistant.ts) : balance cible sub -> air, plage de facteur de crête, LUFS habituel,
# grave en mono sous (Hz). AMS n'a pas de profil metal : pour du metal, utiliser un morceau de référence.
PROFILES = [
    ("rock", "Rock", (1, 4, 4, 2, 1, -1, -3, -7), (8, 12), -10, 110),
    ("pop", "Pop", (3, 5, 3, 1, 0, -2, -3, -6), (8, 11), -11, 120),
    ("hiphop", "Hip-hop", (7, 7, 3, 0, -2, -3, -4, -8), (8, 11), -10, 140),
    ("techno", "Techno / House", (6, 7, 3, 0, -2, -3, -4, -7), (7, 10), -9, 150),
    ("trance", "Trance / EDM", (5, 6, 2, 0, -1, -2, -3, -6), (6, 9), -8, 140),
    ("soul", "Soul / R&B", (3, 5, 4, 2, 0, -2, -4, -7), (9, 13), -12, 120),
    ("funk", "Funk", (2, 6, 3, 2, 1, -1, -3, -7), (9, 13), -11, 120),
    ("acoustic", "Acoustique", (-2, 3, 4, 2, 1, -1, -3, -6), (11, 16), -14, 100),
    ("podcast", "Podcast / voix", (-8, 0, 3, 4, 3, 1, -3, -9), (10, 15), -16, 150),
]


def profile(pid):
    for p in PROFILES:
        if p[0] == pid:
            return {"id": p[0], "label": p[1], "balance": dict(zip([b[0] for b in BANDS], p[2])),
                    "crest": list(p[3]), "lufs": p[4], "monoBelow": p[5]}
    return profile("rock")


def _r1(v):
    return round(v * 2) / 2


def _fr(v):
    return ("%.1f" % v).replace(".", ",")


def _sg(v):
    return ("+" if v > 0 else "") + _fr(v)


def suggest(a, bal, width, prof, ref=None, silence=None):
    """Portage des règles d'AMS assistant.ts. a : loudness_analysis ; bal : measure_balance ;
    prof : profile() ; ref : {balance, integrated, crest} d'un morceau de référence ou None.
    Chaque proposition porte les réglages du JSFX « grindvince_Mastering Chain » qu'elle change."""
    out = []
    target = ref["balance"] if ref else prof["balance"]
    lo_c, hi_c = prof["crest"]
    target_lufs = prof["lufs"]
    what = "la référence" if ref else prof["label"]
    if ref:
        lo_c, hi_c = ref["crest"] - 2, ref["crest"] + 2
        target_lufs = round(ref["integrated"], 1)
    diff = lambda b: bal[b] - target[b]
    amount = lambda d: -max(-4, min(4, _r1(d * 0.6)))
    label = {b[0]: b[1] for b in BANDS}

    def say(b, d):
        return "%s %s dB %s %s" % (label[b], _sg(d), "au-dessus de" if d > 0 else "en dessous de", what)

    low = (diff("sub") + diff("bass")) / 2
    if abs(low) > 2:
        g = amount(low)
        out.append({"id": "low", "area": "Timbre", "on": True,
                    "text": "%s : low shelf à 100 Hz, %s dB." % (say("bass", low), _sg(g)),
                    "set": {"ls_freq": 100, "ls_gain": g}})
    if diff("sub") > 4 and bal["sub"] > bal["bass"]:
        out.append({"id": "rumble", "area": "Timbre", "on": True,
                    "text": "Beaucoup d'énergie sous 60 Hz (%s dB au-dessus de %s) : coupe-bas à 28 Hz, il retire un "
                            "grondement inaudible qui mange de la loudness." % (_fr(diff("sub")), what),
                    "set": {"hp_freq": 28}})
    if diff("lowmid") > 2:
        g = amount(diff("lowmid"))
        out.append({"id": "box", "area": "Timbre", "on": True,
                    "text": "%s (son boueux ou « carton ») : bande 1 à 300 Hz, %s dB." % (say("lowmid", diff("lowmid")), _sg(g)),
                    "set": {"p1_freq": 300, "p1_gain": g, "p1_q": 1.2}})
    mids = (diff("mid") + diff("upmid")) / 2
    if abs(mids) > 2:
        g = amount(mids)
        out.append({"id": "mids", "area": "Timbre", "on": True,
                    "text": "%s : bande 2 à 1,2 kHz, %s dB." % (say("mid", mids), _sg(g)),
                    "set": {"p2_freq": 1200, "p2_gain": g, "p2_q": 0.8}})
    if diff("presence") > 2:
        rng = min(6, _r1(diff("presence")))
        out.append({"id": "harsh", "area": "Timbre", "on": True,
                    "text": "%s (peut sonner agressif) : EQ dynamique à 3,5 kHz, baisse jusqu'à %s dB seulement quand "
                            "ça devient fort." % (say("presence", diff("presence")), _fr(rng)),
                    "set": {"de_on": 1, "de_freq": 3500, "de_q": 1.2, "de_thresh": -30, "de_ratio": 3, "de_range": rng}})
    elif diff("presence") < -2:
        g = amount(diff("presence"))
        out.append({"id": "presence", "area": "Timbre", "on": True,
                    "text": "%s (voix et caisse claire manquent de présence) : bande 3 à 4 kHz, %s dB."
                            % (say("presence", diff("presence")), _sg(g)),
                    "set": {"p3_freq": 4000, "p3_gain": g, "p3_q": 1.0}})
    highs = (diff("brilliance") + diff("air")) / 2
    if abs(highs) > 2:
        g = amount(highs)
        out.append({"id": "air", "area": "Timbre", "on": True,
                    "text": "%s : high shelf à 10 kHz, %s dB." % (say("air", highs), _sg(g)),
                    "set": {"hs_freq": 10000, "hs_gain": g}})
    if highs < -4:
        out.append({"id": "excite", "area": "Timbre", "on": False,
                    "text": "Aigus très ternes : un peu d'exciter au-dessus de 7 kHz ajoute de l'air qu'un shelf seul "
                            "n'apporte pas (à essayer, à juger à l'oreille).",
                    "set": {"ex_on": 1, "ex_freq": 7000, "ex_amount": 0.25}})
    if a["crest"] > hi_c + 1:
        th = _r1(max(-40, min(-6, a["rms"] + 6)))
        out.append({"id": "glue", "area": "Dynamique", "on": True,
                    "text": "Très dynamique (facteur de crête %s dB, %s habituellement %s à %s) : compresseur 2:1 à "
                            "partir de %s dB, attaque lente, il tient le mix." % (_fr(a["crest"]), what, _fr(lo_c), _fr(hi_c), _fr(th)),
                    "set": {"comp_on": 1, "comp_thresh": th, "comp_ratio": 2, "comp_attack": 30, "comp_release": 200,
                            "comp_knee": 6, "comp_makeup": 0}})
    elif a["crest"] < lo_c - 1:
        out.append({"id": "squashed", "area": "Dynamique", "on": True,
                    "text": "Déjà très compressé (facteur de crête %s dB) : le compresseur est coupé pour garder "
                            "le punch." % _fr(a["crest"]),
                    "set": {"comp_on": 0}})
    if width > 0.35:
        out.append({"id": "monobass", "area": "Stéréo", "on": True,
                    "text": "Le grave est large (côtés à %d %% du centre sous 150 Hz) : mono sous %d Hz pour un bas plus "
                            "ferme, qui tient sur toutes les écoutes." % (round(width * 100), prof["monoBelow"]),
                    "set": {"mono_below": prof["monoBelow"]}})
    if a["correlation"] < 0.2:
        out.append({"id": "phase", "area": "Stéréo", "on": True,
                    "text": "Corrélation stéréo faible (%s) : des parties peuvent disparaître en mono. Largeur 85 %% "
                            "pour plus de sûreté." % _fr(a["correlation"]),
                    "set": {"width": 0.85}})
    if a["clips"] > 0:
        out.append({"id": "clips", "area": "Remarque", "on": False,
                    "text": "Le fichier atteint déjà 0 dBFS à %d endroits : cette distorsion est dans le fichier et ne "
                            "peut pas être retirée ici. Si possible, exporte le mix 1 à 3 dB moins fort." % a["clips"]})
    if silence and (silence["start"] > 0.3 or silence["end"] > 1):
        out.append({"id": "trim", "area": "Édition", "on": True,
                    "text": "Silence au début (%s s) ou à la fin (%s s) : l'item est raccourci d'autant."
                            % (_fr(silence["start"]), _fr(silence["end"])),
                    "trim": {"start": round(max(0.0, silence["start"] - 0.05), 3), "end": round(max(0.0, silence["end"] - 0.2), 3)}})
    louder = 0.0
    if math.isfinite(a["integrated"]):
        louder = max(0.0, min(18.0, _r1(target_lufs - a["integrated"])))
    out.append({"id": "loud", "area": "Loudness", "on": True,
                "text": "Loudness : %s est vers %s LUFS (mesuré : %s LUFS). Gain d'entrée du limiteur %s dB, plafond "
                        "−1 dB. C'est une estimation : après rendu, relance l'analyse pour vérifier."
                        % (what, _fr(target_lufs), _fr(a["integrated"]) if math.isfinite(a["integrated"]) else "?", _sg(louder)),
                "set": {"lim_on": 1, "lim_louder": louder, "lim_ceiling": -1.0, "lim_release": 120}})
    return out
