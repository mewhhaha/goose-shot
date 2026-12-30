"""Optional interoperability test using the official Python MCP client."""

import asyncio
import base64
import json
from pathlib import Path
import tempfile

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

ROOT = Path(__file__).resolve().parents[1]


async def exercise(project):
    server = StdioServerParameters(command=str(ROOT / "goose-shot"),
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
            print(f"MCP {hello.protocolVersion}: {len(listed.tools)} tools. Exported {glb['bytes']} bytes.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="shot sdk ") as directory:
        asyncio.run(exercise(Path(directory)))
