"""Launch a normal Goose film and service preview packets over local pipes."""

import argparse
import json
import os
import resource
import struct
import subprocess
import sys
from time import perf_counter_ns

HEADER = struct.Struct("<4sIQQ")
FEATURES = ("beauty and axial depth, perspective or orthographic, one point light, exact shadow tests, "
            "GGX and clearcoat, UV0/UV1, vertex color, image base color, emission and metallic-roughness")


def emit(args, data):
    if args.preview_json:
        print(json.dumps(data, separators=(",", ":")), flush=True)
    elif data["event"] == "setup":
        if data.get("renderer"):
            label = "software" if data["software"] else "hardware"
            print(f"OpenGL {label} device {data['index']}  {data['renderer']}  {data['driver']}")
            print(f"Supported preview features  {FEATURES}")
        else:
            print(f"CPU rendering  {data['reason']}")
    else:
        suffix = f"  {data['reason']}" if data.get("reason") else ""
        print(f"f{data['frame']}  {data['backend']}  {data['total_ms']:.3f} ms{suffix}", flush=True)


def open_device(args):
    if args.device == "cpu":
        return None, "CPU selected"
    if args.device == "software":
        os.environ["LIBGL_ALWAYS_SOFTWARE"] = "1"
    try:
        from device import Device
        return Device(args.device), ""
    except ImportError as error:
        return None, f"optional OpenGL modules unavailable ({error})"
    except Exception as error:
        return None, str(error)


def serve(args, flags):
    start = perf_counter_ns()
    device, reason = open_device(args)
    setup = dict(device.info, features=FEATURES) if device else dict(reason=reason)
    emit(args, dict(event="setup", setup_ms=(perf_counter_ns()-start)/1e6, **setup))
    mode = "device" if device else "cpu"
    defaults = [] if "--preview" in flags or "--draft" in flags else ["--spp", "1", "--bounces", "1", "--exact"]
    cmd = [args.film, "--allow-files", ".", "--allow-fork", "--", "--preview-link", mode, *defaults, *flags]
    try:
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as film:
            try:
                stats = {}
                skip = reason
                while header := film.stdout.read(HEADER.size):
                    if len(header) != HEADER.size or header[:4] != b"GSP1":
                        raise ValueError("unexpected film output, reserve stdout for the GPU launcher")
                    _, kind, frame, size = HEADER.unpack(header)
                    if kind not in (1, 2, 3) or size > 384 << 20:
                        raise ValueError("unexpected preview message")
                    receive = perf_counter_ns()
                    data = film.stdout.read(size)
                    receive_ms = (perf_counter_ns() - receive) / 1e6
                    if len(data) != size:
                        raise ValueError("truncated preview message")
                    if kind == 1:
                        image = None
                        if device:
                            try:
                                image, stats = device.draw(data)
                            except Exception as error:
                                reason = skip = f"OpenGL failed, using CPU ({error})"
                                device.close()
                                device = None
                        reply = perf_counter_ns()
                        if image is None:
                            film.stdin.write(b"\0")
                        else:
                            film.stdin.write(b"\1")
                            film.stdin.write(image)
                        film.stdin.flush()
                        stats.update(packet_ms=receive_ms, reply_ms=(perf_counter_ns() - reply) / 1e6)
                        del image
                    elif kind == 2:
                        skip = data.decode()
                    else:
                        render_ns, save_ns, used = struct.unpack("<QQQ", data)
                        backend = "cpu"
                        if used:
                            backend = "opengl-software" if setup["software"] else "opengl-hardware"
                        event = dict(event="frame", frame=frame, backend=backend,
                                     render_ms=render_ns/1e6, save_ms=save_ns/1e6,
                                     total_ms=(render_ns+save_ns)/1e6,
                                     elapsed_ms=(perf_counter_ns()-start)/1e6,
                                     host_peak_rss_bytes=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss*1024)
                        if used:
                            event.update(stats)
                        else:
                            event["reason"] = skip or "device declined the frame"
                        emit(args, event)
                        stats = {}
                        skip = reason
                    del data
            except BaseException:
                film.kill()
                raise
            return film.wait()
    finally:
        if device:
            device.close()


def main():
    parser = argparse.ArgumentParser(prog="./goose-shot gpu", allow_abbrev=False,
                                     description="Headless one-light preview. Film options follow the film name.")
    parser.add_argument("film", nargs="?", help="example or .goose path")
    parser.add_argument("--device", default="auto", help="auto, cpu, software or EGL device index")
    parser.add_argument("--devices", action="store_true", help="list available OpenGL 4.3 EGL devices")
    parser.add_argument("--preview-json", action="store_true", help="print setup and per-frame JSON lines")
    args, flags = parser.parse_known_args()
    if args.devices:
        try:
            from device import contexts
            listed = False
            for ctx, info in contexts():
                listed = True
                print(json.dumps(info))
                if ctx:
                    ctx.release()
            if not listed:
                print("No EGL devices found. CPU fallback is available.")
        except ImportError as error:
            print(f"OpenGL modules unavailable ({error}). CPU fallback is available.")
        return 0
    if not args.film or not (args.device in ("auto", "cpu", "software") or args.device.isdecimal()):
        parser.error("choose a film and an available backend")
    if any(flag in flags for flag in ("--info", "--params", "--movie-info", "--preview-link", "--list-readers")):
        parser.error("run informational options through the ordinary film command")
    return serve(args, flags)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, struct.error) as error:
        print(f"goose-shot: {error}", file=sys.stderr)
        sys.exit(2)
