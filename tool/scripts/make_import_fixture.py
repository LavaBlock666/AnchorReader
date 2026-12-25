from pathlib import Path
import zipfile

root = Path(r"C:\Users\LavaBlock\Desktop\Archive\~Projects\AnchorReader")
src = root / "assets" / "fixtures" / "anchor_sample.epub"
out = root / "build" / "AnchorReader_Import_Test.epub"
out.parent.mkdir(parents=True, exist_ok=True)

with zipfile.ZipFile(src, "r") as zin, zipfile.ZipFile(out, "w") as zout:
    for item in zin.infolist():
        data = zin.read(item.filename)
        if item.filename == "OEBPS/content.opf":
            data = data.replace(b"AnchorReader P0 Sample", b"AnchorReader Import Test")
        if item.filename == "OEBPS/chapter1.xhtml":
            data = data.replace(b"Arya Stark", b"Brienne Tarth")
            data = data.replace(b"Winterfell", b"Evenfall Hall")
            data = data.replace(b"frozen yard", b"rain-soaked yard")
        zout.writestr(item, data)

print(out, out.stat().st_size)
