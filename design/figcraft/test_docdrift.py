import contextlib
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import build


@unittest.skipUnless(Path('/Applications/FigCraft.app/Contents/MacOS/figcraft-cli').exists(), 'figcraft-cli missing')
class DocDriftTests(unittest.TestCase):
    def test_text_and_variable_drift(self):
        scratch = Path(build.HERE) / '.scratch'
        scratch.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=scratch) as tmp, patch.dict(os.environ, {'FIGCRAFT_TRANSPORT': 'headless'}), \
             patch.multiple(build, REG=f'{tmp}/frames.json', CREG=f'{tmp}/components.json', TOKENS=f'{tmp}/tokens.json'):
            build.setup()
            build.ex('page.select', {'id': build.page_ids()['Auth']})
            frame = build.ex('node.create', {'type': 'frame', 'name': 'Fixture'})['id']
            text = build.ex('node.create', {'type': 'text', 'parent': frame, 'text': 'Original'})['id']
            expected, actual = f'{tmp}/expected.figcraft', f'{tmp}/actual.figcraft'
            build.ex('file.saveAs', {'path': expected})
            build.ex('node.set', {'ids': [text], 'props': {'characters': 'Changed'}})
            key = next(iter(build.TOK['spacing']))
            build.ex('variable.set', {'variable': build.VARS[f'Spacing/{key}'], 'value': 987})
            build.ex('file.saveAs', {'path': actual})
            with patch.object(build, 'expected_document', return_value=expected), patch.object(build, 'REPO', tmp), \
                 contextlib.redirect_stdout(io.StringIO()) as output:
                self.assertEqual(build.docdrift(actual), 1)
            self.assertIn("Fixture: text 'Original' -> 'Changed'", output.getvalue())
            self.assertIn(f'spacing/{key}:', output.getvalue())


if __name__ == '__main__':
    unittest.main()
