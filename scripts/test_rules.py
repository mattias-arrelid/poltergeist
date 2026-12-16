"""Tests for the project's own rules: each catches what it is for, and only that."""

from __future__ import annotations

from pathlib import Path

import rules

CORE = "Sources/PoltergeistCore/Example.swift"
APP = "Sources/Poltergeist/Example.swift"
PERMISSION = "Sources/Poltergeist/Permission.swift"
TEST = "Tests/PoltergeistCoreTests/ExampleTests.swift"
CONTROLLER = "Sources/Poltergeist/GestureController.swift"
HOSTED = "Sources/Poltergeist/HostedWindow.swift"
SETTINGS = "Sources/Poltergeist/AppSettings.swift"
DIAGRAM = "Sources/Poltergeist/GestureDiagram.swift"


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
    (
        APP,
        "let application = AXUIElementCreateApplication(pid)",
        "applications-asked-in-one-place",
    ),
    (APP, "if error.rawValue == -25208 {", "ax-error-by-name"),
    (APP, 'trace("could not create a virtual mouse event")', "pointer-not-mouse"),
    (APP, 'Text("Move the cursor")', "pointer-not-mouse"),
    (APP, 'Text("Open Privacy & Security → Accessibility")', "pane-not-accessibility"),
    (CORE, "let level = CGWindowLevelForKey(.normalWindow)", "core-geometry-only"),
    (
        CONTROLLER,
        "if WindowGesture.catchingPress(with: held, in: gestures) != nil {",
        "controller-decides-nothing",
    ),
    (
        CONTROLLER,
        "guard gesture.modifiers == held else { return }",
        "controller-decides-nothing",
    ),
    (
        APP,
        'AXUIElementCopyAttributeValue(element, "AXPosition" as CFString, &value)',
        "ax-names-are-named",
    ),
    (APP, "window.makeKeyAndOrderFront(nil)", "windows-via-bring-to-front"),
    (APP, "let host = NSHostingController(rootView: view)", "hosting-in-one-place"),
    (
        APP,
        'UserDefaults.standard.set(true, forKey: "systemLog")',
        "preferences-in-one-place",
    ),
    (
        APP,
        '@AppStorage("systemLog") var isSystemLogged = false',
        "preferences-in-one-place",
    ),
    (
        SETTINGS,
        "NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification",
        "kvo-per-key",
    ),
    (APP, 'MenuBarExtra("Poltergeist") { menu }', "appkit-shell"),
    (APP, "@main struct PoltergeistApp: App {", "appkit-shell"),
    (APP, "button.performClick(nil)", "appkit-shell"),
    (APP, "DisclosureGroup(isExpanded: $open) { rows }", "no-disclosure-group"),
    (APP, ".frame(width: 130, height: 96)", "no-fixed-sizes"),
    (APP, "Text(summary).font(.caption)", "readable-text"),
    (APP, ".font(.caption.monospaced())", "readable-text"),
    (APP, ".font(.system(.footnote, design: .monospaced))", "readable-text"),
    (APP, "let font = Font.system(size: 9)", "readable-text"),
    (APP, ".controlSize(.small)", "readable-text"),
    (APP, "let font: Font = isWord ? .caption : .body", "readable-text"),
    (APP, "let font = Font.footnote", "readable-text"),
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
    (APP, 'trace("Accessibility: refused")'),
    (CORE, "let point = CGPoint(x: 1, y: 2)"),
    (CORE, "let box = CGRect(origin: .zero, size: CGSize(width: 1, height: 1))"),
    (APP, "if WindowGesture.catchingPress(with: held, in: gestures) != nil {"),
    (APP, '  private static let fullScreenAttribute = "AXFullScreen"'),
    (HOSTED, "makeKeyAndOrderFront(nil)"),
    (HOSTED, "let host = NSHostingController(rootView: content())"),
    (SETTINGS, "init(defaults: UserDefaults = .standard) {"),
    (APP, "NSApp.activate()"),
    (APP, ".frame(minWidth: 460, idealWidth: 520)"),
    (DIAGRAM, ".frame(width: 130, height: 96)"),
    (APP, "Text(gesture.summary).font(.subheadline)"),
    (APP, "if isExpanded { Text(gesture.caption) }"),
    (APP, ".font(.callout.monospaced())"),
    (APP, ".controlSize(.large)"),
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


def test_a_text_field_needs_the_rounded_border() -> None:
    bare = 'TextField("Command", text: $text)\n  .labelsHidden()\n'
    assert broken(APP, bare) == ["rounded-text-fields"]
    assert broken(APP, bare + "  .textFieldStyle(.roundedBorder)\n") == []
