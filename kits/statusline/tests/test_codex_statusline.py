import copy
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

PROVIDER = Path(__file__).resolve().parents[1] / "files/home/.codex/statusline.py"
spec = importlib.util.spec_from_file_location("statusline", PROVIDER)
status = importlib.util.module_from_spec(spec)
spec.loader.exec_module(status)

SNAPSHOT = {
    "app": {"cli_version": "0.175.0", "display_mode": "standard"},
    "thread": {
        "id": "thread-one", "workspace": {"cwd": "/work/my-project"},
        "model": {"display_name": "GPT Test", "reasoning_level": "high", "provider": "openai"},
        "usage": {"context": {"used_percentage": 42, "used_tokens": 42000,
                              "context_window_size": 100000},
                  "cost": {"total_cost_usd": 1.23}},
    },
    "account": {"rate_limits": [{"limit_id": "codex",
        "primary_limit": {"used_percent": 62, "window_minutes": 300, "resets_at": 4600},
        "secondary_limit": {"used_percent": 10, "window_minutes": 10080, "resets_at": 87400}}]},
}


def text(tree):
    if isinstance(tree, str):
        return tree
    return " ".join(text(child) for child in tree.get("children", []) if child is not None)


class RenderTests(unittest.TestCase):
    def setUp(self):
        self.snapshot = copy.deepcopy(SNAPSHOT)
        for target, value in [
            ("git_info", {"branch": "feature", "worktree": True, "added": 7, "removed": 2}),
            ("system_info", {"used": 2 * 2**30, "total": 8 * 2**30, "load": 0.25}),
        ]:
            mock = patch.object(status, target, return_value=value)
            mock.start()
            self.addCleanup(mock.stop)
        mock = patch.dict(os.environ, {"HOSTNAME": "my-project.local", "IS_SANDBOX": "1"})
        mock.start()
        self.addCleanup(mock.stop)

    def test_full_two_row_tree(self):
        with patch.object(status.time, "time", return_value=1000):
            tree = status.render(self.snapshot)
        self.assertEqual(tree["type"], "col")
        self.assertEqual(tree["props"]["gap"], 0)
        self.assertEqual(len(tree["children"]), 2)
        first, second = map(text, tree["children"])
        for item in ("my-project", "⎇ feature", "\uf1bb", "Δ +7/-2"):
            self.assertIn(item, first)
        for item in ("GPT Test · high", "ctx 42% 42.0k/100.0k", "mem 2.0/8.0G",
                     "load 0.25", "$1.23", "5h ███░░ 62% →1h00m", "7d █░░░░ 10% →1d00h"):
            self.assertIn(item, second)
        self.assertLess(len(json.dumps(tree).encode()), 65536)

    def test_missing_usage_never_claims_zero_cost_or_limits(self):
        self.snapshot["thread"]["usage"] = {}
        self.snapshot["account"] = {}
        rendered = text(status.render(self.snapshot))
        for absent in ("$0.00", "5h", "7d", "ctx", "credits"):
            self.assertNotIn(absent, rendered)

    def test_thread_switch_uses_new_snapshot(self):
        first = text(status.render(self.snapshot))
        self.snapshot["thread"]["model"] = {"display_name": "Another model", "reasoning_level": "low"}
        self.snapshot["thread"]["workspace"]["cwd"] = "/work/other-project"
        self.snapshot["thread"]["usage"]["context"]["used_percentage"] = 88
        second = text(status.render(self.snapshot))
        self.assertIn("GPT Test", first)
        self.assertIn("Another model · low", second)
        self.assertIn("other-project", second)
        self.assertIn("ctx 88%", second)
        self.assertNotIn("GPT Test", second)

    def test_unknown_and_older_clients_get_literal_fallback(self):
        for version in ("", "unknown", "0.174.0"):
            self.snapshot["app"]["cli_version"] = version
            rendered = status.render(self.snapshot)
            self.assertIsInstance(rendered, str)
            self.assertEqual(len(rendered.splitlines()), 2)
            self.assertNotIn("\x1b", rendered)

    def test_credits_zero_cost_and_nonstandard_window(self):
        self.snapshot["thread"]["usage"]["cost"] = {"total_credits": 12.5}
        window = self.snapshot["account"]["rate_limits"][0]["primary_limit"]
        window.update(used_percent=150, window_minutes=60, resets_at=None)
        self.assertIn("12.5 credits", text(status.render(self.snapshot)))
        self.assertIn("1h00m █████ 150%", text(status.render(self.snapshot)))
        self.snapshot["thread"]["usage"]["cost"] = {"total_cost_usd": 0}
        self.assertIn("$0.00", text(status.render(self.snapshot)))

    def test_empty_state_and_control_characters(self):
        self.assertIsInstance(status.render({}), str)
        self.snapshot["thread"]["model"]["display_name"] = "name\x1b\r\n"
        rendered = text(status.render(self.snapshot))
        self.assertNotIn("\x1b", rendered)
        self.assertNotIn("\r", rendered)
        self.assertNotIn("\n", rendered)


class SystemTests(unittest.TestCase):
    def test_container_memory(self):
        data = {"/sys/fs/cgroup/memory.current": "1073741824", "/sys/fs/cgroup/memory.max": "4294967296"}
        with patch.object(status, "read", side_effect=lambda path: data.get(path, "")), \
             patch.object(status.platform, "system", return_value="Linux"):
            self.assertEqual(status.system_info()["used"], 2**30)
            self.assertEqual(status.system_info()["total"], 4 * 2**30)

    def test_unlimited_container_uses_host_memory(self):
        data = {"/sys/fs/cgroup/memory.current": "100", "/sys/fs/cgroup/memory.max": "max",
                "/proc/meminfo": "MemTotal: 8000 kB\nMemAvailable: 3000 kB\n"}
        with patch.object(status, "read", side_effect=lambda path: data.get(path, "")), \
             patch.object(status.platform, "system", return_value="Linux"):
            self.assertEqual(status.system_info()["used"], 5000 * 1024)

    def test_macos_memory(self):
        with patch.object(status, "read", return_value=""), \
             patch.object(status.platform, "system", return_value="Darwin"), \
             patch.object(status, "run", side_effect=["1000000", "Mach Virtual Memory Statistics: (page size of 4096 bytes)\nAnonymous pages: 10.\nPages purgeable: 2.\nPages wired down: 3.\nPages occupied by compressor: 1.\n"]):
            self.assertEqual(status.system_info()["used"], 12 * 4096)


class GitTests(unittest.TestCase):
    def test_real_worktree_and_per_directory_cache(self):
        with tempfile.TemporaryDirectory() as temp:
            repo, worktree = Path(temp) / "repo", Path(temp) / "worktree"
            repo.mkdir()
            def git(*args):
                return subprocess.run(["git", "-C", str(repo), *args], check=True,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            git("init", "-b", "main")
            (repo / "file").write_text("original\n")
            git("add", "file")
            git("-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "-m", "initial")
            git("worktree", "add", "-b", "feature", str(worktree))
            (worktree / "file").write_text("original\nadded\n")
            main, other = status.git_info(str(repo)), status.git_info(str(worktree))
            self.assertEqual(main["branch"], "main")
            self.assertFalse(main["worktree"])
            self.assertEqual(other["branch"], "feature")
            self.assertTrue(other["worktree"])
            self.assertEqual(other["added"], 1)
            self.assertEqual(status.git_info(str(repo)), main)


class ProtocolTests(unittest.TestCase):
    def test_stdio_discovery_reads_and_errors(self):
        requests = [
            {"id": 1, "method": "initialize", "params": {}},
            {"method": "notifications/initialized"},
            {"id": 2, "method": "tools/list"},
            {"id": 3, "method": "resources/read", "params": {"uri": status.URI,
                "_meta": {"com.openai/codex-statusline-state": SNAPSHOT}}},
            {"id": 4, "method": "resources/read", "params": {"uri": "ui://wrong"}},
            {"id": 5, "method": "unknown"},
        ]
        process = subprocess.run([sys.executable, str(PROVIDER)],
                                 input="\n".join(json.dumps(r) for r in requests) + "\n{bad\n",
                                 capture_output=True, text=True, timeout=10, check=True)
        self.assertEqual(process.stderr, "")
        replies = [json.loads(line) for line in process.stdout.splitlines()]
        self.assertEqual(len(replies), 6)
        self.assertEqual(replies[1]["result"]["tools"][0]["_meta"]["openai/ui"]["entrypoints"],
                         [{"type": "statusline", "resourceUri": status.URI}])
        resource = replies[2]["result"]["contents"][0]
        self.assertEqual(resource["uri"], status.URI)
        self.assertEqual(resource["mimeType"], "application/json")
        self.assertIn("GPT Test", text(json.loads(resource["text"])))
        self.assertEqual([r["error"]["code"] for r in replies[3:]], [-32602, -32601, -32700])


if __name__ == "__main__":
    unittest.main()
