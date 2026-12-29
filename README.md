# Agent workspace remote

**Remote machines for a crew of coding agents.**

Agent workspace remote is to let an [Agent workspace](https://github.com/smyrgeorge/agent-workspace) crew use other
machines over SSH: run its heavy jobs there, such as builds and test suites, and later its agents. Emacs, the crew and
its issues stay on your computer.

It's an [extension of Agent workspace](https://github.com/smyrgeorge/agent-workspace#extensions): a package of its own,
built on Agent workspace's public functions and hooks alone
([its Emacs Lisp interface](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/lisp.md)). Agent workspace
works the same without it.

## Status

It's being built. **What works now:** the package installs and loads, with its customization group. It connects to
nothing and runs nothing yet.

**Planned,** in this order:

1. A command that runs a job on another machine, on a synced copy of a folder.
2. A project's list of machines, each trusted by you before its first use, and a check of what a machine lacks.
3. Jobs that survive a dropped connection, and stop on the machine when you cancel them.
4. A crew's flows running their steps on a machine.
5. Agents working on a machine.

## Requirements

- Emacs 29.1 or later.
- [Agent workspace](https://github.com/smyrgeorge/agent-workspace) and [Agent UI](https://github.com/smyrgeorge/agent-ui),
  not on MELPA yet: install them from GitHub first.

## Install

Agent workspace remote, Agent workspace and Agent UI aren't on MELPA yet. Install them from GitHub.

With `package-vc` (Emacs 29+):

```elisp
(package-vc-install "https://github.com/smyrgeorge/agent-ui")
(package-vc-install "https://github.com/smyrgeorge/agent-workspace")
(package-vc-install "https://github.com/smyrgeorge/agent-workspace-remote")
```

With `use-package` (Emacs 30+):

```elisp
(use-package agent-workspace-remote
  :vc (:url "https://github.com/smyrgeorge/agent-workspace-remote" :rev :newest))
```

With [straight.el](https://github.com/radian-software/straight.el):

```elisp
(straight-use-package
 '(agent-workspace-remote :host github :repo "smyrgeorge/agent-workspace-remote"))
```

With Doom Emacs, in `packages.el`:

```elisp
(package! agent-workspace-remote
  :recipe (:host github :repo "smyrgeorge/agent-workspace-remote"))
```

Agent workspace and Agent UI need recipes of their own: see [Agent workspace's install](https://github.com/smyrgeorge/agent-workspace#install).

## Setup

```elisp
(require 'agent-workspace-remote)
```

There's nothing to set up yet.

## Documentation

- [Getting started](docs/getting-started.md)

## Development

```sh
make deps        # clone the dependencies into .deps/
make compile     # byte-compile, warnings as errors, several files at once (JOBS=1: one by one)
make lint        # package-lint and checkdoc
make test        # the unit tests, in emacs -Q, a file per Emacs (JOBS=1: in one)
make AGENT_WORKSPACE=~/dev/agent-workspace AGENT_UI=~/dev/agent-ui test   # against working copies of them
make melpazoid   # the checks MELPA's reviewers run (scripts/melpazoid.sh: Docker; Agent UI and Agent workspace installed first)
scripts/release.sh   # a release: agent-workspace-remote.el's version tagged (vX.Y.Z) and pushed, checked first
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
