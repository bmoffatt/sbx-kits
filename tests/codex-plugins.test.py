#!/usr/bin/env python3
"""Install the plugins over loopback HTTP Git using the real Codex CLI.

Requires codex, git, bash, jq, and Python 3.9+. Does not change the user's config,
trust hooks, run an agent turn, or contact GitHub.
"""
from contextlib import contextmanager
import functools
import http.server
import json
import os
from pathlib import Path
import queue
import shutil
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]


def run(args, **kwargs):
    result = subprocess.run(args, text=True, capture_output=True, timeout=30, **kwargs)
    if result.returncode:
        raise RuntimeError(f"{args}: {result.stdout}\n{result.stderr}")
    return result.stdout


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


@contextmanager
def app_server(env, cwd):
    """Connect through Codex itself, including its MCP config and launch logic."""
    with tempfile.TemporaryFile(mode="w+") as stderr:
        process = subprocess.Popen(["codex", "app-server", "--stdio"], env=env, cwd=cwd,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=stderr, text=True, bufsize=1)
        incoming = queue.Queue()

        def read_messages():
            for line in process.stdout:
                incoming.put(json.loads(line))

        reader = threading.Thread(target=read_messages, daemon=True)
        reader.start()
        request_id = 0

        def rpc(method, params):
            nonlocal request_id
            request_id += 1
            process.stdin.write(json.dumps({"jsonrpc": "2.0", "id": request_id,
                                            "method": method, "params": params}) + "\n")
            process.stdin.flush()
            deadline = time.monotonic() + 30
            while True:
                try:
                    reply = incoming.get(timeout=max(0, deadline - time.monotonic()))
                except queue.Empty:
                    raise TimeoutError(f"Codex app-server timed out on {method}") from None
                if reply.get("id") == request_id:
                    assert "error" not in reply, reply
                    return reply["result"]

        try:
            rpc("initialize", {"clientInfo": {"name": "sbx-plugin-test", "version": "1.0"},
                               "capabilities": {"experimentalApi": True}})
            process.stdin.write('{"jsonrpc":"2.0","method":"initialized"}\n')
            process.stdin.flush()
            yield rpc
        finally:
            process.stdin.close()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
            reader.join(timeout=1)
            process.stdout.close()


def main():
    with tempfile.TemporaryDirectory(prefix="sbx-plugin-test-") as temp:
        temp = Path(temp)
        source, remote, home = temp / "source", temp / "remote", temp / "codex"
        source.mkdir()
        remote.mkdir()
        home.mkdir()
        shutil.copytree(ROOT / ".agents", source / ".agents")
        for kit in ("rules", "statusline", "tmux-pane-bell"):
            shutil.copytree(ROOT / "kits" / kit, source / "kits" / kit,
                            ignore=shutil.ignore_patterns("__pycache__"))
        git = ["git", "-C", str(source)]
        run([*git, "init", "-b", "main"])
        run([*git, "add", "."])
        run([*git, "-c", "user.name=Test", "-c", "user.email=test@example.com",
             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
             "commit", "-m", "Plugin fixture"])
        bare = remote / "kits.git"
        run(["git", "clone", "--bare", str(source), str(bare)])
        run(["git", "--git-dir", str(bare), "update-server-info"])
        handler = functools.partial(QuietHandler, directory=str(remote))
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env = dict(os.environ, CODEX_HOME=str(home), IS_SANDBOX="1", HOSTNAME="plugin-test")

        def codex(*args):
            return json.loads(run(["codex", *args, "--json"], cwd=temp, env=env))

        try:
            url = f"http://127.0.0.1:{server.server_port}/kits.git"
            market = codex("plugin", "marketplace", "add", url, "--ref", "main")
            assert market["marketplaceName"] == "sbx-kits", market
            installed = {}
            for name in ("sbx-rules", "sbx-statusline", "sbx-tmux-pane-bell"):
                plugin = codex("plugin", "add", name + "@sbx-kits")
                installed[name] = Path(plugin["installedPath"])
            listed = codex("plugin", "list", "--marketplace", "sbx-kits")
            assert len(listed["installed"]) == 3, listed
            assert all(p["enabled"] for p in listed["installed"]), listed

            # Remove the source checkout: all entrypoints must work from cache.
            shutil.rmtree(source)
            rules = installed["sbx-rules"]
            manifest = json.loads((rules / ".codex-plugin/plugin.json").read_text())
            hooks = json.loads((rules / manifest["hooks"]).read_text())["hooks"]
            hook_env = dict(env, PLUGIN_ROOT=str(rules))
            session = hooks["SessionStart"][0]["hooks"][0]["command"]
            context = json.loads(run(["bash", "-c", session], env=hook_env, cwd=temp))
            assert "gh-codex" in context["hookSpecificOutput"]["additionalContext"]
            assert (home / "bin/gh-codex").is_file()
            assert (home / "lib/sbx-rules/publish.sh").is_file()
            assert not (home / "hooks.json").exists(), "plugin duplicated user hook registrations"
            for hook, command in zip(hooks["PreToolUse"][0]["hooks"],
                                     ["gh pr comment 1 --body hello", "gh pr create --title test"]):
                result = subprocess.run(["bash", "-c", hook["command"]], env=hook_env,
                                        input=json.dumps({"tool_input": {"command": command}}),
                                        text=True, capture_output=True, timeout=5)
                assert result.returncode == 2, result.stderr
                assert "gh-codex" in result.stderr, result.stderr

            status = installed["sbx-statusline"]
            manifest = json.loads((status / ".codex-plugin/plugin.json").read_text())
            assert manifest["hooks"] == {"hooks": {}}, "Codex must not load Claude's default hooks"
            bell = installed["sbx-tmux-pane-bell"]
            bell_manifest = json.loads((bell / ".codex-plugin/plugin.json").read_text())
            bell_hooks = json.loads((bell / bell_manifest["hooks"]).read_text())["hooks"]
            assert bell_hooks["Stop"][0]["hooks"][0]["command"] == (
                '"${PLUGIN_ROOT}/files/usr/local/bin/tmux-pane-bell"')
            assert os.access(bell / "files/usr/local/bin/tmux-pane-bell", os.X_OK)
            # Do not expand variables or launch Python ourselves: Codex must
            # resolve the cached plugin's cwd/args and complete the handshake.
            with app_server(env, temp) as rpc:
                hook_list = rpc("hooks/list", {"cwds": [str(temp)]})
                bell_hook = next(h for h in hook_list["data"][0]["hooks"]
                                 if h["pluginId"] == "sbx-tmux-pane-bell@sbx-kits")
                assert bell_hook["eventName"] == "stop" and bell_hook["trustStatus"] == "untrusted"
                inventory = rpc("mcpServerStatus/list", {})
                provider = next(p for p in inventory["data"] if p.get("pluginId") == "sbx-statusline@sbx-kits")
                assert not provider.get("toolsError"), provider
                assert provider["tools"]["statusline"]["title"] == "sbx statusline", provider
                for model in ("Plugin model", "Another thread model"):
                    resource = rpc("mcpServer/resource/read", {
                        "server": provider["name"], "uri": "ui://sbx-statusline/footer",
                        "_meta": {"com.openai/codex-statusline-state": {
                            "app": {"cli_version": "0.175.0"},
                            "thread": {"model": {"display_name": model}}}}})
                    tree = resource["contents"][0]["text"]
                    assert json.loads(tree)["type"] == "col"
                    assert model in tree
            print("Git installation, cached hooks, and Codex app-server MCP handshake/resource reads passed.")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    main()
