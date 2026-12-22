"""Tests for what dev.py decides and prints, without building anything."""

from __future__ import annotations

import argparse
import subprocess

import dev

XCODE = """swift-driver version: 1.168.6 Apple Swift version {} (swiftlang-6.4.2.1.9 clang-2100.4.1.1)
Target: arm64-apple-macosx27.2.0
"""


def test_releases_without_the_fix_rebuild_slowly() -> None:
    for version in ("6.2", "6.4", "6.4.2", "6.4.3"):
        assert dev.rebuilds_slowly(XCODE.format(version)), version


def test_later_releases_do_not() -> None:
    for version in ("6.4.4", "6.4.10", "6.5", "6.5.1", "7.0"):
        assert not dev.rebuilds_slowly(XCODE.format(version)), version


def test_output_without_a_version_keeps_the_workaround() -> None:
    assert dev.rebuilds_slowly("")
    assert dev.rebuilds_slowly("error: unable to find utility")


def test_a_masked_password_is_passed_on_but_not_printed(capsys) -> None:
    result = dev.run("/bin/echo", dev.Masked("pass:"), stdout=subprocess.PIPE)
    assert result.stdout == f"pass:{dev.KEYCHAIN_PASSWORD}\n"
    assert capsys.readouterr().out == "$ /bin/echo pass:***\n"


def toolchain(
    monkeypatch, tmp_path, *, command_line_tools: bool, native: bool
) -> tuple[str, str]:
    """Pretends to run under the given toolchain, with its directories present."""
    plugins = tmp_path / "plugins"
    frameworks = tmp_path / "Frameworks"
    for directory in (plugins, frameworks):
        directory.mkdir()
    monkeypatch.setattr(dev, "TESTING_PLUGINS", plugins)
    monkeypatch.setattr(dev, "DEVELOPER_FRAMEWORKS", frameworks)
    monkeypatch.setattr(dev, "uses_command_line_tools", lambda: command_line_tools)
    monkeypatch.setattr(dev, "has_native_build_system", lambda: native)
    return str(plugins), str(frameworks)


def test_xcode_needs_no_test_flags(monkeypatch, tmp_path) -> None:
    toolchain(monkeypatch, tmp_path, command_line_tools=False, native=False)
    assert dev.test_flags() == []


def test_the_command_line_tools_are_given_the_testing_plugin(
    monkeypatch, tmp_path
) -> None:
    plugins, frameworks = toolchain(
        monkeypatch, tmp_path, command_line_tools=True, native=False
    )
    flags = dev.test_flags()
    assert flags == ["-Xswiftc", "-plugin-path", "-Xswiftc", plugins]
    assert frameworks not in flags


def test_the_native_build_system_is_also_given_the_frameworks(
    monkeypatch, tmp_path
) -> None:
    plugins, frameworks = toolchain(
        monkeypatch, tmp_path, command_line_tools=True, native=True
    )
    flags = dev.test_flags()
    assert plugins in flags
    assert ["-Xswiftc", "-F", "-Xswiftc", frameworks] == flags[4:8]
    assert ["-Xlinker", "-rpath", "-Xlinker", frameworks] in [
        flags[i : i + 4] for i in range(len(flags))
    ]


def test_a_swift_command_carries_the_build_flags(monkeypatch) -> None:
    monkeypatch.setattr(dev, "swift_flags", lambda: ["--disable-sandbox"])
    assert dev.swift_command("build", "--show-bin-path") == [
        "swift",
        "build",
        "--disable-sandbox",
        "--show-bin-path",
    ]


def test_every_python_tool_is_run_at_its_pinned_version() -> None:
    for tool, version in dev.PYTHON_TOOLS.items():
        assert dev.uvx(tool) == ("uvx", f"{tool}@{version}")


def test_building_the_tests_takes_the_flags_running_them_does(monkeypatch) -> None:
    calls: list[tuple[str, ...]] = []
    monkeypatch.setattr(dev, "test_flags", lambda: ["-Xswiftc", "-plugin-path"])
    monkeypatch.setattr(dev, "swift", lambda *arguments: calls.append(arguments))
    dev.build_tests(argparse.Namespace())
    dev.test(argparse.Namespace())
    assert calls == [
        ("build", "--build-tests", "-Xswiftc", "-plugin-path"),
        ("test", "-Xswiftc", "-plugin-path"),
    ]
