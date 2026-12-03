#!/usr/bin/env python3
"""
Builds a generic demo shoot to try Capture Time Sync and to take screenshots:
one photographer alternating between two bodies of a made-up "Demo Camera",
photographing a landscape in which the sun moves with time. The clock of
CAM2 is one minute behind.

    python3 tools/demo_shoot.py <output folder> [clock error of CAM2 in s]

The clock error defaults to -60 (CAM2 one minute behind); 3673, for
example, sets CAM2 one hour and 73 s ahead, as with a wrong time zone.

Needs Python 3 with Pillow (pip install pillow). The capture times, camera
model and serial numbers are written with the ExifTool bundled with the
plug-in. Then add the folder to a Lightroom catalog (Library > Import, "Add")
and run Library > Plug-in Extras > Sync Camera Clocks...

The images are drawn by this script - no real photos, people or cameras.
"""
import math
import os
import random
import subprocess
import sys
from datetime import datetime, timedelta

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXIFTOOL = os.path.join(ROOT, 'CaptureTimeSync.lrplugin', 'exiftool', 'exiftool')

START = datetime(2026, 6, 20, 17, 30, 0)  # golden hour
DURATION = 2 * 3600                        # seconds of shooting
CLOCK_ERROR = -60                          # CAM2 shows 60 s too early
CAMERAS = {
    'CAM1': {'serial': '4100000001', 'size': (1500, 1000)},   # wide, landscape
    'CAM2': {'serial': '4100000002', 'size': (1000, 1500)},   # tele, portrait
}

rnd = random.Random(20260620)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def scene(t, camera, size):
    """the landscape at second t of the shoot, as seen by one camera"""
    w, h = size
    p = t / DURATION                       # 0 .. 1 through the evening
    img = Image.new('RGB', size)
    d = ImageDraw.Draw(img)

    # sky: blue -> orange -> dusk
    top = lerp((70, 120, 190), (40, 40, 90), p)
    bottom = lerp((250, 210, 150), (240, 110, 60), p)
    for y in range(h):
        d.line([(0, y), (w, y)], fill=lerp(top, bottom, y / h))

    # the sun sinks from upper left to the horizon on the right
    pan = rnd.uniform(-0.02, 0.02)          # the photographer moves a little
    sx = w * (0.15 + 0.75 * p + pan)
    sy = h * (0.15 + 0.5 * p)
    r = min(w, h) * (0.06 if camera == 'CAM1' else 0.11)
    sun = lerp((255, 245, 200), (255, 140, 60), p)
    d.ellipse([sx - r, sy - r, sx + r, sy + r], fill=sun)

    # hills
    for layer, (color, height, freq) in enumerate([
            ((90, 110, 120), 0.62, 2.0), ((60, 90, 80), 0.72, 3.1), ((40, 65, 50), 0.82, 1.7)]):
        shade = lerp(color, (25, 25, 35), p * 0.8)
        pts = [(0, h)]
        for x in range(0, w + 20, 20):
            y = h * height + math.sin(x / w * math.pi * freq + layer) * h * 0.04
            pts.append((x, y))
        pts.append((w, h))
        d.polygon(pts, fill=shade)

    # a lone tree as the subject; CAM2 frames it tighter
    tx = w * (0.35 if camera == 'CAM1' else 0.5) + rnd.uniform(-8, 8)
    base = h * (0.8 if camera == 'CAM1' else 0.86)
    scale = 1.0 if camera == 'CAM1' else 2.2
    trunk = lerp((70, 50, 35), (25, 20, 20), p)
    crown = lerp((50, 90, 50), (20, 35, 25), p)
    d.rectangle([tx - 6 * scale, base - 90 * scale, tx + 6 * scale, base], fill=trunk)
    for dx, dy, cr in [(0, -120, 55), (-35, -95, 40), (35, -95, 40), (0, -160, 40)]:
        cx, cy, rr = tx + dx * scale, base + dy * scale, cr * scale
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], fill=crown)

    return img.filter(ImageFilter.GaussianBlur(1.2))


def shots():
    """one person alternating between the cameras: bursts, then a switch"""
    t, camera = 0.0, 'CAM1'
    while t < DURATION:
        for _ in range(rnd.randint(1, 5) if camera == 'CAM1' else rnd.randint(1, 4)):
            yield t, camera
            t += rnd.uniform(0.6, 2.5)
        t += rnd.uniform(5, 40)             # switching bodies takes a few seconds
        if rnd.random() < 0.15:
            t += rnd.uniform(60, 300)       # a pause
        camera = 'CAM2' if camera == 'CAM1' else 'CAM1'


def main():
    global CLOCK_ERROR
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    out = sys.argv[1]
    if len(sys.argv) == 3:
        CLOCK_ERROR = float(sys.argv[2])
    os.makedirs(out, exist_ok=True)

    args, counter = [], {'CAM1': 0, 'CAM2': 0}
    for t, camera in shots():
        counter[camera] += 1
        name = '%s_%04d.jpg' % (camera, counter[camera])
        path = os.path.join(out, name)
        scene(t, camera, CAMERAS[camera]['size']).save(path, quality=82)

        clock = START + timedelta(seconds=t + (CLOCK_ERROR if camera == 'CAM2' else 0))
        stamp = clock.strftime('%Y:%m:%d %H:%M:%S')
        sub = '%02d' % int((t % 1) * 100)
        args += [
            '-EXIF:Make=Demo', '-EXIF:Model=Demo Camera',
            '-EXIF:SerialNumber=' + CAMERAS[camera]['serial'],
            '-EXIF:DateTimeOriginal=' + stamp, '-EXIF:CreateDate=' + stamp,
            '-EXIF:SubSecTimeOriginal=' + sub,
            path, '-execute',
        ]

    argfile = os.path.join(out, '.exiftool-args')
    with open(argfile, 'w') as f:
        f.write('\n'.join(args) + '\n')
    # options after -common_args apply to every command of the argument file
    subprocess.run(['/usr/bin/perl', EXIFTOOL, '-@', argfile,
                    '-common_args', '-q', '-q', '-overwrite_original'], check=True)
    os.remove(argfile)
    print('%d photos (CAM1 %d, CAM2 %d) in %s - CAM2 is %g s %s'
          % (sum(counter.values()), counter['CAM1'], counter['CAM2'], out,
             abs(CLOCK_ERROR), 'behind' if CLOCK_ERROR < 0 else 'ahead'))


if __name__ == '__main__':
    main()
