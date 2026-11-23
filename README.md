# Scripts REAPER de grindvince

Dépôt [ReaPack](https://reapack.com) de mes scripts pour REAPER.

## Installation via ReaPack

1. Si ReaPack n'est pas encore installé : télécharge-le sur [reapack.com](https://reapack.com), mets le fichier dans le dossier `UserPlugins` de REAPER et redémarre REAPER.
2. Dans REAPER : **Extensions → ReaPack → Import repositories…** et colle cette adresse :

   ```
   https://github.com/grindvince/reaper-scripts/raw/main/index.xml
   ```

3. **Extensions → ReaPack → Browse packages…**, cherche le script, clic droit → **Install**, puis **Apply**.

Les mises à jour arrivent ensuite par **Extensions → ReaPack → Synchronize packages**.

## Scripts

### Drums / DeBleed (micros de batterie et overheads)

Séparation IA de la batterie avec le modèle **DrumSep**. Le paquet installe deux actions :

**DeBleed micro batterie (mono)** : retire la repisse des micros de proximité. Pour chaque item sélectionné, le script garde uniquement l'élément capté par le micro (kick, snare, toms, charley, ride, crash, cymbales) et l'ajoute comme **nouvelle prise** du même item. La prise d'origine reste disponible (touche `T`). L'élément est mémorisé dans chaque piste du projet.

**DeBleed overheads** : sépare un overhead, un room ou tout micro d'ensemble. Pour chaque item sélectionné, des pistes enfants **Kick, Snare, Toms, Cymbales et Reste** sont créées sous la piste, qui devient un dossier (ses effets s'appliquent à la somme). L'item d'origine est rendu muet. Tous les faders à 0 dB redonnent exactement l'original : la piste **Reste** contient l'ambiance et ce que le modèle n'a pas classé. Si l'action est relancée sur le même item, les résultats s'ajoutent en nouvelles prises dans les pistes existantes.

Dans les deux cas :
- source mono → fichiers mono, source stéréo → fichiers stéréo
- même fréquence d'échantillonnage que le fichier d'origine, alignement vérifié à l'échantillon près
- même résolution que le projet (format « Appliquer les FX / Coller » ou d'enregistrement)
- volume, polarité, panoramique et effets de la prise d'origine reportés
- tous les items sont traités en un seul passage ; qualité réglable (rapide / normal / max)

**Moteur.** Au premier lancement, le script propose d'installer son moteur de séparation dans `Data/DeBleed` (dossier de ressources de REAPER) : Python privé, PyTorch, [audio-separator](https://github.com/nomadkaraoke/python-audio-separator), FFmpeg et le modèle. Aucune installation de Python n'est nécessaire. Version processeur (environ 1,5 Go) ou GPU NVIDIA (environ 4 à 5 Go). Pour changer de version ou réparer : lancer une des actions **sans aucun item sélectionné**. Pour désinstaller : supprimer `Data/DeBleed`.

**Licence du modèle.** Le modèle DrumSep (MDX23C, aufr33 & jarredou) n'a pas de licence formellement publiée par ses auteurs ; par prudence, considère-le comme réservé à un usage non commercial. Il n'est pas inclus dans ce dépôt : il est téléchargé lors de l'installation du moteur.

Windows 10/11 et macOS.
