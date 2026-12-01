import http.client
import json
import runpy
import socket
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace


def post(handler, directory, payload):
    header = f"POST /v1/logs HTTP/1.0\r\nContent-Length: {len(payload)}\r\n\r\n"
    client, server = socket.socketpair()
    with client, server:
        client.sendall(header.encode() + payload)
        handler(server, ("127.0.0.1", 0), SimpleNamespace(state_dir=directory))
        response = http.client.HTTPResponse(client)
        response.begin()
        return response.status, json.loads(response.read())


handler = runpy.run_path(sys.argv[1])["H"]
with TemporaryDirectory() as directory:
    good = {"attributes": [
        {"key": "event.name", "value": {"stringValue": "api_request"}},
        {"key": "input_tokens", "value": {"intValue": "7"}},
        {"key": "tool_input", "value": {"stringValue": "fixture"}},
    ]}
    bad = {"attributes": [{"key": "input_tokens", "value": {"intValue": "invalid"}}]}
    batch = {"resourceLogs": [{"scopeLogs": [{"logRecords": [good, bad, good]}]}]}
    status, reply = post(handler, directory, json.dumps(batch).encode())
    assert status == 200 and reply["partialSuccess"]["rejectedLogRecords"] == "1"
    assert post(handler, directory, b"{}") == (200, {})
    assert post(handler, directory, b"{")[0] == 400
    rows = (Path(directory) / "api_request.jsonl").read_text().splitlines()
    assert [json.loads(row) for row in rows] == [{"input_tokens": 7}] * 2
