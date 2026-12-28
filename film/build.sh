#!/bin/bash
# Baut den Film nach film/out. Mit --install landet er samt Untertiteln und Vorschaubild in docs/assets.
# Braucht einen Mac mit Apple Silicon, Google Chrome, Node 22+ und Python 3.11+ (brew install python).
# Der erste Lauf lädt das Sprachmodell nach film/modelle (4,6 GB).
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
PY=out/venv-mlx/bin/python
if [ ! -x $PY ]; then
    BASE="$(for v in 14 13 12 11; do command -v python3.$v && break; done || true)"
    [ -n "$BASE" ] || { echo "Python 3.11 oder neuer fehlt: brew install python"; exit 1; }
    "$BASE" -m venv out/venv-mlx
    out/venv-mlx/bin/pip install -q mlx-audio==0.6.13 mlx==0.33.0 soundfile==0.14.0 imageio-ffmpeg==0.6.0 numpy scipy
fi
if [ ! -f modelle/voxcpm2/model-00002.safetensors ]; then
    out/venv-mlx/bin/hf download mlx-community/VoxCPM2-bf16 --revision a7fb80d9056983135a54ca3f71fcc5a637ccddf5 --local-dir modelle/voxcpm2
fi
FF="$($PY -c 'import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())')"

$PY voice.py
$PY plan.py
$PY music.py & MUSIC=$!
node render.mjs all
wait $MUSIC
"$FF" -v error -y -framerate 30 -i out/fr/%05d.jpg -i out/mix.wav \
    -af loudnorm=I=-16:TP=-1.5:LRA=11 -ar 48000 \
    -vf "scale=in_range=pc:out_range=tv:in_color_matrix=bt601:out_color_matrix=bt709,format=yuv420p" \
    -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
    -c:v libx264 -preset slow -crf 21 -tune animation -c:a aac -b:a 192k \
    -movflags +faststart -shortest out/scanless.mp4
"$FF" -v error -y -i "out/fr/$(cat out/poster.txt).jpg" -q:v 4 out/poster.jpg

if [ "${1:-}" = "--install" ]; then
    cp out/scanless.mp4 out/scanless.{de,en,pl}.vtt out/poster.jpg ../docs/assets/
    echo "Übernommen nach docs/assets. In docs/index.html, docs/en und docs/pl noch ?v= bei Film, Untertiteln und Vorschaubild erhöhen."
else
    echo "Fertig: film/out/scanless.mp4"
fi
