"""Optional interoperability test using the official Python MCP client."""

import argparse
import asyncio
import base64
import json
import os
from pathlib import Path
import tempfile

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

ROOT = Path(__file__).resolve().parents[1]


async def exercise(project, godot):
    # The SDK intentionally forwards a limited set of environment variables.
    overrides = ("GOOSEW", "GOOSEW_DAEMON", "WTIME_AOT_BIN", "SHOT_CPU", "SHOT_DEBUG", "GODOT")
    server = StdioServerParameters(command=str(ROOT / "goose-shot"),
                                   env={key: os.environ[key] for key in overrides if key in os.environ},
                                   args=["mcp", "--project", str(project), "--allow-source-edits"])
    async with stdio_client(server) as (read, write):
        async with ClientSession(read, write) as session:
            hello = await session.initialize()
            assert hello.serverInfo.name == "goose-shot"
            listed = await session.list_tools()
            assert "shot_edit" in {t.name for t in listed.tools}

            async def tool(name, *, failure=False, **args):
                result = await session.call_tool("shot_" + name, args)
                assert bool(result.isError) == failure, (name, result.content[0].text[:500])
                data = json.loads(result.content[0].text)
                if getattr(result, "structuredContent", None) is not None:
                    assert data == result.structuredContent
                if name == "preview":
                    assert (project / data["path"]).read_bytes() == base64.b64decode(result.content[1].data)
                return data

            film = "props/sign.goose"
            created = await tool("new", path=film, example="game/wayfinder")
            bad = await tool("describe", film=film, settings={"glow": 5}, failure=True)
            assert bad["details"]["parameter"] == "glow"
            source = await tool("source", path=film)
            assert created["sha256"] == source["sha256"]
            revised = await tool("edit", path=film, sha256=source["sha256"],
                                 before='"glow",0,0,2', after='"glow",1,0,2')
            assert revised["sha256"] != created["sha256"]
            schema = await tool("describe", film=film)
            assert schema["parameters"]["params"][0]["value"] == 1
            assert (await tool("lint", film=film))["ok"]
            assert (await tool("inspect", film=film, subject="Enamel"))["total"] == 1
            await tool("preview", film=film, size=[128, 128], output="preview.png")
            assert (await tool("visibility", film=film, object="Enamel", frames=[0], output="qa"))["status"] == "pass"
            glb = await tool("export", film=film, settings={"glow": 0}, output="sign.glb")
            assert (project / glb["path"]).read_bytes().startswith(b"glTF")
            # Ship a second asset with an actual Godot shader and a separate binding table.
            await tool("new", path="props/guard.goose", example="game/aegis")
            manifest = "delivery.json"
            await tool("manifest", manifest=manifest, assets=[
                {"id": "guard", "film": "props/guard.goose", "kind": "godot",
                 "frame": 12, "output": "build/guard.glb"}])
            plan = await tool("plan", manifest=manifest)
            kit = await tool("package", manifest=manifest, output="kit", manifest_sha256=plan["manifest_sha256"])
            assert kit["bundle"]["assets"] == ["guard"]
            (project / "kit").rename(project / "delivered")
            result = await tool("verify", bundle="delivered")
            verified = result["verified"]
            assert verified["files"] == kit["bundle"]["files"] and "godot" not in verified
            if godot:
                result = await tool("verify", bundle="delivered", godot=True)
                engine = result["verified"]["godot"]
                guard, = engine["checked"]
                assert guard["asset"] == "guard" and guard["kind"] == "godot"
                assert guard["path"] == "files/build/guard.glb" and guard["materials"] == 2
                assert engine["file_only"] == []
                print("Godot checked", json.dumps(guard, sort_keys=True))
            print(f"MCP {hello.protocolVersion}: {len(listed.tools)} tools. Exported {glb['bytes']} bytes. "
                  f"Verified {verified['files']} bundle files. Godot {godot}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="shot sdk ") as directory:
        asyncio.run(exercise(Path(directory), args.godot))
