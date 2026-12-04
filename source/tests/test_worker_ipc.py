import asyncio
import io
import json
import queue
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Helper"))
from worker import Worker


class WorkerInputTests(unittest.IsolatedAsyncioTestCase):
    async def test_disconnected_config_and_simulation_need_no_telegram_import(self):
        worker = Worker()
        output = io.StringIO()
        with patch.dict(sys.modules, {"telethon": None}), redirect_stdout(output):
            await worker.command({"command": "config", "config": {"keywords": ["urgent"]}})
            await worker.command({"command": "simulate", "message": {"text": "urgent"}})
        saved, result = [json.loads(line) for line in output.getvalue().splitlines()]
        self.assertEqual(saved, {"type": "configSaved"})
        self.assertTrue(result["allowed"])
        self.assertEqual(result["localizations"]["ru"]["reason"], "Ключевое слово: urgent")

    async def test_config_swap_updates_indexes_without_changing_inflight_snapshot(self):
        from ai_filter import eligible
        worker = Worker()
        config = dict(enabled=True, keywords=["first"], people=[{"id": 42}], aiEnabled=True,
                      chats=[{"id": 7, "keywordsOnly": True}], aiExcludedChats=[{"id": 8}])
        worker.set_config(config)
        original = worker.rules
        private = {"text": "first"}
        group = {"kind": "group", "chatId": 7, "text": "first"}
        self.assertTrue(original.decide(private).allowed)
        self.assertTrue(original.decide(group).allowed)
        self.assertTrue(eligible(group, original.config, original))
        generation = worker.config_generation
        worker.set_config(dict(config, aiApiKey="test-only"))
        self.assertIs(worker.rules, original)
        self.assertGreater(worker.config_generation, generation)
        worker.set_config(dict(config, keywords=["replacement"], people=[], chats=[], aiExcludedChats=[{"id": 7}]))
        self.assertFalse(worker.rules.decide(private).allowed)
        self.assertFalse(worker.rules.decide(group).allowed)
        self.assertFalse(eligible(group, worker.config, worker.rules))
        self.assertTrue(original.decide(group).allowed)

    async def test_pause_and_exclusion_bypass_busy_commands_and_full_queue(self):
        worker = Worker()
        worker.set_config({"enabled": True, "aiEnabled": True})
        lines = queue.Queue()
        started, configured, cancelled = asyncio.Event(), asyncio.Event(), asyncio.Event()
        original = worker.command

        async def command(data):
            if data.get("command") == "dialogs":
                started.set()
                try:
                    await asyncio.Event().wait()  # A slow Telegram API operation.
                finally:
                    cancelled.set()
            result = await original(data)
            if data.get("command") == "config":
                configured.set()
            return result

        class Input:
            def readline(self, size):
                return lines.get(timeout=3)

        worker.command = command
        output = io.StringIO()
        with patch("worker.sys.stdin", Input()), redirect_stdout(output):
            task = asyncio.create_task(worker.run())
            try:
                lines.put(json.dumps({"command": "dialogs"}) + "\n")
                await asyncio.wait_for(started.wait(), timeout=2)
                for _ in range(30):
                    lines.put(json.dumps({"command": "dialogs"}) + "\n")
                lines.put(json.dumps({"command": "config", "config": {"enabled": False,
                    "aiEnabled": False, "aiExcludedChats": [{"id": "42"}]}}) + "\n")
                await asyncio.wait_for(configured.wait(), timeout=2)
                self.assertFalse(worker.processing_enabled())
                self.assertFalse(worker.config["aiEnabled"])
                self.assertEqual(worker.config["aiExcludedChats"], [{"id": "42"}])
                self.assertFalse(cancelled.is_set())  # Slow command still hasn't returned.
                self.assertIn("Too many commands", output.getvalue())
            finally:
                lines.put('{"command":"quit"}\n')
                await asyncio.wait_for(task, timeout=2)
            self.assertTrue(cancelled.is_set())  # Quit also bypasses the blocked queue.


if __name__ == "__main__": unittest.main()
