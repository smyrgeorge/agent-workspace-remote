# Contributing to Agent workspace remote

## Before contributing

When submitting a PR, please keep the checkboxes from the [PR template](.github/PULL_REQUEST_TEMPLATE.md) and check
them off as applicable.

Before implementing a new feature, please **file a [feature request](https://github.com/smyrgeorge/agent-workspace-remote/issues/new/choose)
first** to discuss the proposal: the problem, the solution you have in mind, and whether it changes how a project's
machines or jobs work today. This helps ensure alignment with the project's direction and prevents unnecessary work.

As the maintainer, I must be mindful of every feature I accept, since I inherit the code to maintain it. Some features
are better suited elsewhere: in [Agent workspace](https://github.com/smyrgeorge/agent-workspace) itself, when it's
about the crew rather than remote machines, or in a package of your own. I'll gladly link to it.

## Getting set up

You need Emacs 29.1 or later and `git`. The tests of what runs on a machine need Docker, `rsync` and `ssh`, and
`make melpazoid` needs Docker and python3.

```sh
make deps      # clone the dependencies into .deps/ (Agent workspace, Agent UI, agent-shell, acp, shell-maker, vui, ...)
make compile   # byte-compile every file in an Emacs of its own, the tests too, warnings as errors
make lint      # package-lint and checkdoc
make test      # the unit tests, in emacs -Q --batch
make melpazoid # the checks MELPA's reviewers run (Docker; Agent UI and Agent workspace installed first)
```

To work against your own checkouts of Agent workspace and Agent UI, set `AGENT_WORKSPACE` and `AGENT_UI`:
`make AGENT_WORKSPACE=~/dev/agent-workspace AGENT_UI=~/dev/agent-ui test`. To use your own checkouts of the other
dependencies, override `DEPS`.

## Style (or personal preference TBH)

There are lots of ways to accomplish things in Emacs Lisp. Some of the following are merely preferences, but as the
maintainer, it really simplifies things for me when the code base does each thing one way.

### Records are plists

What the package keeps (a machine, a job) is a plist. Please stick with plists and `plist-get` for new records, rather
than alists or new structs. Agent workspace's agents are its structs: read them with its accessors
(`agent-workspace-agent-name`).

### Use `:kebab-case` keywords

The package's own keys are `:kebab-case` keywords. The names in a project's `crew.json` (`max_jobs`) stay as they are
where they're read, and nowhere else.

### cl-lib, seq.el and subr-x, and no new dependencies

The code base uses `cl-lib`, `seq.el` and `subr-x`.

Please don't add a dependency. `Package-Requires` is Emacs 29.1 and Agent workspace, and every user installs what's
listed there. What only some users have is used when it's there and never required: `(require 'FEATURE nil t)`,
`fboundp` checks, and `declare-function`. If you think a new dependency is worth it, say so in an issue first.

### Flatten `when`/`if`/`let` blocks

Overall, try to flatten things. Look out for unnecessarily nested blocks and flatten them if possible. LLMs are
especially generous with nesting. For example, prefer `when-let*` over nested `let` + `when` to reduce indentation and
improve readability.

```elisp
;; Avoid
(let ((host (plist-get machine :host)))
  (when host
    (agent-workspace-remote--connect host)))

;; Prefer (flatten let + when into when-let*)
(when-let* ((host (plist-get machine :host)))
  (agent-workspace-remote--connect host))
```

Similarly, flatten `when-let*` + a nested `when` or `unless` by using boolean guard clauses as bindings in `when-let*`.

```elisp
;; Avoid
(when-let* ((output (plist-get job :output)))
  (unless (string-empty-p output)
    (insert output)))

;; Prefer (use a boolean binding as a guard clause)
(when-let* ((output (plist-get job :output))
            ((not (string-empty-p output))))
  (insert output))
```

### Prefer `let` over `let*`

Only use `let*` when bindings depend on each other. LLMs tend to default to `let*` even when there are no dependencies
between bindings.

For conditional bindings, use `when-let*` and `if-let*`. The non-star `when-let` and `if-let` are obsolete as of
Emacs 31.1, and CI byte-compiles on 31.1 with warnings as errors.

### Avoid unnecessary `let`/local variables

Prefer inlining single-use expressions rather than binding them in a `let`, unless the binding significantly improves
readability. LLMs tend to introduce local variables for something like a struct's accessor or `plist-get` (the
equivalent of saving `foo.someField` to a local variable in other languages).

### Prefer `when`/`unless` over single-branch `if`

Use `when` or `unless` instead of `if` when there's only one branch.

### Errors say what's wrong and what to do

Signal them with `user-error`, saying what's wrong and what would be right. Don't silence errors with
`ignore-errors`. Check for the failure first, catch only the error you expect with `condition-case`, or demote it with
a message saying what failed. A machine that can't be reached is named in the error, and never retried in a tight
loop.

### No real machine in the repository

The repository is public. No real host name, address, user name or key is in the code, the docs, the tests or a commit
message: examples use made-up ones, such as `buildbox`.

### Names

Public names start with `agent-workspace-remote-`, internal ones with `agent-workspace-remote--`. Hook functions
end in `-h` and advice in `-a`.

Public functions and hooks are documented in `docs/lisp.md` (there are none yet: the first one adds the page), and
users' configurations call them. Treat their names and arguments as an API: don't rename them or change their arguments
in passing.

### Agent workspace's and Agent UI's public functions only

Agent workspace remote uses Agent workspace and Agent UI only through their public functions: none of their
`agent-workspace--` or `agent-ui--` ones. When they lack what you need, propose a public function there first. CI runs
against their latest commits, so it notices when they change.

### Avoid premature customization

Don't add a `defcustom` for a new feature right away. Start with opinionated defaults and let the feature settle before
opening it up for customization. Every `defcustom` becomes public API to maintain. When one is warranted, add it to
`docs/customization.md`, which lists every option (there are none yet: the first one adds the page).

### Docstrings: checkdoc-clean, with examples

`make checkdoc` must pass on Emacs 29 and 30, whose checkdoc wants docstring lines within 80 columns and a first line
that's a complete sentence. They measure a line as it is in the file, an escaped quote (`\"`) counting 2. Emacs 31's
checkdoc doesn't measure lines, so `make checkdoc` measures them there as 29 and 30 do.

Include concrete examples in docstrings, so readers can understand a function without reading its implementation.

### Comments say why; no LLM-generated comments or emojis

A comment says why the code is the way it is, not what the next line does. Remove comments obviously written by an
LLM (such as ones referencing "previous code" or restating the obvious). Avoid emojis in code.

### File headers

A new file of the package starts with the same header as the others: its name and summary with
`lexical-binding: t`, the copyright, `Author:`, `Assisted-by: TOOL:MODEL` when an AI tool helped write it, `URL:`, the
GPL notice, a `Commentary:` saying what the file is for, and the closing `provide` and `;;; FILE.el ends here`. A test
file has the shorter header the other tests have.

### Code/feature consistency

Please look for a similar feature in the code base and follow its pattern where possible.

### Keep PRs small and focused

Prefer smaller PRs whenever possible. They're easier to review and less likely to introduce issues. If a change can be
split into independent steps, submit them as separate PRs.

Don't include unrelated changes (whitespace, indentation, formatting) in your PR. If you'd like to do a cleanup, please
submit it as a separate PR.

Commit subjects name the area, then say what's true after the change, in one line, such as
`Machines: a changed entry asks for trust again`. Add the issue's number when there is one: `(#42)`.

## Code checks

Before submitting a PR, please run:

```sh
make compile   # byte-compile warnings are errors, for the package and its tests
make lint      # package-lint and checkdoc
make test
```

`make compile` runs `scripts/compile.sh`: each file in an Emacs of its own, `JOBS` at a time (default: the number of
CPUs; `JOBS=1`: one after the other). A file failing doesn't stop the others, and what it said is shown whole, under its
name. The old `.elc` are removed first and the new ones put in place at the end, so the result doesn't depend on the
order the files are compiled in.

CI runs the same on Emacs 29.1, 30.2, 31.1 and a snapshot, against Agent workspace's, Agent UI's and agent-shell's
latest commits, plus melpazoid. Code must work on Emacs 29.1, the oldest version supported: use nothing newer without a
fallback.

## Personally review your own code

If you're using LLM-assisted tools to write code, personally review the code yourself before submitting a PR. Make sure
you understand the code and are in a position to explain what it does and how it does it, and that you will personally
vouch for its quality.

## Tests

Every change comes with tests: a new feature, tests for it; a fix, a test that fails without it.

Tests live under the `tests` directory. Each package file has a test file of its own, `tests/X-tests.el` for `X.el`
(`tests/agent-workspace-remote-FILE-tests.el`), and a test checks that none is missing. A test is named
`agent-workspace-remote-FILE/what-it-checks`:

```sh
ls tests/*-tests.el
```

`tests/agent-workspace-remote-test-helper.el` is loaded first. It gives each run a temp folder of its own, and loads
the package with Agent workspace under it. No test connects to a real machine, nor reads or changes your
`~/.ssh`.

### The tests' machine

What runs on a remote machine is tested on a Docker container: a small Linux with an SSH server, `rsync`, git
and bash (`tests/machine/Dockerfile`), reached over SSH alone, as a real one would be. A test asks for it with
`(agent-workspace-remote-test-machine)`, from `tests/agent-workspace-remote-test-machine.el`; one that stops its machine
starts its own.

- Its port is open on `127.0.0.1` only. Each has a key and an SSH configuration of its own, in the run's temp folder.
- The commands' SSH connections have their sockets in the test Emacs's own folder in `/tmp`, and are closed as it exits.
- The checkouts that a test sends, and the runs on them, are in `tests/agent-workspace-remote-test-run.el`.
- The project they run for takes many jobs at once: a test of `max_jobs` lists its machines in one of its own.
- Jobs of several processes, which of them are left, and a machine whose network is cut are in
  `tests/agent-workspace-remote-test-jobs.el`. Programs talked to there are in
  `tests/agent-workspace-remote-test-agent.el`. Worktrees sent there and brought back, and how both sides are, in
  `tests/agent-workspace-remote-test-worktree.el`. A machine whose accounts share one limit, in
  `tests/agent-workspace-remote-test-shared.el`.
- The container, the key and the configuration go as the tests end, passed or failed. The image
  (`agent-workspace-remote-tests`) stays, for the next run: `docker rmi agent-workspace-remote-tests` removes it.
- Its base, `alpine:3`, comes from Docker Hub, or from another registry when that one refuses it.
- Without Docker, those tests are skipped, and the summary says why. `DOCKER` names another program, such as `podman`.

### The tests' Emacs

`bin/agent-workspace-remote` asks an Emacs which machine to use. In the tests it asks the one that runs them, on a
server socket of its own: `tests/agent-workspace-remote-test-emacs.el` starts it, runs the command while it answers, and
makes the projects that list machines.

## Running tests

```sh
make test          # every test, in emacs -Q --batch: a test file in an Emacs of its own, as many at once as CPUs
make test JOBS=1   # all in one Emacs, one file after the other
make test TEST_FILES="tests/agent-workspace-remote-test-helper.el tests/agent-workspace-remote-tests.el"   # one file's
```

`make test` runs `scripts/test.sh`: `JOBS` Emacs at a time (default: the number of CPUs), a test file each, with a
temp folder of its own, the slowest first (their times kept from the last run in `.test-times`). It says each file's
result as it ends, then one summary of all: each unexpected result named with its file, after that file's log.

It keeps the tests out of reach of your Emacs server. Each test Emacs gets an `XDG_RUNTIME_DIR` and a `TMPDIR` of its
own (where Emacs puts its server's socket and `emacsclient` looks for it), and no `EMACS_SOCKET_NAME`. If your socket
was deleted or made anew during the run, the run fails and says so: `M-x server-start` makes it again.

Run the tests in batch, not in your own Emacs: the test helper points `user-emacs-directory` and
`temporary-file-directory` at a temp folder and sets git's global config to none, which you don't want in your
session.

## Documentation

The user's documentation is in [docs/](docs/) and the [README](README.md). Keep it in step with the code:

- What works now, and what's planned: the README's [Status](README.md#status).
- Installing it and setting it up: [docs/getting-started.md](docs/getting-started.md).
- Options: `docs/customization.md`. Public functions and hooks: `docs/lisp.md`. Each page comes with the first one.
