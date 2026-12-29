# Getting started

Agent workspace remote is being built. It can be installed and loaded, and does nothing yet
([what's planned](../README.md#status)).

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
 '(agent-workspace-remote :host github :repo "smyrgeorge/agent-workspace-remote"))
```

With Doom Emacs, in `packages.el`:

```elisp
(package! agent-workspace-remote
  :recipe (:host github :repo "smyrgeorge/agent-workspace-remote"))
```

## Loading it

```elisp
(require 'agent-workspace-remote)
```

This loads Agent workspace too, and changes nothing else.
