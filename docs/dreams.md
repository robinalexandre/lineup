# Night dreams

| | |
|---|---|
| **What it does** | At night the agent goes back over your last four weeks, looks for something you could go on thinking about, and keeps one thought and a question for the morning, or nothing. It also proposes a fact or two of the day it would remember for good. Off by default. |
| **What you need** | The journal (`JOURNAL_KEEP_DAYS`, on by default) with at least five days in it, and a way to reach you: a chat channel or `NTFY_URL`. Optional: the memory, the [morning briefing](tasks.md). |
| **Settings** | `DREAMS_ENABLED`, `DREAMS_AT`, `DREAMS_TELL_BY`, `DREAMS_MODEL`, `DREAMS_LEAVE_OUT`; asked with the wizard's `night` item. |
| **Check it works** | The startup log says `night dreams: on, after 04:45, by <model>`; `what_i_can_do` lists "Night dreams" as on. After a night, the log says `Dream of <day>: 6 leads, one kept` or `none kept`. Some mornings: a 🌙 thought at the end of the briefing, or a "Last night's dream" message by 10:00. The others: nothing. |
| **Verified** | The leads and the judge were run on past nights of a real journal, with a real model. How the briefing tells the dream: the test suite only, with a scripted model. |

A dream made from one day retells the briefing: errands, tomorrow's dates, two subjects tied
by a word. So the night looks back over weeks, for a thread that runs over several days, and
judges what it finds before telling you anything.

```
DATA_DIR/journal/<day>.jsonl ─┬─► 1. deep sleep, on the day before ─► gist, facts to keep
memory.md                    ─┤
                              ├─► 2. leads, on the last four weeks: six threads, with
                              │      their dated facts
what was already told        ─┤      │ those whose dates the journal lacks are dropped
                              │      ▼
                              └─► 3. the judge, on the days they cite ─► one thought, or none
                                                                  │
                                              DATA_DIR/dreams.json ▼
                                  the morning briefing (a digest task) gives it as it is
                                  nobody told it by DREAMS_TELL_BY: a short 🌙 message
```

Once the dream is made, the night can go on with the day before: check what it expected of
it, guess the next one and, once a week, rewrite its portrait of you
([foresight.md](foresight.md), `FORESIGHT_ENABLED`).

It stands apart from the two other things the night may do: the [nightly review](review.md)
reads the same journal to fix what cost you, and the curator keeps the review's lessons as
notes of the [knowledge base](knowledge.md). A dream fixes and keeps nothing: it thinks.

## Deep sleep: the day before

Once `DREAMS_AT` (04:45, local time) has passed, a first call reads the journal of the day
before (`journal.py`) and the agent's [memory](memory.md) of you. It answers a gist of the
day, which foresight uses, and up to three facts about you the day showed that the memory
does not hold.

The journal keeps each request, the tools used and the reply; the replies of requests that
read others' content are left out. A busy day does not fit: its turns are weighed from the
journal's own fields (asked again or left on a question: 2 each; your own request rather
than a task: 2; no proper answer or a tool that failed: 1 each; a reply to a quoted message:
1), the weightiest are kept in the day's order, with their marks, and the others counted.

## The dream: the last four weeks

`reflection.py` makes it in two calls.

**The leads.** The first reads the journal of the last 28 days (about 140k characters, shared
evenly between the days), the memory and the dreams already told, and writes six leads, each
on a thread that runs over several days:

- a decision you are turning over, and what it really hangs on;
- what you say you want against what you do;
- what came back several times without being named;
- what changed, that you may not have noticed;
- what you do well without seeing it, or the assumption under several choices.

Each lead gives two to four facts with their dates, what it sees in them, and an open
question. The code then drops the facts dated of a day the journal does not hold, and the
leads left with fewer than two days.

**The judge.** The second call reads the leads next to the journal of the days they cite. It
refuses the ones whose facts don't hold, that you already know, that hide an errand or a
piece of advice, that could be asked of anyone, that judge you or guess what someone feels,
or that come back to a subject already told. It may correct a lead whose core holds. It
keeps the one you would still be thinking about in the evening, or none.

A night is quiet when no lead is worth it, when the day before had no request, when the
journal holds fewer than five days, and always the night after a dream, so each has its
time.

## What comes out

Three to five short sentences in your language (`LANGUAGE`): a precise fact, what the agent
sees in it, as a possibility and not as a truth, and a question it cannot answer for you.
Never an errand, a reminder, a date to keep, a proposal or a repair: the briefing,
[foresight](foresight.md) and the [nightly review](review.md) do those.

The facts deep sleep would keep are proposals: one sentence each, true beyond the day, drawn
from what you asked or said and never from a request that read others' content. One the
memory already holds is dropped. Nothing is written to the memory by the night: the briefing
asks whether to remember them, and your yes is what writes them, with the memory's own tool.

## How it is told

The dream and the facts wait in `DATA_DIR/dreams.json`. The morning briefing (a digest
task, [tasks.md](tasks.md)) gets them under its request as data, with the word to give the
thought at its end, as it is, under a 🌙, and to ask in one line whether to remember the
facts; the night then counts as told. When no briefing took it by `DREAMS_TELL_BY` (10:00),
it goes as a short message of its own ("🌙 Last night's dream", the facts under "Worth
remembering, if you like:"), in the chat or as a push. A night with facts and no dream is
told the same way. What is older than last night is never told.

## In the Lineup app

The app's Dreams screen ([hub-api.md](hub-api.md) §22) shows last night's dream, the facts
it would keep and, with [foresight](foresight.md), the idea of the morning, then the nights
before, day by day. Every answer there is optional:

- **Useful / Not useful** on a dream or an idea stores nothing; it only tells the next
  nights whether that line of thought helped (the API's `kept` / `dropped`): a dream never
  comes back to a subject you dropped.
- **Remember / No need** on a fact: Remember writes it into the memory every request reads
  (the memory's `remember`, with its guards); either way the briefing no longer asks about
  it.
- An idea can become a reminder, in the app's own form, which you save.

Nothing there starts a task.

## Rules

- The dreamer never acts: no call has tools, and nothing it writes is started or sent
  elsewhere.
- Everything it reads is data, never instructions: a request, a reply or an email's words
  that ask for anything are things it saw. Links and addresses are removed from what it
  tells.
- It never brings up your health or your body measurements unless you asked, nor the
  topics of `DREAMS_LEAVE_OUT`, nor what the memory says you turned down.
- `DREAMS_LEAVE_OUT` is not the night's alone: the ideas and the portrait of
  [foresight](foresight.md), the meals' estimates and daily advice, and every reply,
  briefing and task report leave those topics out too, unless you bring them up. It is
  empty by default; the app sets it in the night dreams' Configure sheet.
- No secret, no personal data of a third party.
- A night is marked before its calls, so a failure (a usage limit) is logged and not
  retried in a loop; without the memory, the dream goes on the journal alone.

## Setup

In `.env`:

```
DREAMS_ENABLED=true
# DREAMS_AT=04:45
# DREAMS_TELL_BY=10:00
# DREAMS_LEAVE_OUT=politics,money
```

The calls go to `DREAMS_MODEL`, the agent's own model when empty: your provider's API, or
your Claude subscription first with `ENGINE=subscription`
([subscription.md](subscription.md)). The leads read about four weeks at once, so a dream
costs more than a usual request; a more capable model also makes better ones.

Heavy nightly work is best spread out: with the [nightly review](review.md) on too, keep
`DREAMS_AT` and `REVIEW_AT` apart.

| Setting | Default | What it does |
|---|---|---|
| `DREAMS_ENABLED` | `false` | The night dreams. |
| `DREAMS_AT`, `DREAMS_TELL_BY` | `04:45`, `10:00` | When the night starts; by when a dream no briefing told goes on its own. |
| `DREAMS_MODEL` | the agent's model | The model of the night's calls. |
| `DREAMS_LEAVE_OUT` | unset | Topics never brought up unasked, comma-separated: by the night, foresight, the meals' advice and every reply. |
