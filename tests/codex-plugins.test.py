#!/usr/bin/env python3
"""Install both plugins over loopback HTTP Git using the real Codex CLI.

Requires codex, git, bash, jq, and Python 3.9+. Does not change the user's config,
trust hooks, run an agent turn, or contact GitHub.
"""
import functools
import http.server
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]


def run(args, **kwargs):
    result = subprocess.run(args, text=True, capture_output=True, timeout=30, **kwargs)
    if result.returncode:
        raise RuntimeError(f"{args}: {result.stdout}\n{result.stderr}")
    return result.stdout


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


def main():
    with tempfile.TemporaryDirectory(prefix="sbx-plugin-test-") as temp:
        temp = Path(temp)
        source, remote, home = temp / "source", temp / "remote", temp / "codex"
        source.mkdir()
        remote.mkdir()
        home.mkdir()
        shutil.copytree(ROOT / ".agents", source / ".agents")
        for kit in ("rules", "statusline"):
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
            for name in ("sbx-rules", "sbx-statusline"):
                plugin = codex("plugin", "add", name + "@sbx-kits")
                installed[name] = Path(plugin["installedPath"])
            listed = codex("plugin", "list", "--marketplace", "sbx-kits")
            assert len(listed["installed"]) == 2, listed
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
            mcp = json.loads((status / manifest["mcpServers"]).read_text())["mcpServers"]["sbx-statusline"]
            args = [arg.replace("${PLUGIN_ROOT}", str(status)) for arg in mcp["args"]]
            requests = [
                {"id": 1, "method": "initialize", "params": {}},
                {"id": 2, "method": "tools/list"},
                {"id": 3, "method": "resources/read", "params": {
                    "uri": "ui://sbx-statusline/footer", "_meta": {
                        "com.openai/codex-statusline-state": {
                            "app": {"cli_version": "0.175.0"},
                            "thread": {"model": {"display_name": "Plugin model"}}}}}},
            ]
            output = run([mcp["command"], *args], env=env, cwd=temp,
                         input="\n".join(json.dumps(r) for r in requests) + "\n")
            replies = [json.loads(line) for line in output.splitlines()]
            assert replies[1]["result"]["tools"][0]["title"] == "sbx statusline"
            tree = replies[2]["result"]["contents"][0]["text"]
            assert json.loads(tree)["type"] == "col"
            assert "Plugin model" in tree
            print("Git marketplace installation, cached hooks, and cached MCP provider passed.")
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == "__main__":
    main()
