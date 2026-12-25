import unittest

from worker import parse_blocks


class ParseBlocks(unittest.TestCase):
    def test_preserves_reading_order_and_normalizes_bounds(self):
        self.assertEqual(
            parse_blocks("Preamble\n<|det|>title [25,120,700,160]<|/det|>英文标题<PAGE>"),
            [
                {"text": "Preamble", "box": None},
                {"text": "英文标题", "box": [0.025, 0.12, 0.7, 0.16]},
            ],
        )

    def test_retains_unpositioned_text_and_rejects_invalid_coordinates(self):
        self.assertEqual(
            parse_blocks("<|det|>text [-4,15,25,36]<|/det|>user@example.com"),
            [{"text": "user@example.com", "box": None}],
        )

    def test_spans_all_boxes_and_keeps_table_cells(self):
        self.assertEqual(
            parse_blocks(
                "<|det|>table [[10,20,30,40],[60,80,120,150]]<|/det|>"
                "<table><tr><td>Apple</td><td>2</td></tr></table>"
            ),
            [{"text": "Apple\t2", "box": [0.01, 0.02, 0.12, 0.15]}],
        )


if __name__ == "__main__":
    unittest.main()
