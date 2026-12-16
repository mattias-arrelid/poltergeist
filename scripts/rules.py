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
        "applications-asked-in-one-place",
        re.compile(r"\b(?:AXUIElementCreateApplication|AXObserverCreate)\b"),
        "Sources/",
        "ask other applications through Permission.application(_:), which asks "
        "none that Poltergeist may not control",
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
    Rule(
        "pane-not-accessibility",
        re.compile(r'"[^"\n]*→\s*Accessibility\b'),
        "Sources/",
        "copy names the pane System Settings shows (PermissionPane), which macOS "
        'has renamed; it never sends the user to "Accessibility"',
    ),
    Rule(
        "core-geometry-only",
        re.compile(r"\bCG(?!Point|Rect|Size|Vector|Float|AffineTransform)[A-Z]\w*\("),
        "Sources/PoltergeistCore/",
        "Core uses CoreGraphics for its geometry types only; a system value it "
        "needs is converted in the app, or named with a comment",
    ),
    Rule(
        "controller-decides-nothing",
        re.compile(
            r"\b(?:catchingPress|conflicts|requiresPress|catchesPress)\b"
            r"|\.modifiers\s*[!=]="
        ),
        "Sources/Poltergeist/GestureController.swift",
        "which gesture runs, and whether the shield is up, is decided in "
        "GestureEngine (Core), where a GestureEngineTests sequence can replay it",
    ),
    Rule(
        "ax-names-are-named",
        # A string the SDK might name: written once, as a constant with a
        # comment, where the SDK has no name for it.
        re.compile(r'^(?!.*\bstatic let\b).*"AX[A-Z]\w*"'),
        "Sources/",
        "use the SDK's constant (kAXPositionAttribute); where it has none, a "
        "static let with a comment saying so",
    ),
    Rule(
        "windows-via-bring-to-front",
        re.compile(r"\bmakeKeyAndOrderFront\b"),
        "Sources/",
        "show a window with NSWindow.bringToFront(): activation is a request "
        "macOS may decline, which leaves the window behind other apps",
        exempt=("Sources/Poltergeist/HostedWindow.swift",),
    ),
    Rule(
        "hosting-in-one-place",
        re.compile(r"\bNSHostingController\b"),
        "Sources/",
        "windows are made by HostedWindow, whose hosting controller has "
        "sizingOptions = [.minSize], so content never resizes a window",
        exempt=("Sources/Poltergeist/HostedWindow.swift",),
    ),
    Rule(
        "preferences-in-one-place",
        re.compile(r"\bUserDefaults\b|@AppStorage\b"),
        "Sources/",
        "preferences go through AppSettings and PreferenceKey, which "
        "docs/reference.md documents and ReferenceDocTests holds it to",
        exempt=("Sources/Poltergeist/AppSettings.swift",),
    ),
    Rule(
        "kvo-per-key",
        re.compile(r"\bdidChangeNotification\b"),
        "Sources/",
        "observe UserDefaults with KVO per key: didChangeNotification does not "
        "fire for `defaults write` from another process",
    ),
    Rule(
        "appkit-shell",
        re.compile(
            r"\bMenuBarExtra\b|\bperformClick\b|^\s*(?:@main\s+)?struct\s+\w+\s*:\s*App\b"
        ),
        "Sources/",
        "the menu bar icon is an NSStatusItem with item.menu, and the app a plain "
        "NSApplication: MenuBarExtra opens its menu on every click, and ⌥-click "
        "must toggle gestures without opening it",
    ),
    Rule(
        "no-disclosure-group",
        re.compile(r"\bDisclosureGroup\b"),
        "Sources/",
        "DisclosureGroup packs its rows too tightly in a grouped form; what "
        "appears and disappears is a row of its own, present or absent",
    ),
    Rule(
        "no-fixed-sizes",
        re.compile(r"\.frame\(\s*(?:width|height):\s*\d"),
        "Sources/",
        "windows are laid out by the system: no fixed sizes (minimum and ideal "
        "sizes are fine). The gesture diagram is the one drawing",
        exempt=("Sources/Poltergeist/GestureDiagram.swift",),
    ),
    Rule(
        "readable-text",
        re.compile(
            r"(?:\.font\(\s*(?:\.system\(\s*)?|\bFont\s*=\s*|[?:]\s*|Font)"
            r"\.(?:caption2?|footnote)\b"
            r"|\.system\(\s*size:"
            r"|\.controlSize\(\s*\.(?:small|mini)\b"
        ),
        "Sources/Poltergeist/",
        "the windows are the app's one surface: text at the system's own sizes "
        "(text styles, not point sizes), nothing smaller than a row's "
        "description (.subheadline, 11 pt), and controls at their regular size",
    ),
)

# A text field without the rounded border shows its prompt like entered
# text. Checked per file: the style is usually a line or two below.
_TEXT_FIELD = re.compile(r"\bTextField\(")
_ROUNDED = re.compile(r"\.textFieldStyle\(\.roundedBorder\)")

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
    if path.startswith("Sources/") and len(_TEXT_FIELD.findall(text)) > len(
        _ROUNDED.findall(text)
    ):
        found.append(
            f"{path}: rounded-text-fields: every TextField needs "
            ".textFieldStyle(.roundedBorder), or its prompt looks like entered text"
        )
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
