# Agent workspace remote - Project Guidelines

Agent workspace remote is an Emacs Lisp package: remote machines, over SSH, for an
[Agent workspace](https://github.com/smyrgeorge/agent-workspace) crew's jobs and later its agents. It's being built: the
[README](README.md#status) says what works now. This file is for agents working **on** this repository.

## Communication norms

PR and issue conversations are human relationships. The maintainer prefers talking directly to humans.

When contributing:

- Write your own PR descriptions and issue comments. Don't have AI generate them.
- If you used AI to research something, summarize the findings in your own words and give your level of endorsement
  rather than pasting AI output verbatim. Concise, human-written summaries save the maintainer from having to parse
  lengthy generated text.
- Review all code in your PR yourself and vouch for its quality.

## Contributing

This is an Emacs Lisp project. See [CONTRIBUTING.md](CONTRIBUTING.md) for style guidelines, code checks, documentation
and testing. Please adhere to these guidelines.

In short, before a change is done:

- `make deps` once, then `make compile` (each file in an Emacs of its own, warnings are errors, the tests' too),
  `make lint` (package-lint and checkdoc) and `make test` all pass. CI runs them on Emacs 29.1, 30.2, 31.1 and a
  snapshot, against Agent workspace's, Agent UI's and agent-shell's latest commits, so use nothing newer than Emacs
  29.1 without a fallback. `make AGENT_WORKSPACE=~/dev/agent-workspace AGENT_UI=~/dev/agent-ui test` runs them against
  working copies of them.
- The change comes with tests. Each package file has a test file of its own, `tests/X-tests.el` for `X.el`: a new
  `agent-workspace-remote-FILE.el` comes with `tests/agent-workspace-remote-FILE-tests.el`. A test checks that none is
  missing. A fix comes with a test that fails without it.
- No test connects to a real machine, nor reads or changes the user's `~/.ssh`. The tests' machine is a Docker container
  (`tests/agent-workspace-remote-test-machine.el`); without Docker, its tests are skipped.
- Tests run with `make test`, in `emacs -Q --batch`. Don't load the test files into a running Emacs: the test helper
  points `user-emacs-directory` at a temp folder and empties git's global config.
- A change to what users do, see or set updates [docs/](docs/) with it, and the README's [Status](README.md#status).
- Records are plists (`plist-get`).
- Agent workspace and Agent UI are used only through their public functions, never an `agent-workspace--` or
  `agent-ui--` one. What's missing there is proposed there first.
- This repository is public: no real host name, address or user name in the code, the docs, the tests or a commit.
  Examples use made-up ones (`buildbox`).
- Nothing here is made for one project: what a project needs on a machine is in that project's settings.
- A new file starts with the header the others have, with `;; Assisted-by: TOOL:MODEL` under its Author line when an
  AI tool helped write it.
