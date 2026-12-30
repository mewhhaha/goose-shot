"""Shared asset formats and checks for builds and relocated bundles."""
import hashlib
import json
from pathlib import Path
import re
import struct
import zlib

KINDS = {
    "model": ("--export", (".gltf", ".glb", ".obj")),
    "animation": ("--export-animation", (".glb", ".gltf")),
    "still": ("--still", (".png", ".ppm", ".pfm", ".exr")),
    "atlas": ("--atlas", (".png",)),
    "vat": ("--export-vat", (".gsvat",)),
    "decals": ("--export-decals", (".glb",)),
    "godot": ("--export-godot", (".glb",)),
}
SIDECARS = {"atlas": ".json", "decals": ".decals.json", "godot": ".shaders.json"}


def require(test, message):
    if not test:
        raise ValueError(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate key {key}")
        result[key] = value
    return result


def file_hash(path, observed=None):
    """Check optional reader observations against the same bytes we hash."""
    h = hashlib.sha256()
    size, crc, adler = 0, 0, 1
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024*1024), b""):
            h.update(block)
            if observed is not None:
                size += len(block)
                crc = zlib.crc32(block, crc)
                adler = zlib.adler32(block, adler)
    if observed is not None:
        require(observed == [size, crc, adler], f"reader input changed during export: {path}")
    return h.hexdigest()


def gltf_document(path):
    if path.suffix.lower() == ".glb":
        with path.open("rb") as stream:
            header = stream.read(20)
            require(len(header) == 20 and header[:4] == b"glTF" and header[16:] == b"JSON", f"bad GLB {path}")
            size, = struct.unpack_from("<I", header, 12)
            require(size <= path.stat().st_size-20, f"invalid GLB JSON size in {path}")
            doc = json.loads(stream.read(size))
    else:
        doc = json.loads(path.read_bytes())
    require(isinstance(doc, dict), f"expected glTF object in {path}")
    return doc


def shader_suffixes(table):
    doc = json.loads(table.read_bytes(), object_pairs_hook=unique)
    require(isinstance(doc, dict) and doc.get("version") == 1 and
            isinstance(doc.get("bindings"), list) and doc["bindings"], "invalid shader bindings")
    for entry in doc["bindings"]:
        require(isinstance(entry, dict) and isinstance(entry.get("textures"), list),
                "invalid shader binding")
        suffixes = [entry.get("source")]
        for texture in entry["textures"]:
            require(isinstance(texture, dict), "invalid shader texture")
            suffixes.append(texture.get("file"))
        for suffix in suffixes:
            require(isinstance(suffix, str) and re.fullmatch(
                r"\.(node-[0-9]+\.gdshader|tex-[0-9]+\.png)", suffix), "invalid shader file")
            yield suffix
