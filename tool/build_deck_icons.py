#!/usr/bin/env python3
"""Regenerate the DiPlayer icon font and its Flutter constants.

Requires Inkscape 1.2 or newer and Python FontTools.
Run from the project root: python3 tool/build_deck_icons.py
"""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import SVGPath

# Drawn on a 24-unit grid. The order defines the private-use code points.
ICONS = {
    'home': (
        '<path d="m3.5 10 7.4-6.1a1.7 1.7 0 0 1 2.2 0l7.4 6.1v9.1a1.4 1.4 0 0 1-1.4 1.4h-4.3v-5a1 1 0 0 0-1-1h-3.6a1 1 0 0 0-1 1v5H4.9a1.4 1.4 0 0 1-1.4-1.4z"/>'
    ),
    'library': (
        '<rect x="3.5" y="3.5" width="13.5" height="17" rx="2"/>'
        '<path d="M17 6.3h1.4a2.1 2.1 0 0 1 2.1 2.1V19a2 2 0 0 1-2 2H7.8"/>'
        '<path d="M7.4 8h5.5m-5.5 4.2h4.1m-4.1 4.2h2.7"/>'
    ),
    'nowPlaying': (
        '<path d="M3.5 10v4m4.2-7.5v11m4.3-14v17m4.3-14v11m4.2-7.5v4"/>'
    ),
    'usb': (
        '<rect x="2.75" y="7.25" width="15" height="9.5" rx="2"/>'
        '<path d="M17.75 8.8h3a.7.7 0 0 1 .7.7v5a.7.7 0 0 1-.7.7h-3M11 10.6h2.7m-2.7 2.8h2.7"/>'
    ),
    'playlist': (
        '<path d="M3.5 5.5h15m-15 5H12m-8.5 5H9m7 2.2V11l4.7-1.5M16 17.7c0 3.1-5.4 3.5-5.4.8 0-2 3.1-3.1 5.4-2.1"/>'
    ),
    'song': (
        '<path d="M10 15.8v-10l9-2.5v9.5M10 15.8c0 3.5-6 4.3-6 1.5 0-2.2 3.5-3.4 6-2.4m9-2.1c0 3.5-6 4.3-6 1.5 0-2.2 3.5-3.4 6-2.4"/>'
    ),
    'artist': (
        '<circle cx="12" cy="7.8" r="3.5"/>'
        '<path d="M4.5 20v-1.6c0-2.6 2.3-4.6 5-4.6h5c2.7 0 5 2 5 4.6V20"/>'
    ),
    'play': (
        '<path fill="currentColor" stroke="none" d="M7 4.9a1.35 1.35 0 0 1 2-.9l11 6.8a1.4 1.4 0 0 1 0 2.4L9 20a1.35 1.35 0 0 1-2-1.2z"/>'
    ),
    'pause': (
        '<rect fill="currentColor" stroke="none" x="6" y="4.5" width="4.5" height="15" rx="1.1"/>'
        '<rect fill="currentColor" stroke="none" x="13.5" y="4.5" width="4.5" height="15" rx="1.1"/>'
    ),
    'next': (
        '<path fill="currentColor" stroke="none" d="M5 5.4a1.2 1.2 0 0 1 1.8-1l9.2 6.5a1.35 1.35 0 0 1 0 2.2l-9.2 6.5a1.2 1.2 0 0 1-1.8-1z"/>'
        '<path d="M19.5 4.6v14.8"/>'
    ),
    'prev': (
        '<path fill="currentColor" stroke="none"'
        ' d="M19 5.4a1.2 1.2 0 0 0-1.8-1l-9.2 6.5a1.35 1.35 0 0 0 0 2.2l9.2 6.5a1.2 1.2 0 0 0 1.8-1z"/>'
        '<path d="M4.5 4.6v14.8"/>'
    ),
    'repeat': (
        '<path d="M5 8.2A3.5 3.5 0 0 1 8.5 5h10.7M16 2.3 19.5 5 16 7.8M19 15.8a3.5 3.5 0 0 1-3.5 3.2H4.8M8 16.3 4.5 19 8 21.7"/>'
    ),
    'queue': (
        '<path d="M3.5 5.5h17m-17 6h13m-13 6h7m6-2.5 4 2.5-4 2.5z"/>'
    ),
    'favorite': (
        '<path d="M12 20.4C9.6 18.6 3.5 14.3 3.5 9.2a4.6 4.6 0 0 1 8.5-2.4 4.6 4.6 0 0 1 8.5 2.4c0 5.1-6.1 9.4-8.5 11.2z"/>'
    ),
    'favorited': (
        '<path fill="currentColor" stroke="none" d="M12 21C9 19 2.9 14.7 2.9 9.2A5.1 5.1 0 0 1 12 6a5.1 5.1 0 0 1 9.1 3.2c0 5.5-6.1 9.8-9.1 11.8z"/>'
    ),
    'history': (
        '<path d="M4 10.2a8 8 0 1 1 .8 6.2M4 5.3v5h5M12 7.6v4.7l3.3 2.1"/>'
    ),
    'update': (
        '<path d="M12 3.5v11.8m-4.5-4.4 4.5 4.4 4.5-4.4M4.5 16v3a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5v-3"/>'
    ),
    'chevron': (
        '<path d="m9 5.5 6.5 6.5L9 18.5"/>'
    ),
    'back': (
        '<path d="m15 5.5-6.5 6.5 6.5 6.5"/>'
    ),
    'refresh': (
        '<path d="M19.6 10a7.8 7.8 0 1 0-1 6.8m1-11.6V10h-4.9"/>'
    ),
    'add': (
        '<path d="M12 4.8v14.4M4.8 12h14.4"/>'
    ),
    'cloudPlaylist': (
        '<path d="M6.3 16.5H6a4 4 0 0 1-.1-8 5.9 5.9 0 0 1 11.2.8 3.4 3.4 0 1 1 1.9 6.9h-.8M9 14h5.5M9 18h5.5"/>'
    ),
    'search': (
        '<circle cx="10.7" cy="10.7" r="5.9"/>'
        '<path d="m15.1 15.1 4.5 4.5"/>'
    ),
    'more': (
        '<g fill="currentColor" stroke="none">'
        '<circle cx="5.5" cy="12" r="1.35"/>'
        '<circle cx="12" cy="12" r="1.35"/>'
        '<circle cx="18.5" cy="12" r="1.35"/>'
        '</g>'
    ),
    'grip': (
        '<g fill="currentColor" stroke="none">'
        '<circle cx="9" cy="6.5" r="1.15"/>'
        '<circle cx="15" cy="6.5" r="1.15"/>'
        '<circle cx="9" cy="12" r="1.15"/>'
        '<circle cx="15" cy="12" r="1.15"/>'
        '<circle cx="9" cy="17.5" r="1.15"/>'
        '<circle cx="15" cy="17.5" r="1.15"/>'
        '</g>'
    ),
    'sort': (
        '<path d="M3.5 6h9m-9 6h7m-7 6h5m9-13v14m-3-3 3 3 3-3"/>'
    ),
    'close': (
        '<path d="m6.5 6.5 11 11m0-11-11 11"/>'
    ),
    'trash': (
        '<path d="M4 6.5h16m-11.5 0V4h7v2.5m3 0-.8 13a1.3 1.3 0 0 1-1.3 1.2H7.6a1.3 1.3 0 0 1-1.3-1.2l-.8-13m4.3 4.1v5.7m4.4-5.7v5.7"/>'
    ),
    'qr': (
        '<rect x="4.5" y="4.5" width="5.8" height="5.8" rx="1"/>'
        '<rect x="13.7" y="4.5" width="5.8" height="5.8" rx="1"/>'
        '<rect x="4.5" y="13.7" width="5.8" height="5.8" rx="1"/>'
        '<path d="M14 14h2.5v2.2h3V14m-5.5 5.5v-1.3m5.5 1.3h.1"/>'
    ),
    'sync': (
        '<path d="M20 8a8 8 0 0 0-14.9-1M20 3.5V8h-4.5M4 16a8 8 0 0 0 14.9 1M4 20.5V16h4.5"/>'
    ),
    'shuffle': (
        '<path d="M3.5 5.5h2.8c4.6 0 6.7 13 11.4 13h2.8m-3-3 3 3-3 3M3.5 18.5h2.8c1.4 0 2.5-1.2 3.6-2.8m4-7.5c1.2-1.6 2.4-2.7 3.8-2.7h2.8m-3-3 3 3-3 3"/>'
    ),
    'repeatOne': (
        '<path d="M5 8.2A3.5 3.5 0 0 1 8.5 5h10.7M16 2.3 19.5 5 16 7.8M19 15.8a3.5 3.5 0 0 1-3.5 3.2H4.8M8 16.3 4.5 19 8 21.7m3-11.1 1.6-1.1v5.2"/>'
    ),
    'ordered': (
        '<path d="M10 6h10m-10 6h10m-10 6h10M4 5l1.5-.8v4m-1.5 4a1.5 1.5 0 1 1 2 2l-2 2.2h2.8"/>'
    ),
    'phone': (
        '<rect x="6.2" y="2.8" width="11.6" height="18.4" rx="2.4"/>'
        '<path d="M10.7 17.8h2.6"/>'
    ),
    'downloadBatch': (
        '<path d="M7 4h10M12 7.5v9m-4-3.8 4 4 4-4M4.5 16.5v2.7a1.3 1.3 0 0 0 1.3 1.3h12.4a1.3 1.3 0 0 0 1.3-1.3v-2.7"/>'
    ),
    'download': (
        '<path d="M12 3.5v12.8m-5.5-5 5.5 5.5 5.5-5.5M5.8 20.5h12.4"/>'
    ),
    'folder': (
        '<path d="M3 7a2 2 0 0 1 2-2h4.4l2.6 2.6h7a2 2 0 0 1 2 2V18a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
    ),
    'warning': (
        '<circle cx="12" cy="12" r="8.7"/>'
        '<path d="M12 7.4v5.8m0 3.5h.05"/>'
    ),
    'up': (
        '<path d="m5.5 15 6.5-6.5 6.5 6.5"/>'
    ),
    'down': (
        '<path d="m5.5 9 6.5 6.5L18.5 9"/>'
    ),

}

ROOT = Path(__file__).resolve().parents[1]
FAMILY = 'DiPlayerIcons'
BASE_CODE_POINT = 0xE000
EM_SIZE = 1200

def svg_for(markup):
    drawing = markup.replace('currentColor', '#000')
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"'
        ' viewBox="0 0 24 24">'
        '<g fill="none" stroke="#000" stroke-width="1.8"'
        ' stroke-linecap="round" stroke-linejoin="round">'
        f'{drawing}</g></svg>'
    )

def build_font(destination):
    glyphs = {'.notdef': TTGlyphPen(None).glyph()}
    with TemporaryDirectory() as directory:
        work = Path(directory)
        for name, markup in ICONS.items():
            source = work / f'{name}.svg'
            outline = work / f'{name}-outline.svg'
            source.write_text(svg_for(markup), encoding='utf-8')
            result = subprocess.run(
                ['inkscape', source.name, '--batch-process',
                 '--actions=select-all:all;selection-ungroup;select-all:all;'
                 'object-stroke-to-path;object-to-path;select-all:all;'
                 f'path-union;export-filename:{outline.name};export-do'],
                cwd=work, capture_output=True, text=True,
            )
            if result.returncode or not outline.exists():
                raise RuntimeError(f'Cannot build {name}: {result.stderr}')
            pen = TTGlyphPen(None)
            quadratic = Cu2QuPen(pen, max_err=1.0, reverse_direction=True)
            # SVG coordinates start at the top, while font coordinates start at the baseline.
            transformed = TransformPen(quadratic, (50, 0, 0, -50, 0, 1000))
            SVGPath(str(outline)).draw(transformed)
            glyph = pen.glyph()
            if glyph.numberOfContours < 1:
                raise ValueError(f'{name} has no outline')
            glyphs[name] = glyph
    builder = FontBuilder(EM_SIZE, isTTF=True)
    builder.setupGlyphOrder(list(glyphs))
    builder.setupCharacterMap({BASE_CODE_POINT + i: name for i, name in enumerate(ICONS)})
    builder.setupGlyf(glyphs)
    builder.setupHorizontalMetrics({
        name: (EM_SIZE, getattr(glyph, 'xMin', 0))
        for name, glyph in glyphs.items()
    })
    builder.setupHorizontalHeader(ascent=1000, descent=-200)
    builder.setupNameTable({
        'familyName': FAMILY,
        'styleName': 'Regular',
        'uniqueFontIdentifier': 'DiPlayerIcons 1.0',
        'fullName': FAMILY,
        'psName': FAMILY,
        'version': 'Version 1.0',
    })
    builder.setupOS2(
        sTypoAscender=1000, sTypoDescender=-200,
        sTypoLineGap=0, usWinAscent=1000, usWinDescent=200,
    )
    builder.setupPost()
    builder.font.recalcTimestamp = False
    builder.font['head'].created = builder.font['head'].modified = 3858105600
    builder.save(destination)

def write_constants(destination):
    lines = [
        '// Generated by tool/build_deck_icons.py. Do not edit directly.',
        "import 'package:flutter/widgets.dart';",
        '',
        'const carNavIconSize = 28.0;',
        '',
        'abstract final class DeckIcons {',
        f"  static const _family = '{FAMILY}';",
        '',
    ]
    lines.extend(
        f'  static const {name} = IconData(0x{BASE_CODE_POINT + index:04x}, fontFamily: _family);'
        for index, name in enumerate(ICONS)
    )
    lines.extend(['', '  static const delete = trash;', '  static const removeQueue = trash;',
                  '  static const waveform = nowPlaying;', '}', ''])
    destination.write_text('\n'.join(lines), encoding='utf-8')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    build_font(ROOT / 'assets' / 'DiPlayerIcons.ttf')
    write_constants(ROOT / 'lib' / 'deck_icons.dart')
