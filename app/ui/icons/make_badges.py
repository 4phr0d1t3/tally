"""Writes the badge icons, filled: solid shapes with their details cut out
(a mask), so the badge color shows through them. Colorized white in the UI.

The order is the icon index stored in catalog slots: never reorder, only
append.
"""
import os
import sys

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

# Thick strokes count as solid shape; thin ones in `cut` carve details.
def stroke(width):
    return f'stroke="#000" stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round" fill="none"'


S = stroke(2.6)
C = stroke(1.8)

# name: (solid shapes, details cut out of them, shapes drawn on top uncut)
ICONS = [
    ("box", '<rect x="3" y="4" width="18" height="5" rx="1.5"/><rect x="4.5" y="10" width="15" height="10.5" rx="1.5"/>',
     f'<path {C} d="M10 14h4"/>', ''),
    ("wallet", '<path d="M5 6V5a2 2 0 0 1 2-2h9a1 1 0 0 1 1 1v2z"/><rect x="3" y="6.5" width="18" height="14" rx="2.5"/>',
     '<circle cx="16.5" cy="13.5" r="1.4"/>', ''),
    ("card", '<rect x="2" y="5" width="20" height="14" rx="2.5"/>',
     f'<path {stroke(2.2)} d="M2 9.5h20"/><path {C} d="M6 15h4"/>', ''),
    ("bank", '<path d="M12 2.5L2.5 8.5h19z"/><rect x="2.5" y="19" width="19" height="2.5" rx=".5"/>'
             '<rect x="4.5" y="10" width="2.6" height="8"/><rect x="9" y="10" width="2.6" height="8"/>'
             '<rect x="13.4" y="10" width="2.6" height="8"/><rect x="17.9" y="10" width="2.6" height="8"/>', '', ''),
    ("cash", '<rect x="2" y="6" width="20" height="12" rx="2"/>',
     f'<circle {C} cx="12" cy="12" r="2.8"/><circle cx="6" cy="12" r="1.1"/><circle cx="18" cy="12" r="1.1"/>', ''),
    ("house", '<path d="M12 3L2.5 10.5H5V20a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-9.5h2.5z"/>',
     '<rect x="10" y="14" width="4" height="7.5" rx="1"/>', ''),
    ("heart", '<path d="M12 20.5s-8-4.8-8-10.8A4.5 4.5 0 0 1 12 7a4.5 4.5 0 0 1 8 2.7c0 6-8 10.8-8 10.8z"/>', '', ''),
    ("chart", '<rect x="3" y="3" width="18" height="18" rx="3.5"/>',
     f'<path {stroke(2)} d="M7 15l3.5-3.5 3 3L17.5 9"/>', ''),
    ("coins", '<ellipse cx="12" cy="6" rx="7" ry="3"/><path d="M5 6v12c0 1.7 3.1 3 7 3s7-1.3 7-3V6c0 1.7-3.1 3-7 3S5 7.7 5 6z"/>',
     f'<path {stroke(1.5)} d="M5 6c0 1.7 3.1 3 7 3s7-1.3 7-3M5 12c0 1.7 3.1 3 7 3s7-1.3 7-3"/>', ''),
    ("cart", f'<path d="M5.5 6H21.5l-2.3 8.5H7.6z"/><path {S} d="M2.5 3.5h2.5l3 11h11"/>'
             '<circle cx="9" cy="19.5" r="2"/><circle cx="17" cy="19.5" r="2"/>', '', ''),
    ("food", f'<path {S} d="M7 3v18M4.5 3v5a2.5 2.5 0 0 0 5 0V3"/>'
             '<path d="M17.5 2.5c-2.7.4-4.5 3.4-4.5 7.5v4h3V21a1.25 1.25 0 0 0 2.5 0V2.5z"/>', '', ''),
    ("coffee", f'<path d="M3.5 8h13v6a5.5 5.5 0 0 1-5.5 5.5H9A5.5 5.5 0 0 1 3.5 14z"/>'
               f'<path {stroke(2.2)} d="M16.5 10H18a2.5 2.5 0 0 1 0 5h-1.5M8 2.5v3M12 2.5v3"/>', '', ''),
    ("car", '<path d="M3 12l2-5.5A2 2 0 0 1 6.9 5h10.2a2 2 0 0 1 1.9 1.5L21 12v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/>'
            '<rect x="5" y="17" width="3.2" height="3.5" rx="1"/><rect x="15.8" y="17" width="3.2" height="3.5" rx="1"/>',
     '<path d="M6.3 11l1.2-3.6h9l1.2 3.6z"/><circle cx="7" cy="14.3" r="1.3"/><circle cx="17" cy="14.3" r="1.3"/>', ''),
    ("train", f'<rect x="5.5" y="2.5" width="13" height="15" rx="3.5"/><path {stroke(2.2)} d="M8.5 21.5l2-3.5M15.5 21.5l-2-3.5"/>',
     '<rect x="8" y="5.5" width="8" height="5" rx="1"/><circle cx="9" cy="14" r="1.2"/><circle cx="15" cy="14" r="1.2"/>', ''),
    ("parking", '<rect x="3.5" y="2.5" width="17" height="19" rx="4"/>',
     f'<path {stroke(2.4)} d="M10 17V7.5h3a2.75 2.75 0 0 1 0 5.5h-3"/>', ''),
    ("cinema", '<rect x="3" y="10.5" width="18" height="10.5" rx="1.5"/><path d="M2.6 8.6L19.6 4l1 3.5L3.6 12.1z"/>',
     f'<path {stroke(1.6)} d="M8 7l1.6 2.6M13.5 5.5l1.6 2.6"/>', ''),
    ("bowling", '<circle cx="12" cy="12" r="9.5"/>',
     '<circle cx="10" cy="8" r="1.4"/><circle cx="14.2" cy="8.6" r="1.4"/><circle cx="12" cy="11.8" r="1.4"/>', ''),
    ("billiards", '<circle cx="12" cy="12" r="9.5"/>', '<circle cx="12" cy="11.5" r="4.4"/>',
     '<circle cx="12" cy="10" r="1.2" fill="none" stroke="#000" stroke-width="1.2"/>'
     '<circle cx="12" cy="13.1" r="1.5" fill="none" stroke="#000" stroke-width="1.2"/>'),
    ("music", f'<circle cx="6.5" cy="18" r="3"/><circle cx="17.5" cy="16" r="3"/><path {S} d="M9 18V5.5M20 16V3.5"/>'
              '<path d="M7.7 4.5L21.3 2v4L7.7 8.5z"/>', '', ''),
    ("play", '<rect x="2.5" y="4.5" width="19" height="15" rx="3.5"/>', '<path d="M10 8.5v7l6-3.5z"/>', ''),
    ("pill", '<g transform="rotate(-45 12 12)"><rect x="2.5" y="8" width="19" height="8" rx="4"/></g>',
     f'<g transform="rotate(-45 12 12)"><path {C} d="M12 8v8"/></g>', ''),
    ("cross", '<path d="M9.5 2.5h5a1 1 0 0 1 1 1v5h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1v-5h-5a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1h5v-5a1 1 0 0 1 1-1z"/>', '', ''),
    ("dumbbell", '<rect x="1.5" y="9.5" width="3" height="5" rx="1"/><rect x="5" y="6" width="3.5" height="12" rx="1"/>'
                 '<rect x="15.5" y="6" width="3.5" height="12" rx="1"/><rect x="19.5" y="9.5" width="3" height="5" rx="1"/>'
                 '<rect x="8.5" y="10.75" width="7" height="2.5"/>', '', ''),
    ("shirt", '<path d="M8 3L2.5 6.2l2.2 4.6 3-1.2V21h8.6V9.6l3 1.2 2.2-4.6L16 3a4 4 0 0 1-8 0z"/>', '', ''),
    ("phone", '<rect x="6" y="1.5" width="12" height="21" rx="2.5"/>', f'<path {C} d="M10.5 18.5h3"/>', ''),
    ("bolt", '<path d="M13.5 1.5L3.5 14h7l-1.5 8.5L20.5 9.5h-7z"/>', '', ''),
    ("drop", '<path d="M12 2.5s6.5 7.2 6.5 11.5a6.5 6.5 0 0 1-13 0C5.5 9.7 12 2.5 12 2.5z"/>', '', ''),
    ("flame", '<path d="M12 2c1.2 4.2 6.5 6.3 6.5 12a6.5 6.5 0 0 1-13 0c0-3.3 2.2-5.5 3.4-6.6 0 2.2 1.1 3.3 2.2 3.3 0-3.3-1.2-5.5.9-8.7z"/>', '', ''),
    ("wifi", f'<path {S} d="M2.5 9a14 14 0 0 1 19 0M5.5 12.5a9.5 9.5 0 0 1 13 0M8.8 16a5 5 0 0 1 6.4 0"/><circle cx="12" cy="19.5" r="1.8"/>', '', ''),
    ("dollar", '<circle cx="12" cy="12" r="10"/>',
     f'<path {stroke(1.9)} d="M12 5.5v13M15.5 8.5h-4.75a2.25 2.25 0 0 0 0 4.5h2.5a2.25 2.25 0 0 1 0 4.5H8.5"/>', ''),
    ("percent", '<circle cx="12" cy="12" r="10"/>',
     f'<path {stroke(1.9)} d="M16 8l-8 8"/><circle cx="8.8" cy="8.8" r="1.7"/><circle cx="15.2" cy="15.2" r="1.7"/>', ''),
    ("wrench", f'<path {stroke(3.4)} d="M13.5 10.5L5 19"/>'
               '<path d="M14.5 2.5a6 6 0 0 0-5.5 8.3l4.2 4.2A6 6 0 0 0 21.5 9.5l-3.6 1.2-2.6-2.6 1.2-3.6a6 6 0 0 0-2-2z"/>', '', ''),
    ("gift", f'<rect x="2.5" y="7.5" width="19" height="5" rx="1"/><rect x="4" y="13.5" width="16" height="8" rx="1"/>'
             f'<path {stroke(2.2)} d="M12 7.5C10 3.5 6.3 4.5 8 7.5M12 7.5c2-4 5.7-3 4 0"/>',
     f'<path {stroke(2)} d="M12 7.5v14"/>', ''),
    ("plane", '<path d="M2 11l19.5-8.5L14 21.5l-3-7.5z"/>', f'<path {stroke(1.5)} d="M11 14.5l10-11.5"/>', ''),
    ("book", f'<rect x="4" y="2.5" width="16" height="16" rx="2"/>'
             f'<path {stroke(2)} d="M5.5 21.5H20"/>', f'<path {C} d="M8 7h8M8 10.5h5"/>', ''),
    ("transfer", f'<path {S} d="M7 20V4M3 8l4-4 4 4M17 4v16M13 16l4 4 4-4"/>', '', ''),
]

for i, (name, solid, cut, top) in enumerate(ICONS):
    if cut:
        body = (f'<defs><mask id="m"><rect width="24" height="24" fill="#fff"/>'
                f'<g fill="#000">{cut}</g></mask></defs>'
                f'<g mask="url(#m)" fill="#000">{solid}</g>{top}')
    else:
        body = f'<g fill="#000">{solid}</g>{top}'
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">{body}</svg>\n'
    # The mask paints cut strokes black: inside the mask, stroke color must be
    # black too (already is), and fill="none" is kept where given.
    with open(os.path.join(out, f"{i:02}-{name}.svg"), "w", encoding="utf-8", newline="\n") as f:
        f.write(svg)
print(len(ICONS))
