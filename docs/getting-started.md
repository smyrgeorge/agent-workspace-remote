# Getting started

Agent workspace remote is being built. For now it has a shell command, which runs a command on another machine, for a
crew's flow too, and a pane in the crew's app with what each machine is doing ([what's planned](../README.md#status)).

## Requirements

- Emacs 29.1 or later.
- [Agent workspace](https://github.com/smyrgeorge/agent-workspace), and [Agent UI](https://github.com/smyrgeorge/agent-ui)
  under it. Neither is on MELPA yet: install them from GitHub first ([Agent workspace's
  install](https://github.com/smyrgeorge/agent-workspace#install)).

## Installing

With `package-vc` (Emacs 29+), once Agent workspace and Agent UI are installed:

```elisp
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

## Loading it

```elisp
(require 'agent-workspace-remote)
```

This loads Agent workspace too, adds [the machines' pane](machines-pane.md) to its app, a bar on the stage, opened
with `H`, and has the `runs-on` of [a flow](flows.md) and of [a role](crew-agents.md) run by it. The shell command asks your Emacs which machine to use, so its
server has to run: `M-x server-start`, or `(server-start)` in your configuration.

## The command

1. List a machine in the project's `crew.json`: [A project's machines](machines.md).
2. In the project, run `M-x agent-workspace-remote-trust`, which shows you the machine and asks.
3. See what the machine lacks: `bin/agent-workspace-remote check`, in the package's folder
   ([Checking a machine](machines.md#checking-a-machine)).
4. Run a command there with `bin/agent-workspace-remote run`:
   [Running a command on another machine](run.md).
5. Press `H` in the crew's app to see the machine and the jobs on it: [The machines' pane](machines-pane.md).
6. Have a role's agents work there: [A crew's agents on another machine](crew-agents.md).
