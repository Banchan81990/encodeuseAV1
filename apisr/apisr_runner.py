# -*- coding: utf-8 -*-
"""
apisr_runner.py - adaptateur d'inference APISR x2 RRDB pour le pipeline waifu2x-qtgmc-nvidia.

Differences volontaires avec test_code/inference.py d'APISR :
  * le modele est charge UNE fois par processus ;
  * aucun dossier de sortie n'est supprime ni recree ;
  * les noms de frames sont conserves a l'identique (frame_000001.png -> frame_000001.png) ;
  * aucun recadrage : les dimensions impaires sont completees par padding miroir puis
    le padding est retire exactement apres l'upscale (sortie = 2*largeur x 2*hauteur) ;
  * ecriture atomique (<nom>.png.part puis os.replace) : un fichier portant le nom final est
    toujours complet, ce qui rend la reprise sure ;
  * les frames de sortie deja valides (PNG lisible, dimensions x2) sont conservees ;
  * RGB de bout en bout (Pillow/numpy), aucune conversion BGR.

Codes de sortie :
  0 succes | 2 arguments/entree invalide | 3 memoire GPU insuffisante (OOM non recuperable)
  4 CUDA indisponible ou erreur CUDA | 5 modele absent/invalide/hash different
  6 echec sur une ou plusieurs frames | 130 interruption (Ctrl+C / signal)

Sortie texte (stdout, une ligne par evenement, prefixe APISR_) exploitable par PowerShell :
  APISR_INFO, APISR_PROGRESS, APISR_OOM_FALLBACK, APISR_DONE, APISR_ERROR, APISR_PREFLIGHT {json}
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import signal
import struct
import sys
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor

# Ordre des GPU identique a nvidia-smi / -GpuDevices : doit etre defini avant l'import de torch.
os.environ.setdefault("CUDA_DEVICE_ORDER", "PCI_BUS_ID")

RUNNER_VERSION = "1.0.0"
MODEL_SCALE = 2
MODEL_NAME = "2x_APISR_RRDB_GAN_generator.pth"
EXIT_OK, EXIT_ARGS, EXIT_OOM, EXIT_CUDA, EXIT_MODEL, EXIT_FRAMES, EXIT_INTERRUPT = 0, 2, 3, 4, 5, 6, 130
MIN_TILE = 64
FRAME_PATTERN = re.compile(r"^frame_.*\.png$", re.IGNORECASE)

try:  # sortie UTF-8 stable quel que soit le code page Windows
    sys.stdout.reconfigure(encoding="utf-8", errors="replace", line_buffering=True)
    sys.stderr.reconfigure(encoding="utf-8", errors="replace", line_buffering=True)
except Exception:  # pragma: no cover
    pass


class RunnerError(Exception):
    def __init__(self, message: str, code: int):
        super().__init__(message)
        self.code = code


def log(tag: str, message: str = "", **fields) -> None:
    extra = " ".join(f"{k}={v}" for k, v in fields.items())
    print(f"{tag} {message} {extra}".rstrip(), flush=True)


def log_error(message: str) -> None:
    print(f"APISR_ERROR {message}", file=sys.stderr, flush=True)
    print(f"APISR_ERROR {message}", flush=True)


# --------------------------------------------------------------------------- PNG helpers
def read_png_size(path: str):
    """Lit (largeur, hauteur) dans l'en-tete IHDR sans decoder l'image. None si illisible."""
    try:
        with open(path, "rb") as handle:
            head = handle.read(24)
        if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
            return None
        return struct.unpack(">II", head[16:24])
    except OSError:
        return None


def png_is_complete(path: str) -> bool:
    """Signature PNG + chunk IEND final present."""
    try:
        size = os.path.getsize(path)
        if size < 20:
            return False
        with open(path, "rb") as handle:
            if handle.read(8) != b"\x89PNG\r\n\x1a\n":
                return False
            handle.seek(-8, os.SEEK_END)
            return handle.read(4) == b"IEND"
    except OSError:
        return False


def output_frame_is_valid(out_path: str, in_size) -> bool:
    if not os.path.isfile(out_path) or not png_is_complete(out_path):
        return False
    size = read_png_size(out_path)
    return size is not None and in_size is not None and size == (in_size[0] * MODEL_SCALE, in_size[1] * MODEL_SCALE)


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


# --------------------------------------------------------------------------- modele RRDB (x2)
def build_model_class(torch):
    """Definit RRDBNet comme dans APISR/architecture/rrdb.py (6 blocs, scale 2) sans dependance au depot."""
    from torch import nn
    from torch.nn import functional as F

    def pixel_unshuffle(x, scale):
        b, c, hh, hw = x.size()
        h, w = hh // scale, hw // scale
        x_view = x.view(b, c, h, scale, w, scale)
        return x_view.permute(0, 1, 3, 5, 2, 4).reshape(b, c * scale * scale, h, w)

    class ResidualDenseBlock(nn.Module):
        def __init__(self, num_feat=64, num_grow_ch=32):
            super().__init__()
            self.conv1 = nn.Conv2d(num_feat, num_grow_ch, 3, 1, 1)
            self.conv2 = nn.Conv2d(num_feat + num_grow_ch, num_grow_ch, 3, 1, 1)
            self.conv3 = nn.Conv2d(num_feat + 2 * num_grow_ch, num_grow_ch, 3, 1, 1)
            self.conv4 = nn.Conv2d(num_feat + 3 * num_grow_ch, num_grow_ch, 3, 1, 1)
            self.conv5 = nn.Conv2d(num_feat + 4 * num_grow_ch, num_feat, 3, 1, 1)
            self.lrelu = nn.LeakyReLU(negative_slope=0.2, inplace=True)

        def forward(self, x):
            x1 = self.lrelu(self.conv1(x))
            x2 = self.lrelu(self.conv2(torch.cat((x, x1), 1)))
            x3 = self.lrelu(self.conv3(torch.cat((x, x1, x2), 1)))
            x4 = self.lrelu(self.conv4(torch.cat((x, x1, x2, x3), 1)))
            x5 = self.conv5(torch.cat((x, x1, x2, x3, x4), 1))
            return x5 * 0.2 + x

    class RRDB(nn.Module):
        def __init__(self, num_feat, num_grow_ch=32):
            super().__init__()
            self.rdb1 = ResidualDenseBlock(num_feat, num_grow_ch)
            self.rdb2 = ResidualDenseBlock(num_feat, num_grow_ch)
            self.rdb3 = ResidualDenseBlock(num_feat, num_grow_ch)

        def forward(self, x):
            out = self.rdb3(self.rdb2(self.rdb1(x)))
            return out * 0.2 + x

    class RRDBNet(nn.Module):
        def __init__(self, num_in_ch=3, num_out_ch=3, scale=2, num_feat=64, num_block=6, num_grow_ch=32):
            super().__init__()
            if scale != 2:
                raise ValueError("seul le modele x2 est supporte par cet adaptateur")
            self.scale = scale
            self.conv_first = nn.Conv2d(num_in_ch * 4, num_feat, 3, 1, 1)
            self.body = nn.Sequential(*[RRDB(num_feat, num_grow_ch) for _ in range(num_block)])
            self.conv_body = nn.Conv2d(num_feat, num_feat, 3, 1, 1)
            self.conv_up1 = nn.Conv2d(num_feat, num_feat, 3, 1, 1)
            self.conv_up2 = nn.Conv2d(num_feat, num_feat, 3, 1, 1)
            self.conv_hr = nn.Conv2d(num_feat, num_feat, 3, 1, 1)
            self.conv_last = nn.Conv2d(num_feat, num_out_ch, 3, 1, 1)
            self.lrelu = nn.LeakyReLU(negative_slope=0.2, inplace=True)

        def forward(self, x):
            feat = self.conv_first(pixel_unshuffle(x, 2))  # H et W doivent etre pairs
            feat = feat + self.conv_body(self.body(feat))
            feat = self.lrelu(self.conv_up1(F.interpolate(feat, scale_factor=2, mode="nearest")))
            feat = self.lrelu(self.conv_up2(F.interpolate(feat, scale_factor=2, mode="nearest")))
            return self.conv_last(self.lrelu(self.conv_hr(feat)))

    return RRDBNet


def load_model(torch, weights: str, device, expected_sha256: str = ""):
    if not weights or not os.path.isfile(weights):
        raise RunnerError(f"modele APISR absent : {weights}", EXIT_MODEL)
    if os.path.getsize(weights) <= 0:
        raise RunnerError(f"modele APISR vide : {weights}", EXIT_MODEL)
    if expected_sha256:
        actual = sha256_file(weights)
        if actual != expected_sha256.upper():
            raise RunnerError(f"SHA-256 du modele different (attendu {expected_sha256.upper()}, obtenu {actual})", EXIT_MODEL)
    try:
        checkpoint = torch.load(weights, map_location="cpu", weights_only=True)
    except Exception as exc:
        raise RunnerError(f"lecture du modele impossible ({type(exc).__name__}: {exc})", EXIT_MODEL)
    state = None
    for key in ("params_ema", "params", "model_state_dict"):
        if isinstance(checkpoint, dict) and key in checkpoint:
            state = checkpoint[key]
            break
    if state is None:
        raise RunnerError("checkpoint sans cle params_ema/params/model_state_dict", EXIT_MODEL)
    model = build_model_class(torch)(3, 3, scale=MODEL_SCALE)
    try:
        model.load_state_dict(state, strict=True)
    except Exception as exc:
        raise RunnerError(f"poids incompatibles avec RRDB x2 : {str(exc)[:300]}", EXIT_MODEL)
    return model.eval().to(device)


# --------------------------------------------------------------------------- inference
def is_oom(torch, exc: BaseException) -> bool:
    if isinstance(exc, getattr(torch.cuda, "OutOfMemoryError", ())):
        return True
    return isinstance(exc, RuntimeError) and "out of memory" in str(exc).lower()


class Upscaler:
    """Inference x2 sur un tenseur uint8 (H, W, 3) deja sur le device. Gere padding pair, tiling et repli OOM."""

    def __init__(self, torch, model, device, dtype, tile_size: int = 0, tile_overlap: int = 32):
        self.torch = torch
        self.model = model
        self.device = device
        self.dtype = dtype
        self.tile_size = max(0, int(tile_size))
        self.tile_overlap = max(0, int(tile_overlap))
        self.oom_fallbacks = 0

    @staticmethod
    def _even(value: int) -> int:
        return value + (value & 1)

    def _forward(self, x):
        return self.model(x)

    def _full(self, x):
        return self._forward(x)

    def _tiled(self, x, tile: int, overlap: int):
        """x : (1,3,H,W), H et W pairs. Chaque tuile est calculee avec `overlap` px de contexte,
        seule la zone centrale est conservee (pas de fondu => pas de double comptage)."""
        torch = self.torch
        _, c, h, w = x.shape
        tile = max(MIN_TILE, self._even(tile))
        overlap = self._even(overlap)
        out = torch.empty((1, c, h * MODEL_SCALE, w * MODEL_SCALE), dtype=x.dtype, device=x.device)
        for y0 in range(0, h, tile):
            y1 = min(h, y0 + tile)
            ey0, ey1 = max(0, y0 - overlap), min(h, y1 + overlap)
            for x0 in range(0, w, tile):
                x1 = min(w, x0 + tile)
                ex0, ex1 = max(0, x0 - overlap), min(w, x1 + overlap)
                result = self._forward(x[:, :, ey0:ey1, ex0:ex1])
                oy, ox = (y0 - ey0) * MODEL_SCALE, (x0 - ex0) * MODEL_SCALE
                out[:, :, y0 * MODEL_SCALE:y1 * MODEL_SCALE, x0 * MODEL_SCALE:x1 * MODEL_SCALE] = \
                    result[:, :, oy:oy + (y1 - y0) * MODEL_SCALE, ox:ox + (x1 - x0) * MODEL_SCALE]
                del result
        return out

    def _run_float(self, x):
        """x : float (1,3,H,W) dans [0,1] avec H,W pairs -> sortie float (1,3,2H,2W)."""
        h, w = x.shape[2], x.shape[3]
        while True:
            try:
                if self.tile_size <= 0:
                    return self._full(x)
                return self._tiled(x, self.tile_size, self.tile_overlap)
            except Exception as exc:  # repli OOM controle
                if not is_oom(self.torch, exc):
                    raise
                self.torch.cuda.empty_cache()
                current = self.tile_size if self.tile_size > 0 else max(h, w)
                new_tile = self._even(max(MIN_TILE, current // 2))
                if self.tile_size > 0 and current <= MIN_TILE:
                    raise RunnerError("memoire GPU insuffisante meme avec des tuiles de %d px" % MIN_TILE, EXIT_OOM)
                self.tile_size = new_tile
                self.oom_fallbacks += 1
                log("APISR_OOM_FALLBACK", "OOM CUDA ; nouvelle taille de tuile", tile=new_tile, overlap=self.tile_overlap)

    def upscale_uint8(self, frame):
        """frame : tenseur uint8 (H, W, 3) sur le device -> uint8 (2H, 2W, 3) sur le device. Dimensions exactes."""
        torch = self.torch
        h, w, _ = frame.shape
        x = frame.permute(2, 0, 1).unsqueeze(0).to(self.dtype).div_(255.0)
        pad_h, pad_w = h & 1, w & 1
        if pad_h or pad_w:
            x = torch.nn.functional.pad(x, (0, pad_w, 0, pad_h), mode="reflect")
        y = self._run_float(x)
        y = y[:, :, : h * MODEL_SCALE, : w * MODEL_SCALE]  # retrait exact du padding
        y = y.clamp_(0.0, 1.0).mul_(255.0).round_().to(torch.uint8)
        return y.squeeze(0).permute(1, 2, 0).contiguous()


# --------------------------------------------------------------------------- E/S images
def read_frame_numpy(path: str):
    from PIL import Image
    import numpy as np
    with Image.open(path) as image:
        image.load()
        if image.mode != "RGB":
            image = image.convert("RGB")
        return np.ascontiguousarray(np.asarray(image, dtype=np.uint8))


def write_frame_atomic(path: str, array, expected_size) -> None:
    from PIL import Image
    part = path + ".part"
    try:
        Image.fromarray(array, mode="RGB").save(part, format="PNG", compress_level=1)
        size = read_png_size(part)
        if size != tuple(expected_size) or not png_is_complete(part):
            raise RuntimeError(f"ecriture PNG invalide pour {path} : {size} != {tuple(expected_size)}")
        os.replace(part, path)
    except BaseException:
        try:
            if os.path.exists(part):
                os.remove(part)
        except OSError:
            pass
        raise


# --------------------------------------------------------------------------- environnement
class StopRequested(Exception):
    pass


_stop_flag = {"stop": False}


def _install_signal_handlers():
    def handler(signum, _frame):
        _stop_flag["stop"] = True

    for name in ("SIGINT", "SIGTERM", "SIGBREAK"):
        sig = getattr(signal, name, None)
        if sig is not None:
            try:
                signal.signal(sig, handler)
            except (ValueError, OSError):
                pass


def import_torch():
    try:
        import torch
    except Exception as exc:
        raise RunnerError(f"import de PyTorch impossible : {exc}", EXIT_CUDA)
    return torch


def select_device(torch, gpu: int):
    if os.environ.get("APISR_ALLOW_CPU") == "1":  # reserve aux tests unitaires sans GPU
        return torch.device("cpu")
    if not torch.cuda.is_available():
        raise RunnerError("CUDA indisponible (torch.cuda.is_available() = False) ; verifier driver et build PyTorch CUDA", EXIT_CUDA)
    count = torch.cuda.device_count()
    if gpu < 0 or gpu >= count:
        raise RunnerError(f"GPU {gpu} introuvable ({count} GPU CUDA visibles)", EXIT_CUDA)
    torch.cuda.set_device(gpu)
    return torch.device(f"cuda:{gpu}")


def cuda_compute_check(torch, device):
    """Vraie operation de calcul (convolution + matmul verifies contre le CPU), pas une simple allocation."""
    if device.type != "cuda":
        return
    gen = torch.Generator().manual_seed(1234)
    a = torch.randn(64, 64, generator=gen)
    conv = torch.nn.Conv2d(3, 4, 3, padding=1)
    xin = torch.randn(1, 3, 16, 16, generator=gen)
    expected_mm = a @ a
    with torch.no_grad():
        expected_conv = conv(xin)
        got_conv = conv.to(device)(xin.to(device))
    got_mm = (a.to(device) @ a.to(device))
    torch.cuda.synchronize(device)
    if not torch.allclose(got_mm.cpu(), expected_mm, rtol=1e-2, atol=1e-2) or \
            not torch.allclose(got_conv.cpu(), expected_conv, rtol=1e-2, atol=1e-2):
        raise RunnerError("le calcul CUDA de controle donne un resultat incorrect", EXIT_CUDA)


def psnr_u8(a, b) -> float:
    import numpy as np
    diff = a.astype(np.float64) - b.astype(np.float64)
    mse = float((diff ** 2).mean())
    return 99.0 if mse == 0 else 10.0 * np.log10(255.0 ** 2 / mse)


def choose_precision(torch, requested: str, model, device, sample_u8):
    """fp32/fp16 explicites, ou 'auto' : fp16 uniquement si valide (PSNR >= 50 dB vs fp32, sans NaN)."""
    if device.type != "cuda" or requested == "fp32":
        return torch.float32, "fp32 (demande)" if requested == "fp32" else "fp32 (device non CUDA)"
    if requested == "fp16":
        return torch.float16, "fp16 (demande)"
    try:
        crop = sample_u8
        reference = Upscaler(torch, model, device, torch.float32).upscale_uint8(crop)
        model.half()
        candidate = Upscaler(torch, model, device, torch.float16).upscale_uint8(crop)
        model.float()
        score = psnr_u8(reference.cpu().numpy(), candidate.cpu().numpy())
        if score >= 50.0:
            return torch.float16, f"fp16 (auto, valide : PSNR {score:.1f} dB vs fp32)"
        return torch.float32, f"fp32 (auto, fp16 refuse : PSNR {score:.1f} dB < 50)"
    except Exception as exc:
        model.float()
        return torch.float32, f"fp32 (auto, fp16 echoue : {type(exc).__name__})"


def synthetic_sample(torch, device, width=128, height=96):
    import numpy as np
    yy, xx = np.mgrid[0:height, 0:width]
    base = np.stack([(xx * 255 // max(1, width - 1)), (yy * 255 // max(1, height - 1)), ((xx // 8 + yy // 8) % 2) * 255], axis=-1)
    return torch.from_numpy(base.astype(np.uint8)).to(device)


# --------------------------------------------------------------------------- commande run
def list_input_frames(input_dir: str):
    if not os.path.isdir(input_dir):
        raise RunnerError(f"dossier d'entree absent : {input_dir}", EXIT_ARGS)
    names = sorted(n for n in os.listdir(input_dir) if FRAME_PATTERN.match(n) and os.path.isfile(os.path.join(input_dir, n)))
    if not names:
        raise RunnerError(f"aucune frame frame_*.png dans {input_dir}", EXIT_ARGS)
    return names


def run(args) -> int:
    _install_signal_handlers()
    started = time.time()
    input_dir = os.path.abspath(args.input_dir)
    output_dir = os.path.abspath(args.output_dir)
    if os.path.normcase(input_dir) == os.path.normcase(output_dir):
        raise RunnerError("dossier d'entree et de sortie identiques", EXIT_ARGS)
    names = list_input_frames(input_dir)
    os.makedirs(output_dir, exist_ok=True)

    # Nettoyage limite aux fichiers temporaires propres a l'adaptateur (jamais aux frames validees).
    for leftover in [n for n in os.listdir(output_dir) if n.lower().endswith(".png.part")]:
        try:
            os.remove(os.path.join(output_dir, leftover))
        except OSError:
            pass

    torch = import_torch()
    device = select_device(torch, args.gpu)
    cuda_compute_check(torch, device)
    model = load_model(torch, args.weights, device, args.expected_sha256)
    torch.backends.cudnn.benchmark = False
    first = read_frame_numpy(os.path.join(input_dir, names[0]))
    sample = torch.from_numpy(first[: min(first.shape[0], 192), : min(first.shape[1], 256)].copy()).to(device)
    dtype, precision_label = choose_precision(torch, args.precision, model, device, sample)
    if dtype == torch.float16:
        model.half()
    upscaler = Upscaler(torch, model, device, dtype, args.tile_size, args.tile_overlap)
    gpu_name = torch.cuda.get_device_name(device) if device.type == "cuda" else "cpu"
    log("APISR_INFO", "demarrage", version=RUNNER_VERSION, torch=torch.__version__, gpu=f'"{gpu_name}"',
        precision=f'"{precision_label}"', tile=upscaler.tile_size, overlap=upscaler.tile_overlap, frames=len(names))
    if device.type == "cuda":
        torch.cuda.reset_peak_memory_stats(device)

    total = len(names)
    done = skipped = 0
    window_started = time.time()
    last_report = 0.0
    writers = ThreadPoolExecutor(max_workers=2, thread_name_prefix="apisr-write")
    reader = ThreadPoolExecutor(max_workers=1, thread_name_prefix="apisr-read")
    pending = deque()
    failures = []

    def drain(limit):
        while len(pending) > limit:
            future, frame_name = pending.popleft()
            try:
                future.result()
            except Exception as exc:
                failures.append((frame_name, f"ecriture : {exc}"))

    def submit_read(index):
        if index >= total:
            return None
        return reader.submit(read_frame_numpy, os.path.join(input_dir, names[index]))

    try:
        # Pre-lecture des frames a traiter (skip des sorties deja valides)
        index = 0
        while index < total and output_frame_is_valid(os.path.join(output_dir, names[index]), read_png_size(os.path.join(input_dir, names[index]))):
            skipped += 1
            index += 1
        next_read = submit_read(index)
        with torch.inference_mode():
            while index < total:
                if _stop_flag["stop"]:
                    raise StopRequested()
                name = names[index]
                current_read = next_read
                nxt = index + 1
                while nxt < total and output_frame_is_valid(os.path.join(output_dir, names[nxt]), read_png_size(os.path.join(input_dir, names[nxt]))):
                    skipped += 1
                    nxt += 1
                next_read = submit_read(nxt)
                try:
                    array = current_read.result()
                    h, w = array.shape[0], array.shape[1]
                    frame = torch.from_numpy(array).to(device, non_blocking=True)
                    result = upscaler.upscale_uint8(frame)
                    out_np = result.cpu().numpy()
                    if out_np.shape != (h * MODEL_SCALE, w * MODEL_SCALE, 3):
                        raise RuntimeError(f"dimensions de sortie inattendues {out_np.shape}")
                    drain(2)
                    pending.append((writers.submit(write_frame_atomic, os.path.join(output_dir, name), out_np, (w * MODEL_SCALE, h * MODEL_SCALE)), name))
                    done += 1
                except RunnerError:
                    raise
                except Exception as exc:
                    if device.type == "cuda" and not is_oom(torch, exc):
                        text = str(exc).lower()
                        if "cuda" in text or "cudnn" in text or "cublas" in text:
                            raise RunnerError(f"erreur CUDA sur {name} : {exc}", EXIT_CUDA)
                    failures.append((name, f"{type(exc).__name__}: {exc}"))
                    log_error(f"frame {name} : {type(exc).__name__}: {exc}")
                index = nxt
                now = time.time()
                if now - last_report >= args.progress_interval or index >= total:
                    elapsed = max(1e-6, now - window_started)
                    fps = done / elapsed
                    remaining = total - skipped - done
                    eta = int(remaining / fps) if fps > 0 else -1
                    peak = int(torch.cuda.max_memory_allocated(device) / 2**20) if device.type == "cuda" else 0
                    log("APISR_PROGRESS", "", done=done + skipped, total=total, fps=f"{fps:.2f}", eta_s=eta, vram_peak_mb=peak)
                    last_report = now
        drain(0)
    except StopRequested:
        drain(0)
        log("APISR_INFO", "arret demande ; frames deja ecrites conservees")
        return EXIT_INTERRUPT
    except RunnerError:
        drain(0)
        raise
    finally:
        reader.shutdown(wait=False, cancel_futures=True)
        writers.shutdown(wait=True)

    elapsed = max(1e-6, time.time() - started)
    peak = int(torch.cuda.max_memory_allocated(device) / 2**20) if device.type == "cuda" else 0
    if failures:
        for fname, reason in failures:
            log_error(f"echec {fname} : {reason}")
        log("APISR_DONE", "ECHEC", processed=done, skipped=skipped, failed=len(failures), total=total, elapsed_s=f"{elapsed:.1f}", vram_peak_mb=peak)
        return EXIT_FRAMES
    log("APISR_DONE", "OK", processed=done, skipped=skipped, failed=0, total=total, elapsed_s=f"{elapsed:.1f}",
        fps=f"{(done / elapsed):.2f}", vram_peak_mb=peak, oom_fallbacks=upscaler.oom_fallbacks)
    return EXIT_OK


# --------------------------------------------------------------------------- commande preflight
def preflight(args) -> int:
    report = {"runner_version": RUNNER_VERSION, "python": sys.version.split()[0], "ok": False, "checks": []}

    def check(name, ok, detail=""):
        report["checks"].append({"name": name, "ok": bool(ok), "detail": str(detail)})
        return ok

    try:
        torch = import_torch()
        report["torch"] = torch.__version__
        report["torch_cuda"] = str(torch.version.cuda)
        check("import torch", True, torch.__version__)
        device = select_device(torch, args.gpu)
        check("cuda disponible", True, str(device))
        if device.type == "cuda":
            cap = torch.cuda.get_device_capability(device)
            report["gpu"] = torch.cuda.get_device_name(device)
            report["compute_capability"] = f"{cap[0]}.{cap[1]}"
            report["vram_total_mb"] = int(torch.cuda.get_device_properties(device).total_memory / 2**20)
            arch_list = torch.cuda.get_arch_list()
            wanted = f"sm_{cap[0]}{cap[1]}"
            supported = wanted in arch_list or f"compute_{cap[0]}{cap[1]}" in arch_list
            check("build PyTorch compatible compute capability", supported, f"{wanted} dans {arch_list}")
            if not supported:
                raise RunnerError(f"build PyTorch sans support {wanted}", EXIT_CUDA)
        cuda_compute_check(torch, device)
        check("calcul CUDA verifie contre CPU", True)
        model = load_model(torch, args.weights, device, args.expected_sha256)
        check("chargement du modele", True, args.weights)
        dtype, label = choose_precision(torch, args.precision, model, device, synthetic_sample(torch, device))
        report["precision"] = label
        if dtype == torch.float16:
            model.half()
        for (w, h) in ((64, 48), (45, 31)):  # pair et impair (chemin padding)
            up = Upscaler(torch, model, device, dtype, 0, args.tile_overlap)
            with torch.inference_mode():
                out = up.upscale_uint8(synthetic_sample(torch, device, w, h))
            check(f"dimensions {w}x{h} -> {w * 2}x{h * 2}", tuple(out.shape) == (h * 2, w * 2, 3), tuple(out.shape))
        report["ok"] = all(c["ok"] for c in report["checks"])
        code = EXIT_OK if report["ok"] else EXIT_CUDA
    except RunnerError as exc:
        check("erreur", False, str(exc))
        code = exc.code
    except Exception as exc:
        check("erreur inattendue", False, f"{type(exc).__name__}: {exc}")
        code = EXIT_CUDA
    print("APISR_PREFLIGHT " + json.dumps(report, ensure_ascii=False), flush=True)
    return code


def build_parser():
    p = argparse.ArgumentParser(description="APISR x2 RRDB - upscale d'un dossier de frames PNG (CUDA)")
    p.add_argument("--input-dir")
    p.add_argument("--output-dir")
    p.add_argument("--weights", required=False, default="")
    p.add_argument("--expected-sha256", default="")
    p.add_argument("--gpu", type=int, default=0)
    p.add_argument("--precision", choices=["auto", "fp32", "fp16"], default="auto")
    p.add_argument("--tile-size", type=int, default=0, help="0 = image entiere avec repli OOM automatique")
    p.add_argument("--tile-overlap", type=int, default=32)
    p.add_argument("--progress-interval", type=float, default=2.0)
    p.add_argument("--preflight", action="store_true")
    p.add_argument("--version", action="store_true")
    return p


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)
    if args.version:
        print(RUNNER_VERSION)
        return EXIT_OK
    try:
        if args.preflight:
            return preflight(args)
        if not args.input_dir or not args.output_dir:
            raise RunnerError("--input-dir et --output-dir sont requis", EXIT_ARGS)
        return run(args)
    except RunnerError as exc:
        log_error(str(exc))
        return exc.code
    except KeyboardInterrupt:
        return EXIT_INTERRUPT
    except Exception as exc:
        log_error(f"erreur inattendue {type(exc).__name__}: {exc}")
        return EXIT_CUDA if "cuda" in str(exc).lower() else EXIT_FRAMES


if __name__ == "__main__":
    sys.exit(main())
