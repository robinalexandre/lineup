# Codex CLI fixtures

Shaped by hand from Codex CLI's documented formats, read in its source at `rust-v0.177.4`
(github.com/openai/codex), not recorded from a real run unless said below.

- `rollout-legacy.jsonl`: a thread in the default (legacy) history mode, as
  `sessions/YYYY/MM/DD/rollout-<time>-<thread>.jsonl` holds it (`codex-rs/history`
  `RolloutLine`, `RolloutItem`; `codex-rs/rollout/src/policy.rs` for what is kept): the
  `session_meta` line, the model-facing messages Codex keeps beside the events (its own
  instructions among them), `user_message` and `agent_message` events, function and custom
  tool calls with their outputs, reasoning, and `token_count` events (one repeated with a
  rate-limit update, as Codex writes it).
- `rollout-paginated.jsonl`: a thread in the paginated history mode, where what the user
  typed and Codex's answers are `item_completed` events of turn items instead.
- `rollout-code-mode.jsonl`: a paginated thread of a model that only has the `exec` tool. The
  shapes of its lines are those a real run of Codex CLI 0.180.0 wrote (against a stand-in
  model); what they say is invented.
- `rollout-subagent.jsonl`: a sub-agent's thread (`source.subagent`), never a session.
- `exec-events.jsonl`: what `codex exec --json` prints for one turn (`codex-rs/exec`
  `ThreadEvent`).

`{{SECRET}}` and `{{THREAD}}` are filled in by the tests.
