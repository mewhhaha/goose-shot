"""Exercise the actual MCP process, film compiler and renderer over stdio."""

import base64
import hashlib
import json
from pathlib import Path
import shutil
import subprocess as sp
import sys
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SHOT = ROOT / "goose-shot"


class Client:
    def __init__(self, project, edits=False):
        cmd = [SHOT, "mcp", "--project", project]
        if edits:
            cmd.append("--allow-source-edits")
        self.proc = sp.Popen(cmd, stdin=sp.PIPE, stdout=sp.PIPE, text=True)
        self.count = 0

    def send(self, line):
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()

    def request(self, method, params=None, code=None):
        self.count += 1
        self.send(json.dumps({"jsonrpc": "2.0", "id": self.count, "method": method, "params": params or {}}))
        reply = json.loads(self.proc.stdout.readline())
        assert reply["id"] == self.count and reply["jsonrpc"] == "2.0"
        if code:
            assert reply["error"]["code"] == code, reply
            return
        assert "result" in reply, reply
        return reply["result"]

    def initialize(self, protocol="2025-06-18"):
        answer = self.request("initialize", {"protocolVersion": protocol, "capabilities": {},
                                             "clientInfo": {"name": "shot-test", "version": "1"}})
        assert answer["protocolVersion"] == protocol and "tools" in answer["capabilities"]
        assert answer["serverInfo"]["version"] == (ROOT / "VERSION").read_text().strip()
        self.send('{"jsonrpc":"2.0","method":"notifications/initialized"}')
        return {t["name"]: t["inputSchema"] for t in self.request("tools/list")["tools"]}

    def call(self, operation, *, error=False, **args):
        reply = self.request("tools/call", {"name": "shot_" + operation, "arguments": args})
        data = json.loads(reply["content"][0]["text"])
        assert isinstance(data, dict) and data == reply["structuredContent"]
        assert reply["isError"] == error, (operation, args, str(data)[:1600])
        if operation == "preview" and not error:
            png = reply["content"][1]
            assert png["type"] == "image" and png["mimeType"] == "image/png"
            self.image = base64.b64decode(png["data"])
        return data

    def close(self):
        self.proc.stdin.close()
        assert self.proc.wait(timeout=30) == 0
        assert self.proc.stdout.read() == ""
        self.proc.stdout.close()


def search_results():
    sys.path.insert(0, str(ROOT / "scripts"))
    from agent_tools import Project
    project = Project(allow_edits=False, timeout=1)
    with patch.object(project, "run", return_value='[{"id":"shield"}]'):
        assert project.report("recipes", {}) == {"recipes": [{"id": "shield"}]}
    with patch.object(project, "run", return_value='{"assets":[]}'):
        assert project.report("library", {}) == {"assets": []}


def protocol(tmp):
    c = Client(tmp)
    try:
        c.send("{")
        assert json.loads(c.proc.stdout.readline())["error"]["code"] == -32700
        c.send("x" * 270000)
        assert json.loads(c.proc.stdout.readline())["error"]["code"] == -32600
        c.request("tools/list", code=-32002)
        tools = c.initialize("2024-11-05")
        assert "shot_edit" not in tools
        assert {"shot_manifest", "shot_plan", "shot_package", "shot_verify"} <= tools.keys()
        c.request("tools/call", {"name": "shot_edit"}, code=-32602)
        c.request("tools/call", {"name": "shell"}, code=-32602)
        c.request("unknown", code=-32601)
        assert c.request("ping") == {}
    finally:
        c.close()


def isolated(tmp):
    sys.path.insert(0, str(ROOT / "scripts"))
    import sandbox
    c = Client(tmp)
    try:
        assert "shot_sandbox" in c.initialize()
        c.call("sandbox", output="../out", source="", error=True)
        if sandbox.requirements():
            return
        orbit = (ROOT / "examples/orbit.goose").read_text()
        still = c.call("sandbox", source=orbit, frame=12, output="untrusted/still")
        assert still["ok"] and still["files"][0]["path"] == "still.png"
        assert (tmp / "untrusted/still/still.png").read_bytes().startswith(b"\x89PNG")
        model = c.call("sandbox", source=orbit, mode="animation", end=4, output="untrusted/model")
        assert [f["path"] for f in model["files"]] == ["model.glb"]
        broken = c.call("sandbox", source="fn )", output="untrusted/broken", error=True)
        assert broken["details"]["stage"] == "compile" and not (tmp / "untrusted/broken").exists()
        c.call("sandbox", source=orbit, output="untrusted/still", error=True)
    finally:
        c.close()


def workflow(tmp):
    c = Client(tmp, edits=True)
    try:
        tools = c.initialize()
        assert "shot_edit" in tools and all(s["additionalProperties"] is False for s in tools.values())
        assert c.call("probe")["ready"]
        assert c.call("examples", query="wayfinder")["examples"][0]["name"] == "game/wayfinder"
        assert c.call("catalog", query="area_light")["declarations"][0]["name"] == "area_light"
        assert "shot_recipes" in tools
        wave = c.call("recipes", query="raise hand")["recipes"]
        assert wave[0]["id"] == "raise-hand" and "--min-rise-px" in wave[0]["commands"][-1]
        assert c.call("recipes", query="no_such_task")["recipes"] == []
        assert "shot_library" in tools
        lantern = c.call("library", query="brass posts")["assets"]
        assert lantern[0]["id"] == "lantern" and lantern[0]["commands"]["export"]
        assert c.call("library", query="no_such_prop")["assets"] == []
        c.call("new", path="../no.goose", error=True)
        c.call("new", path=str(tmp / "absolute.goose"), error=True)
        (tmp / "linked").symlink_to(tmp)
        c.call("new", path="linked/no.goose", error=True)
        c.call("new", path="no.goose", overwrite=True, error=True)
        assert not (tmp / "no.goose").exists()

        film = "films/shield.goose"
        created = c.call("new", path=film, example="game/wayfinder")
        c.call("new", path=film, error=True)
        source = c.call("source", path=film)
        original = (tmp / film).read_bytes()
        assert source["text"].encode() == original and created["sha256"] == hashlib.sha256(original).hexdigest()
        assert c.call("describe", film=film)["info"]["title"] == "Wayfinder"
        invalid = c.call("describe", film=film, settings={"glow": 4}, error=True)
        assert invalid["details"]["code"] == "out_of_range" and invalid["details"]["max"] == 2
        c.call("lint", film=film, frames=[False], error=True)
        c.call("lint", film=film, frames=[], error=True)
        c.call("inspect", film=film, pixel=[1], error=True)
        edit = {"path": film, "sha256": created["sha256"]}
        c.call("edit", **edit, before="not present", after="", error=True)
        broken = c.call("edit", **edit, before="fn draw", after="fn )", error=True)
        assert broken["details"]["code"] == "compile"
        assert (tmp / film).read_bytes() == original
        changed = c.call("edit", **edit, before='"glow",0,0,2', after='"glow",1,0,2')
        assert changed["lint"]["frames"] == 25
        assert changed["sha256"] == hashlib.sha256((tmp / film).read_bytes()).hexdigest()
        stale = c.call("edit", **edit, before="Wayfinder", after="Old", error=True)
        assert "Stale" in stale["message"] and not list((tmp / "films").glob("shot_edit_*"))
        assert c.call("describe", film=film)["parameters"]["params"][0]["default"] == 1
        assert c.call("lint", film=film, frames=[0, 12])["selection"] == [0, 12]
        inspected = c.call("inspect", film=film, pixel=[216, 216], subject="Enamel")
        assert inspected["total"] == 1 and inspected["subjects"][0]["object_path"].endswith("/Enamel")
        assert inspected["pick"]["hit"]
        qa = c.call("qa", film=film, frames=[0, 8], subject="missing")
        assert qa["status"] == "fail" and qa["summary"]["issues"] == 2

        image = "review/first.png"
        rendered = c.call("preview", film=film, output=image, size=[96, 96])
        assert (tmp / image).read_bytes() == c.image and c.image.startswith(b"\x89PNG")
        assert hashlib.sha256(c.image).hexdigest() == rendered["sha256"]
        assert rendered["backend"] in {"cpu", "wgpu-hardware", "opengl-hardware"}
        cpu = c.call("preview", film=film, output="review/cpu.png", size=[96, 96], renderer="cpu")
        assert cpu["backend"] == "cpu"
        c.call("preview", film=film, output="review/unknown.png", renderer="mystery", error=True)
        assert not (tmp / "review/unknown.png").exists()
        c.call("preview", film=film, output=image, error=True)
        assert c.call("compare", reference=image, candidate=image)["status"] == "pass"
        assert c.call("direction", image=image, luminance=[0, 1])["status"] == "pass"
        assert c.call("match", film=film, reference=image, vary=["glow=0:1:2"])["status"] == "pass"
        asked = c.call("carve", prompt="a red fox")
        assert "a red fox" in asked["prompt"] and "8. turned" in asked["prompt"]
        shutil.copyfile(ROOT / "docs/gallery/carve-sheet.jpg", tmp / "cat.png")
        c.call("carve", drawings=["cat.png"], normals="map.png", depth="map.png", output="out/cat.glb", error=True)
        c.call("carve", drawings=["cat.png"], normals="../map.png", output="out/cat.glb", error=True)
        carved = c.call("carve", drawings=["cat.png"], output="out/cat.glb", height=0.38, triangles=4000,
                        normals="missing.png")
        assert carved["relief"]["status"] == "ignored"
        assert carved["status"] == "pass" and len(carved["views"]) == 8
        assert (tmp / "out/cat.glb").read_bytes().startswith(b"glTF")
        c.call("carve", drawings=["cat.png"], output="out/cat.glb", error=True)
        bound = c.call("bind", model="out/cat.glb", output="out/walk.glb", clips=["walk", "trot", "leap"], in_place=True, shelf=0.5)
        assert bound["kind"] == "cat" and [clip["name"] for clip in bound["clips"]] == ["Walk", "Trot", "Leap"]
        assert abs(bound["clips"][2]["shelf"] - 0.5) < 1e-5
        assert c.call("motion", clip="out/walk.glb", animation=1, loop=True)["status"] == "pass"
        strict = c.call("motion", clip="out/walk.glb", animation=1, bend=[90, 120])
        assert {f["kind"] for f in strict["findings"]} == {"bend"}
        c.call("bind", model="out/cat.glb", output="out/walk.glb", error=True)
        trot = ROOT / "docs/gallery/horse-trot"
        marks = json.loads((trot / "marks.json").read_text())
        sp.run(["ffmpeg", "-v", "error", "-i", trot / "f%d.png", "-vf", "tile=5x2", "-frames:v", "1", tmp / "plate.png"], check=True)
        cut = c.call("footage", source="plate.png", grid=[5, 2], cells="1-10", facing=marks["facing"], name="Trot", output="review/trot")
        assert cut["frames"] == 10 and "marks.json" in cut["marks"]
        c.call("footage", source="plate.png", grid=[5, 2], output="review/trot", error=True)
        c.call("footage", folder="review/trot", error=True)
        poses = [{k: v for k, v in f.items() if k not in ("frame", "size") and v is not None} for f in marks["frames"]]
        c.call("footage", folder="review/trot", poses=poses[:9], error=True)
        traced = c.call("footage", folder="review/trot", poses=poses)
        assert json.loads((tmp / traced["stride"]).read_text())["duty"] == json.loads((trot / "stride.json").read_text())["duty"]
        filmed = c.call("bind", model="out/cat.glb", output="out/filmed.glb", like="horse", clips=["walk"], stride=traced["stride"])
        assert filmed["clips"][1]["name"] == "Filmed Trot"
        near = c.call("beside", clip="out/filmed.glb", animation="Filmed Trot", reference="review/trot", bones=True, output="review/beside.png")
        assert near["status"] == "pass" and (tmp / near["sheet"]).read_bytes()[:4] == b"\x89PNG"
        strict = c.call("beside", clip="out/filmed.glb", animation="Walk", reference="review/trot", max_degrees=1)
        assert strict["status"] == "fail" and strict["findings"][0]["kind"] == "pose"
        c.call("beside", clip="out/filmed.glb", film=film, reference="review/trot", error=True)
        c.call("bind", model="out/cat.glb", output="out/side.glb", turn=90, error=True)
        c.call("carve", drawings=["cat.png"], prompt="a fox", output="out/fox.glb", error=True)
        minimum = tools["shot_visibility"]["properties"]["min_pixels"]
        assert minimum["type"] == "number" and minimum["exclusiveMinimum"] == 0
        assert tools["shot_inspect"]["properties"]["pixel"]["items"]["maximum"] == 32767
        invalid = c.call("visibility", film=film, frames=[0], object="Enamel", min_pixels=0,
                         output="review/visibility", error=True)
        assert "arguments.min_pixels" in invalid["message"]
        visibility = c.call("visibility", film=film, frames=[0], object="Enamel", min_pixels=100.5,
                            output="review/visibility")
        assert visibility["status"] == "pass" and visibility["min_pixels"] == 100.5
        live = c.call("export", film=film, output="out/shield.glb", error=True)
        assert "bake the shader" in live["message"] and not (tmp / "out/shield.glb").exists()
        glb = c.call("export", film=film, settings={"glow": 0}, output="out/shield.glb")
        model = (tmp / glb["path"]).read_bytes()
        assert model.startswith(b"glTF") and digest_matches(glb, model)
        c.call("export", film=film, output="out/shield.glb", error=True)
        assert (tmp / glb["path"]).read_bytes() == model

        plan = "plant.contacts.json"
        shutil.copyfile(ROOT / "examples/rig" / plan, tmp / plan)
        assert c.call("contacts", film="rig/plant", plan=plan)["status"] == "pass"
        moving = c.call("motion", film="rig/plant", planted=["Robot"], output="review/robot.png", error=True)
        assert "unknown joint" in str(moving) or "ambiguous" in str(moving)
        c.call("new", path="films/figure.goose", example="rig/mannequin")
        jump = {"film": "films/figure.goose", "settings": {"stage": 0}, "planted": ["FootL"], "frame": 14}
        assert c.call("motion", **jump, end=20, output="review/launch.png")["status"] == "pass"
        assert (tmp / "review/launch.png").read_bytes().startswith(b"\x89PNG")
        assert c.call("motion", **jump, end=40)["findings"][0]["kind"] == "slide"
        c.call("motion", film="rig/plant", clip="out/shield.glb", error=True)
        c.call("motion", clip="out/shield.glb", settings={"glow": 0}, error=True)
        c.call("motion", film="rig/plant", frame=2, error=True)
        # A fresh project can now publish the full handoff without a shell command.
        job = {"id": "shield", "film": film, "kind": "model", "settings": {"glow": 0},
               "output": "deliver/shield.glb"}
        for bad in ({"output": "../escape.glb"}, {"output": "out/shield.glb"}, {"output": "wrong.png"},
                    {"film": "../outside.goose"}, {"end": 7}, {"kind": "unknown"}, {"kind": "animation", "end": 7},
                    {"kind": "animation", "frame": 0}, {"kind": "animation", "frame": 3, "end": 3},
                    {"output": "invalid.json/shield.glb"}):
            c.call("manifest", manifest="invalid.json", assets=[{**job, **bad}], error=True)
            assert not (tmp / "invalid.json").exists()
        c.call("manifest", manifest="invalid.json", assets=[job, job], error=True)
        assert not list(tmp.glob("shot_plan_*")) and not (tmp / "invalid.json").exists()
        clip = {**job, "kind": "animation", "frame": 2, "end": 7, "output": "deliver/clip.glb"}
        c.call("manifest", manifest="clip.json", assets=[clip])
        assert json.loads((tmp / "clip.json").read_bytes())["assets"][0]["options"] == {"range": "2:7"}
        created = c.call("manifest", manifest="kit.json", assets=[job])
        c.call("manifest", manifest="kit.json", assets=[job], error=True)
        result = c.call("plan", manifest="kit.json", only=["shield"])
        assert result["plan"][0]["id"] == "shield"
        assert result["manifest_sha256"] == created["manifest_sha256"]
        old = (tmp / "kit.json").read_bytes()
        (tmp / "kit.json").write_bytes(old + b"\n")
        package = {"manifest": "kit.json", "output": "kit", "only": ["shield"],
                   "manifest_sha256": result["manifest_sha256"]}
        stale = c.call("package", **package, error=True)
        assert stale["message"] == stale["details"]["errors"]["manifest"]
        assert "manifest changed" in stale["message"] and not (tmp / "deliver").exists()
        (tmp / "kit.json").write_bytes(old)
        checked = c.call("package", **package)
        assert checked["bundle"]["assets"] == ["shield"]
        c.call("package", **package, update=True, error=True)
        (tmp / "kit").rename(tmp / "relocated")
        assert c.call("verify", bundle="relocated")["verified"]["bytes"] > 0
        # A changed intermediate must survive until an explicit rebuild.
        target = tmp / job["output"]
        good = target.read_bytes()
        target.write_bytes(b"edited")
        c.call("package", **package, error=True)
        assert target.read_bytes() == b"edited" and not (tmp / "kit").exists()
        c.call("package", **package, update=True)
        assert target.read_bytes() == good
        assert c.call("verify", bundle="kit", godot=False)["verified"]["files"] >= 1
        (tmp / "kit/files" / job["output"]).unlink()
        c.call("verify", bundle="kit", error=True)
        c.call("verify", bundle="kit", godot="true", error=True)

        # Nested manifest paths must resolve consistently for both clients.
        guard = "nested/guard.goose"
        c.call("new", path=guard, example="game/aegis")
        shader = {"id": "guard", "film": guard, "kind": "godot", "output": "nested/out/guard.glb", "frame": 12}
        conflict = {**shader, "output": "nested/guard.glb"}
        c.call("manifest", manifest="nested/guard.shaders.json", assets=[conflict], error=True)
        assert not (tmp / "nested/guard.shaders.json").exists()
        c.call("manifest", manifest="nested/game.json", assets=[shader])
        nested = c.call("plan", manifest="nested/game.json")
        assert nested["plan"][0]["film"] == "guard.goose" and "out/guard.glb" in nested["plan"][0]["outputs"]
        c.call("package", manifest="nested/game.json", output="outside", error=True)
        kit = c.call("package", manifest="nested/game.json", output="nested/bundle",
                     manifest_sha256=nested["manifest_sha256"])
        assert kit["output"] == "nested/bundle"
        assert kit["bundle"]["manifest"] == "nested/bundle/bundle.json"
        assert (tmp / kit["bundle"]["manifest"]).is_file()
        assert (tmp / "nested/bundle/files/out/guard.shaders.json").is_file()
        assert c.call("verify", bundle=kit["output"])["verified"]["assets"] == ["guard"]
        second = c.call("package", manifest="nested/game.json", output="nested/repeat")
        assert second["skipped"] == ["guard"] and second["built"] == []
    finally:
        c.close()
    assert not list((tmp / "build/workers").glob("mcp-*"))


def digest_matches(report, data):
    return report["bytes"] == len(data) and report["sha256"] == hashlib.sha256(data).hexdigest()


if __name__ == "__main__":
    search_results()
    with tempfile.TemporaryDirectory(prefix="shot mcp ") as folder:
        protocol(Path(folder))
        isolated(Path(folder))
        workflow(Path(folder))
    print("MCP protocol and film workflow passed")
