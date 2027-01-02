"""Exercise the preview protocol, publication and device loss without a GL runtime."""

import json
import os
from pathlib import Path
import struct
import subprocess as sp
import sys
import tempfile

from cli import run

WIRE = struct.Struct("<4sIQQ")
PACKET = struct.Struct("<8I28f9I")
FILM = "build/tests/gpu_preview"
WIDTH, HEIGHT = 45, 37
SIZE = f"{WIDTH}x{HEIGHT}"
FLAGS = ["--spp", "1", "--bounces", "1", "--exact", "--size", SIZE]


def missing_device(tmp):
    # Disable site packages to exercise auto detection on CPU-only machines,
    # even when an optional EGL implementation exists on the test machine.
    env = dict(os.environ, PYTHONPATH="")
    cmd = [sys.executable, "-S", "engine/host.py", FILM, "--preview-json", "--size", SIZE]
    reference = tmp / "cpu.pfm"
    run(*FLAGS, "--still", reference, film="gpu_preview")
    for mode in ("auto", "cpu"):
        output = tmp / f"{mode}-fallback.pfm"
        result = sp.check_output([*cmd, "--device", mode, "--still", output], env=env)
        setup, frame = map(json.loads, result.splitlines())
        assert frame["backend"] == "cpu" and frame["frame"] == 0 and frame["total_ms"] > 0
        assert setup["reason"] == frame["reason"]
        if mode == "auto":
            assert "unavailable" in frame["reason"]
        assert output.read_bytes() == reference.read_bytes()
    pipe = sp.run([*cmd, "--device", "cpu", "--pipe", "--at", "f0"], env=env, capture_output=True, check=True)
    assert pipe.stdout.startswith(b"P6\n")
    assert [json.loads(line)["event"] for line in pipe.stderr.splitlines()] == ["setup", "frame"]
    for flag in ("--lint", "--preview-link", "--resume"):
        result = sp.run([*cmd, "--device", "cpu", flag], env=env, capture_output=True)
        assert result.returncode == 2, result


def read(film, number, expected):
    signature, kind, i, size = WIRE.unpack(film.stdout.read(WIRE.size))
    assert signature == b"GSP1" and kind == expected and i == number
    data = film.stdout.read(size)
    assert len(data) == size
    return data


def filtered_gloss(tmp):
    # A packed metallic-roughness map is supported only with the
    # ordinary sampler. Report the reason before any draw request.
    output = tmp / "filtered.pfm"
    cpu = tmp / "cpu-filtered.pfm"
    flags = [*FLAGS, "--filter-gloss", "--at", "f0"]
    cmd = [FILM, "--allow-files", ".", "--allow-fork", "--", "--preview-link", "device"]
    packet = sp.check_output([*cmd, *flags, "--still", output], input=b"")
    signature, kind, frame, length = WIRE.unpack_from(packet)
    assert (signature, kind, frame) == (b"GSP1", 2, 0)
    assert b"filtered gloss" in packet[WIRE.size:WIRE.size+length]
    assert WIRE.unpack_from(packet, WIRE.size+length) == (b"GSP1", 3, 0, 24)
    assert struct.unpack_from("<Q", packet, len(packet)-8)[0] == 0
    run(*flags, "--still", cpu, film="gpu_preview")
    assert output.read_bytes() == cpu.read_bytes()


def simulate(tmp, mode):
    # Real binary requests from one wtime process. Refuse a frame, return
    # invalid values for another, then accept the next one in the same run.
    directory = tmp / mode
    cmd = [FILM, "--allow-files", ".", "--allow-fork", "--", "--preview-link", "device", *FLAGS,
           "--pass", mode, "--stills", directory, "--format", "pfm", "--range", "0:3"]
    with sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE) as film:
        try:
            for i in range(4):
                packet = read(film, i, 1)
                header = PACKET.unpack_from(packet)
                assert header[:2] == (WIDTH, HEIGHT)
                assert sum(header[-9:]) + PACKET.size == len(packet)
                assert header[-5] == 260 * 12 and header[-1] == 28 * 28 * 8
                if i == 1:
                    film.stdin.write(b"\0")
                else:
                    values = (0.25, 0.5, 1.75, float("nan") if i == 2 else 4.25 + i)
                    film.stdin.write(b"\1" + struct.pack("<4f", *values) * (WIDTH * HEIGHT))
                film.stdin.flush()
                if i == 2:
                    assert b"invalid samples" in read(film, i, 2)
                render, save, used = struct.unpack("<3Q", read(film, i, 3))
                assert render > 0 and save > 0 and bool(used) == (i in (0, 3))
                plate = directory / f"f{i:06d}.pfm"
                if used:
                    pixel = (values[3],) * 3 if mode == "depth" else values[:3]
                    assert plate.read_bytes().split(b"\n", 3)[-1] == struct.pack("<3f", *pixel) * (WIDTH * HEIGHT)
                else:
                    cpu = tmp / "reference.pfm"
                    run(*FLAGS, "--pass", mode, "--at", f"f{i}", "--still", cpu, film="gpu_preview")
                    assert plate.read_bytes() == cpu.read_bytes()
            assert film.wait(timeout=15) == 0
        except BaseException:
            film.kill()
            raise


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir="build/tests") as directory:
        tmp = Path(directory)
        missing_device(tmp)
        filtered_gloss(tmp)
        for mode in ("beauty", "depth"):
            simulate(tmp, mode)
    print("optional preview link, CPU-only mode, invalid response and recovery passed")
