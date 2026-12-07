import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).parent))
import build


class OfflineTokensTest(unittest.TestCase):
    def test_pull_reads_variable_from_archive_and_generates(self):
        document = {
            "variables": {
                "collections": [{"id": "c", "name": "Spacing", "modes": [{"id": "m", "name": "Mode 1"}]}],
                "variables": [{"id": "v", "collection": "c", "name": "lg",
                               "values": {"m": {"type": "float", "value": 24}}}],
            },
            "styles": [],
        }
        tokens = {"palette": {}, "color": {}, "type": {},
                  **{key: {} for _, key, _ in build.NUMBER_COLLS}}
        tokens["spacing"] = {"lg": 16}
        generated = []
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "fixture.figcraft"
            output = Path(tmp) / "tokens.json"
            with ZipFile(archive, "w") as z:
                z.writestr("document.json", json.dumps(document))
            with patch.object(build, "TOK", tokens), patch.object(build, "TOKENS_JSON", str(output)), \
                    patch.dict(sys.modules, {"tokens": SimpleNamespace(gen=lambda: generated.append(True))}):
                build.main(["pull", "--file", str(archive)])
            self.assertEqual(json.loads(output.read_text())["spacing"]["lg"], 24)
            self.assertEqual(generated, [True])


if __name__ == "__main__":
    unittest.main()
