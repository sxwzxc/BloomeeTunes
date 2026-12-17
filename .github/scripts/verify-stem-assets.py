"""Fail release verification if the actual model or Android CPU runtime is absent."""

import hashlib
import sys
from pathlib import Path
from zipfile import ZipFile

MODEL = "assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx"
SIZE = 59074342
SHA256 = "3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8"
ELF_MACHINE = {"arm64-v8a": 183, "armeabi-v7a": 40, "x86_64": 62, "x86": 3}


def check_model(stream, size):
    digest = hashlib.sha256()
    if size == SIZE:
        for chunk in iter(lambda: stream.read(256 * 1024), b""):
            digest.update(chunk)
    if size != SIZE or digest.hexdigest() != SHA256:
        raise SystemExit("The embedded MDX file is not the verified original model")


def main(args):
    kind, path, *abis = args
    if kind == "source":
        source = Path(path)
        with source.open("rb") as model:
            check_model(model, source.stat().st_size)
        return

    with ZipFile(path) as archive:
        if kind == "apk" and abis:
            asset = f"assets/flutter_assets/{MODEL}"
            for abi in abis:
                with archive.open(f"lib/{abi}/libonnxruntime.so") as library:
                    elf = library.read(20)
                    if (len(elf) != 20 or elf[:4] != b"\x7fELF" or elf[5] != 1 or
                            int.from_bytes(elf[18:20], "little") != ELF_MACHINE[abi]):
                        raise SystemExit(f"Wrong ONNX Runtime library for {abi}")
        elif kind == "ipa" and not abis:
            suffix = f"/Frameworks/App.framework/flutter_assets/{MODEL}"
            assets = [p for p in archive.namelist() if p.startswith("Payload/") and p.endswith(suffix)]
            if len(assets) != 1:
                raise SystemExit("Expected one iOS bundled MDX model")
            asset = assets[0]
        else:
            raise SystemExit("Usage: verify-stem-assets.py source MODEL | apk APK ABI... | ipa IPA")
        with archive.open(asset) as model:
            check_model(model, archive.getinfo(asset).file_size)


if __name__ == "__main__":
    main(sys.argv[1:])
