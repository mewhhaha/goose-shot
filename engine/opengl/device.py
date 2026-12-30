"""One headless EGL context, current on the host's calling thread."""

from contextlib import suppress
from pathlib import Path
import struct
from time import perf_counter_ns

import moderngl as gl

HERE = Path(__file__).resolve().parent
HEADER = struct.Struct("<8I28f9I")
SOFTWARE = ("llvmpipe", "softpipe", "swrast", "swiftshader", "software rasterizer", "lavapipe")


def elapsed(start):
    return (perf_counter_ns() - start) / 1e6


def describe(ctx, index):
    info = ctx.info
    renderer = info["GL_RENDERER"]
    return dict(index=index, vendor=info["GL_VENDOR"], renderer=renderer, driver=info["GL_VERSION"],
                software=any(mark in renderer.lower() for mark in SOFTWARE))


def contexts():
    """glcontext enumerates EGL devices by zero-based index."""
    for index in range(32):
        try:
            ctx = gl.create_standalone_context(require=430, backend="egl", device_index=index)
        except Exception as error:
            if "requested device index" in str(error):
                return
            yield None, dict(index=index, error=str(error))
            continue
        yield ctx, describe(ctx, index)


def select(choice):
    if choice.isdecimal():
        index = int(choice)
        ctx = gl.create_standalone_context(require=430, backend="egl", device_index=index)
        return ctx, describe(ctx, index)
    reasons = []
    for ctx, info in contexts():
        if ctx is None:
            reasons.append(info["error"])
        elif info["software"] == (choice == "software"):
            return ctx, info
        else:
            reasons.append(f"skipped {info['renderer']}")
            ctx.release()
    mode = "software" if choice == "software" else "hardware"
    details = ", ".join(dict.fromkeys(reasons))
    raise RuntimeError(f"no suitable {mode} OpenGL 4.3 EGL device" + (f" ({details})" if details else ""))


class Device:
    """Buffer capacity is retained between poses. Every active byte is refreshed."""

    def __init__(self, choice):
        t = perf_counter_ns()
        self.ctx, self.info = select(choice)
        self.info["context_ms"] = elapsed(t)
        self.peak_bytes = self.target_bytes = 0
        self.program = self.vao = self.fbo = self.color = self.depth = None
        self.buffers = [None] * 9
        try:
            t = perf_counter_ns()
            self.program = self.ctx.program(vertex_shader=(HERE / "preview.vert").read_text(),
                                            fragment_shader=(HERE / "preview.frag").read_text())
            self.ctx.enable_only(gl.DEPTH_TEST)
            self.ctx.depth_func = ">"
            self.ctx.finish()
            self.info["program_ms"] = elapsed(t)
        except Exception:
            self.close()
            raise

    def close(self):
        for resource in [self.vao, self.fbo, self.depth, self.color, *self.buffers, self.program, self.ctx]:
            if resource is not None:
                # A lost context may reject cleanup too. Preserve CPU fallback.
                with suppress(Exception):
                    resource.release()

    def targets(self, size):
        if self.fbo is not None:
            if self.fbo.size == size:
                return
            self.fbo.release()
            self.depth.release()
            self.color.release()
        self.color = self.ctx.texture(size, 4, dtype="f4")
        self.depth = self.ctx.depth_renderbuffer(size)
        self.fbo = self.ctx.framebuffer([self.color], self.depth)
        # One RGBA32F attachment and one 32-bit allocation for depth.
        self.target_bytes = size[0] * size[1] * 20

    def upload(self, sections):
        for slot, section in enumerate(sections):
            buffer = self.buffers[slot]
            if buffer is None or buffer.size < len(section):
                if slot < 2 and self.vao:
                    self.vao.release()
                    self.vao = None
                if buffer is not None:
                    buffer.release()
                buffer = self.ctx.buffer(reserve=max(4, len(section)), dynamic=True)
                self.buffers[slot] = buffer
            if section:
                buffer.write(section)
            if slot >= 2:
                buffer.bind_to_storage_buffer(slot - 2)
        if self.vao is None:
            layout = (self.buffers[0], "3f 3f 2f 2f 4f", "position", "normal", "uv0", "uv1", "color")
            self.vao = self.ctx.vertex_array(self.program, [layout], self.buffers[1], index_element_size=4)
        capacity = sum(buf.size for buf in self.buffers) + self.target_bytes
        self.peak_bytes = max(self.peak_bytes, capacity)
        return capacity

    def draw(self, payload):
        if len(payload) < HEADER.size:
            raise ValueError("truncated preview packet")
        values = HEADER.unpack_from(payload)
        w, h, ortho, n, planar, blockers, count, wide = values[:8]
        params = values[8:36]
        sizes = values[36:]
        if not (0 < w <= 8192 and 0 < h <= 8192 and w*h <= 8388608 and 2 <= n <= 2048):
            raise ValueError("invalid preview dimensions")
        bins = n * n * (1 if planar else 2) if blockers else 0
        if (sum(sizes) + HEADER.size != len(payload) or max(sizes) > 128 << 20 or
                not all(sizes[i] for i in range(4)) or sizes[0] % 56 or sizes[1] % 12 or
                sizes[2] != sizes[1] // 12 * 16 or sizes[3] % 128 or sizes[4] % 12 or
                sizes[5:] != (bins * 12, (count + wide) * 4, blockers * 40, 28 * 28 * 8)):
            raise ValueError("invalid preview buffers")
        if max(sizes[2:]) > self.ctx.info["GL_MAX_SHADER_STORAGE_BLOCK_SIZE"]:
            raise ValueError("frame exceeds device storage block limit")
        start = HEADER.size
        sections = []
        data = memoryview(payload)
        for size in sizes:
            sections.append(data[start:start+size])
            start += size

        begin = perf_counter_ns()
        self.targets((w, h))
        capacity = self.upload(sections)
        uniforms = dict(resolution=(w, h), parallel=bool(ortho), lens=params[:3], eye=params[3:6],
                        rightAxis=params[6:9], upAxis=params[9:12], forward=params[12:15],
                        lightPosition=params[15:18], intensity=params[18:21], gridTransform=params[24:28],
                        grid=(n, planar, blockers, count), wide=wide)
        for key, value in uniforms.items():
            self.program[key].value = value
        self.ctx.finish()
        upload_ms = elapsed(begin)
        begin = perf_counter_ns()
        self.fbo.use()
        self.fbo.clear(*params[21:24], 0.0, depth=0.0)
        self.vao.render(gl.TRIANGLES, vertices=sizes[1] // 4)
        self.ctx.finish()
        draw_ms = elapsed(begin)
        begin = perf_counter_ns()
        result = self.fbo.read(components=4, dtype="f4", alignment=1)
        self.ctx.finish()
        readback_ms = elapsed(begin)
        error = self.ctx.error
        if error != "GL_NO_ERROR" or len(result) != 16*w*h:
            raise RuntimeError(f"incomplete OpenGL frame ({error})")
        return result, dict(upload_ms=upload_ms, draw_ms=draw_ms, readback_ms=readback_ms,
                            device_bytes=capacity, peak_device_bytes=self.peak_bytes,
                            upload_bytes=sum(sizes), readback_bytes=len(result))
