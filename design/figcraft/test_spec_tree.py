import unittest

from design.figcraft.spec_tree import flatten


class FlattenTest(unittest.TestCase):
    def test_flattens_visible_text_and_kinds_in_document_order(self):
        spec = {
            "top": [{"t": "appbar", "v": "Songs", "back": False}],
            "body": [
                {
                    "t": "row",
                    "c": [
                        {"t": "input", "hint": "Search..."},
                        {"t": "chip", "v": "All"},
                    ],
                },
                {"t": "tile", "title": "First Song", "trail": "chevron_right"},
            ],
            "bottom": [{"t": "bottomnav"}],
        }

        self.assertEqual(
            flatten(spec, {"chevron_right"}),
            {
                "texts": [
                    "Songs",
                    "Search...",
                    "All",
                    "First Song",
                    "Home",
                    "Songs",
                    "Bands",
                    "Setlists",
                    "More",
                ],
                "kinds": ["appbar", "input", "chip", "tile"],
            },
        )

    def test_bars_count_what_the_app_draws(self):
        flat = flatten(
            {
                "top": [{"t": "appbar", "v": "Song"}],
                "bottom": [{"t": "actionbar", "title": "Tuner"}, {"t": "actionbar", "primary": "Save", "menu": False}],
            },
            set(),
        )
        self.assertEqual(flat["texts"], ["Song", "Tuner", "Back", "Menu", "Save", "Back"])
        # The bar's primary action is a button in the app (a form's Save, UX audit P1-8).
        self.assertEqual(flat["kinds"], ["appbar", "iconbtn", "button"])
        self.assertEqual(flatten({"top": [{"t": "appbar", "v": "S", "back": False, "actions": ["add"]}]}, {"add"})["kinds"],
                         ["appbar", "iconbtn"])

    def test_song_map_nodes_follow_the_app_layout_order(self):
        flat = flatten(
            {
                "body": [
                    {"t": "overview", "sections": [{"letter": "A", "bars": 2}, {"letter": "B", "bars": 1}]},
                    {"t": "zoomwave", "title": "A", "startBar": 3,
                     "parts": [{"letter": "a", "bars": 1}, {"letter": "b", "bars": 2}]},
                    {"t": "row", "c": [{"t": "key", "v": "Chop"}]},
                    {"t": "row", "c": [{"t": "pad", "letter": "A", "label": "Intro", "sub": "2 bars"},
                                       {"t": "pad", "letter": "B", "label": "Verse", "sub": "1 bar"}]},
                ],
                "bottom": [{"t": "transport", "playing": True}],
            },
            set(),
        )
        self.assertEqual(
            flat["texts"],
            ["A", "B", "a", "b", "1 bar", "2 bars", "3", "4", "5", "Chop",
             "Intro", "Verse", "A", "B", "2 bars", "1 bar", "Pause", "Loop", "Click", "Drums", "Count-in"],
        )
        self.assertEqual(flat["kinds"], ["button"])

    def test_overlay_texts_are_marked_as_a_separate_part(self):
        flat = flatten({"body": [{"t": "text", "v": "Back"}],
                        "overlay": [{"x": 0, "y": 500, "node": {"t": "sheet", "c": [{"t": "text", "v": "Sheet"}]}}]}, set())
        self.assertEqual(["Back", "Sheet"], flat["texts"])
        self.assertEqual(1, flat["overlay_from"])
        self.assertNotIn("overlay_from", flatten({"body": [{"t": "text", "v": "Back"}]}, set()))

    def test_blank_values_and_avatar_initials_are_not_texts(self):
        flat = flatten({"body": [{"t": "avatar", "icon": "person"}, {"t": "input", "label": "Search", "v": ""}],
                        "overlay": [{"x": 0, "y": 0, "node": {"t": "text", "v": "R"}}]}, set())
        self.assertEqual(["Search"], flat["texts"])
        # An overlay initial with no avatar on the screen, or a real label, stays.
        self.assertEqual(["R"], flatten({"body": [], "overlay": [{"node": {"t": "text", "v": "R"}}]}, set())["texts"])
        self.assertEqual(["Edit"], flatten({"body": [{"t": "avatar", "icon": "person"}],
                                            "overlay": [{"node": {"t": "text", "v": "Edit"}}]}, set())["texts"])

    def test_input_value_is_not_a_text_but_label_and_hint_are(self):
        flat = flatten({"body": [{"t": "input", "label": "Rename", "hint": "Name", "v": "Bridge"}]}, set())
        self.assertEqual(["Rename", "Name"], flat["texts"])
        self.assertEqual(["input"], flat["kinds"])

    def test_an_input_in_error_shows_its_helper(self):
        node = {"t": "input", "hint": "Name", "state": "error", "helper": "Too long"}
        self.assertEqual(["Name", "Too long"], flatten({"body": [node]}, set())["texts"])
        node["state"] = "filled"
        self.assertEqual(["Name"], flatten({"body": [node]}, set())["texts"])
        # Only inputs: a text node's value stays.
        self.assertEqual(["Bridge"], flatten({"body": [{"t": "text", "v": "Bridge"}]}, set())["texts"])

    def test_side_by_side_cards_read_row_by_row(self):
        card = lambda *v: {"t": "card", "c": [{"t": "col", "c": [{"t": "text", "v": x} for x in v]}]}
        flat = flatten({"body": [{"t": "row", "c": [card("A", "1 bar", "Idle"), card("B", "2 bars", "Idle")]}]}, set())
        self.assertEqual(["A", "B", "1 bar", "2 bars", "Idle", "Idle"], flat["texts"])
        # Unequal text counts: no honest interleave, source order stays.
        flat = flatten({"body": [{"t": "row", "c": [card("A", "1"), card("B")]}]}, set())
        self.assertEqual(["A", "1", "B"], flat["texts"])

    def test_lone_button_beside_titled_buttons_reads_between_title_and_value(self):
        choice = lambda t, b: {"t": "col", "c": [{"t": "text", "v": t}, {"t": "button", "v": b}]}
        flat = flatten({"body": [{"t": "row", "c": [{"t": "button", "v": "Stop"}, choice("Mode", "Loop"), choice("Quantize", "Bar")]}]}, set())
        self.assertEqual(["Mode", "Quantize", "Stop", "Loop", "Bar"], flat["texts"])
        # Not that shape (first child is not a button): untouched.
        flat = flatten({"body": [{"t": "row", "c": [{"t": "text", "v": "X"}, choice("Mode", "Loop"), choice("Q", "Bar")]}]}, set())
        self.assertEqual(["X", "Mode", "Loop", "Q", "Bar"], flat["texts"])

    def test_a_sheet_has_its_close_button_unless_the_content_draws_one(self):
        sheet = {"t": "sheet", "c": [{"t": "text", "v": "More"}]}
        self.assertEqual(["iconbtn"], flatten({"body": [sheet]}, set())["kinds"])
        self.assertEqual([], flatten({"body": [dict(sheet, close=False)]}, set())["kinds"])

    def test_save_banner_shows_its_actions_when_the_server_refused(self):
        waiting = flatten({"body": [{"t": "savebanner", "v": "Not synced"}]}, set())
        self.assertEqual((["Not synced"], []), (waiting["texts"], waiting["kinds"]))
        refused = flatten({"body": [{"t": "savebanner", "state": "refused", "v": "Not saved"}]}, set())
        self.assertEqual((["Not saved", "Copy", "Try again", "Delete"], ["button"]), (refused["texts"], refused["kinds"]))


if __name__ == "__main__":
    unittest.main()
