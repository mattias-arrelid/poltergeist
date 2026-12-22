#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.13"
# dependencies = []
# ///
"""Developer tasks for Poltergeist.

    uv run scripts/dev.py test            # unit tests
    uv run scripts/dev.py check           # format check, lint, types, tests
    uv run scripts/dev.py lint            # format check, lint, the project's rules
    uv run scripts/dev.py check-scripts   # types and tests of these scripts
    uv run scripts/dev.py build-tests     # build the unit tests without running them
    uv run scripts/dev.py setup-signing   # one-off: create the local signing identity
    uv run scripts/dev.py bundle          # build/Poltergeist.app, signed
    uv run scripts/dev.py bundle --debug  # the same, debug build a debugger may attach to
    uv run scripts/dev.py install         # bundle, then copy to /Applications
    uv run scripts/dev.py format          # swift format + ruff format, in place
    uv run scripts/dev.py render <dir>    # draw the app's windows into PNG files
    uv run scripts/dev.py icon            # regenerate Resources/AppIcon.icns

Everything here is non-interactive: nothing prompts for a password.
"""

from __future__ import annotations

import argparse
import functools
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import rules

ROOT = Path(__file__).resolve().parent.parent
APP_NAME = "Poltergeist"
BUNDLE_IDENTIFIER = "com.arrelid.poltergeist"
BUNDLE = ROOT / "build" / f"{APP_NAME}.app"
ICON = ROOT / "Resources" / "AppIcon.icns"

# The signing identity lives in its own keychain so that creating and using it
# never touches (or needs the password of) the login keychain. The password
# only guards a self-signed certificate that is worthless outside this machine;
# all it has to do is let codesign use the key without a GUI prompt.
IDENTITY = "Poltergeist Local Signing"
KEYCHAIN = Path.home() / "Library" / "Keychains" / "poltergeist-signing.keychain-db"
KEYCHAIN_PASSWORD = "poltergeist"


class Masked:
    """The keychain's password as an argument to run(), which passes it on but
    prints `***`. It is no secret (see above), but a log that prints it
    teaches people to paste passwords into issues, and code scanning flags
    it."""

    def __init__(self, prefix: str = "") -> None:
        self.prefix = prefix

    def __str__(self) -> str:
        return f"{self.prefix}***"

    def argument(self) -> str:
        return self.prefix + KEYCHAIN_PASSWORD


# Hardened runtime: macOS refuses to load other code into the app (and to let
# a debugger attach, or to honour DYLD_* variables). It closes one way for
# another program to act with the app's permission to control other apps, not every
# way: the key above signs for anything running under the account.
HARDENED_RUNTIME = ("--options", "runtime")

# A debug bundle also carries this entitlement, which the hardened runtime
# otherwise withholds: it lets a debugger (Xcode, lldb, Instruments) attach.
# Release bundles never have it.
DEBUG_ENTITLEMENTS = {"com.apple.security.get-task-allow": True}

# How long `install` waits for a running copy to quit, in seconds. Quitting
# ends the gesture in progress and runs its end commands, each of which may
# take up to the app's command timeout.
QUIT_TIMEOUT = 15

# Xcode is the usual toolchain, and needs none of what follows. With only the
# Command Line Tools selected, SwiftPM does not find swift-testing on its own:
# its macro plugin always, and with the native build system its framework and
# runtime library too. With Xcode selected it must not be handed these
# copies, which belong to another toolchain.
COMMAND_LINE_TOOLS = Path("/Library/Developer/CommandLineTools")
TESTING_PLUGINS = COMMAND_LINE_TOOLS / "usr/lib/swift/host/plugins/testing"
DEVELOPER_FRAMEWORKS = COMMAND_LINE_TOOLS / "Library/Developer/Frameworks"
DEVELOPER_LIBRARIES = COMMAND_LINE_TOOLS / "Library/Developer/usr/lib"

# The Python tools `check` and `format` run, each at a fixed version, so that
# a new release cannot fail the checks without a change here. Bumped by hand.
PYTHON_TOOLS = {"ruff": "0.17.6", "ty": "1.1.0", "pytest": "9.2.0"}

NATIVE_DEPRECATION = "'--build-system native' has been deprecated"
# The newest Swift release without the fix for the slow rebuilds described at
# has_native_build_system().
LAST_SWIFT_WITH_SLOW_REBUILDS = (6, 4, 3)
SWIFT_SOURCES = ("Sources", "Tests", "Package.swift", "scripts/make_icon.swift")


def run(*command: str | Path | Masked, **kwargs) -> subprocess.CompletedProcess[str]:
    printable = " ".join(str(part) for part in command)
    print(f"$ {printable}", flush=True)
    arguments = [
        part.argument() if isinstance(part, Masked) else str(part) for part in command
    ]
    return subprocess.run(arguments, check=True, text=True, **kwargs)


@functools.cache
def uses_command_line_tools() -> bool:
    """Whether the toolchain in use is the Command Line Tools', not Xcode's.

    Asked of `xcode-select`, which also honours DEVELOPER_DIR. The Command
    Line Tools are often installed next to Xcode, so their being there says
    nothing; every workaround in this file is for building *with* them.
    """
    result = subprocess.run(
        ["xcode-select", "--print-path"], capture_output=True, text=True, check=False
    )
    return Path(result.stdout.strip()) == COMMAND_LINE_TOOLS


def rebuilds_slowly(version_output: str) -> bool:
    """Whether the Swift that printed this `swift --version` has the slow rebuilds.

    True up to LAST_SWIFT_WITH_SLOW_REBUILDS, and for output that names no
    version: the workaround costs little where it is not needed.
    """
    match = re.search(r"Swift version (\d+(?:\.\d+)*)", version_output)
    if match is None:
        return True
    version = tuple(int(part) for part in match[1].split("."))
    return version <= LAST_SWIFT_WITH_SLOW_REBUILDS


@functools.cache
def has_native_build_system() -> bool:
    """Whether to use SwiftPM's older, "native" build system.

    With the Command Line Tools, and a Swift that has the bug below, we
    prefer it, for as long as it is offered. With the default ("swiftbuild")
    engine and only the Command Line Tools installed, repeated builds of
    unchanged sources took 28 s, then 7 s, then 0.2 s, then 28 s again: its
    incremental state does not settle. The native engine does nothing in
    about half a second when nothing changed, and rebuilds only what did. It
    is marked deprecated, so fall back to the default once it is gone.

    The likely cause is https://github.com/swiftlang/swift-build/issues/1861
    (non-deterministic toolchain lookup with the Command Line Tools). The fix
    was merged in October 2026 and is on the 6.4.x and 6.5.x release
    branches, but Swift 6.4.3, the newest release as this is written, does
    not have it. A newer Swift gets the default engine. Once such a release
    is what CI builds with, require it in Package.swift and delete this
    function. With Xcode the default engine is left alone.
    """
    if not uses_command_line_tools():
        return False
    version = subprocess.run(
        ["swift", "--version"], capture_output=True, text=True, check=False
    )
    if not rebuilds_slowly(version.stdout + version.stderr):
        return False
    result = subprocess.run(
        ["swift", "build", "--help"], capture_output=True, text=True, check=False
    )
    return "native" in result.stdout


def swift_flags() -> list[str]:
    flags: list[str] = []
    # SwiftPM's own sandbox cannot nest inside another sandbox (e.g. an agent's).
    if os.environ.get("POLTERGEIST_SWIFTPM_SANDBOX") != "1":
        flags.append("--disable-sandbox")
    if has_native_build_system():
        flags += ["--build-system", "native"]
    return flags


def swift_command(subcommand: str, *arguments: str) -> list[str]:
    """`swift <subcommand>` with the flags every build of ours needs."""
    return ["swift", subcommand, *swift_flags(), *arguments]


def swift(subcommand: str, *arguments: str) -> None:
    command = swift_command(subcommand, *arguments)
    print(f"$ {' '.join(command)}", flush=True)
    # Relay the output as it comes, minus the one notice we bring on ourselves
    # by choosing the native build system.
    process = subprocess.Popen(
        command,
        cwd=ROOT,
        text=True,
        errors="replace",
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    assert process.stdout is not None
    for line in process.stdout:
        if NATIVE_DEPRECATION not in line:
            print(line, end="", flush=True)
    if (code := process.wait()) != 0:
        raise subprocess.CalledProcessError(code, command)


def test_flags() -> list[str]:
    """What `swift test` needs on top of the build flags to find Swift Testing."""
    extra: list[str] = []
    if uses_command_line_tools() and TESTING_PLUGINS.is_dir():
        extra += ["-Xswiftc", "-plugin-path", "-Xswiftc", str(TESTING_PLUGINS)]
    if has_native_build_system() and DEVELOPER_FRAMEWORKS.is_dir():
        extra += ["-Xswiftc", "-F", "-Xswiftc", str(DEVELOPER_FRAMEWORKS)]
        extra += ["-Xlinker", "-F", "-Xlinker", str(DEVELOPER_FRAMEWORKS)]
        extra += ["-Xlinker", "-rpath", "-Xlinker", str(DEVELOPER_FRAMEWORKS)]
        extra += ["-Xlinker", "-rpath", "-Xlinker", str(DEVELOPER_LIBRARIES)]
    return extra


def test(_: argparse.Namespace) -> None:
    swift("test", *test_flags())


def build_tests(_: argparse.Namespace) -> None:
    """Builds what `test` runs, without running it: for CI, where the runner's
    macOS can be older than the deployment target, which the tests need to
    load but not to build."""
    swift("build", "--build-tests", *test_flags())


def uvx(tool: str) -> tuple[str, str]:
    """`uvx` with one of `PYTHON_TOOLS`, at its pinned version."""
    return "uvx", f"{tool}@{PYTHON_TOOLS[tool]}"


def format_sources(_: argparse.Namespace) -> None:
    run("swift", "format", "--in-place", "--recursive", *SWIFT_SOURCES, cwd=ROOT)
    run(*uvx("ruff"), "format", "scripts", cwd=ROOT)


def lint() -> None:
    """The checks that take seconds, not minutes: formatting and lint of
    every source, and the project's own rules. The pre-commit hook runs
    these; `check` runs them first."""
    run("swift", "format", "lint", "--strict", "--recursive", *SWIFT_SOURCES, cwd=ROOT)
    print("$ scripts/rules.py", flush=True)
    if broken := rules.check(ROOT):
        print("\n".join(broken), file=sys.stderr)
        sys.exit(f"{len(broken)} of the project's rules broken (scripts/rules.py)")
    run(*uvx("ruff"), "format", "--check", "scripts", cwd=ROOT)
    run(*uvx("ruff"), "check", "scripts", cwd=ROOT)


def pre_commit(_: argparse.Namespace) -> None:
    lint()


def check_scripts(_: argparse.Namespace) -> None:
    """Types and tests of these scripts."""
    # dev.py is a script, so ty does not look next to it for `rules` by itself.
    run(*uvx("ty"), "check", "--extra-search-path", "scripts", "scripts", cwd=ROOT)
    run(*uvx("pytest"), "--quiet", "scripts", cwd=ROOT)


def commit_msg(arguments: argparse.Namespace) -> None:
    message = Path(arguments.file).read_text(encoding="utf-8")
    if problem := rules.commit_message_problem(message):
        sys.exit(problem)


def pr_title(_: argparse.Namespace) -> None:
    """For CI: the pull request's title, from $PR_TITLE (an environment
    variable, so that the title is never part of a shell command)."""
    if problem := rules.commit_message_problem(os.environ.get("PR_TITLE", "")):
        sys.exit(f"The pull request's title becomes the commit on main. {problem}")


def use_project_hooks() -> None:
    """Points git at .githooks, unless the clone already has hooks of its own.

    Done by every dev.py command, so that nobody has to remember to.
    """
    if not (ROOT / ".git").exists():
        return
    current = subprocess.run(
        ["git", "config", "--local", "--get", "core.hooksPath"],
        cwd=ROOT, capture_output=True, text=True, check=False,
    ).stdout.strip()  # fmt: skip
    if current:
        return
    subprocess.run(
        ["git", "config", "--local", "core.hooksPath", ".githooks"],
        cwd=ROOT,
        check=True,
    )
    print("git now runs the project's hooks in .githooks (pre-commit, commit-msg)")


def check(arguments: argparse.Namespace) -> None:
    """Everything a pull request should pass: formatting, lint, types, tests.

    swift-format (bundled with the toolchain, configured in .swift-format)
    covers both formatting and lint rules; --strict turns its findings into
    failures. The project's own rules that a pattern can check are in
    scripts/rules.py. The Swift compiler itself is the other half: the
    package builds in Swift 6 language mode, so data-race safety is checked
    on every build.
    """
    lint()
    check_scripts(arguments)
    test(arguments)


def icon(_: argparse.Namespace) -> None:
    """Rasterise Resources/AppIcon.svg into Resources/AppIcon.icns.

    The SVG is the source of truth; the .icns is committed so that building
    the app does not depend on this step. Run after changing the SVG.
    """
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        run(
            "swiftc",
            "-O",
            "-o",
            tmp / "make_icon",
            ROOT / "scripts" / "make_icon.swift",
        )
        run(tmp / "make_icon", ICON.with_suffix(".svg"), tmp / "AppIcon.iconset")
        run("iconutil", "-c", "icns", "-o", ICON, tmp / "AppIcon.iconset")
    print(f"Wrote {ICON}")


def identity_hash() -> str | None:
    """SHA-1 of our certificate in the signing keychain, or None if absent."""
    if not KEYCHAIN.exists():
        return None
    result = subprocess.run(
        ["security", "find-certificate", "-c", IDENTITY, "-Z", str(KEYCHAIN)],
        capture_output=True,
        text=True,
        check=False,
    )
    for line in result.stdout.splitlines():
        if line.startswith("SHA-1 hash:"):
            return line.split(":", 1)[1].strip()
    return None


def setup_signing(_: argparse.Namespace) -> None:
    if identity_hash():
        print(f"Signing identity '{IDENTITY}' already exists in {KEYCHAIN}")
        return

    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        config = tmp / "openssl.cnf"
        config.write_text(
            "[req]\n"
            "distinguished_name = dn\n"
            "x509_extensions = ext\n"
            "prompt = no\n"
            "[dn]\n"
            f"CN = {IDENTITY}\n"
            "[ext]\n"
            "basicConstraints = critical,CA:false\n"
            "keyUsage = critical,digitalSignature\n"
            "extendedKeyUsage = critical,codeSigning\n"
        )
        key, certificate, p12 = tmp / "key.pem", tmp / "cert.pem", tmp / "identity.p12"
        # /usr/bin/openssl is LibreSSL, whose PKCS#12 output `security` can read
        # (OpenSSL 3 from Homebrew needs `-legacy` for that).
        run(
            "/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
            "-config", config, "-keyout", key, "-out", certificate,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )  # fmt: skip
        run(
            "/usr/bin/openssl", "pkcs12", "-export", "-inkey", key, "-in", certificate,
            "-name", IDENTITY, "-out", p12, "-passout", Masked("pass:"),
        )  # fmt: skip

        if not KEYCHAIN.exists():
            run("security", "create-keychain", "-p", Masked(), KEYCHAIN)
        # No arguments after the path: never auto-lock.
        run("security", "set-keychain-settings", KEYCHAIN)
        run("security", "unlock-keychain", "-p", Masked(), KEYCHAIN)
        run(
            "security", "import", p12, "-k", KEYCHAIN, "-P", Masked(),
            "-T", "/usr/bin/codesign",
        )  # fmt: skip
        # Lets codesign use the private key without a confirmation dialog.
        run(
            "security", "set-key-partition-list", "-S", "apple-tool:,apple:", "-s",
            "-k", Masked(), KEYCHAIN,
            stdout=subprocess.DEVNULL,
        )  # fmt: skip

    print(f"Created signing identity '{IDENTITY}' ({identity_hash()}) in {KEYCHAIN}")


def git_commit() -> str:
    """Short hash of HEAD, with -dirty when there are uncommitted changes."""

    def git(*arguments: str) -> subprocess.CompletedProcess[str]:
        # This checkout may belong to another account than the one building
        # (a shared directory, a container). Git then refuses to touch it
        # ("dubious ownership") unless told the directory is safe.
        return subprocess.run(
            ["git", "-c", f"safe.directory={ROOT}", *arguments],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )

    head = git("rev-parse", "--short", "HEAD")
    if head.returncode != 0:
        print(
            f"warning: git could not report the commit: {head.stderr.strip()}",
            file=sys.stderr,
        )
        return "unknown"
    status = git("status", "--porcelain")
    dirty = status.returncode == 0 and bool(status.stdout.strip())
    return f"{head.stdout.strip()}-dirty" if dirty else head.stdout.strip()


def bundle(arguments: argparse.Namespace) -> None:
    build_bundle(ad_hoc=arguments.ad_hoc, debug=arguments.debug)


def build_bundle(*, ad_hoc: bool, debug: bool) -> None:
    configuration = "debug" if debug else "release"
    swift("build", "-c", configuration, "--product", APP_NAME)
    binary_directory = subprocess.run(
        swift_command("build", "-c", configuration, "--show-bin-path"),
        cwd=ROOT, capture_output=True, text=True, check=True,
    ).stdout.strip().splitlines()[-1]  # fmt: skip
    binary = Path(binary_directory) / APP_NAME

    if BUNDLE.exists():
        shutil.rmtree(BUNDLE)
    macos = BUNDLE / "Contents" / "MacOS"
    macos.mkdir(parents=True)
    shutil.copy2(binary, macos / APP_NAME)
    with (ROOT / "Resources" / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    info["PoltergeistCommit"] = git_commit()
    with (BUNDLE / "Contents" / "Info.plist").open("wb") as file:
        plistlib.dump(info, file)
    resources = BUNDLE / "Contents" / "Resources"
    resources.mkdir()
    shutil.copy2(ICON, resources / ICON.name)

    sign(BUNDLE, ad_hoc=ad_hoc, debuggable=debug)
    print(f"Built {BUNDLE} ({configuration})")


def sign(bundle_path: Path, *, ad_hoc: bool, debuggable: bool) -> None:
    if not ad_hoc and identity_hash() is None:
        # An ad-hoc signature is different for every build, and macOS ties the
        # permission to control other apps to the signature: the switch in System
        # Settings stays on, but no longer applies to the new build. So never
        # fall back to ad hoc silently; create the identity instead.
        print(
            f"No signing identity for {os.environ.get('USER', 'this user')} yet; creating one."
        )
        setup_signing(argparse.Namespace())
    fingerprint = None if ad_hoc else identity_hash()
    with tempfile.TemporaryDirectory() as directory:
        options: list[str | Path] = [
            "--identifier",
            BUNDLE_IDENTIFIER,
            *HARDENED_RUNTIME,
        ]
        if debuggable:
            entitlements = Path(directory) / "debug.entitlements"
            with entitlements.open("wb") as file:
                plistlib.dump(DEBUG_ENTITLEMENTS, file)
            options += ["--entitlements", entitlements]
        if fingerprint is None:
            run("codesign", "--force", "--sign", "-", *options, bundle_path)
        else:
            run("security", "unlock-keychain", "-p", Masked(), KEYCHAIN)
            run(
                "codesign", "--force", "--sign", fingerprint, "--keychain", KEYCHAIN,
                "--timestamp=none", *options, bundle_path,
            )  # fmt: skip
    run("codesign", "--verify", "--strict", bundle_path)


def install(arguments: argparse.Namespace) -> None:
    build_bundle(ad_hoc=arguments.ad_hoc, debug=arguments.debug)
    destination = Path(arguments.destination) / BUNDLE.name
    # Only now that the build succeeded: quit a running copy, because
    # replacing a running app's binary is unreliable. pkill exits 0 if it
    # found one.
    was_running = subprocess.run(["pkill", "-x", APP_NAME], check=False).returncode == 0
    if was_running:
        # It ends its gesture and runs the end commands before it goes, which
        # can take a few seconds. Starting the new copy before then would only
        # wake the old one, or be refused as a second copy.
        deadline = time.monotonic() + QUIT_TIMEOUT
        still_running = ["pgrep", "-x", APP_NAME]
        while (
            subprocess.run(still_running, check=False, capture_output=True).returncode
            == 0
        ):
            if time.monotonic() > deadline:
                sys.exit(
                    f"{APP_NAME} is still running {QUIT_TIMEOUT} s after being asked to quit. "
                    "Nothing was installed; quit it and run install again."
                )
            time.sleep(0.1)
    if destination.exists():
        shutil.rmtree(destination)
    # ditto preserves the code signature's extended attributes.
    run("ditto", BUNDLE, destination)
    if was_running:
        # Put back what we took away.
        run("open", destination)
        print(f"Installed {destination} and started it again")
    else:
        print(f"Installed {destination} — start it with: open {destination}")
    print(
        "If System Settings shows Poltergeist as allowed but the app says it needs permission, the "
        "entry may belong to an older signature: remove Poltergeist from the list with -, then "
        f"add it again (or `tccutil reset Accessibility {BUNDLE_IDENTIFIER}`). The inspector's "
        "Copy ▸ Copy Settings shows what macOS answers."
    )


def render(arguments: argparse.Namespace) -> None:
    """Draw the settings and inspector windows into PNG files.

    For checking layout changes without a screen. Uses the preferences of the
    account it runs under. A debug build: it compiles faster, and lays out
    the same.
    """
    build_bundle(ad_hoc=False, debug=True)
    directory = Path(arguments.directory).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    run(BUNDLE / "Contents" / "MacOS" / APP_NAME, "--render-ui", directory, timeout=60)


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("test", help="run the unit tests").set_defaults(function=test)
    commands.add_parser("check", help="lint, type-check and test").set_defaults(
        function=check
    )
    commands.add_parser(
        "lint", help="format check, lint and the project's rules"
    ).set_defaults(function=lambda _: lint())
    commands.add_parser(
        "check-scripts", help="type-check and test the scripts"
    ).set_defaults(function=check_scripts)
    commands.add_parser(
        "build-tests", help="build the unit tests without running them"
    ).set_defaults(function=build_tests)
    commands.add_parser("icon", help="regenerate the app icon").set_defaults(
        function=icon
    )
    commands.add_parser("format", help="format Swift and Python sources").set_defaults(
        function=format_sources
    )
    sub_parser = commands.add_parser(
        "render", help="draw the app's windows into PNG files"
    )
    sub_parser.add_argument("directory", help="where to write the PNG files")
    sub_parser.set_defaults(function=render)
    commands.add_parser(
        "setup-signing", help="create the local code signing identity"
    ).set_defaults(function=setup_signing)
    building = argparse.ArgumentParser(add_help=False)
    building.add_argument(
        "--ad-hoc",
        action="store_true",
        help="sign ad hoc instead of with the local identity",
    )
    building.add_argument(
        "--debug",
        action="store_true",
        help="debug build that a debugger may attach to (Xcode, lldb, Instruments)",
    )
    commands.add_parser(
        "bundle", parents=[building], help="build and sign build/Poltergeist.app"
    ).set_defaults(function=bundle)
    sub_parser = commands.add_parser(
        "install", parents=[building], help="bundle, then copy the app into place"
    )
    sub_parser.add_argument(
        "--destination", default="/Applications", help="directory to install into"
    )
    sub_parser.set_defaults(function=install)
    commands.add_parser(
        "pre-commit", help="the pre-commit hook: formatting, lint and rules"
    ).set_defaults(function=pre_commit)
    sub_parser = commands.add_parser(
        "commit-msg", help="the commit-msg hook: a Conventional Commit"
    )
    sub_parser.add_argument("file", help="the file git wrote the message to")
    sub_parser.set_defaults(function=commit_msg)
    commands.add_parser(
        "pr-title", help="for CI: $PR_TITLE is a Conventional Commit"
    ).set_defaults(function=pr_title)

    arguments = parser.parse_args()
    use_project_hooks()
    try:
        arguments.function(arguments)
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode or 1)


if __name__ == "__main__":
    main()
