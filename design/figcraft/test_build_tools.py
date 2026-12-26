import contextlib
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / 'tokens'))
import build
import capture
import tokens

CATALOG = json.loads((HERE / 'fc_commands.json').read_text())


def spec(name, **extra):
    return {'name': name, 'page': 'Songs', 'body': [{'t': 'col', 'name': 'Go'}], **extra}


class DryBuild(unittest.TestCase):
    """Commands against the dry transport, with the indexes in a temporary folder."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.fc = build.DryTransport(CATALOG)
        for p in (patch.multiple(build, raw=self.fc, HERE=str(self.root), REG=str(self.root / '.frames.json'),
                                 CREG=str(self.root / '.components.json'), TOKENS=str(self.root / '.tokens.json')),
                  contextlib.redirect_stdout(io.StringIO())):
            p.__enter__()
            self.addCleanup(p.__exit__, None, None, None)
        (self.root / 'specs').mkdir()
        build.setup()

    def links_to(self, node_id):
        return [n['name'] for n in self.fc.nodes.values()
                for i in n['interactions'] if i['actions'][0]['dest'] == node_id]


class ScreenTests(DryBuild):
    def test_redraw_keeps_place_and_links(self):
        a, b = spec('A', links=[{'from': 'Go', 'to': 'B'}]), spec('B')
        for s in (a, b):
            (self.root / f"specs/{s['name']}.json").write_text(json.dumps(s))
        _, _, nodes = build.build_screen(a, 0)
        old, _, _ = build.build_screen(b, 7)
        build.apply_links([(nodes['Go'], 'B')], {'B': old}, {})
        place = self.fc.nodes[old]['x'], self.fc.nodes[old]['y']
        new, _, _ = build.build_screen(b, 0, replace=True)
        self.assertIn(old, self.fc.deleted)
        self.assertEqual(place, (self.fc.nodes[new]['x'], self.fc.nodes[new]['y']))
        self.assertEqual((self.links_to(old), self.links_to(new)), ([], ['Go']))
        build.build_screen(a, 0, replace=True)  # its own link comes back too
        self.assertEqual(self.links_to(new), ['Go'])

    def test_failed_redraw_keeps_the_old_frame(self):
        old, _, _ = build.build_screen(spec('A'), 0)
        with self.assertRaises(ValueError):
            build.build_screen(spec('A', body=[{'t': 'col', 'bg': 'no such colour'}]), 0, replace=True)
        self.assertIn(old, self.fc.nodes)

    def test_an_index_of_another_document_deletes_nothing(self):
        other = build.ex('node.create', {'type': 'frame', 'name': 'Other'})['id']
        Path(build.REG).write_text(json.dumps({'A': other}))
        build.build_screen(spec('A'), 0, replace=True)
        self.assertIn(other, self.fc.nodes)

    def test_missing_index_says_what_to_do(self):
        with self.assertRaisesRegex(SystemExit, 'adopt'):
            build.load_lib()

    def test_adopt_takes_only_the_indexes_of_the_open_document(self):
        frame, _, _ = build.build_screen(spec('A'), 0)
        scratch = self.root / '.scratch'
        scratch.mkdir()
        for name in ('.components.json', '.tokens.json'):
            (scratch / name).write_text('{}')
        (scratch / '.frames.json').write_text('{"A": "Dry:999"}')
        with self.assertRaisesRegex(SystemExit, 'not the last full build'):
            build.adopt()
        (scratch / '.frames.json').write_text(json.dumps({'A': frame, 'real:A': 'x'}))
        build.adopt()
        self.assertEqual(build.load_reg()['A'], frame)

    def test_frames_on_one_slot_are_drawn_side_by_side(self):
        slots = build.assign_slots({'a': spec('A', slot=0), 'b': spec('B', slot=0), 'c': spec('C', slot=1),
                                    'd': spec('D', slot=0, page='Bands')})
        self.assertEqual(slots, {'a': 0, 'b': 2, 'c': 1, 'd': 0})

    def test_fab_corner_is_bound_to_its_own_token(self):
        e = build.Emit()
        build.emit(e, {'t': 'fab', 'icon': 'add'}, None, 'v')
        ids = {i: name for name, i in build.VARS.items()}
        bound = {ids[c['params']['variable']] for c in e.cmds if c['command'] == 'variable.bind'}
        self.assertIn('Radius/fab', bound)
        self.assertNotIn('Radius/cardMaterial', bound)

    def test_notes_name_twins_that_drifted_and_shared_names(self):
        notes = build.spec_notes({'x/a.json': spec('A'), 'x/a_light.json': spec('A Light', mode='light', gap=4),
                                  'x/b.json': spec('A')})
        self.assertEqual(len(notes), 2, notes)


def variables(stamp, dark):
    value = {'type': 'color', 'value': {'r': 1, 'g': 0, 'b': 0}}
    return {'collections': [{'id': 'c', 'name': 'MonoPulse', 'modes': [{'id': 'd', 'name': 'Dark'}, {'id': 'l', 'name': 'Light'}]},
                            {'id': 's', 'name': build.STAMP[0], 'modes': [{'id': 'm', 'name': 'Mode 1'}]}],
            'variables': [{'id': '1', 'collection': 'c', 'name': 'black', 'values': {'d': dark, 'l': value}},
                          {'id': '2', 'collection': 'c', 'name': 'mine', 'values': {'d': value, 'l': value}},
                          {'id': '3', 'collection': 's', 'name': build.STAMP[1], 'values': {'m': {'type': 'string', 'value': stamp}}}]}


class PullTests(unittest.TestCase):
    def pull(self, root, stamp, tok=None):
        document = {'variables': variables(stamp, {'type': 'alias', 'value': '2'}), 'styles': []}
        target = root / 'tokens.json'
        with patch.multiple(build, HERE=str(root), TOKENS_JSON=str(target), TOK=tok or build.TOK,
                            read_document=lambda _path: document), \
             patch.object(tokens, 'gen'), contextlib.redirect_stdout(io.StringIO()):
            build.main(['pull', '--file', 'x'])
        return json.loads(target.read_text())

    def test_pull_follows_an_alias(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self.pull(Path(tmp), build.tokens_hash(build.TOK))['palette']['black']['dark'], '#FF0000')

    def test_pull_never_undoes_newer_tokens(self):
        with tempfile.TemporaryDirectory() as tmp:
            stamp = build.tokens_hash(build.TOK)
            pulled = self.pull(Path(tmp), stamp)
            pulled['palette']['black']['dark'] = '#111111'  # changed in code after the pull
            with self.assertRaisesRegex(SystemExit, 'NOT pulled'):
                self.pull(Path(tmp), stamp, pulled)
            with self.assertRaisesRegex(SystemExit, 'NOT pulled'):
                self.pull(Path(tmp), 'another tokens.json')

    def test_a_second_pull_of_the_same_document_still_works(self):
        with tempfile.TemporaryDirectory() as tmp:
            stamp = build.tokens_hash(build.TOK)
            pulled = self.pull(Path(tmp), stamp)
            with patch.multiple(build, HERE=tmp, TOK=pulled):
                self.assertFalse(build.tokens_moved(stamp))

    def test_an_alias_out_of_the_document_is_named(self):
        with self.assertRaisesRegex(ValueError, 'black'):
            build.doc_tokens({'variables': variables('', {'type': 'alias', 'value': 'gone'}), 'styles': []})


class ToolTests(unittest.TestCase):
    def test_a_silent_figcraft_does_not_hang_the_build(self):
        process = subprocess.Popen(['sleep', '30'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.addCleanup(process.stdout.close)
        with patch.object(build, 'REPLY_LIMIT', .2), self.assertRaisesRegex(RuntimeError, 'no answer'):
            build.mcp_request(process, 'tools/call', {})
        process.wait()
        with contextlib.suppress(BrokenPipeError):
            process.stdin.close()

    def test_failed_format_leaves_the_dart_tokens_alone(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / 'tokens.g.dart'
            target.write_text('old')
            with patch.multiple(tokens, GEN=str(target), fmt=lambda _code: 1 / 0), self.assertRaises(ZeroDivisionError):
                tokens.gen()
            self.assertEqual(target.read_text(), 'old')

    def test_connect_file_is_what_the_builder_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            fresh = Path(build.export_connect(f'{tmp}/connect.json')).read_text()
        self.assertEqual(fresh, (HERE / 'figcraft.connect.json').read_text(), 'run: python3 design/figcraft/build.py export-connect')

    def test_capture_asks_which_device(self):
        self.assertEqual(capture.pick_device(['a'], None), 'a')
        self.assertEqual(capture.pick_device(['a', 'b'], 'b'), 'b')
        with self.assertRaisesRegex(SystemExit, 'ANDROID_SERIAL'):
            capture.pick_device(['a', 'b'], None)

    def test_capture_index_holds_no_ids(self):
        index = json.loads((HERE.parent / 'real/index.json').read_text())
        for key, shot in index.items():
            self.assertRegex(shot['route'], r'^(/([a-z-]+|\{\w+\}))+$', key)


if __name__ == '__main__':
    unittest.main()
