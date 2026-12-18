"""Verify the shipped model and Android ORT/QNN runtime slices."""

import hashlib
import sys
from pathlib import Path
from zipfile import ZipFile

MODEL = "assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx"
SIZE = 59074342
SHA256 = "3c4b5b9b05090fdf238f38ba5046813982d50e2a652e9cb3324ea79720c3c9c8"
ELF_MACHINE = {"arm64-v8a": 183, "armeabi-v7a": 40, "x86_64": 62, "x86": 3}
QNN_HOST_LIBS = (
    "libonnxruntime_providers_qnn.so", "libQnnGpu.so", "libQnnHtp.so",
    "libQnnHtpPrepare.so", "libQnnSystem.so",
)
QNN_HTP_ARCHES = (68, 69, 73, 75, 79, 81, 85)


def check_model(stream, size):
    digest = hashlib.sha256()
    if size == SIZE:
        for chunk in iter(lambda: stream.read(256 * 1024), b""):
            digest.update(chunk)
    if size != SIZE or digest.hexdigest() != SHA256:
        raise SystemExit("The embedded MDX file is not the verified original model")


def check_elf(archive, name, machine):
    try:
        with archive.open(name) as library:
            elf = library.read(20)
    except KeyError:
        raise SystemExit(f"Missing native runtime library: {name}") from None
    if (len(elf) != 20 or elf[:4] != b"\x7fELF" or elf[5] != 1 or
            int.from_bytes(elf[18:20], "little") != machine):
        raise SystemExit(f"Wrong ELF architecture for {name}")


def check_qnn(archive):
    lib = "lib/arm64-v8a/"
    for name in QNN_HOST_LIBS:
        check_elf(archive, lib + name, ELF_MACHINE["arm64-v8a"])
    for arch in QNN_HTP_ARCHES:
        check_elf(archive, lib + f"libQnnHtpV{arch}Stub.so", ELF_MACHINE["arm64-v8a"])
        check_elf(archive, lib + f"libQnnHtpV{arch}Skel.so", 164)  # Hexagon
    for name in ("LICENSE.pdf", "NOTICE.txt"):
        asset = f"assets/third_party/qualcomm-qnn/{name}"
        if asset not in archive.namelist() or archive.getinfo(asset).file_size == 0:
            raise SystemExit(f"Missing Qualcomm redistribution notice: {name}")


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
                check_elf(archive, f"lib/{abi}/libonnxruntime.so", ELF_MACHINE[abi])
            if "arm64-v8a" in abis:
                check_qnn(archive)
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
