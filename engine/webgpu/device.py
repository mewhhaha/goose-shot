"""Headless WebGPU compute device for Goose Shot GSP1 kind-4 frames and partial updates."""

from contextlib import suppress
import logging
import math
from pathlib import Path
import struct
import threading
from time import perf_counter_ns

import wgpu

SHADER = Path(__file__).resolve().with_name("preview.wgsl")
LENGTHS, UPDATES, PARAMS = struct.Struct("<7I"), struct.Struct("<14I"), struct.Struct("<16I")
VEC4 = struct.Struct("<4f")
SETTINGS_FIXED = PARAMS.size + 28 * 28 * 8 + 32
MAX_GRAPH_OPS, MAX_GRAPH_REGS = 96, 16
EMPTY_TEXEL = b"\x00" * 12
MAX_DIM, MAX_PIXELS, MAX_SPP, MAX_BOUNCES, MAX_LIGHTS, MAX_PASS = 8192, 8388608, 64, 12, 256, 11
MAX_SECTION, MAX_TOTAL = 128 << 20, 384 << 20
USAGES = (wgpu.BufferUsage.STORAGE | wgpu.BufferUsage.COPY_DST,) * 7 + (
    wgpu.BufferUsage.STORAGE | wgpu.BufferUsage.COPY_SRC,)
READBACK_USAGE = wgpu.BufferUsage.COPY_DST | wgpu.BufferUsage.MAP_READ
SOFTWARE = ("llvmpipe", "softpipe", "swrast", "swiftshader", "software rasterizer", "lavapipe",
            "microsoft basic render")
API_RANK = {"Vulkan": 0, "Metal": 0, "D3D12": 0, "WebGPU": 1, "D3D11": 2, "OpenGL": 3, "OpenGLES": 4}
TYPE_RANK = {"DiscreteGPU": 0, "IntegratedGPU": 1, "Unknown": 2}
BAD_APIS = frozenset({"Null", "Undefined"})
_DESTROY_LOCK, _DESTROYING = threading.Lock(), 0


def _limit(limits, name, default=0):
    parts = name.split("-")
    for key in (name, parts[0] + "".join(p.title() for p in parts[1:]), name.replace("-", "_")):
        if key in limits:
            return int(limits[key])
    return default


def describe(adapter, index):
    raw = adapter.info
    get = raw.get if isinstance(raw, dict) else lambda k, d="": getattr(raw, k, d)
    renderer = str(get("device", "") or get("description", "") or f"adapter-{index}")
    driver, api, atype = str(get("description", "") or ""), str(get("backend_type", "") or ""), str(get("adapter_type", "") or "")
    text = f"{renderer} {driver}".lower()
    return {"index": int(index), "vendor": str(get("vendor", "") or ""), "renderer": renderer, "driver": driver,
            "software": bool(atype == "CPU" or any(m in text for m in SOFTWARE)), "api": api, "adapter_type": atype}


def devices():
    """Yield JSON-friendly descriptions of enumerated WebGPU adapters."""
    for index, adapter in enumerate(wgpu.gpu.enumerate_adapters_sync()):
        yield describe(adapter, index)


def _candidates(choice):
    if not isinstance(choice, str):
        raise ValueError(f"unsupported WebGPU device choice: {choice!r}")
    entries = [(a, describe(a, i)) for i, a in enumerate(wgpu.gpu.enumerate_adapters_sync())]
    if choice.isascii() and choice.isdecimal():
        index = int(choice)
        if index >= len(entries):
            raise RuntimeError(f"WebGPU device index {index} out of range (found {len(entries)})")
        adapter, info = entries[index]
        if info["software"] or info["api"] in BAD_APIS:
            raise ValueError(f"WebGPU device {index} is not a hardware adapter ({info['renderer']}); "
                             "use 'software' for CPU adapters")
        return [(adapter, info)], True
    if choice not in ("auto", "software"):
        raise ValueError(f"unsupported WebGPU device choice: {choice!r}")
    want_sw = choice == "software"
    matched = [e for e in entries if e[1]["api"] not in BAD_APIS and e[1]["software"] == want_sw]
    if not matched:
        skipped = ", ".join(dict.fromkeys(f"skipped {info['renderer']}" for _, info in entries))
        raise RuntimeError(f"no suitable {'software' if want_sw else 'hardware'} WebGPU device"
                           + (f" ({skipped})" if skipped else ""))
    matched.sort(key=lambda x: (API_RANK.get(x[1]["api"], 5), TYPE_RANK.get(x[1]["adapter_type"], 3), x[1]["index"]))
    return matched, False


def _check_limits(limits):
    req = (("max-storage-buffers-per-shader-stage", 8), ("max-compute-workgroup-size-x", 8),
           ("max-compute-workgroup-size-y", 8), ("max-compute-workgroup-size-z", 1),
           ("max-compute-invocations-per-workgroup", 64), ("max-compute-workgroups-per-dimension", 1))
    if any(_limit(limits, k) < v for k, v in req):
        raise RuntimeError("device lacks required 8-buffer 8x8x1 compute limits")


def _as_bytes(data, header_size):
    view = memoryview(data)
    if not view.c_contiguous:
        raise ValueError("WebGPU payload must be contiguous")
    view = view if view.ndim == 1 and view.format == "B" else view.cast("B")
    if not (header_size <= len(view) <= MAX_TOTAL):
        raise ValueError("invalid WebGPU packet length")
    return view


def _exact_int(x):
    return math.isfinite(x) and x == math.floor(x) and abs(x) <= 16777216.0


def _validate_projections(view, start, materials, size):
    counts = struct.unpack_from("<6f", view, start)
    if not all(_exact_int(x) and x >= 0 for x in counts):
        raise ValueError("invalid WebGPU projection counts")
    mats, triplanar, objects, instances, decals, total = map(int, counts)
    words = 2 + (mats+3)//4 + 2*triplanar + (objects+3)//4 + 3*instances + 9*decals
    if not (triplanar <= mats <= materials and instances <= objects and decals <= 4096 and
            total == size == (words+3)//4*4 and size <= 4*65536):
        raise ValueError("inconsistent WebGPU projection table")


def _validate_graphs(view, maps_offset, maps, mat_count, tex_count, graph_base):
    table_len = (mat_count + 3) // 4
    if graph_base + table_len + 2 > maps:
        raise ValueError("WebGPU graph table exceeds maps buffer")
    seen = set()
    for mi in range(mat_count):
        entry_f = struct.unpack_from("<f", view, maps_offset + graph_base * 16 + mi * 4)[0]
        if not _exact_int(entry_f):
            raise ValueError("invalid WebGPU graph table entry")
        entry = int(entry_f)
        if entry == 0 or entry in seen:
            continue
        seen.add(entry)
        if entry > 0:
            at = graph_base + entry
            if entry < table_len or at + 2 > maps:
                raise ValueError("WebGPU shader graph offset out of range")
            h0 = VEC4.unpack_from(view, maps_offset + at * 16)
            outs = VEC4.unpack_from(view, maps_offset + (at + 1) * 16)
            if not _exact_int(h0[0]) or not (1 <= int(h0[0]) <= MAX_GRAPH_OPS):
                raise ValueError("invalid WebGPU shader graph instruction count")
            count = int(h0[0])
            if at + 2 + count > maps:
                raise ValueError("WebGPU shader graph exceeds maps buffer")
            if any(not _exact_int(o) or not (-1 <= int(o) < MAX_GRAPH_REGS) for o in outs):
                raise ValueError("invalid WebGPU shader graph output register")
            for k in range(count):
                x, y, z, w = VEC4.unpack_from(view, maps_offset + (at + 2 + k) * 16)
                if not _exact_int(w) or w < 0:
                    raise ValueError("invalid WebGPU shader graph opcode")
                code = int(w)
                op, dst = code & 31, code >> 5
                if op > 18 or dst >= MAX_GRAPH_REGS:
                    raise ValueError("WebGPU shader graph opcode or register out of range")
                if op == 0:
                    if not (math.isfinite(x) and math.isfinite(y) and math.isfinite(z)):
                        raise ValueError("non-finite WebGPU shader graph constant")
                    continue
                if not (_exact_int(x) and _exact_int(y) and _exact_int(z) and x >= 0 and y >= 0 and z >= 0):
                    raise ValueError("invalid WebGPU shader graph operands")
                ix, iy, iz = int(x), int(y), int(z)
                if op == 6:
                    if ix >= MAX_GRAPH_REGS or iy >= tex_count:
                        raise ValueError("WebGPU shader graph image operand out of range")
                elif op in (7, 8, 9, 14):
                    if ix >= MAX_GRAPH_REGS or iy >= MAX_GRAPH_REGS:
                        raise ValueError("WebGPU shader graph binary operand out of range")
                elif op == 13:
                    if ix >= MAX_GRAPH_REGS or iy >= MAX_GRAPH_REGS or iz >= MAX_GRAPH_REGS:
                        raise ValueError("WebGPU shader graph mix operand out of range")
                elif op >= 10 and ix >= MAX_GRAPH_REGS:
                    raise ValueError("WebGPU shader graph unary operand out of range")
        else:
            rel = -entry
            at = graph_base + rel
            if rel < table_len or at + 2 > maps:
                raise ValueError("WebGPU wear record offset out of range")
            w0 = VEC4.unpack_from(view, maps_offset + at * 16)
            w1 = VEC4.unpack_from(view, maps_offset + (at + 1) * 16)
            if (not _exact_int(w0[0]) or not (0 <= int(w0[0]) < mat_count) or
                    not _exact_int(w0[2]) or not (0 <= int(w0[2]) <= 31) or
                    not math.isfinite(w0[3]) or not (0.0 <= w0[3] <= 1.0) or
                    not all(math.isfinite(c) for c in w1[:3])):
                raise ValueError("invalid WebGPU wear record header")
            flags = int(w0[2])
            vertex, local = bool(flags & 8), bool(flags & 16)
            if vertex:
                if w0[1] != 0.0 or local:
                    raise ValueError("invalid WebGPU vertex wear mask")
            else:
                if not _exact_int(w0[1]) or abs(int(w0[1])) > tex_count:
                    raise ValueError("WebGPU wear texture index out of range")
                if local:
                    if w0[1] == 0.0 or at + 5 > maps:
                        raise ValueError("WebGPU local wear transform exceeds maps buffer")
                    for row in range(3):
                        if not all(math.isfinite(c) for c in VEC4.unpack_from(view, maps_offset + (at + 2 + row) * 16)):
                            raise ValueError("non-finite WebGPU local wear transform")


def _validate_settings(view, offset, sizes, maps_offset=None):
    s0, _, _, s3, s4, s5, _ = sizes
    if s0 < SETTINGS_FIXED or s0 % 16:
        raise ValueError("invalid WebGPU settings buffer size")
    p = PARAMS.unpack_from(view, offset)
    w, h, spp, bounces = p[0], p[1], p[2], p[3]
    pass_id, transparent, lights, suns, textures, nodes, triangles = p[8], p[9], p[10], p[11], p[12], p[13], p[14]
    if not (0 < w <= MAX_DIM and 0 < h <= MAX_DIM and w * h <= MAX_PIXELS):
        raise ValueError("invalid WebGPU preview dimensions")
    if not (1 <= spp <= MAX_SPP and 1 <= bounces <= MAX_BOUNCES and pass_id <= MAX_PASS and transparent <= 1):
        raise ValueError("invalid WebGPU preview render settings")
    if lights + suns > MAX_LIGHTS or s0 < SETTINGS_FIXED + 16 * (5 * spp + 7 * lights + 4 * suns):
        raise ValueError("WebGPU settings buffer too small for samples and lights")
    maps = s5 // 16
    graph_base_f = struct.unpack_from("<f", view, offset + SETTINGS_FIXED - 8)[0]
    if not _exact_int(graph_base_f) or graph_base_f < 0:
        raise ValueError("invalid WebGPU graph table offset")
    graph_base = int(graph_base_f)
    tex_end = graph_base or maps
    mat_count = textures // 9
    projection = struct.unpack_from("<f", view, offset + SETTINGS_FIXED - 4)[0]
    if projection:
        if not _exact_int(projection) or not (textures <= projection <= tex_end - 4 and tex_end <= maps):
            raise ValueError("invalid WebGPU projection table offset")
        start = int(projection)
        if maps_offset is not None:
            _validate_projections(view, maps_offset + 16 * start, mat_count, tex_end - start)
        tex_end = start
    optics_base = struct.unpack_from("<f", view, offset + SETTINGS_FIXED + 76)[0]
    if optics_base:
        if not _exact_int(optics_base) or optics_base + (mat_count+3)//4*4 != tex_end:
            raise ValueError("invalid WebGPU optics table offset")
        tex_end = int(optics_base)
    finish_base = struct.unpack_from("<f", view, offset + SETTINGS_FIXED + 72)[0]
    if finish_base:
        if not _exact_int(finish_base) or finish_base + 4 * mat_count != tex_end:
            raise ValueError("invalid WebGPU finish table offset")
        tex_end = int(finish_base)
    if (textures < 9 or textures > tex_end or tex_end > maps or textures % 9 or
            (tex_end - textures) % 4 or mat_count > 65536 or (tex_end - textures) // 4 > 65536 or
            (graph_base > 0 and graph_base + (mat_count + 3) // 4 + 2 > maps) or
            not (1 <= nodes <= s3 // 32) or not (1 <= triangles <= s4 // 40)):
        raise ValueError("WebGPU settings counts exceed buffer sizes")
    if graph_base > 0 and maps_offset is not None:
        _validate_graphs(view, maps_offset, maps, mat_count, (tex_end - textures) // 4, graph_base)
    features = (bool(projection), bool(graph_base), bool(optics_base), bool(finish_base), bool(p[15] & 0x80000000))
    return w, h, features


def _parse_draw(data):
    view = _as_bytes(data, LENGTHS.size)
    sizes = LENGTHS.unpack_from(view)
    s0, s1, s2, s3, s4, s5, s6 = sizes
    if max(sizes) > MAX_SECTION or sum(sizes) + LENGTHS.size != len(view):
        raise ValueError("invalid WebGPU preview payload lengths")
    if (s0 < SETTINGS_FIXED or s0 % 16 or not s1 or s1 % 64 or not s2 or s2 % 32 or not s3 or s3 % 32 or
            not s4 or s4 % 40 or s4 // 40 != s2 // 32 or not s5 or s5 % 16 or s6 % 12):
        raise ValueError("invalid WebGPU preview buffer sizes")
    maps_offset = LENGTHS.size + s0 + s1 + s2 + s3 + s4
    return view, sizes, *_validate_settings(view, LENGTHS.size, sizes, maps_offset)


def _parse_update(data, orig):
    view = _as_bytes(data, UPDATES.size)
    raw = UPDATES.unpack_from(view)
    ranges = tuple((raw[2 * i], raw[2 * i + 1]) for i in range(7))
    if ranges[0] != (0, orig[0]):
        raise ValueError("WebGPU update must replace settings buffer completely")
    total = UPDATES.size
    for (off, length), limit in zip(ranges, orig):
        if off % 4 or length % 4 or off > limit or length > limit - off:
            raise ValueError("invalid WebGPU update subrange")
        total += length
    if total != len(view):
        raise ValueError("WebGPU update payload length mismatch")
    return view, ranges, *_validate_settings(view, UPDATES.size, orig)


class _ErrorTap(logging.Handler):
    def __init__(self):
        super().__init__(logging.ERROR)
        self._lock, self._messages = threading.Lock(), []

    def emit(self, record):
        msg = record.getMessage()
        with _DESTROY_LOCK:
            if _DESTROYING and ("DEVICE LOST" in msg or "(destroyed)" in msg):
                return
        with self._lock:
            self._messages.append(msg)

    def drain(self):
        with self._lock:
            out = "; ".join(dict.fromkeys(self._messages))
            self._messages.clear()
            return out


class Device:
    """Retain pipeline, bind group and buffers across GSP1 kind-4 frames and partial updates."""

    def __init__(self, choice="auto"):
        self.info = self.device = self.queue = self.bind_group_layout = self.pipeline = self.bind_group = None
        self.buffers, self.readback, self._bound_shape, self._frame_sizes, self._tap = [None] * 8, None, None, None, None
        self.peak_bytes = self.max_binding_size = self.max_buffer_size = self.max_workgroups = 0
        self._pipelines = {}
        self._lost, self._closed = "", False
        candidates, explicit = _candidates(choice)
        code, reasons = SHADER.read_text(encoding="utf-8"), []
        for adapter, info in candidates:
            try:
                self._open(adapter, info, code)
                return
            except Exception as error:
                self._release()
                if explicit:
                    raise
                reasons.append(f"{info['renderer']} ({info['api']}): {error}")
        raise RuntimeError(f"no suitable {'software' if choice == 'software' else 'hardware'} WebGPU device "
                           f"({'; '.join(dict.fromkeys(reasons))})")

    def _open(self, adapter, info, code):
        _check_limits(adapter.limits)
        self._tap = _ErrorTap()
        wgpu.logger.addHandler(self._tap)
        dev = adapter.request_device_sync()
        self.device, self.queue = dev, dev.queue
        _check_limits(dev.limits)
        self.max_binding_size = _limit(dev.limits, "max-storage-buffer-binding-size", MAX_SECTION)
        self.max_buffer_size = _limit(dev.limits, "max-buffer-size", MAX_SECTION)
        self.max_workgroups = _limit(dev.limits, "max-compute-workgroups-per-dimension", 65535)
        self._shader = dev.create_shader_module(code=code)
        entries = [{"binding": s, "visibility": wgpu.ShaderStage.COMPUTE,
                    "buffer": {"type": wgpu.BufferBindingType.read_only_storage if s < 7
                               else wgpu.BufferBindingType.storage}} for s in range(8)]
        self.bind_group_layout = dev.create_bind_group_layout(entries=entries)
        self._layout = dev.create_pipeline_layout(bind_group_layouts=[self.bind_group_layout])
        self._check_errors()
        self.info = dict(info)

    def _pipeline(self, features):
        # Four validated table offsets and one packing bit bound the cache to 32 variants.
        if features not in self._pipelines:
            names = ("projections", "graphs", "optics", "finishing", "paletteImages")
            compute = {"module": self._shader, "entry_point": "main",
                       "constants": dict(zip(names, map(float, features)))}
            pipeline = self.device.create_compute_pipeline(layout=self._layout, compute=compute)
            self._check_errors()
            self._pipelines[features] = pipeline
        return self._pipelines[features]

    def _check_errors(self):
        if self._tap is not None and (err := self._tap.drain()):
            if "DEVICE LOST" in err or "was lost" in err:
                self._lost = err
            raise RuntimeError(f"WebGPU error: {err}")
        if self._lost:
            raise RuntimeError(f"WebGPU device lost: {self._lost}")

    def _release(self):
        global _DESTROYING
        if self._tap is not None:
            with suppress(Exception):
                wgpu.logger.removeHandler(self._tap)
            self._tap = None
        for buf in (self.readback, *self.buffers):
            if buf is not None:
                with suppress(Exception):
                    buf.destroy()
        self.buffers, self.readback = [None] * 8, None
        self.bind_group = self._bound_shape = self._frame_sizes = self.pipeline = self.bind_group_layout = None
        self._pipelines.clear()
        self._shader = self._layout = None
        dev, self.device, self.queue = self.device, None, None
        if dev is not None:
            with _DESTROY_LOCK:
                _DESTROYING += 1
            try:
                with suppress(Exception):
                    dev.destroy()
            finally:
                with _DESTROY_LOCK:
                    _DESTROYING -= 1

    def close(self):
        if not self._closed:
            self._closed = True
            self._release()

    def __enter__(self): return self
    def __exit__(self, *_): self.close()

    def _prepare(self, shape):
        rebind = self.bind_group is None or self._bound_shape != shape
        for slot, needed in enumerate(shape):
            buf = self.buffers[slot]
            if buf is None or buf.size < needed:
                self.buffers[slot] = self.bind_group = self._bound_shape = None
                if buf is not None:
                    with suppress(Exception):
                        buf.destroy()
                self.buffers[slot] = self.device.create_buffer(size=needed, usage=USAGES[slot])
                rebind = True
        if self.readback is None or self.readback.size < shape[7]:
            old, self.readback = self.readback, None
            if old is not None:
                with suppress(Exception):
                    old.destroy()
            self.readback = self.device.create_buffer(size=shape[7], usage=READBACK_USAGE)
        if rebind:
            entries = [{"binding": s, "resource": {"buffer": self.buffers[s], "offset": 0, "size": shape[s]}}
                       for s in range(8)]
            self.bind_group = self.device.create_bind_group(layout=self.bind_group_layout, entries=entries)
            self._bound_shape = shape
        capacity = sum(b.size for b in self.buffers) + self.readback.size
        self.peak_bytes = max(self.peak_bytes, capacity)
        return capacity

    def _execute(self, orig, w, h, features, writes):
        out_bytes, gx, gy = w * h * 16, (w + 7) // 8, (h + 7) // 8
        shape = (*orig[:6], orig[6] or len(EMPTY_TEXEL), out_bytes)
        if max(shape) > min(self.max_binding_size, self.max_buffer_size) or max(gx, gy) > self.max_workgroups:
            raise ValueError("frame exceeds WebGPU device limits")
        self._frame_sizes = None  # Clear before mutating GPU buffers so failures cannot reuse partial state.
        t0 = perf_counter_ns()
        self.pipeline = self._pipeline(features)
        pipeline_ms = (perf_counter_ns() - t0) / 1e6
        t0 = perf_counter_ns()
        capacity, upload_bytes = self._prepare(shape), 0
        for slot, dst_off, src, src_off, size in writes:
            self.queue.write_buffer(self.buffers[slot], dst_off, src, data_offset=src_off, size=size)
            upload_bytes += size
        upload_ms = (perf_counter_ns() - t0) / 1e6

        t1 = perf_counter_ns()
        enc = self.device.create_command_encoder()
        cp = enc.begin_compute_pass()
        cp.set_pipeline(self.pipeline)
        cp.set_bind_group(0, self.bind_group)
        cp.dispatch_workgroups(gx, gy, 1)
        cp.end()
        enc.copy_buffer_to_buffer(self.buffers[7], 0, self.readback, 0, out_bytes)
        self.queue.submit([enc.finish()])
        self.readback.map_sync(wgpu.MapMode.READ, 0, out_bytes)
        draw_ms = (perf_counter_ns() - t1) / 1e6

        t2 = perf_counter_ns()
        mapped = None
        try:
            mapped = self.readback.read_mapped(0, out_bytes, copy=False)
            result = mapped.tobytes()
        finally:
            if mapped is not None:
                with suppress(Exception):
                    mapped.release()
            with suppress(Exception):
                self.readback.unmap()
        read_ms = (perf_counter_ns() - t2) / 1e6

        self._check_errors()
        if len(result) != out_bytes:
            raise RuntimeError(f"incomplete WebGPU frame ({len(result)} != {out_bytes})")
        self._frame_sizes = orig
        return result, {"pipeline_ms": pipeline_ms, "upload_ms": upload_ms, "draw_ms": draw_ms, "read_ms": read_ms,
                        "upload_bytes": upload_bytes, "read_bytes": len(result),
                        "device_bytes": capacity, "peak_device_bytes": self.peak_bytes}

    def draw(self, data):
        if self._closed:
            raise RuntimeError("WebGPU device is closed")
        self._check_errors()
        view, sizes, w, h, features = _parse_draw(data)
        writes, offset = [], LENGTHS.size
        for slot, size in enumerate(sizes):
            writes.append((slot, 0, view, offset, size) if size else (slot, 0, EMPTY_TEXEL, 0, len(EMPTY_TEXEL)))
            offset += size
        return self._execute(sizes, w, h, features, writes)

    def update(self, data):
        if self._closed:
            raise RuntimeError("WebGPU device is closed")
        self._check_errors()
        orig = self._frame_sizes
        if orig is None:
            raise RuntimeError("WebGPU update requires a prior completed draw")
        view, ranges, w, h, features = _parse_update(data, orig)
        writes, src_off = [], UPDATES.size
        for slot, (dst_off, length) in enumerate(ranges):
            if length:
                writes.append((slot, dst_off, view, src_off, length))
                src_off += length
        return self._execute(orig, w, h, features, writes)
