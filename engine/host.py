"""Run one trusted Goose film and service its GPU requests over local pipes."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import struct
import subprocess
import sys
from time import perf_counter_ns

HERE = Path(__file__).resolve().parent
HEADER = struct.Struct("<4sIQQ")
WGPU = "wgpu"
GL = "opengl"
FEATURES = {
    WGPU: "all image passes, point/spot/area lights, suns, shadows, GGX, maps, patterns and multiple bounces",
    GL: "beauty and axial depth, one point light, shadows, GGX and image maps",
}


def backends(args):
    if args.backend == "auto":
        # Adapter numbers are local to a single backend.
        if args.device.isdecimal():
            return (WGPU,)
        return (WGPU, GL)
    return (args.backend,)


def list_devices(args):
    for name in backends(args):
        try:
            if name == WGPU:
                from webgpu.device import devices
                for info in devices():
                    print(json.dumps(dict(info, backend=name)))
            else:
                from opengl.device import contexts
                for ctx, info in contexts():
                    print(json.dumps(dict(info, backend=name, api="OpenGL")))
                    if ctx:
                        ctx.release()
        except Exception as error:
            print(f"{name} unavailable ({error})", file=sys.stderr)


def shader_cache():
    # A full system-wide NVIDIA cache can force the same Vulkan compute
    # pipeline to compile on every preview. Let the driver reuse it here.
    key = "__GL_SHADER_DISK_CACHE_PATH"
    if key in os.environ or os.environ.get("__GL_SHADER_DISK_CACHE") == "0":
        return
    if not Path("/proc/driver/nvidia/version").is_file():
        return
    cache = HERE.parent / "build/wgpu-cache"
    try:
        cache.mkdir(parents=True, mode=0o700, exist_ok=True)
    except OSError:
        return
    os.environ[key] = str(cache)


def open_device(args):
    if args.cpu or args.device == "cpu":
        return "cpu", None, "CPU selected"
    reasons = []
    for name in backends(args):
        try:
            if name == WGPU:
                from webgpu.device import Device
                if args.device != "software":
                    shader_cache()
            else:
                if args.device == "software":
                    os.environ["LIBGL_ALWAYS_SOFTWARE"] = "1"
                from opengl.device import Device
            device = Device(args.device)
            if device.info["software"] and args.device != "software":
                device.close()
                raise ValueError("the selected adapter is software")
            return name, device, ""
        except Exception as error:
            reasons.append(f"{name} unavailable ({error})")
    return "cpu", None, ", ".join(reasons)


def identity(name, device):
    if name == "cpu":
        return name
    paths = [HERE / "webgpu/preview.wgsl"]
    if name == GL:
        paths = [HERE / "opengl/preview.vert", HERE / "opengl/preview.frag"]
    digest = hashlib.sha256()
    for path in paths:
        digest.update(path.read_bytes())
    for key in ("api", "renderer", "driver", "software"):
        digest.update(str(device.info.get(key)).encode() + b"\0")
    return name + "-" + digest.hexdigest()


def emit(args, data):
    if args.preview_json:
        print(json.dumps(data, separators=(",", ":")), flush=True, file=args.log)
        return
    if args.quiet:
        return
    if data["event"] == "setup":
        if data.get("renderer"):
            print(f"{data['backend']}  {data.get('api', 'OpenGL')}  {data['renderer']}", file=args.log)
        elif not args.film_settings:
            print(f"CPU rendering  {data['reason']}", file=args.log)
        return
    status = "reused"
    if data["event"] == "frame":
        status = f"{data['backend']}  {data['total_ms']:.3f} ms"
        if data.get("reason"):
            status += "  " + data["reason"]
    print(f"f{data['frame']}  {data['path']}  {status}", flush=True, file=args.log)


def frames(args, film, device, name, backend, reason, start):
    stats = {}
    skip = reason
    active = device is not None
    while header := film.stdout.read(HEADER.size):
        if len(header) != HEADER.size or header[:4] != b"GSP1":
            raise ValueError("unexpected film output, reserve stdout for the GPU launcher")
        _, kind, frame, size = HEADER.unpack(header)
        if kind not in (1, 2, 3, 4, 5, 6, 7) or size > 384 << 20:
            raise ValueError("unexpected render message")
        receive = perf_counter_ns()
        data = film.stdout.read(size)
        receive_ms = (perf_counter_ns()-receive)/1e6
        if len(data) != size:
            raise ValueError("truncated render message")
        if kind in (1, 4, 7):
            if (kind != 1) != (name == WGPU):
                raise ValueError("wrong draw request for the selected backend")
            image = None
            if active:
                try:
                    if kind == 7:
                        image, timings = device.update(data)
                    else:
                        image, timings = device.draw(data)
                except Exception as error:
                    if args.gpu:
                        raise ValueError(f"{name} draw failed ({error})") from error
                    reason = skip = f"{name} failed ({error})"
                    active = False
                else:
                    stats["gpu_draws"] = stats.get("gpu_draws", 0) + 1
                    for key, value in timings.items():
                        if key.endswith("_ms") or key in ("upload_bytes", "read_bytes"):
                            value += stats.get(key, 0)
                        stats[key] = value
                    if args.save_packet:
                        with args.save_packet.open("xb") as out:
                            out.write(data)
                        args.save_packet = None
            reply = perf_counter_ns()
            if image is None:
                film.stdin.write(b"\0")
            else:
                film.stdin.write(b"\1")
                film.stdin.write(image)
            film.stdin.flush()
            stats["draws"] = stats.get("draws", 0) + 1
            stats["packet_bytes"] = stats.get("packet_bytes", 0) + size
            stats["packet_ms"] = stats.get("packet_ms", 0) + receive_ms
            stats["reply_ms"] = stats.get("reply_ms", 0) + (perf_counter_ns()-reply)/1e6
            del image
        elif kind == 2:
            skip = data.decode()
            if args.gpu:
                raise ValueError(f"GPU required for frame {frame}. {skip}")
        elif kind == 5:
            if not args.pipe:
                raise ValueError("unexpected PPM stream")
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
        elif kind == 6:
            emit(args, dict(event="reuse", frame=frame, path=os.fsdecode(data)))
        else:
            render_ns, save_ns, used = struct.unpack_from("<QQQ", data)
            if args.gpu and not used:
                raise ValueError(f"GPU required for frame {frame}")
            event = dict(event="frame", frame=frame, path=os.fsdecode(data[24:]),
                         backend="cpu", render_ms=render_ns/1e6, save_ms=save_ns/1e6,
                         total_ms=(render_ns+save_ns)/1e6, elapsed_ms=(perf_counter_ns()-start)/1e6,
                         host_peak_rss_bytes=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss*1024)
            if used:
                event.update(stats, backend=backend)
            else:
                if stats.get("gpu_draws"):
                    event.update(stats, backend="mixed", gpu_backend=backend)
                event["reason"] = skip or "device declined the frame"
            emit(args, event)
            stats = {}
            skip = reason
        del data


def serve(args, flags):
    start = perf_counter_ns()
    name, device, reason = open_device(args)
    cmd = [args.film, "--allow-files", ".", "--allow-fork"]
    # A local sequence can exceed wtime's 256 MiB after a few seconds.
    # Require a directory here: a literal clip name can itself be "--stills".
    if any(key == "--stills" and not value.startswith("--") for key, value in zip(flags, flags[1:])):
        cmd.extend(["--output-limit", str(16 << 30)])
    cmd.append("--")
    if not device:
        if args.gpu:
            raise ValueError(f"GPU required. {reason}. Run engine/webgpu/setup and check your graphics driver")
        if args.film_settings and not args.preview_json:
            os.execv(args.film, [*cmd, *flags])
    try:
        mode = name
        backend = name
        setup = dict(reason=reason)
        if device:
            setup = dict(device.info, features=FEATURES[name])
            backend += "-hardware"
            if setup["software"]:
                backend = name + "-software"
            if name == GL:
                mode = "device"
            if args.gpu:
                mode += "-required"
        emit(args, dict(event="setup", backend=backend, setup_ms=(perf_counter_ns()-start)/1e6, **setup))
        cmd.extend(["--preview-link", mode, "--preview-id", identity(name, device)])
        if not args.film_settings and "--preview" not in flags and "--draft" not in flags:
            cmd.extend(["--spp", "1", "--bounces", "1", "--exact"])
        with subprocess.Popen([*cmd, *flags], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as film:
            try:
                frames(args, film, device, name, backend, reason, start)
            except BaseException:
                film.kill()
                raise
            code = film.wait()
            if code == 0 and args.save_packet:
                raise ValueError("no WebGPU packet was drawn")
            return code
    finally:
        if device:
            device.close()


def main():
    parser = argparse.ArgumentParser(prog="./goose-shot gpu", allow_abbrev=False,
                                     description="Headless rendering. Film options follow the film name.")
    parser.add_argument("film", nargs="?", help="example or .goose path")
    parser.add_argument("--backend", choices=("auto", WGPU, GL), default="auto")
    parser.add_argument("--device", default="auto", help="auto, cpu, software or adapter index")
    parser.add_argument("--devices", action="store_true", help="list WebGPU and OpenGL devices")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--gpu", action="store_true", help="require hardware for every sample")
    mode.add_argument("--cpu", action="store_true", help="skip graphics devices")
    parser.add_argument("--film-settings", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--save-packet", type=Path, help="save the first WebGPU draw as a .gsp file")
    parser.add_argument("--preview-json", action="store_true", help="report setup and per-frame JSON lines")
    args, flags = parser.parse_known_args()
    if args.devices:
        list_devices(args)
        return 0
    if not args.film or not (args.device in ("auto", "cpu", "software") or args.device.isdecimal()):
        parser.error("choose a film and an available backend")
    if args.save_packet:
        if args.cpu or args.backend == GL or args.save_packet.suffix != ".gsp" or args.save_packet.exists():
            parser.error("--save-packet needs WebGPU and a new .gsp path")
        args.gpu = True
        args.backend = WGPU
    if args.gpu and args.device in ("cpu", "software"):
        parser.error("--gpu requires a hardware adapter")
    if args.cpu and args.device not in ("auto", "cpu"):
        parser.error("--cpu cannot select a GPU adapter")
    if any(flag in flags for flag in ("--info", "--params", "--movie-info", "--preview-link", "--preview-id", "--readers")):
        parser.error("run informational options through the ordinary film command")
    args.pipe = "--pipe" in flags
    args.log = sys.stderr if args.pipe else sys.stdout
    args.quiet = "--quiet" in flags or (args.pipe and "--progress" not in flags)
    return serve(args, flags)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, struct.error) as error:
        print(f"goose-shot: {error}", file=sys.stderr)
        sys.exit(2)
