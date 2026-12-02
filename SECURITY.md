# Security policy

Poltergeist is built from source, and security fixes go on `main` only.
Earlier versions are not patched: backporting isn't sustainable for a project
that people contribute to in their spare time. To get a fix, pull `main` and
install again.

What a gesture's commands are allowed to do, and why, is described under
[Commands](README.md#what-a-command-is-allowed-to-do) in the README. That is
how the app is meant to work, not a vulnerability.

## Reporting a vulnerability

Report it privately, not in a public issue:
[report a vulnerability](https://github.com/mattias-arrelid/poltergeist/security/advisories/new)
on GitHub. Say what is affected, how to reproduce it and what it lets someone
do. You will get an answer when there is time, and a fix on `main` with
credit unless you'd rather not have it.

Remove anything you would not want public first, as for any report:
passwords, keys, window titles, the commands you have set up, and logs that
carry them.
