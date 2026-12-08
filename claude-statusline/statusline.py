#!/usr/bin/env python3
"""Claude Code status line: model | effort | context size | cost | +/- lines.

Reads Claude Code's statusline JSON on stdin. Configure with environment
variables (set them in your shell profile):

  STATUSLINE_WARN_K      yellow above this many K tokens of context (default 150)
  STATUSLINE_SPLIT_K     red above this many K tokens (default 300)
  STATUSLINE_SEGMENTS    comma list, in order, of: model,ctx,cost,lines
                         (default: model,ctx,cost,lines)
  STATUSLINE_SPLIT_HINT  1 appends " SPLIT?" in red (default 1; 0 turns it off)
"""
import json
import os
import sys

GREEN, YELLOW, RED, DIM, RESET = "\033[32m", "\033[33m", "\033[31m", "\033[2m", "\033[0m"


def env_int(name, default):
    try:
        return int(os.environ.get(name, default))
    except ValueError:
        return default


WARN = env_int("STATUSLINE_WARN_K", 150) * 1000
SPLIT = env_int("STATUSLINE_SPLIT_K", 300) * 1000
HINT = os.environ.get("STATUSLINE_SPLIT_HINT", "1") != "0"
SEGMENTS = [s.strip() for s in
            os.environ.get("STATUSLINE_SEGMENTS", "model,ctx,cost,lines").split(",")]


def fmt_tokens(n):
    return f"{n/1000:.0f}K" if n < 1_000_000 else f"{n/1e6:.2f}M"


def seg_model(d):
    m = d.get("model") or {}
    name = m.get("display_name") or m.get("id", "?")
    effort = (d.get("effort") or {}).get("level")
    return f"{name}{' ' + effort if effort else ''}"


def seg_ctx(d):
    cw = d.get("context_window") or {}
    usage = cw.get("current_usage") or {}
    ctx = sum(usage.get(k) or 0 for k in
              ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    if not ctx:
        ctx = cw.get("total_input_tokens") or 0
    if not ctx:
        return None
    color = GREEN if ctx < WARN else YELLOW if ctx < SPLIT else RED
    pct = cw.get("used_percentage")
    pct_s = f" ({pct:.0f}%)" if isinstance(pct, (int, float)) else ""
    tail = " SPLIT?" if HINT and ctx >= SPLIT else ""
    return f"{color}ctx {fmt_tokens(ctx)}{pct_s}{tail}{RESET}"


def seg_cost(d):
    usd = (d.get("cost") or {}).get("total_cost_usd")
    return f"${usd:.2f}" if isinstance(usd, (int, float)) and usd > 0 else None


def seg_lines(d):
    c = d.get("cost") or {}
    a, r = c.get("total_lines_added"), c.get("total_lines_removed")
    return f"+{a or 0}/-{r or 0}" if a or r else None


RENDERERS = {"model": seg_model, "ctx": seg_ctx, "cost": seg_cost, "lines": seg_lines}


def main():
    d = json.load(sys.stdin)
    parts = [p for p in (RENDERERS[s](d) for s in SEGMENTS if s in RENDERERS) if p]
    print(f" {DIM}|{RESET} ".join(parts))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        print("statusline error")
