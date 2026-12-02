"""Tests for what dev.py decides and prints, without building anything."""

from __future__ import annotations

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
