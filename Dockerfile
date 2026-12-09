# syntax=docker/dockerfile:1
# Fynalitiks Jessy-Worker: RunPod ComfyUI + ReActor + IPAdapter FaceID + CodeFormer: RunPod's stock serverless ComfyUI worker with face
# tools baked in (ReActor face swap + IPAdapter FaceID). No checkpoints are
# baked in -- they come from the RunPod network volume at runtime, exactly
# like the stock endpoint. No secrets anywhere in this image. The base
# image's handler and CMD are left untouched.
FROM runpod/worker-comfyui:5.10.0-base-cuda12.8.1

LABEL org.opencontainers.image.source="https://github.com/tmsteph/3dvr-comfyui-worker" \
      org.opencontainers.image.description="RunPod ComfyUI serverless worker with ReActor + IPAdapter FaceID baked in" \
      org.opencontainers.image.licenses="GPL-3.0-only"

# Pinned upstream commits for reproducible builds.
ARG REACTOR_COMMIT=fd9c127ad82a0016fde37fed7ba193018049f727
ARG IPADAPTER_COMMIT=a0f451a5113cf9becb0847b92884cb10cbdec0ef

ENV PIP_NO_INPUT=1

# ------------------------------------------------------------------ nodes --
# FIX 9.12.2026 (build #6): Die 5.10.0-Basis hat KEINEN C++-Compiler —
# insightface kompiliert C-Erweiterungen und starb mit
# "No such file or directory: 'x86_64-linux-gnu-g++'" (build #4-Log).
# FIX 9.12.2026 (build #12): Zusätzlich python3-DEV-Header — der Compile
# lief schon sauber durch cythonize+numpy 1.26, starb dann aber an
# "fatal error: Python.h: No such file or directory" (build #11-Log).
# build-essential = gcc + g++ + make + libc-dev; python3-dev = Python.h.
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential python3-dev \
    && rm -rf /var/lib/apt/lists/*

# ReActor: the GitHub repo was disabled by GitHub staff; the author's
# official home is now Codeberg (same author, same project).
RUN git clone https://codeberg.org/Gourieff/comfyui-reactor-node.git \
      /comfyui/custom_nodes/comfyui-reactor-node \
    && git -C /comfyui/custom_nodes/comfyui-reactor-node checkout ${REACTOR_COMMIT}

RUN git clone https://github.com/cubiq/ComfyUI_IPAdapter_plus.git \
      /comfyui/custom_nodes/ComfyUI_IPAdapter_plus \
    && git -C /comfyui/custom_nodes/ComfyUI_IPAdapter_plus checkout ${IPADAPTER_COMMIT}

# --------------------------------------------------------- ReActor models --
# Pre-downloaded so cold starts never fetch models at runtime.
#   inswapper_128.onnx -> /comfyui/models/insightface/ (install.py below
#                         skips its own download when the file exists)
#   buffalo_l pack     -> /comfyui/models/insightface/models/buffalo_l/
RUN set -eux; \
    mkdir -p /comfyui/models/insightface/models/buffalo_l; \
    dl() { for i in 1 2 3 4 5; do wget -q -O "$2" "$1" && return 0; sleep 5; done; return 1; }; \
    dl https://huggingface.co/datasets/Gourieff/ReActor/resolve/main/models/inswapper_128.onnx \
       /comfyui/models/insightface/inswapper_128.onnx; \
    dl https://huggingface.co/datasets/Gourieff/ReActor/resolve/main/models/buffalo_l.zip \
       /tmp/buffalo_l.zip; \
    python -m zipfile -e /tmp/buffalo_l.zip /comfyui/models/insightface/models/buffalo_l/; \
    rm -f /tmp/buffalo_l.zip; \
    mkdir -p /comfyui/models/facerestore_models; \
    dl https://huggingface.co/datasets/Gourieff/ReActor/resolve/main/models/facerestore_models/codeformer-v0.1.0.pth \
       /comfyui/models/facerestore_models/codeformer-v0.1.0.pth

# --------------------------------------------- ReActor prescribed install --
# install.py pip-installs onnxruntime-gpu + requirements.txt into the venv.
# It runs headless: folder_paths resolves because we run from /comfyui, and
# with no GPU visible at build time it installs the latest onnxruntime-gpu.
# FIX 9.12.2026 (build #5): insightface-Install in DIAGNOSE-LAYER zerlegt. Vorher eine
# grosse RUN-Kette: buildx nannte nie den Teilschritt, der scheiterte. Jetzt: jedes
# Layer einzeln -> Actions-Log zeigt exakt den Schritt + volle pip-Fehlerzeilen.
# Python-Version wird mitgeloggt (cython<3 hat keine py3.13-Wheels — Faelle trennen).
# install.py laeuert zuerst; NUR wenn insightface danach fehlt, expliziter Nachbau.
# Der Import-Check am Ende bleibt HART: kein kaputtes Image verlaesst mehr den Build.
RUN cd /comfyui && python --version && python custom_nodes/comfyui-reactor-node/install.py
RUN python -c "import insightface; print('SCHRITT OK: insightface', insightface.__version__, 'schon nach install.py da')" || echo "WARN: insightface fehlt nach install.py — expliziter Nachbau folgt"
# FIX 9.12.2026 (build #11): cythonize-Abbruch "Python objects cannot be cast to
# pointers of primitive types" in mesh_core_cython.pyx = insightface 0.7.3's alter
# Buffer-Syntax baut NICHT gegen numpy 2.x. Klassisches Rezept: numpy 1.26.4 pinnen
# (mit ComfyUI, onnxruntime, opencv kompatibel — alles dual-compat), insightface
# dagegen bauen UND laufen lassen (ABI muss konsistent sein). Der harte Sanity-
# Import weiter unten faengt einen cv2/numpy-Missmatch beim Build ab.
RUN python -m pip install --no-cache-dir --upgrade "cython<3" onnx setuptools wheel "numpy==1.26.4" \
    && python -c "import Cython, numpy, setuptools; print('cython', Cython.__version__, '| numpy', numpy.__version__, '| setuptools', setuptools.__version__)"
# FIX 9.12.2026 (build #7): pip-Build-Isolation war der Grund, warum der cython<3-Pin
# nichts brachte: pip baute insightface in einer ISOLIERTEN Umgebung mit frischem
# Cython 3.x — insightfaces alte .pyx ist Cython-3-inkompatibel (g++-Fehler in
# mesh_core_cython.cpp). --no-build-isolation zwingt den Build, den gepinnten Cython
# 0.29.x + das numpy aus dem Image zu nutzen. Python 3.12: longintrepr.h existiert
# dort noch (erst 3.13 intern) — Cython 0.29 Code kompiliert sauber.
# FIX 9.12.2026 (build #9): "metadata-generation-failed" nach 2 s = PEP-517-Backend
# importiert setuptools, und py3.12-Umgebungen liefern setuptools NICHT mehr mit.
# Deshalb setuptools+wheel explizit (mit --upgrade) VOR dem insightface-Bau + Versionen loggen.
RUN python -c "import insightface" || python -m pip install --no-cache-dir --no-build-isolation --force-reinstall --no-deps "insightface==0.7.3"
# FIX 9.12.2026 (build #14, nach build #13-Debakel): scikit-image 0.26 zog numpy
# HEIMLICH auf 2.5.5 hoch -> insightface (gegen 1.26 kompiliert) ABI-brochen
# ("numpy.dtype size changed, Expected 96, got 88"). Lektion: numpy-Pin muss in
# JEDER pip-Zeile stehen. Alle Laufzeit-Depots auf numpy-1.26-kompatible Versionen
# gepinnt (skimage<0.25, scipy 1.14.1, sklearn 1.5.2 — alle akzeptieren 1.26.4),
# numpy selbst mitgepinnt => der Resolver KANN nichts mehr hochziehen.
# scikit-learn kam ins Spiel weil pip es als insightface-Pflichtdep meldete (build #13-Warnung).
RUN python -m pip install --no-cache-dir "numpy==1.26.4" "scikit-image<0.25" "scipy==1.14.1" "scikit-learn==1.5.2" easydict \
    && python -c "import numpy, skimage, sklearn, scipy, easydict; print('runtime-deps OK | numpy', numpy.__version__, '| skimage', skimage.__version__, '| sklearn', sklearn.__version__, '| scipy', scipy.__version__)"
RUN python -c "import sys, numpy; import insightface, onnxruntime; print('py', sys.version.split()[0], '| numpy', numpy.__version__, '| insightface', insightface.__version__, '| onnxruntime', onnxruntime.__version__, 'OK')"

# ------------------------------------------------------ IPAdapter models --
RUN set -eux; \
    mkdir -p /comfyui/models/ipadapter /comfyui/models/loras /comfyui/models/clip_vision; \
    dl() { for i in 1 2 3 4 5; do wget -q -O "$2" "$1" && return 0; sleep 5; done; return 1; }; \
    dl https://huggingface.co/h94/IP-Adapter-FaceID/resolve/main/ip-adapter-faceid-plusv2_sdxl.bin \
       /comfyui/models/ipadapter/ip-adapter-faceid-plusv2_sdxl.bin; \
    dl https://huggingface.co/h94/IP-Adapter-FaceID/resolve/main/ip-adapter-faceid-plusv2_sdxl_lora.safetensors \
       /comfyui/models/loras/ip-adapter-faceid-plusv2_sdxl_lora.safetensors; \
    dl https://huggingface.co/h94/IP-Adapter/resolve/main/sdxl_models/image_encoder/model.safetensors \
       /comfyui/models/clip_vision/CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors

# -------------------------------------------------------------- sanity -----
# Fail the build loudly if anything above silently did not land.
RUN set -eux; \
    echo '== custom nodes =='; \
    ls /comfyui/custom_nodes; \
    echo '== model files =='; \
    ls -la /comfyui/models/insightface/ \
           /comfyui/models/insightface/models/buffalo_l/ \
           /comfyui/models/ipadapter/ \
           /comfyui/models/loras/ \
           /comfyui/models/clip_vision/; \
    test -s /comfyui/models/insightface/inswapper_128.onnx; \
    test -s /comfyui/models/insightface/models/buffalo_l/det_10g.onnx; \
    test -s /comfyui/models/insightface/models/buffalo_l/w600k_r50.onnx; \
    test -s /comfyui/models/insightface/models/buffalo_l/genderage.onnx; \
    test -s /comfyui/models/ipadapter/ip-adapter-faceid-plusv2_sdxl.bin; \
    test -s /comfyui/models/loras/ip-adapter-faceid-plusv2_sdxl_lora.safetensors; \
    test -s /comfyui/models/clip_vision/CLIP-ViT-H-14-laion2B-s32B-b79K.safetensors; \
    test -s /comfyui/models/facerestore_models/codeformer-v0.1.0.pth

RUN python -c "import onnxruntime as ort, cv2, numpy, onnx, insightface; \
print('onnxruntime', ort.__version__); \
print('insightface', insightface.__version__); \
print('providers:', ort.get_available_providers()); \
assert 'CUDAExecutionProvider' in ort.get_available_providers(), 'CUDAExecutionProvider missing'; \
print('cv2', cv2.__version__, '| numpy', numpy.__version__, '| onnx', onnx.__version__)"

# Full node-graph import test -- the same smoke test the base image runs on
# itself -- so a node that cannot import fails here, not on a live worker.
RUN cd /comfyui && timeout 900 python main.py --quick-test-for-ci --cpu
