# An agent's worktree on another machine

```sh
cd ~/projects/app-fix
agent-workspace-remote send --on heavy    # the machine has the files from now on
agent-workspace-remote bring              # what changed there is here
agent-workspace-remote give-up            # or: what changed there doesn't count
```

`send` makes this folder's git worktree the same on a machine, in a clone of its project, so that `git status`, `git diff`
and `git commit` work there. It prints where: `buildbox:/home/me/.cache/...`. `bring` brings back what changed there.

For [a crew's agents](crew-agents.md) both run by themselves, around each turn.

| Option | What it does |
|---|---|
| `--on LABEL` | `send`: the first of [the project's machines](machines.md) with the label that's reached. While a machine has the files, it's that one, whatever the label. |
| `--machine NAME` | `send`: that machine, instead of `--on`. |
| `--folder DIR` | The worktree. Default: the current folder's. All of it goes, from its top. |
| `--send PATH` | `send`: an ignored file or folder to send too, as for [a job](run.md#the-files-it-sends). Repeatable. |
| `--bring` | `send`: bring back first what's on the machine, instead of being refused. |
| `--project DIR` | The project whose machines count. Default: the folder's. |
| `--others DIR` | Each git worktree in the folder DIR too, after this one, of whatever repository: an agent's of its role's [other repositories](crew-agents.md#its-roles-other-repositories). One that fails is named, and the others are synced all the same. For `give-up` too. |

- **Your Emacs runs,** as for [`run`](run.md): it reads the project's list, and asks you [whether you trust the
  machine](machines.md#trusting-a-machine).
- **What it needs:** `git`, `rsync` and `ssh` here, `sh`, `git`, `rsync` and `ps` on the machine. Add `git` to the
  project's [`needs`](machines.md#the-list) for `check` to look for it.
- **No GitHub between them:** the commits go from one machine to the other, over
  [the shared SSH connection](run.md#the-connection).

## What travels

| | There, with `send` | Back, with `bring` |
|---|---|---|
| The branch, and its commits | Yes. One made anew there (an amend, a rebase) too. | Yes, that branch alone. |
| What's staged, uncommitted changes, new files, deletions, executable bits, links | Yes | Yes |
| The project's main branch, the one its main checkout is on | Yes, to compare with | No |
| What git ignores | Only what `--send` and the project's `send` name | No |
| Tags, other branches, stashes, hooks, git's settings | No | No |
| A submodule's files, another repository in the folder | No. The second is said. | No. The second is said. |

- **git ignores the same files there:** your own ignore file and `.git/info/exclude` count there too.
- **Commits made there** have your `user.name` and `user.email`.
- **What a build made there stays,** as long as git ignores it.
- **A merge or a rebase under way** isn't sent, nor brought back: end it first, on the side it's on.
- **On another branch there** than the one that was sent, nothing is brought back: switch to that one there first.

## One side has the files

Work on one side at a time: there after `send`, here after `bring`. Neither of the two writes over work. When there's
some, it changes nothing on either side, says which files, and ends with 1:

```
agent-workspace-remote: changed in /home/me/projects/app-fix since it was sent to buildbox:
  src/main.c
agent-workspace-remote: nothing was changed. The work on buildbox waits there, in ~/.cache/agent-workspace-remote/clones/.../files: undo or stash what changed here, then bring it back.
```

- **Changed here since the send,** any file, commit, branch or what's staged: `bring` is refused. Undo it, or `git stash`
  it, bring the work back, then `git stash pop`.
- **Work there that isn't back:** `send` is refused. Bring it back first. That's so for what a command left running there
  changed after `bring`, too.
- **Both:** `bring` first, as above, then `send`.
- **Changed here while `bring` runs:** it looks again before it changes the first file, and is refused the same way.
- **Another machine** gets the files only once they're back from the one that has them, or were given up.
- **The worktree here moved, or its branch renamed,** while a machine has the files: `bring` still finds them.
- **Work that came late on a machine you've left,** from a command that still ran there once another machine had the
  files: `bring` can't bring it back, and `send` to that machine is refused, naming its files. Copy what you need of them
  from there, then remove the folder it names: the next `send` makes it anew.

### Giving up what's there

`give-up` says that the files here are the ones that count, so that `send` isn't refused any more. It's for a machine
that's gone for good, or work there that you don't want.

- **Nothing there is deleted by it.** The next `send` to that machine writes over the work. Until then `bring` still
  brings it back, as long as no other machine got the files.
- **It lasts until that next `send`,** whatever other machines do meanwhile. Work can be given up on several.
- **The machine needn't be reached,** nor be in the project's list any more. One that couldn't be told says that its
  worktree has work that isn't back until the next `send`, to another worktree that goes on the same branch too: run
  `give-up` again once it's reached. That tells each machine whose work you gave up. But while another machine has the
  files, it gives up what's there instead: `bring` them back first.
- **Files that a `bring` cut off** had put here already stay: see `git status`.

## A sync that's cut off

Run it again. The side that had the files is as it was, whatever cut it: Ctrl-C, a lost connection, a killed command, a
computer switched off.

- **`send`:** nothing here changes, at any time. The worktree there may be half made: don't work in it until `send` has
  ended. What was done in it all the same isn't lost: the next `send` keeps it in a commit there, and says which. So
  does the one that removes it, once the worktree here is gone.
- **`bring`:** nothing there changes. Here, all of it comes to a folder of git's first, then each file takes its place in
  one step. Cut off between two of them, `send` is refused until `bring` has ended.
- **One at a time** for a worktree. Those of other worktrees run meanwhile, of the same project too.

## What isn't brought back

An agent runs code on the machine, so what comes from there is checked:

- **A link that leads out of the folder,** in a commit too: the commit comes, and the link shows as deleted here.
- **A `.git`,** anywhere. git refuses a commit with one, and then nothing is brought back.
- **A file whose name one here has that git ignores,** such as your `.env`: yours stays.
- **Nothing is written** through a link here, or outside the folder.

What's left out is said, and stays there through the next `send`, staged or not. If you change that file here, yours
goes there in its place.

## Where it is there

In `~/.cache/agent-workspace-remote/clones/` on the machine: a clone for each repository of each computer, and in it a
worktree for each of its worktrees that went there. A job's [copy](run.md#the-folders-copy) of the same folder is apart
from it.

- **Once the worktree here is gone,** the next `send` or job to that machine removes its worktree there. One with work
  that isn't back is kept, and said. Of one that's only half made, what's in it is kept in a commit in the clone. The
  clone goes once the project itself is gone.
- **[`machines --copies`](machines.md#the-copies-on-them)** lists them, with their size.

## Exit status

| Status | Meaning |
|---|---|
| 0 | Done, or there was nothing to bring back. |
| 1 | Refused, as above: nothing was changed. |
| 125 | It failed: a wrong use, no Emacs, no machine reached or trusted, the connection lost. Run it again. |
| 130 | You interrupted it. Run it again. |
