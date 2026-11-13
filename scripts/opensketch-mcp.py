#!/usr/bin/env python3
"""Optional stdio adapter for OpenSketch's Streamable HTTP endpoint."""
import json
import os
import pathlib
import urllib.request
import urllib.error
import sys

endpoint = pathlib.Path(os.environ.get("OPENSKETCH_MCP_ENDPOINT", pathlib.Path.home() / "Library/Application Support/OpenSketch/mcp-endpoint.json"))
version = "2025-03-26"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
for line in sys.stdin:
    request = None
    try:
        if len(line.encode()) > 1024 * 1024:
            raise ValueError("Request exceeds 1 MiB")
        request = json.loads(line)
        config = json.loads(endpoint.read_text())
        http = urllib.request.Request(config["url"], data=json.dumps(request).encode(), headers={
            "Content-Type": "application/json", "Accept": "application/json, text/event-stream",
            "MCP-Protocol-Version": version
        })
        try:
            response = opener.open(http, timeout=30)
        except urllib.error.HTTPError as error:
            response = error
        with response:
            data = response.read(32 * 1024 * 1024 + 1)
            if len(data) > 32 * 1024 * 1024:
                raise ValueError("Oversized response")
            if "id" not in request:
                continue
            if not data:
                raise ValueError("Empty response")
            message = json.loads(data)
            if request.get("method") == "initialize":
                version = message.get("result", {}).get("protocolVersion", version)
            print(json.dumps(message), flush=True)
    except Exception as error:
        if not isinstance(request, dict) or "id" in request:
            print(json.dumps({"jsonrpc": "2.0", "id": request.get("id") if isinstance(request, dict) else None,
                              "error": {"code": -32000, "message": str(error)}}), flush=True)
