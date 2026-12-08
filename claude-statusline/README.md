# claude-statusline

A Claude Code status line: `Model effort | ctx 123K (12%) | $1.23 | +40/-5`

Context size is green below the warn threshold, yellow below the split
threshold, and red above it, with an optional ` SPLIT?` hint meaning "consider
starting a fresh session at the next natural stopping point" (long contexts
make every later message more expensive).

## Install
    ./install.sh
Restart Claude Code. Requires `python3`. This copies `statusline.py` to
`~/.claude/` and sets `statusLine` in `~/.claude/settings.json` (backed up to
`settings.json.bak`). If you already have a status line it is left alone.

## Configure (environment variables, e.g. in ~/.bashrc)
| Variable | Default | Meaning |
|---|---|---|
| `STATUSLINE_WARN_K` | 150 | yellow at/above this many K tokens |
| `STATUSLINE_SPLIT_K` | 300 | red at/above this many K tokens |
| `STATUSLINE_SPLIT_HINT` | 1 | `0` removes the ` SPLIT?` hint |
| `STATUSLINE_SEGMENTS` | `model,ctx,cost,lines` | which parts to show, in order |

Cost is whatever Claude Code reports; it is hidden when zero (e.g. some
gateways or subscriptions).

## Uninstall
Remove the `statusLine` entry from `~/.claude/settings.json` and delete
`~/.claude/statusline.py`.
