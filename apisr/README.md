# Intégration APISR x2 RRDB dans le Pipeline d'Upscaling Anime

## 1. Description générale

Ce module intègre le moteur **APISR x2 RRDB** (`2x_APISR_RRDB_GAN_generator.pth`) au pipeline d'upscaling PowerShell pour anime :

- `waifu2x-qtgmc-nvidia_APISR.ps1` (et `waifu2xNew.ps1`)
- Adaptateur Python dédié : `apisr/apisr_runner.py`
- Modèle IA : Réseau RRDB à 6 blocs, upscaling natif x2
- Backend : PyTorch avec accélération CUDA (compatible sm_120 / architecture NVIDIA Blackwell RTX 5060 Ti)

### Pourquoi un adaptateur dédié ?
Le script officiel `test_code/inference.py` d'APISR tronque les dimensions des images pour forcer un multiple de 4, peut supprimer le répertoire de sortie et réécrit les noms de fichiers. L'adaptateur `apisr_runner.py` :
1. Charge le modèle **une seule fois** par exécution.
2. Préserve scrupuleusement les noms et la numérotation des frames (`frame_%06d.png`).
3. Préserve les dimensions exactes sans recadrage : application d'un padding miroir temporaire si les dimensions sont impaires, puis découpe exacte du padding après calcul (`2 * W` et `2 * H`).
4. Écrit les fichiers de manière atomique (`.png.part` puis `os.replace`), garantissant que les frames présentes sur le disque sont complètes.
5. Gère la reprise (`.ai-resume.json`) en réutilisant les frames valides déjà calculées.
6. Permet le découpage en tuiles (`--tile-size`) et dispose d'un repli automatique en cas de mémoire GPU insuffisante (OOM CUDA).
7. Ne détruit jamais de frames valides déjà produites.

---

## 2. Prérequis matériels et logiciels

| Composant | Spécification |
|---|---|
| Système d'exploitation | Windows 11 64 bits |
| Shell | PowerShell 7+ (`pwsh.exe`) |
| GPU | NVIDIA GeForce RTX 5060 Ti (8 Go VRAM, Blackwell sm_120) ou supérieur |
| Pilote NVIDIA | Pilote compatible CUDA 12.8+ |
| Python de base | Python 3.10, 3.11 ou 3.12 64 bits installé sur la machine |
| Dossier cible APISR | `C:\Tools\APISR` (venv et poids isolés) |
| Temporaires d'exécution | `C:\TMP` |

---

## 3. Procédure d'installation

L'installation crée un environnement Python virtuel complètement isolé sous `C:\Tools\APISR\venv`, sans aucune altération de votre environnement Python global.

### Installation automatique en une commande :

```powershell
pwsh -File C:\ffmpeg\apisr\Install-Apisr.ps1
```

Ce script effectue :
1. La création de l'environnement virtuel sous `C:\Tools\APISR\venv`.
2. L'installation de PyTorch avec les binaires CUDA 12.8 (`cu128`, compatible architecture Blackwell / compute capability 12.0).
3. L'installation des dépendances légères : `numpy`, `pillow`.
4. Le téléchargement automatique du modèle officiel `2x_APISR_RRDB_GAN_generator.pth` dans `C:\Tools\APISR\weights` et la vérification de son empreinte SHA-256 (`3B0D2B3A3C0461AC17D00F4F32240666FB832B738EA5A48449B1ACF07FBB07E5`).
5. Un test complet de préflight sur le GPU (calcul tensoriel réel, validation de la compute capability et test de dimensions).

---

## 4. Exemples d'utilisation

### A. Lancement en ligne de commande (CLI)

#### 1. Upscale natif 2x avec conservation des frames en PNG sans perte :
```powershell
.\waifu2x-qtgmc-nvidia_APISR.ps1 `
    -InputDir 'D:\Anime\DVD' `
    -Engine apisr `
    -ScaleFactor 2 `
    -TargetScale 2 `
    -FrameFormat png `
    -GpuDevices 0 `
    -ApisrPrecision auto `
    -Codec hevc_nvenc
```

#### 2. Nettoyage 1x (upscale IA 2x puis réduction à la résolution d'origine) :
```powershell
.\waifu2x-qtgmc-nvidia_APISR.ps1 `
    -InputDir 'D:\Anime\DVD' `
    -Engine apisr `
    -ScaleFactor 2 `
    -TargetScale 1 `
    -FrameFormat png `
    -GpuDevices 0 `
    -Codec av1_nvenc
```

#### 3. Redimensionnement à une hauteur cible précise (ex: 720p ou 1080p si la source le permet) :
```powershell
.\waifu2x-qtgmc-nvidia_APISR.ps1 `
    -InputDir 'D:\Anime\DVD' `
    -Engine apisr `
    -ScaleFactor 2 `
    -TargetHeight 960 `
    -FrameFormat png `
    -Codec hevc_nvenc
```

#### 4. Mode conservateur VRAM avec tuilage explicite (pour sources de résolution supérieure) :
```powershell
.\waifu2x-qtgmc-nvidia_APISR.ps1 `
    -InputDir 'D:\Anime\Sources' `
    -Engine apisr `
    -ApisrTileSize 512 `
    -ApisrTileOverlap 32
```

### B. Mode interactif

Lancez simplement le script sans argument `-InputDir` :
```powershell
.\waifu2x-qtgmc-nvidia_APISR.ps1
```
Le menu interactif propose désormais l'option :
```text
[4] APISR x2 RRDB — Anime Restoration
```
Lorsque ce moteur est sélectionné :
- Les échelles incompatibles 3x et 4x sont masquées.
- Le format intermédiaire est automatiquement fixé à `png` sans perte.
- Un sous-menu dédié configure la précision (`auto`, `fp32`, `fp16`) et le mode VRAM (image entière avec repli dynamique ou tuiles).
- Le nombre d'instances est automatiquement verrouillé à 1 pour garantir la stabilité de la VRAM 8 Go.

---

## 5. Gestion de la mémoire VRAM (8 Go)

L'architecture APISR RRDB nécessite environ 1,5 à 2,5 Go de VRAM pour des images DVD (720×576 ou 720×480) en pleine image FP16.
Pour assurer une stabilité absolue sur une carte 8 Go :
- **Instance unique** : Une seule instance GPU est autorisée en mode APISR (`ParallelInstances = 1`).
- **Precision auto** : Le runner évalue automatiquement FP16 au démarrage sur une vignette de test ; si le PSNR mesuré est $\ge 50$ dB par rapport au calcul FP32, FP16 est retenu (gain VRAM et vitesse), sinon FP32 est conservé.
- **Repli dynamique OOM** : Si une frame provoque un Out Of Memory CUDA, le runner intercepte l'exception, vide le cache PyTorch (`torch.cuda.empty_cache()`), active automatiquement un tuilage progressif (ex: tuile de taille moitié) et reprend sans crasher le pipeline.

---

## 6. Codes de sortie du runner (`apisr_runner.py`)

| Code | Signification |
|---|---|
| `0` | Succès complet |
| `2` | Arguments de ligne de commande ou dossiers invalides |
| `3` | Mémoire GPU insuffisante (OOM non récupérable) |
| `4` | CUDA indisponible ou erreur d'exécution GPU |
| `5` | Fichier de modèle absent, corrompu ou empreinte SHA-256 différente |
| `6` | Échec sur une ou plusieurs frames lors de l'inférence ou de l'écriture |
| `130`| Interruption volontaire (Ctrl+C / SIGINT) |
