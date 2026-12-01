from __future__ import annotations

import html
import os
import zipfile
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "assets" / "fixtures" / "anchor_sample.epub"

chapters = [
    (
        "The Frozen Yard",
        [
            "Arya Stark crossed the frozen yard before dawn. The old gods watched from the weirwood, and the wind carried the smell of snow.",
            "She had left Winterfell before the horns sounded. The Night's Watch had opened the gate for her, though the black brothers did not smile.",
            "A direwolf walked beside her, silent as a shadow. Its grey fur was thick with frost, and its yellow eyes never left the road.",
            "Arya remembered the words of her father. The pack survives, he had said, and the lone wolf dies.",
            "The road ran north through pine and stone. Winterfell grew small behind her, a dark crown on a white hill.",
            "She stopped at a stream and drank from her hands. The water tasted of iron and old snow.",
            "The direwolf drank beside her, then lifted its head to listen. Somewhere beyond the trees, a raven called.",
            "Arya touched the thin sword at her belt. She was not a lady, and she did not mean to become one.",
        ],
    ),
    (
        "The Black Gate",
        [
            "By noon she reached the Black Gate. The Night's Watch kept no banners there, only a cold fire and a wall of ancient stone.",
            "A brother in black asked her name. She gave it, and he studied her face as if he were reading a map.",
            "You are far from Winterfell, he said. Arya did not answer. The direwolf watched him from the shadows.",
            "The brother opened the gate. Beyond it, the land was flat and pale, and the sky seemed too large.",
            "She walked until the gate was gone. The wind changed, and for a moment she thought she heard the sea.",
            "At dusk she found a ruined tower. Its roof was open to the stars, and its walls held the day's last warmth.",
            "She built a small fire and shared her bread with the direwolf. The wolf ate first, as it always did.",
            "Arya slept with her sword in her hand. In the morning, the fire was ash and the wolf was gone.",
        ],
    ),
    (
        "The Lone Wolf",
        [
            "She found the direwolf at the edge of a frozen lake. It stood over a dead deer, its muzzle dark with blood.",
            "Arya waited until the wolf had finished. Then she knelt beside it and pressed her forehead to its fur.",
            "The pack survives, she whispered. The wolf made no sound, but it did not pull away.",
            "They walked north together, leaving no mark on the snow that the wind could not erase.",
        ],
    ),
]


def xhtml(title: str, body: str) -> str:
    return f'''<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="en" lang="en">
<head>
  <meta charset="utf-8"/>
  <title>{html.escape(title)}</title>
  <link rel="stylesheet" type="text/css" href="style.css"/>
</head>
<body>
  <section epub:type="chapter" xmlns:epub="http://www.idpf.org/2007/ops">
    <h1>{html.escape(title)}</h1>
    {body}
  </section>
</body>
</html>
'''


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    if OUT.exists():
        OUT.unlink()

    manifest_items = []
    spine_items = []
    nav_items = []

    for index, (title, paragraphs) in enumerate(chapters, start=1):
        name = f"chapter{index}.xhtml"
        body = "\n    ".join(f"<p>{html.escape(p)}</p>" for p in paragraphs)
        manifest_items.append(
            f'    <item id="ch{index}" href="{name}" media-type="application/xhtml+xml"/>'
        )
        spine_items.append(f'    <itemref idref="ch{index}"/>')
        nav_items.append(
            f'      <li><a href="{name}">{html.escape(title)}</a></li>'
        )

    opf = f'''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" xml:lang="en">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="bookid">urn:uuid:anchor-reader-p0-fixture</dc:identifier>
    <dc:title>AnchorReader P0 Sample</dc:title>
    <dc:creator>AnchorReader</dc:creator>
    <dc:language>en</dc:language>
    <meta property="dcterms:modified">2026-12-01T00:00:00Z</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="css" href="style.css" media-type="text/css"/>
{chr(10).join(manifest_items)}
  </manifest>
  <spine>
{chr(10).join(spine_items)}
  </spine>
</package>
'''

    nav = f'''<?xml version="1.0" encoding="utf-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="en" lang="en">
<head><meta charset="utf-8"/><title>Contents</title></head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>Contents</h1>
    <ol>
{chr(10).join(nav_items)}
    </ol>
  </nav>
</body>
</html>
'''

    container = '''<?xml version="1.0" encoding="utf-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
'''

    css = '''body { font-family: Georgia, serif; line-height: 1.65; margin: 1.2em; }
h1 { font-size: 1.5em; margin: 0 0 1em 0; }
p { margin: 0 0 0.85em 0; text-align: justify; }
'''

    with zipfile.ZipFile(OUT, "w") as z:
        z.writestr(
            zipfile.ZipInfo("mimetype"),
            "application/epub+zip",
            compress_type=zipfile.ZIP_STORED,
        )
        z.writestr("META-INF/container.xml", container, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/content.opf", opf, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/nav.xhtml", nav, compress_type=zipfile.ZIP_DEFLATED)
        z.writestr("OEBPS/style.css", css, compress_type=zipfile.ZIP_DEFLATED)
        for index, (title, paragraphs) in enumerate(chapters, start=1):
            body = "\n    ".join(f"<p>{html.escape(p)}</p>" for p in paragraphs)
            z.writestr(
                f"OEBPS/chapter{index}.xhtml",
                xhtml(title, body),
                compress_type=zipfile.ZIP_DEFLATED,
            )

    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
