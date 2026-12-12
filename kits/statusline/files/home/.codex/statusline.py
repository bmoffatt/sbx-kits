"""Two-row Codex footer, served over stdio MCP. Python standard library only.

Protocol based on Codex 0.175.0's bundled create-statusline guide. Session data
comes from the displayed thread's snapshot; git and system data are local reads.
"""

import json
import math
import os
from pathlib import Path
import platform
import re
import subprocess
import sys
import time


URI = "ui://sbx-statusline/footer"
TOOL = {
    "name": "statusline",
    "title": "sbx statusline",
    "description": "Two-row footer: workspace, git, model, context, memory, cost, and limits.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}


def clean(value):
    """Keep terminal controls out of paths, branch names, and remote labels."""
    return "".join(c for c in str(value) if c.isprintable())[:512]


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def run(argv, cwd=None):
    try:
        result = subprocess.run(argv, cwd=cwd, capture_output=True, text=True,
                                errors="replace", timeout=0.4, check=False)
        return result.stdout.strip() if result.returncode == 0 else ""
    except (OSError, subprocess.TimeoutExpired):
        return ""


_git_cache = {}


def git_info(cwd):
    """Cache by cwd, so switching displayed threads cannot reuse another repo."""
    now = time.monotonic()
    if cwd in _git_cache and now - _git_cache[cwd][0] < 3:
        return _git_cache[cwd][1]
    if not cwd or not Path(cwd).is_dir():
        return {}

    def git(*args):
        return run(["git", "--no-optional-locks", *args], cwd)

    branch = git("symbolic-ref", "--quiet", "--short", "HEAD")
    if not branch:
        branch = git("rev-parse", "--short", "HEAD")
    info = {}
    if branch:
        info["branch"] = branch
        dirs = git("rev-parse", "--git-dir", "--git-common-dir").splitlines()
        info["worktree"] = len(dirs) == 2 and dirs[0] != dirs[1]
        # Full tracked worktree diff (staged + unstaged), not session attribution.
        stats = git("diff", "--no-ext-diff", "--no-textconv", "--numstat", "HEAD", "--")
        added = removed = 0
        for line in stats.splitlines():
            fields = line.split("\t", 2)
            if len(fields) == 3 and fields[0].isdigit() and fields[1].isdigit():
                added += int(fields[0])
                removed += int(fields[1])
        if added or removed:
            info.update(added=added, removed=removed)
    if len(_git_cache) >= 32:
        _git_cache.clear()
    _git_cache[cwd] = (now, info)
    return info


def read(path):
    try:
        return Path(path).read_text()
    except (OSError, UnicodeError):
        return ""


def system_info():
    used = total = None
    current = read("/sys/fs/cgroup/memory.current").strip()
    limit = read("/sys/fs/cgroup/memory.max").strip()
    if current.isdigit() and limit.isdigit() and int(limit) > 0:
        used, total = int(current), int(limit)
    else:
        mem = {k: int(v) * 1024 for k, v in
               re.findall(r"^(MemTotal|MemAvailable):\s+(\d+)", read("/proc/meminfo"), re.M)}
        if "MemTotal" in mem and "MemAvailable" in mem:
            total = mem["MemTotal"]
            used = total - mem["MemAvailable"]
    if platform.system() == "Darwin":
        size = run(["sysctl", "-n", "hw.memsize"])
        vm = run(["vm_stat"])
        page = re.search(r"page size of (\d+)", vm)
        pages = {k: int(v) for k, v in re.findall(r"^([^:\n]+):\s+(\d+)", vm, re.M)}
        if size.isdigit() and page:
            total = int(size)
            used = (pages.get("Anonymous pages", 0) - pages.get("Pages purgeable", 0)
                    + pages.get("Pages wired down", 0)
                    + pages.get("Pages occupied by compressor", 0)) * int(page[1])
    info = {}
    if total and used is not None:
        info.update(used=max(0, used), total=total)
    try:
        info["load"] = os.getloadavg()[0]
    except (AttributeError, OSError):
        pass
    return info


def short_path(cwd):
    path = Path(cwd)
    try:
        shown = "~/" + str(path.relative_to(Path.home()))
        if shown == "~/.":
            shown = "~"
    except ValueError:
        shown = str(path)
    parts = shown.split("/")
    return clean("…/" + "/".join(parts[-3:]) if len(parts) > 3 else shown)


def compact(value):
    return f"{value / 1_000_000:.1f}M" if value >= 1_000_000 else (
        f"{value / 1000:.1f}k" if value >= 1000 else str(round(value)))


def heat(percent):
    return "red" if percent >= 85 else "yellow" if percent >= 60 else "green"


def remaining(seconds):
    minutes = max(0, math.ceil(seconds / 60))
    if minutes >= 1440:
        return f"{minutes // 1440}d{minutes % 1440 // 60:02}h"
    if minutes >= 60:
        return f"{minutes // 60}h{minutes % 60:02}m"
    return f"{minutes}m"


def limit_segment(window, label, now):
    percent = window.get("used_percent")
    if not number(percent):
        return None
    clamped = min(100, max(0, percent))
    filled = int(clamped / 20 + 0.5)
    if 0 < clamped < 100:
        filled = min(4, max(1, filled))
    bar = "█" * filled + "░" * (5 - filled)
    text = f"{label} {bar} {percent:.0f}%"
    if number(window.get("resets_at")):
        text += " →" + remaining(window["resets_at"] - now)
    return text, heat(percent)


def segments(state):
    thread = state.get("thread") or {}
    model = thread.get("model") or {}
    cwd = (thread.get("workspace") or {}).get("cwd") or ""
    host = clean(os.environ.get("HOSTNAME") or platform.node()).split(".")[0]
    sandbox = os.environ.get("IS_SANDBOX") == "1"
    icon = "\uf308" if sandbox else "\uf179" if platform.system() == "Darwin" else "\uf17c"
    location = f"{icon} {host} " if sandbox else f"{icon} "
    location += short_path(cwd) if cwd else "Codex"
    git = git_info(cwd)
    if git.get("worktree"):
        location += " \uf1bb"
    first = [(location, "status-path")]
    if git.get("branch"):
        first.append(("⎇ " + clean(git["branch"]), "status-branch"))
    if git.get("added") or git.get("removed"):
        first.append((f"Δ +{git['added']}/-{git['removed']}", "status-progress"))

    title = clean(model.get("display_name") or model.get("id") or "Codex")
    if model.get("reasoning_level"):
        title += " · " + clean(model["reasoning_level"])
    if model.get("service_tier_display_name"):
        title += " · " + clean(model["service_tier_display_name"])
    elif model.get("service_tier") == "fast":
        title += " · fast"
    second = [(title, "status-model")]
    usage = thread.get("usage") or {}
    context = usage.get("context") or {}
    percent = context.get("used_percentage")
    tokens, size = context.get("used_tokens"), context.get("context_window_size")
    parts = []
    if number(percent):
        parts.append(f"{percent:.0f}%")
    if number(tokens):
        parts.append(compact(tokens) + (f"/{compact(size)}" if number(size) else ""))
    if parts:
        second.append(("ctx " + " ".join(parts), heat(percent) if number(percent) else "status-usage"))
    system = system_info()
    if system.get("total"):
        second.append((f"mem {system['used'] / 2**30:.1f}/{system['total'] / 2**30:.1f}G",
                       heat(system["used"] / system["total"] * 100)))
    if "load" in system:
        second.append((f"load {system['load']:.2f}", "status-metadata"))
    cost = usage.get("cost") or {}
    if number(cost.get("total_cost_usd")):
        second.append((f"${cost['total_cost_usd']:.2f}", "status-usage"))
    elif number(cost.get("total_credits")):
        second.append((f"{cost['total_credits']:.1f} credits", "status-usage"))

    limits = (state.get("account") or {}).get("rate_limits") or []
    # Show the main Codex allowance; label a model-specific fallback explicitly.
    limit = next((item for item in limits if item.get("limit_id") == "codex"), None)
    if limit is None and limits:
        limit = limits[0]
    if limit:
        prefix = "" if limit.get("limit_id") == "codex" else clean(
            limit.get("limit_name") or limit.get("limit_id") or "limit") + " "
        for key, fallback in (("primary_limit", "primary"), ("secondary_limit", "secondary")):
            window = limit.get(key) or {}
            minutes = window.get("window_minutes")
            label = "5h" if minutes == 300 else "7d" if minutes == 10080 else (
                remaining(minutes * 60) if number(minutes) and minutes > 0 else fallback)
            segment = limit_segment(window, prefix + label, time.time())
            if segment:
                second.append(segment)
    return first, second


def render(state):
    """Return the UI tree for this resource read's thread."""
    rows = segments(state)
    version = re.match(r"^(\d+)\.(\d+)\.(\d+)", (state.get("app") or {}).get("cli_version", ""))
    if not version or tuple(map(int, version.groups())) < (0, 175, 0):
        return "\n".join(" │ ".join(text for text, _ in row) for row in rows)
    children = []
    for row in rows:
        fields = []
        for text, color in row:
            if fields:
                fields.append({"type": "text", "props": {"color": "status-metadata"}, "children": ["│"]})
            fields.append({"type": "text", "props": {"color": color}, "children": [text]})
        children.append({"type": "row", "props": {"gap": 1, "wrap": "wrap"}, "children": fields})
    return {"type": "col", "props": {"gap": 0}, "children": children}


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "sbx-statusline", "version": "1.3.1"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        if params.get("name") != TOOL["name"]:
            raise ValueError("Unknown tool name")
        return {
            "content": [{"type": "text", "text": f"The statusline resource is {URI}."}]
        }
    if method == "resources/list":
        return {
            "resources": [
                {"name": "footer", "uri": URI, "mimeType": "application/json"}
            ]
        }
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read":
        if params.get("uri") != URI:
            raise ValueError("Unknown resource URI")
        state = params.get("_meta", {}).get("com.openai/codex-statusline-state", {})
        return {
            "contents": [
                {
                    "uri": URI,
                    "mimeType": "application/json",
                    "text": json.dumps(render(state), ensure_ascii=False),
                }
            ]
        }
    raise KeyError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or not isinstance(
                request.get("method"), str
            ):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in request:
                continue
            else:
                reply["id"] = request["id"]
                reply["result"] = respond(request["method"], request.get("params", {}))
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except KeyError:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        except (TypeError, ValueError, AttributeError):
            reply["error"] = {"code": -32602, "message": "Invalid parameters"}
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
