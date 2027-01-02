# Agent workspace remote

**Remote machines for a crew of coding agents.**

Agent workspace remote lets an [Agent workspace](https://github.com/smyrgeorge/agent-workspace) crew use other machines
over SSH: run its heavy jobs there, such as builds and test suites, and its agents. Emacs, the crew and its issues stay on
your computer.

It's an [extension of Agent workspace](https://github.com/smyrgeorge/agent-workspace#extensions): a package of its own,
built on Agent workspace's public functions and hooks alone
([its Emacs Lisp interface](https://github.com/smyrgeorge/agent-workspace/blob/main/docs/lisp.md)). Agent workspace
works the same without it.

## Status

It's being built. **What works now:** a shell command that runs a command on another machine, on a synced copy of a
folder ([Running a command on another machine](docs/run.md)). The project lists its machines, a job names a label, and
you're asked before a machine is first used ([A project's machines](docs/machines.md)):

```sh
bin/agent-workspace-remote run --on heavy -- make test
```

A machine runs one job at a time, or as many as its `max_jobs` says, whoever's they are. The others wait for a place, in
order ([How many jobs at once](docs/machines.md#how-many-jobs-at-once)). Its
`max_agents` limits its agents, apart from its jobs. On a machine with several accounts, its admin can have
[one limit for all its users](docs/machines.md#one-limit-for-all-the-users-of-a-machine).

Each folder has a copy of its own on a machine, one job at a time in it, and `--get` brings files back from it. A job
goes on when the connection drops, and stops on the machine when you interrupt it or it takes too long.

`bin/agent-workspace-remote check` says what a machine lacks before a job fails there
([Checking a machine](docs/machines.md#checking-a-machine)).

In the crew's app, `H` opens [the machines' pane](docs/machines-pane.md): the processors' use, memory, disk, jobs and
agents of each machine, and of your own computer. You read a job's output there, and cancel it.

A crew's flow runs a merge's suite, or a step's command, on a machine with `runs-on: heavy` in its file
([A crew's flows on another machine](docs/flows.md)).

An agent whose role has `runs-on: heavy` works on a machine. Its worktree goes there before each of its turns, and its
work is back here once the turn is over. A command that it leaves running there keeps it waiting, as here, and its work
comes back once it's over ([A crew's agents on another machine](docs/crew-agents.md)). So do its worktrees of its role's
[other repositories](docs/crew-agents.md#its-roles-other-repositories).

Work that a lost connection left on the machine comes back before the agent starts again, or you bring it back or give it
up yourself ([If the connection is lost](docs/crew-agents.md#if-the-connection-is-lost)).

A program that's talked to, as a coding agent is, runs on a machine with its input and output here, through a dropped
connection ([Running an agent on another machine](docs/agent.md)). There, `agent-workspace`, `bd` and `agent-ui` run on
your computer, if they're what an agent may ask for ([The crew's commands on another machine](docs/crew-commands.md)).

A worktree goes to a machine with its branch, its commits and its uncommitted changes, in a clone there where git works,
and what changed there comes back the same way ([An agent's worktree on another machine](docs/worktree.md)).

## Requirements

- Emacs 29.1 or later.
- [Agent workspace](https://github.com/smyrgeorge/agent-workspace) and [Agent UI](https://github.com/smyrgeorge/agent-ui),
  not on MELPA yet: install them from GitHub first.
- For the command: your Emacs with its server running (`M-x server-start`), bash, `git`, `rsync` and `ssh` here, `sh`,
  `rsync` and `ps` on the machine, `git` for a worktree there, and an agent's own program, signed in, for an agent.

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
 '(agent-workspace-remote :host github :repo "smyrgeorge/agent-workspace-remote"
                          :files (:defaults "bin")))
```

With Doom Emacs, in `packages.el`:

```elisp
(package! agent-workspace-remote
  :recipe (:host github :repo "smyrgeorge/agent-workspace-remote" :files (:defaults "bin")))
```

Agent workspace and Agent UI need recipes of their own: see [Agent workspace's install](https://github.com/smyrgeorge/agent-workspace#install).

## Setup

```elisp
(require 'agent-workspace-remote)
```

The command, `bin/agent-workspace-remote`, asks this Emacs which machine to use: [list the project's
machines](docs/machines.md), then trust each with `M-x agent-workspace-remote-trust`.

## Documentation

- [Getting started](docs/getting-started.md)
- [A project's machines](docs/machines.md)
- [The machines' pane](docs/machines-pane.md)
- [Running a command on another machine](docs/run.md)
- [Running an agent on another machine](docs/agent.md)
- [The crew's commands on another machine](docs/crew-commands.md)
- [An agent's worktree on another machine](docs/worktree.md)
- [A crew's flows on another machine](docs/flows.md)

## Development

```sh
make deps        # clone the dependencies into .deps/
make compile     # byte-compile, warnings as errors, several files at once (JOBS=1: one by one)
make lint        # package-lint and checkdoc
make test        # the unit tests, in emacs -Q, a file per Emacs (JOBS=1: in one); some need Docker
make AGENT_WORKSPACE=~/dev/agent-workspace AGENT_UI=~/dev/agent-ui test   # against working copies of them
make melpazoid   # the checks MELPA's reviewers run (scripts/melpazoid.sh: Docker; Agent UI and Agent workspace installed first)
scripts/release.sh   # a release: agent-workspace-remote.el's version tagged (vX.Y.Z) and pushed, checked first
```

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
