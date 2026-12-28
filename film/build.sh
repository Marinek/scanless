#!/bin/bash
# Baut den Film nach film/out. Mit --install landet er samt Untertiteln und Vorschaubild in docs/assets.
# Braucht Google Chrome, Node 22+ und Python 3; der erste Lauf lädt das Sprachmodell.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
if [ ! -x out/venv/bin/python ]; then
    python3 -m venv out/venv
    out/venv/bin/pip install -q supertonic==1.3.1 imageio-ffmpeg==0.6.0 numpy
fi
PY=out/venv/bin/python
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
    cp out/scanless.mp4 out/scanless.de.vtt out/poster.jpg ../docs/assets/
    echo "Übernommen nach docs/assets. In docs/index.html noch ?v= bei Film, Untertiteln und Vorschaubild erhöhen."
else
    echo "Fertig: film/out/scanless.mp4"
fi
