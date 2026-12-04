#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.13"
# dependencies = []
# ///
"""Claude Code PreToolUse hook for Bash: refuses what AGENTS.md asks agents
not to run (`rules.agent_command_problem`), saying why.

Claude Code passes the tool call as JSON on stdin; exit status 2 refuses it
and hands what is written to stderr back to the agent.
"""

from __future__ import annotations

import json
import sys

import rules


def main() -> None:
    command = json.load(sys.stdin).get("tool_input", {}).get("command", "")
    if problem := rules.agent_command_problem(command):
        print(problem, file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
