"""Rules from AGENTS.md that a pattern can check, checked by `dev.py check`.

A rule here is enforced; AGENTS.md keeps only the reason for it. Each is a
regular expression over the code of a line (its `//` comment removed, so
prose may name what the code must not use), applied to the files under one
directory, with the files that are the rule's one exception.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Rule:
    name: str
    pattern: re.Pattern[str]
    #: Path prefix, relative to the repository, of the files it applies to.
    applies_to: str
    why: str
    #: Files, relative to the repository, where what it forbids belongs.
    exempt: tuple[str, ...] = ()


# A system name or its number: AXError's codes are -25200 to -25215.
_AX_ERROR_NUMBER = r"-252[0-1]\d\b"

RULES = (
    Rule(
        "core-imports",
        re.compile(
            r"^\s*(?:@\w+\s+)*import\s+"
            r"(?!(?:Foundation|CoreGraphics|Darwin|Synchronization)\b)\w+"
        ),
        "Sources/PoltergeistCore/",
        "Core makes no system calls: Foundation, CoreGraphics (for its geometry "
        "types), Darwin and Synchronization only",
    ),
    Rule(
        "swift-testing",
        re.compile(r"^\s*import\s+XCTest\b"),
        "Tests/",
        "tests use Swift Testing; XCTest is not in the Command Line Tools",
    ),
    Rule(
        "no-swiftui-macros",
        re.compile(r"@State\b|@Entry\b|#Preview\b"),
        "Sources/",
        "SwiftUI's macro plugin ships only with Xcode; use @Observable classes",
    ),
    Rule(
        "no-main-sync",
        re.compile(r"DispatchQueue\.main\.sync\b"),
        "Sources/",
        "the main thread waits on the driver's queue in endAndWait",
    ),
    Rule(
        "no-persistent-domain",
        re.compile(r"\bsetPersistentDomain\b"),
        "Sources/",
        "it rewrites the whole domain; use CFPreferences* for the global domain",
    ),
    Rule(
        "no-silgen-name",
        re.compile(r"@_silgen_name\b"),
        "Sources/",
        "declare C functions in a C header (Sources/AXPrivate), so they are "
        "called with the C calling convention",
    ),
    Rule(
        "permission-in-one-place",
        re.compile(
            r"\b(?:AXIsProcessTrusted\w*|TCCAccessCheckAuditToken"
            r"|CG(?:Preflight|Request)\w*Access)\b"
        ),
        "Sources/",
        "everything asked of macOS about the permission is in Permission.swift",
        exempt=("Sources/Poltergeist/Permission.swift",),
    ),
    Rule(
        "ax-error-by-name",
        re.compile(_AX_ERROR_NUMBER),
        "Sources/",
        "write an AXError by its name (AXError.notImplemented), not its number",
    ),
    Rule(
        "pointer-not-mouse",
        # In string literals: what the user reads, and the log. "Mouse button"
        # is allowed: it is how a press is defined.
        re.compile(r'"[^"\n]*\b(?i:cursor|mouse(?! button))[^"\n]*"'),
        "Sources/",
        'copy and logs say "pointer"; "mouse" only defines a press',
    ),
)

# `//` that starts a comment: at the start of the line or after a space, so
# not the one in "https://".
_COMMENT = re.compile(r"(?:^|\s)//.*$")


def violations(path: str, text: str) -> list[str]:
    """`path:line: rule: why` for every line of `text` that breaks a rule."""
    found: list[str] = []
    rules = [
        rule
        for rule in RULES
        if path.startswith(rule.applies_to) and path not in rule.exempt
    ]
    for number, line in enumerate(text.splitlines(), start=1):
        code = _COMMENT.sub("", line)
        for rule in rules:
            if rule.pattern.search(code):
                found.append(f"{path}:{number}: {rule.name}: {rule.why}")
    return found


def check(root: Path) -> list[str]:
    """Every violation in the repository, and an Xcode project if there is one."""
    found: list[str] = []
    for file in sorted(root.glob("Sources/**/*.swift")) + sorted(
        root.glob("Tests/**/*.swift")
    ):
        path = file.relative_to(root).as_posix()
        found += violations(path, file.read_text(encoding="utf-8"))
    for project in root.glob("*.xcodeproj"):
        found.append(
            f"{project.name}: no-xcodeproj: Package.swift is the one build "
            "definition; open the package with `xed .`"
        )
    return found


# Commit messages and pull request titles (which become the commit on main,
# as pull requests are squash-merged) follow Conventional Commits.
COMMIT_TYPES = (
    "feat",
    "fix",
    "docs",
    "style",
    "refactor",
    "perf",
    "test",
    "build",
    "ci",
    "chore",
    "revert",
)
_CONVENTIONAL = re.compile(rf"^(?:{'|'.join(COMMIT_TYPES)})(?:\([\w./ -]+\))?!?: \S")
# What git writes itself, and what `git rebase --autosquash` reads.
_GIT_MADE = ("Merge ", 'Revert "', "fixup! ", "squash! ", "amend! ")


def commit_message_problem(message: str) -> str | None:
    """Why `message` is not a Conventional Commit, or None if it is one.

    Only the summary line counts; comment lines (as `git commit` shows them
    in the editor) are skipped.
    """
    summary = next(
        (
            line
            for line in message.splitlines()
            if line.strip() and not line.startswith("#")
        ),
        "",
    )
    if summary.startswith(_GIT_MADE) or _CONVENTIONAL.match(summary):
        return None
    return (
        f"{summary!r} is not a Conventional Commit. Write "
        f"'<type>[(scope)][!]: <summary>', with a type of {', '.join(COMMIT_TYPES)}."
    )


# A bare `swift build` or `swift test` as a command of its own: at the start
# of a line, or after a separator or a shell keyword.
_BARE_SWIFT = re.compile(
    r"(?:^|[;&|(\n]|\bthen|\bdo|\belse)\s*swift\s+(?:build|test)\b", re.MULTILINE
)
# What the shell does not run as commands: the body of a here-document, and
# quoted strings. Text written to a file or passed as an argument may well
# mention `swift build`.
_HEREDOC = re.compile(
    r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?^\s*\2\s*$", re.DOTALL | re.MULTILINE
)
_QUOTED = re.compile(r"'[^']*'|\"(?:\\.|[^\"\\])*\"")


def agent_command_problem(command: str) -> str | None:
    """Why an agent should not run `command`, or None.

    For the Claude Code hook in `.claude/settings.json`: what AGENTS.md asks
    of agents' commands, where a pattern can tell.
    """
    commands = _QUOTED.sub("''", _HEREDOC.sub("", command))
    if _BARE_SWIFT.search(commands):
        return (
            "Go through dev.py rather than bare `swift build` / `swift test`: "
            "`uv run scripts/dev.py test`, `check` or `bundle`. It carries the "
            "toolchain workarounds (AGENTS.md → Toolchain)."
        )
    return None
