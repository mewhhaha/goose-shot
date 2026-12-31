"""A local, serial, newline-delimited MCP transport for trusted Shot projects."""

import argparse
import base64
import json
import os
from pathlib import Path
import sys

from agent_tools import ROOT, Project, ToolError
from agent_schema import validate

PROTOCOLS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
MAX_REQUEST = 256 * 1024
MAX_TEXT = 128 * 1024


def encode(value):
    return json.dumps(value, ensure_ascii=True, allow_nan=False, separators=(",", ":"))


def error(code, message, identifier=None):
    return {"jsonrpc": "2.0", "id": identifier, "error": {"code": code, "message": message}}


class Server:
    def __init__(self, project):
        self.project = project
        self.protocol = None
        self.ready = False

    def call(self, tool, arguments):
        image = None
        failed = False
        try:
            validate(tool["inputSchema"], arguments)
            data, image = self.project.invoke(tool["name"], arguments)
            if len(encode(data)) > MAX_TEXT:
                raise ValueError("Result exceeds 128 KiB. Narrow the query or select fewer frames.")
        except (ValueError, OSError, ToolError, OverflowError) as exc:
            failed = True
            image = None
            data = {"status": "error", "message": str(exc)[:4096]}
            if isinstance(exc, ToolError):
                data["exit_code"] = exc.status
                if exc.details is not None and len(encode(exc.details)) < MAX_TEXT // 2:
                    data["details"] = exc.details
        content = [{"type": "text", "text": encode(data)}]
        if image is not None:
            content.append({"type": "image", "mimeType": "image/png",
                            "data": base64.b64encode(image).decode("ascii")})
        result = {"content": content, "isError": failed}
        if self.protocol in PROTOCOLS[:2]:
            result["structuredContent"] = data
        return result

    def handle(self, request):
        if not isinstance(request, dict) or request.get("jsonrpc") != "2.0" or not isinstance(request.get("method"), str):
            return error(-32600, "Invalid JSON-RPC request")
        method = request["method"]
        if "id" not in request:
            if self.protocol and method == "notifications/initialized":
                self.ready = True
            return None
        ident = request["id"]
        if type(ident) not in (int, str):
            return error(-32600, "Expected string or integer id")
        params = request.get("params", {})
        if not isinstance(params, dict):
            return error(-32602, "Expected an object for params", ident)
        if method == "ping":
            result = {}
        elif method == "initialize":
            if self.protocol:
                return error(-32600, "Already initialized", ident)
            version = params.get("protocolVersion")
            if not isinstance(version, str):
                return error(-32602, "Missing protocolVersion", ident)
            self.protocol = version if version in PROTOCOLS else PROTOCOLS[0]
            result = {"protocolVersion": self.protocol, "capabilities": {"tools": {"listChanged": False}},
                      "serverInfo": {"name": "goose-shot", "version": (ROOT / "VERSION").read_text().strip()},
                      "instructions": "Use shot_probe and shot_examples first. Paths are relative to the project. "
                                      "Films are trusted local programs. Run code from other sources with shot_sandbox. Inspect status and failed_frames before delivery."}
        elif not self.ready:
            return error(-32002, "Initialize and send notifications/initialized first", ident)
        elif method == "tools/list":
            result = {"tools": list(self.project.tools.values())}
        elif method == "tools/call":
            name = params.get("name")
            if not isinstance(name, str) or name not in self.project.tools:
                return error(-32602, "Unknown tool. Request tools/list for the available tools.", ident)
            result = self.call(self.project.tools[name], params.get("arguments", {}))
        else:
            return error(-32601, "Method not found", ident)
        return {"jsonrpc": "2.0", "id": ident, "result": result}


def invalid_constant(token):
    raise ValueError(f"Invalid JSON number {token}")


def serve(server, source):
    while True:
        line = source.readline(MAX_REQUEST + 1)
        if not line:
            return
        if len(line) > MAX_REQUEST:
            while line and not line.endswith(b"\n"):
                line = source.readline(MAX_REQUEST + 1)
            reply = error(-32600, "Request exceeds 256 KiB")
        else:
            try:
                request = json.loads(line.decode("utf-8"), parse_constant=invalid_constant)
            except (ValueError, RecursionError):
                reply = error(-32700, "Invalid JSON")
            else:
                try:
                    reply = server.handle(request)
                except Exception as exc:
                    # Keep stdout exclusively for protocol messages, even after a broken film.
                    print(f"Shot MCP: {exc!r}", file=sys.stderr, flush=True)
                    reply = error(-32603, "Tool failed. See server stderr.",
                                  request.get("id") if isinstance(request, dict) else None)
        if reply is not None:
            print(encode(reply), flush=True)


def main():
    parser = argparse.ArgumentParser(prog="goose-shot mcp", description=__doc__, allow_abbrev=False)
    parser.add_argument("--project", type=Path, default=Path.cwd(), help="existing project directory")
    parser.add_argument("--allow-source-edits", action="store_true", help="enable editing and executing revised Goose code")
    parser.add_argument("--timeout", type=int, default=120, help="seconds per child process, 1 to 1800")
    args = parser.parse_args()
    if not args.project.is_dir() or not 1 <= args.timeout <= 1800:
        parser.error("choose an existing --project and a --timeout from 1 to 1800")
    os.chdir(args.project)
    project = Project(args.allow_source_edits, args.timeout)
    try:
        serve(Server(project), sys.stdin.buffer)
    finally:
        project.close()


if __name__ == "__main__":
    main()
