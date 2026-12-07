"""Run from the checkout; validates the local worker without loading weights."""
import importlib.util
from pathlib import Path
import sys
import unittest

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("narrator_worker", ROOT / "Resources" / "qwen_worker.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class VoxControlsTest(unittest.TestCase):
    def test_existing_defaults(self):
        self.assertEqual(module.vox_controls({}), ("", 16, 2.0))
        self.assertEqual(module.vox_controls({"vox": {}}), ("", 16, 2.0))

    def test_native_parentheses_are_not_nested(self):
        self.assertEqual(module.vox_controls({"vox": {
            "prompt": "  (Warm)\n calm （but fun）.  ", "steps": 23, "guidance": 2.5,
        }}), ("Warm calm but fun.", 23, 2.5))

    def test_choose_only_documented_ranges(self):
        self.assertEqual(module.vox_controls({"vox": {"steps": 4, "guidance": 1.0}}), ("", 4, 1.0))
        self.assertEqual(module.vox_controls({"vox": {"steps": 30, "guidance": 3.0}}), ("", 30, 3.0))
        for controls in (42, [],
                         {"steps": 3}, {"steps": 31}, {"steps": True},
                         {"guidance": 0.9}, {"guidance": "2"}, {"guidance": float("nan")},
                         {"guidance": float("inf")}, {"prompt": "X" * 321}, {"prompt": []}):
            with self.subTest(controls=controls), self.assertRaises(ValueError):
                module.vox_controls({"vox": controls})

    def test_passage_controls_keep_global_and_reset(self):
        prompts = module.vox_passage_prompts({"voxPrompts": [None, "(Dry), short pauses", None]}, 3)
        self.assertEqual(prompts, [None, "Dry, short pauses", None])
        global_prompt = "Warm documentary voice."
        directions = [module.vox_instruction(global_prompt, prompt, "lively", "energetic" if i == 1 else "conversational")
                      for i, prompt in enumerate(prompts)]
        self.assertEqual(directions, [global_prompt, "Warm documentary voice. For this passage: Dry, short pauses. Delivery: lively.", global_prompt])
        self.assertEqual(module.vox_instruction("", None, "standard", "calm"), "standard")
        with self.assertRaises(ValueError):
            module.vox_passage_prompts({"voxPrompts": ["wrong length"]}, 2)
        with self.assertRaises(ValueError):
            module.vox_passage_prompts({"voxPrompts": ["()"]}, 1)

    def test_validator_runs_before_model_import(self):
        with self.assertRaisesRegex(ValueError, "out of range"):
            module.render(None, {"vox": {"steps": 31}}, "vox")


if __name__ == "__main__":
    unittest.main()
