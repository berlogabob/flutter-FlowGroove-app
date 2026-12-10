import io
import json
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).parent))
import build


class HeadlessTransportTests(unittest.TestCase):
    def test_command_mapping_and_result(self):
        response = {"jsonrpc": "2.0", "id": 1, "result": {
            "content": [{"type": "text", "text": '[{"id": 3}]'}], "isError": False}}
        process = SimpleNamespace(stdin=io.StringIO(), stdout=io.StringIO(json.dumps(response)))
        params = {"command": "page.list", "params": {}}
        self.assertEqual(build.headless_raw(process, "engine.execute", params), [{"id": 3}])
        request = json.loads(process.stdin.getvalue())
        self.assertEqual(request["method"], "tools/call")
        self.assertEqual(request["params"], {"name": "run_command", "arguments": params})

    def test_command_error_propagates(self):
        response = {"result": {"content": [{"type": "text", "text": "bad command"}], "isError": True}}
        process = SimpleNamespace(stdin=io.StringIO(), stdout=io.StringIO(json.dumps(response)))
        with self.assertRaisesRegex(RuntimeError, "bad command"):
            build.headless_raw(process, "engine.execute", {"command": "bad", "params": {}})
