#!/usr/bin/env python3
"""Optional interoperability check: pip install mcp, then pass the UI's URL."""
import asyncio
import json
import sys

from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client


async def main():
    async with streamable_http_client(sys.argv[1]) as (read, write, _):
        async with ClientSession(read, write) as client:
            initialized = await client.initialize()
            assert initialized.serverInfo.name == "OpenSketch"
            tools = await client.list_tools()
            assert {tool.name for tool in tools.tools} == {
                "query_document", "propose_operations", "operation_status", "export_svg"
            }
            result = await client.call_tool("query_document", {})
            assert not result.isError
            document = json.loads(result.content[0].text)
            assert document["document"]["pages"]
            print("Official MCP SDK: initialize, list_tools, call_tool passed")


asyncio.run(main())
