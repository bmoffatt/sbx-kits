#!/usr/bin/env bash
set -eu
here=$(cd "$(dirname "$0")" && pwd)
PYTHONDONTWRITEBYTECODE=1 python3 "$here/test_codex_statusline.py"
