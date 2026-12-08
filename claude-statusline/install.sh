#!/bin/bash
# Install the status line: copies statusline.py to ~/.claude/ and sets the
# statusLine key in ~/.claude/settings.json. Touches nothing else. Safe to
# re-run. Needs python3. You can delete this folder afterwards.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_DIR="${HOME}/.claude"
DEST="${CLAUDE_DIR}/statusline.py"

command -v python3 >/dev/null || { echo "python3 is required." >&2; exit 1; }
mkdir -p "${CLAUDE_DIR}"
cp "${HERE}/statusline.py" "${DEST}"
chmod +x "${DEST}"

python3 - "${CLAUDE_DIR}/settings.json" "${DEST}" <<'PY'
import json, os, shutil, sys
path, cmd = sys.argv[1], sys.argv[2]
settings = {}
if os.path.exists(path):
    with open(path) as f:
        settings = json.load(f)
    shutil.copy2(path, path + ".bak")
current = (settings.get("statusLine") or {}).get("command")
if current and current != cmd:
    print(f"A different status line is already configured:\n  {current}\n"
          f"Left it alone. To switch, set statusLine.command to {cmd}")
    sys.exit(0)
settings["statusLine"] = {"type": "command", "command": cmd}
with open(path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
print(f"Installed. Restart Claude Code to see it. (Backup: {path}.bak)")
PY
