# The crew's commands on another machine

An agent that [runs on another machine](agent.md) types `agent-workspace`, `bd` and `agent-ui` there as it would on your
computer. Each command runs on your computer, where the crew, its issues and Emacs are, and its output and exit status
go back to the agent.

A machine isn't your computer: anything that runs there can send a request. So only what's listed here runs. The rest is
refused with a message, its exit status 125, and nothing runs.

- **Nothing to set up:** the three commands are first in the agent's `PATH` there. They come with
  `agent-workspace-remote agent`, and work for that agent alone.
- **The connection is the agent's own.** The machine can't connect to your computer.
- **On your computer** a command runs in the agent's worktree, with the agent's environment. Emacs knows whose it is, as
  if the agent had typed it there.
- **If the connection drops,** the command waits. It's answered once the connection is back, and runs once.

## What an agent may ask for

### agent-workspace

| Operation | What it takes |
|---|---|
| `finish [ID]` | `--outcome`, `--to`, `--notes`, `--notes-file`, `--filed` |
| `take ID` | |
| `repository NAME` | |
| `send TEXT` | `--to`, `--steer` |
| `status` | |
| `flows [NAME]` | |

**`finish` brings the agent's work back first:** its commits and its uncommitted changes, as
[`bring`](worktree.md) does, those in its role's [other repositories](crew-agents.md#its-roles-other-repositories) too.
If they can't be brought back, `finish` doesn't run, and says why. It's refused while one of them has changes that
aren't committed, and names it, as on your computer.

**`repository` sends the worktree it makes** before it ends: the agent goes on in it at once. If it can't be sent, the
command says so and ends with 125. Run it again, or go on: it's sent before the agent's next turn. Work done meanwhile
in a worktree that's only half there doesn't come back, and `finish` is refused for it: run `repository` again, which
[keeps that work in a commit](worktree.md#a-sync-thats-cut-off) on the machine and names it. The agent's next turn does
too, and the worktree here stays until then, though the issue was handed back.

**In what these operations say,** the agent's worktrees are at their paths on the machine.

### bd

- **Reading:** `show`, `list`, `search`, `query`, `ready`, `blocked`, `children`, `count`, `stale`, `status`,
  `statuses`, `types`, `history`, `comments`, `graph`, `graph check`, `lint`, `epic status`, `label list`,
  `label list-all`.
- **Creating and changing an issue:** `create`, `update`, `comment`, `comments add`, `note`, `priority`.
- **Its links:** `link`, `dep add`, `dep remove`, `dep relate`, `dep unrelate`, `dep list`, `dep tree`, `dep cycles`.
- **For a lead's agent only,** as on your computer: `close`, `reopen`, `assign`, `label add`, `label remove`, `defer`,
  `undefer`; all of `bd label`; `update` with `--status`, `--assignee`, `--add-label`, `--remove-label`, `--set-labels`,
  `--claim` or `--defer`; `ready --claim`.

Their options are those of bd 1.4, without the ones that:

- read or write a file on your computer (`--file`, `--graph`, `--metadata`, `--reason-file`, `--cpu-profile`,
  `--mem-profile`);
- choose another database or folder (`--db`, `-C`, `--repo`);
- say who the agent is (`--actor`);
- never end (`--watch`).

### agent-ui

`show`, `update`, `append`, `remove`, `clear`, `title`, `list`, `get`, `types`, `batch`, `render`, with `--canvas`.

- **No `source`,** in any component, however deep: it runs a command in your Emacs.
- **A file must be in the agent's worktree on your computer:** in `file`, `dir`, `files` and a `diff`'s names. That's
  the file as it's here: one the agent just made there is here only once it was brought back.
- **A `url`** must start with `http://` or `https://`.
- The names `source`, `file`, `dir`, `files`, `diff` and `url` count anywhere in the JSON, a table's rows too.

## What the agent's role is denied

The role's `deny` rules hold here too, for what a script there runs as well. A rule for one option (`Bash(bd update *
--status*)`) holds wherever the option is, by its long name or its short one.

An option's value that looks like an option (`--title --x`) is refused, as it could be read two ways: write
`--title=--x`.

## Files

- **`--body-file`, `--design-file` and `finish --notes-file`** read a file on the machine: its content is sent.
- **`-`** is the command's input, a here-document for example.
- A path of the machine's is never opened on your computer.
- A request has 8 MB at most.

## The skills

The skills of Agent workspace and Agent UI, and the docs they name, are on the machine too, sent as the agent starts:
`~/.cache/agent-workspace-remote/agents/packages/`, a folder for each, `NAME-ID`, with `skills/`, `docs/` and `bin/`.
Images aren't sent. If they can't be sent, it's said, and the agent runs without them.

## If a command isn't found, or is another one

A shell that the agent starts there may set `PATH` anew, a login shell above all, and then find a `bd` of the machine's
first, or none. The commands are also at the full paths above, in each package's `bin/`; for `bd`,
`~/.cache/agent-workspace-remote/agents/runs/$AGENT_WORKSPACE_REMOTE_JOB/bin/bd`.
