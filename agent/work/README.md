# Work

Governing parent: [BRAIN.md](../../BRAIN.md)

Read this guide when creating a workstream, inbox, brief, or the snapshot, or changing how one is kept. BRAIN.md carries the everyday habits: noticing open work at the start, capturing findings, recording handoffs, handing things to the owner, keeping their focus, and settling work as it moves. To sort captures, review open work, or choose a focus, follow [Review and focus](review-and-focus.md).

## Where work lives

| Owner | Workstreams | Inbox | Briefs |
|---|---|---|---|
| A project | `projects/<project>/workstreams/<name>.md` | `projects/<project>/INBOX.md` | `projects/<project>/briefs/<slug>.md` |
| The owner's personal life | `personal/workstreams/<name>.md` | `personal/INBOX.md` | `personal/briefs/<slug>.md` |
| A company | `companies/<company>/workstreams/<name>.md` | `companies/<company>/INBOX.md` | `companies/<company>/briefs/<slug>.md` |
| Cross-project work | `agent/work/workstreams/<name>.md` | `agent/work/INBOX.md` | — |

Project work never goes in `agent/work/`; when a project has no home yet, create one as the [projects guide](../../projects/README.md) describes. Create each file or folder when its first item arrives. The folders are the index: agents find open work by listing them, so no README needs to link it. Keep existing plans and external trackers authoritative; do not copy their changing work into another record. The framework supplies conventions and examples; actual records belong to each personal brain.

## Workstreams

Open a workstream when work that no tracker owns is handed to another session or will still be open at the end of a session. Small tasks need none, fine-grained tasks stay in the host's task state, and work a pull request or issue already tracks stays with that tracker.

A workstream holds its objective, open questions, open steps, and links. Rationale, evidence, and design content go to their own home: the repository when the project has one, otherwise a document in the project folder linked from its README. Once content has landed there, remove the workstream's copy. When a project's work is tracked in issues, its workstreams hold no step an issue tracks: progress and results go on the issue when the task's authorization covers posting there, and the workstream keeps the objective, links, and steps no tracker owns.

On a continuation request, start with the relevant workstream or owning tracker. If the target is ambiguous, list the candidates and ask which one. Read open questions before steps, then search or follow links for the knowledge needed to continue, and verify current sources.

Give items labels unique among the file's current items and address them by file and label; do not renumber. Settle an item by putting its result where it is used — the repository, a tracker, a knowledge note, a project document, or guidance — and then removing the item. Keep a dropped item's reason only as a knowledge note, when it would stop the item being proposed again. Filing transfers work: verify the destination before removing the item. Remove a workstream once nothing in it is open. Git keeps the past.

A step holds what is next, not what already happened, and says after its label who moves it:

- `(you)`: only the owner can. The word addresses the owner, as `for_you` does, never the agent reading it.
- `(agent)`: an agent can, without the owner. This does not authorise starting it unasked: a session takes it when asked to continue the work or help with the focus, and an operation when its Mission covers it.
- `(waiting: <who>, since <date>)`: someone else must act first.

A step with no tag means this is not known, not that anyone in particular moves it. Work it out before relying on it, and add the tag once the step's own words or its tracker settle it. A tag describes a step and commits no one. It is also separate from `for_you`: a `(you)` step reaches the snapshot's For you view only while it meets the test in `BRAIN.md`'s habit "Hand things to the owner".

Keep a step to its next action. When it moves, rewrite it rather than add to it; what happened goes where it is used, or nowhere. Remove a finished step instead of marking it done. A decision or standing instruction is not a step. Add a step under Open steps of the workstream that owns the work, not the one the session is in.

Status is a frontmatter property so views such as Obsidian Bases can list open work: `active`, or `paused` when explicitly held. Copy this shape, replacing placeholders and removing unused sample items. `../README.md` reaches the project, company, personal, or Work guide from each workstream home above:

```markdown
---
status: active
---
# <Title>

**Governing parent:** [Project or work guide](../README.md).
**Objective:** <Outcome.>

## Open questions
- question-01: <Question.>

## Open steps
- step-01 (you): <Next action.>
```

<a id="handoffs"></a>

## Handoffs

A brief gives another session what it needs to do a piece of work without the original conversation, including a session's next piece of work when a fresh session will take it up. Write it in the briefs folder of the work's owner, from the table above, and link it from the workstream step that tracks the handoff. When a tracker such as a pull request or issue already owns the work, the brief names that tracker and needs no workstream step, because the tracker is the record; sessions find such a brief by listing the briefs folder. Cross-project work has no briefs folder: it is not handed off, and the session that has it continues it; what is still open when that session ends is a workstream step like any other. Start the receiving session with the brief's path. A brief names its goal, the sources to read, the decisions and rules that bind the work, what is out of scope, what the receiver may and may not do, and what done means. It also carries the understanding the conversation built: what the owner said that shaped the work, in their words where the wording matters, and what was considered and dropped, and why. When the brain defines leads, it names the lead the receiver works as and, where the runtime keeps one, the transcript of the session that wrote it. A receiving session that works with the owner opens by saying that understanding and the deliverable back in a few lines, and starts once the owner confirms. It takes its understanding from the brief, and reads the owner's own turns in a named transcript when it needs their words or the brief leaves a gap. Remove the brief when its step settles or its tracker closes the work. Starting a sub-agent is not a handoff and needs neither a brief file nor a workstream step: its prompt is its brief, and it reports back to the session that started it, which keeps the record. Work a sub-agent leaves unfinished when that session ends is open work like any other.

<a id="inbox"></a>

## Agent inbox

One inbox per scope serves humans and agents. Capture a finding that `BRAIN.md`'s habit "Capture findings" does not have you finish now as one dated line, `- <date>: <finding> (<source>)`, and continue the current task; mark a knowledge placeholder with `learned:` after the date. A new capture goes in unsorted, however tentative or urgent it sounds: `someday:` after the date marks only an idea the owner has decided, when sorting their captures, to keep for later with no commitment, because a review passes over those lines. Entries carry no labels: refer to them by date and wording. Avoid duplicates and preserve existing entries. Capture creates no commitment or new workstream.

Disposition belongs to the owner: keep, act when authorized, drop, or file to its appropriate home. An agent resolves an entry its own authorized task finished, and turns a `learned:` line into a knowledge note when settling; the next session that settles in the project may file a line its writer left behind. Resolve an entry by removing it once its result is where it is used; verify a filing destination first.

Copy this shape; `README.md` reaches the project, company, personal, or Work guide from each inbox home:

```markdown
# Inbox

**Governing parent:** [Project or work guide](README.md).

- <date>: <Finding.> (<source>)
```

<a id="snapshot"></a>

## Snapshot

`SNAPSHOT.md` at the brain root is the one page the owner reads each morning to see what needs them. Keep it short: an owner flooded with items stops reading. It holds live views and, if the owner wants them, a few written sections such as current focus; it links instead of copying.

A file appears under For you while its frontmatter carries `for_you: <what it needs from the owner>`, such as `for_you: decide whether the pilot moves to production`. It belongs only on something waiting on the owner now, never on routine output, as `BRAIN.md`'s habit "Hand things to the owner" says. Leave the file with its owner, and remove the file when nothing else needs it. Running lists autopilot operations by their front page; Open loops lists personal and company workstreams with their status and due date. Current focus names the one outcome the owner has chosen, with a link to its record and its next action, as [Review and focus](review-and-focus.md#focus) describes; everything else stays open in its own record.

The views are Obsidian Bases. An agent that cannot render them reads the same frontmatter and folders instead. Any agent may update a written section in place, with its date, when its task changes what the section shows, with one exception: only the owner's explicit choice changes the outcome in Current focus, and its next-action line moves as that guide describes. Sections are added or removed only when the owner asks. A briefing sent to the owner is built from this page and, where connected, their calendar and email, and opens with Current focus when there is one; it is a message, not a page, and is not kept in the brain.

Create the page from this skeleton, leaving out Current focus until the owner chooses one:

````markdown
# Snapshot

**Governing parent:** [Work guide](agent/work/README.md#snapshot).

## Current focus

_Chosen <date>, for <horizon>._ [<The one outcome>](<link to its record>).

**Next for you:** <next action> (<step label or tracker>).

## For you

```base
filters:
  and:
    - file.hasProperty("for_you")
views:
  - type: table
    name: For you
    order:
      - file.name
      - note.for_you
```

## Running

```base
filters:
  and:
    - file.inFolder("autopilot")
    - 'file.basename == "README"'
    - file.hasProperty("status")
views:
  - type: table
    name: Running
    order:
      - file.folder
      - note.status
```

## Open loops

```base
filters:
  or:
    - file.inFolder("personal/workstreams")
    - and:
        - file.inFolder("companies")
        - file.hasProperty("status")
views:
  - type: table
    name: Open loops
    order:
      - file.name
      - note.status
      - note.due
```
````

## Before finishing

Leave unfinished work with an honest status and a concrete next step. The record and linked artifacts should support continuation without the original chat.

Coordinate one writer per affected file, reread before editing, and inspect the result. Preserve conflicting contributions for resolution. After interrupted filing, check the existing destination before retrying. These files supply no locking, atomic transactions, or scheduling; those mechanisms belong to [Operations](../operations/README.md). See [validation scenarios](validation.md) when evaluating actual use.
