"""Puts compressed screenshots in the job log, so they can be reviewed without the artifact download."""
import base64, io, pathlib, sys, tarfile

from PIL import Image

root, buffer = pathlib.Path(sys.argv[1]), io.BytesIO()
with tarfile.open(fileobj=buffer, mode="w") as tar:
    for path in sorted(root.rglob("*")):
        if path.suffix not in (".png", ".json", ".txt"):
            continue
        data, name = path.read_bytes(), str(path.relative_to(root))
        if path.suffix == ".png":
            out = io.BytesIO()
            Image.open(path).convert("RGB").save(out, "WEBP", quality=88, method=4)
            data, name = out.getvalue(), name[:-4] + ".webp"
        info = tarfile.TarInfo(name)
        info.size = len(data)
        tar.addfile(info, io.BytesIO(data))
text = base64.b64encode(buffer.getvalue()).decode()
for start in range(0, len(text), 8000):
    print(f"IMG:{root.name}:" + text[start:start + 8000])
