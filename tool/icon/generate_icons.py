#!/usr/bin/env python3
"""Generates every app icon from the SVG artwork defined below.

Run from the repo root (needs `rsvg-convert`, e.g. `brew install librsvg`):

    python3 tool/icon/generate_icons.py

Artwork is drawn on Android's 108x108 adaptive-icon grid. Everything in the
foreground stays inside the 66dp safe circle (radius 33 around 54,54) so no
launcher mask ever clips it.
"""
import json
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
RES = ROOT / 'android/app/src/main/res'
IOS = ROOT / 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
STORE = ROOT / 'store'

BACKGROUND = '''
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#26222A"/>
      <stop offset="0.55" stop-color="#151217"/>
      <stop offset="1" stop-color="#0B090C"/>
    </linearGradient>
    <radialGradient id="glow" cx="0.5" cy="0.47" r="0.42">
      <stop offset="0" stop-color="#E8B66B" stop-opacity="0.30"/>
      <stop offset="0.6" stop-color="#E09A6E" stop-opacity="0.08"/>
      <stop offset="1" stop-color="#E09A6E" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <rect width="108" height="108" fill="url(#bg)"/>
  <rect width="108" height="108" fill="url(#glow)"/>
  <circle cx="54" cy="54" r="30.5" fill="none" stroke="#E8B66B" stroke-opacity="0.16" stroke-width="0.6"/>
'''

# "Lamplight" mark (lib/theme/app_theme.dart): a sound wave rising out of an
# open book, drawn as amber strokes on the app's warm near-black.
# Bars: (x offset, height), rounded, standing on BAR_BASE.
BARS = [(-12, 8), (-6, 15), (0, 24), (6, 15), (12, 8)]
BAR_BASE = 61
PAGES = ['M54,70 C47,65 39,63.6 31,64.6', 'M54,70 C61,65 69,63.6 77,64.6',
         'M54,76.5 C47,71.5 39,70.1 31,71.1', 'M54,76.5 C61,71.5 69,70.1 77,71.1']


def _bars(fill):
    return ''.join(
        f'<rect x="{54 + dx - 1.9:.1f}" y="{BAR_BASE - h}" width="3.8" height="{h}" rx="1.9" fill="{fill}"/>'
        for dx, h in BARS)


def _pages(stroke, width=3.2):
    return ''.join(f'<path d="{d}" fill="none" stroke="{stroke}" stroke-width="{width}" stroke-linecap="round"/>'
                   for d in PAGES)


FOREGROUND = f'''
  <defs>
    <linearGradient id="amber" gradientUnits="userSpaceOnUse" x1="0" y1="36" x2="0" y2="78">
      <stop offset="0" stop-color="#FCE7BF"/>
      <stop offset="0.45" stop-color="#E8B66B"/>
      <stop offset="1" stop-color="#E09A6E"/>
    </linearGradient>
    <filter id="blur" x="-50%" y="-50%" width="200%" height="200%">
      <feGaussianBlur stdDeviation="2.4"/>
    </filter>
  </defs>
  <g opacity="0.55" filter="url(#blur)">{_bars('#E8B66B')}{_pages('#E8B66B')}</g>
  {_bars('url(#amber)')}
  {_pages('url(#amber)')}
'''

# Android 13+ themed icons: single-colour silhouette, the launcher tints it.
MONOCHROME = f'''
  {_bars('#FFF')}
  {_pages('#FFF')}
'''


def svg(body, view='0 0 108 108'):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}">{body}</svg>'


# The full icon crops the outer 18dp the launcher would mask anyway, so the
# artwork fills a square icon the way it fills an adaptive one.
FULL = svg(BACKGROUND + FOREGROUND, view='9 9 90 90')
LEGACY = svg(
    '<defs><clipPath id="r"><rect x="9" y="9" width="90" height="90" rx="20"/></clipPath></defs>'
    f'<g clip-path="url(#r)">{BACKGROUND}{FOREGROUND}</g>',
    view='9 9 90 90')


def render(svg_text, out, size):
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(['rsvg-convert', '-w', str(size), '-h', str(size), '-o', str(out)],
                   input=svg_text.encode(), check=True)


DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

for name, scale in DENSITIES.items():
    d = RES / f'mipmap-{name}'
    render(LEGACY, d / 'ic_launcher.png', round(48 * scale))
    render(svg(BACKGROUND), d / 'ic_launcher_background.png', round(108 * scale))
    render(svg(FOREGROUND), d / 'ic_launcher_foreground.png', round(108 * scale))
    render(svg(MONOCHROME), d / 'ic_launcher_monochrome.png', round(108 * scale))

# iOS: square, opaque, no rounding (iOS applies its own mask).
for image in json.loads((IOS / 'Contents.json').read_text())['images']:
    points = float(image['size'].split('x')[0])
    scale = int(image['scale'].rstrip('x'))
    render(FULL, IOS / image['filename'], round(points * scale))

# Play Store listing icon (uploaded in the Console, not bundled).
render(FULL, STORE / 'play_store_icon_512.png', 512)
(STORE / 'icon_master.svg').write_text(FULL)
