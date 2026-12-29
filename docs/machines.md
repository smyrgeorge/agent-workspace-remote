# A project's machines

A project lists the machines its jobs may run on, each with labels. A job names a label, not a machine:

```sh
agent-workspace-remote run --on heavy -- make test
```

## The list

It's in the project's `crew.json`, in Agent workspace's settings for other packages:

```json
{
  "version": 2,
  "agents": [],
  "settings": {
    "remote": {
      "machines": {
        "buildbox": {"host": "buildbox", "labels": ["linux", "heavy"], "max_jobs": 1, "timeout_minutes": 30},
        "farm": {"host": "farm", "labels": ["heavy"]}
      }
    }
  }
}
```

In a project that has the file already, add only `"settings"`: `"agents"` is its crew, and the file isn't read without
it.

| Key | What it is |
|---|---|
| `host` | The machine, as `ssh HOST` takes it. Required. Use an alias of your `~/.ssh/config`, so that no address or user name is in a committed file. |
| `labels` | What a job can ask for. Without any, no job gets the machine. |
| `max_jobs` | How many jobs it takes at once. Checked, but not used yet. |
| `timeout_minutes` | How long a job may take there. Checked, but not used yet. |

- **Two files:** `.agent-workspace/crew.json` is the project's, committed. `.agent-shell/agent-workspace/crew.json` is
  yours alone. A `machines` there takes the place of the whole committed list.
- **A change counts at once,** in either file.
- **Names and labels** are of letters, digits, `.`, `_` and `-`.
- **A wrong entry** (no `host`, an unknown key, `labels` that isn't a list) isn't used. `run` and `machines` say what's
  wrong with it. The other machines still work.

## Which machine a job gets

The first in the list that has the label. If it can't be reached over SSH, the next one with the label. If none is left,
or none has the label, the job fails with status 125. It never runs on your computer instead.

The list is that of the project the folder sent belongs to. A worktree has its main checkout's list, whatever its own
`crew.json` says. To send a folder of another repository, name the project:

```sh
agent-workspace-remote run --on heavy --project ~/projects/app --folder ~/projects/library -- make test
```

## Trusting a machine

A project's list can change with any pull, and a machine in it gets your files and runs commands with your account
there. So Emacs asks you before a machine is first used for a project, showing its name, its host and its labels. It
asks again when anything in the machine's entry changes. Until you say yes, nothing connects to it.

- **With the project's crew open,** the question is in its Activity panel, and the job waits. `Trust it` lets it run.
  `Refuse` ends it with status 125, and the next job asks again.
- **With no crew open,** the job ends with status 125. Run `M-x agent-workspace-remote-trust` in the project, then the
  job again.
- **For one project:** trusting `buildbox` in a project says nothing of another's. A project's worktrees share its
  trust.
- **No shell command trusts a machine,** as an agent could run it.

What you trust is kept in `agent-workspace-remote/trusted.eld`, in your Emacs directory. Delete a machine's line there,
or the whole file, to be asked again.

## Listing them

```sh
agent-workspace-remote machines
agent-workspace-remote machines --on heavy --project ~/projects/app
```

It prints JSON, and connects to no machine:

```json
{"project": "/home/me/projects/app",
 "machines": [{"name": "buildbox", "host": "buildbox", "labels": ["linux", "heavy"],
               "max_jobs": 1, "timeout_minutes": 30, "trusted": true}],
 "problems": []}
```

`max_jobs` and `timeout_minutes` are `null` when the entry doesn't say. `problems` has what's wrong in the list, a
string each.
