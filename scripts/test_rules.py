"""Tests for the project's own rules: each catches what it is for, and only that."""

from __future__ import annotations

from pathlib import Path

import rules

CORE = "Sources/PoltergeistCore/Example.swift"
APP = "Sources/Poltergeist/Example.swift"
PERMISSION = "Sources/Poltergeist/Permission.swift"
TEST = "Tests/PoltergeistCoreTests/ExampleTests.swift"


def broken(path: str, line: str) -> list[str]:
    return [found.split(": ")[1] for found in rules.violations(path, line)]


CAUGHT = [
    (CORE, "import AppKit", "core-imports"),
    (CORE, "@preconcurrency import ApplicationServices", "core-imports"),
    (CORE, "import SwiftUI", "core-imports"),
    (TEST, "import XCTest", "swift-testing"),
    (APP, "  @State private var isOn = false", "no-swiftui-macros"),
    (APP, "#Preview { SettingsView() }", "no-swiftui-macros"),
    (APP, "DispatchQueue.main.sync { work() }", "no-main-sync"),
    (
        APP,
        "defaults.setPersistentDomain(domain, forName: name)",
        "no-persistent-domain",
    ),
    (APP, '@_silgen_name("_AXUIElementGetWindow")', "no-silgen-name"),
    (APP, "let trusted = AXIsProcessTrusted()", "permission-in-one-place"),
    (APP, "CGPreflightPostEventAccess()", "permission-in-one-place"),
    (APP, "if error.rawValue == -25208 {", "ax-error-by-name"),
    (APP, 'trace("could not create a virtual mouse event")', "pointer-not-mouse"),
    (APP, 'Text("Move the cursor")', "pointer-not-mouse"),
]


def test_a_rule_catches_what_it_is_for() -> None:
    for path, line, rule in CAUGHT:
        assert broken(path, line) == [rule], line


ALLOWED = [
    (CORE, "import Foundation"),
    (CORE, "import CoreGraphics"),
    (CORE, "import Synchronization"),
    (APP, "import AppKit"),
    (TEST, "import Testing"),
    # Prose may name what the code must not use.
    (APP, "/// rather than `@State`, which is a macro"),
    (APP, "foo()  // not DispatchQueue.main.sync"),
    (APP, 'let url = "https://example.com"  // AXIsProcessTrusted()'),
    (PERMISSION, "AXIsProcessTrusted()"),
    (APP, 'Text("Press (mouse button or trackpad)")'),
    (APP, "case .mouseMoved, .leftMouseDown:"),
    (APP, "let point = NSEvent.mouseLocation"),
    (APP, "let width = -25"),
]


def test_and_only_that() -> None:
    for path, line in ALLOWED:
        assert broken(path, line) == [], line


def test_the_repository_keeps_its_rules() -> None:
    assert rules.check(Path(__file__).resolve().parent.parent) == []


def test_an_xcode_project_is_refused(tmp_path: Path) -> None:
    (tmp_path / "Poltergeist.xcodeproj").mkdir()
    assert [found.split(": ")[1] for found in rules.check(tmp_path)] == ["no-xcodeproj"]


def test_a_conventional_commit_passes() -> None:
    for message in (
        "fix: keep a gesture stored without a list",
        "feat(settings)!: drop the old key",
        "chore(deps): bump actions/checkout",
        "# Please enter the commit message\n\nrefactor: smaller views\n\nBody.",
        "Merge branch 'main' into fix/x",
        'Revert "fix: something"',
        "fixup! fix: something",
    ):
        assert rules.commit_message_problem(message) is None, message


def test_anything_else_is_refused() -> None:
    for message in ("Fix the caption", "fix:no space", "fixes: the caption", "wip", ""):
        assert rules.commit_message_problem(message) is not None, message


def test_bare_swift_builds_are_refused_to_agents() -> None:
    for command in (
        "swift build",
        "swift test --filter GestureEngineTests",
        "cd repo && swift build -c release",
        "for i in 1 2; do swift build; done",
        "echo start\nswift test",
    ):
        assert rules.agent_command_problem(command) is not None, command


def test_and_other_commands_are_not() -> None:
    for command in (
        "uv run scripts/dev.py test",
        "swift format lint --strict --recursive Sources",
        "swift --version",
        "rg 'swift build' AGENTS.md",
        "git commit -m 'docs: say swift build is wrapped'",
        'git commit -m "docs: && swift test is wrapped"',
        "cat > notes.txt <<'EOF'\nswift build\n  && swift test\nEOF\necho done",
    ):
        assert rules.agent_command_problem(command) is None, command
