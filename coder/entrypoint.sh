#!/bin/sh
# git pushes and clones authenticate through gh, which reads GH_TOKEN; commits carry the
# user's identity. Then, in the background: Claude Code's Remote Control (once turned on),
# the sessions sent to the hub (coder/hub_report.py, once paired), with
# CODER_SYNC_REPOS=true the repositories kept in sync for it, and the disk kept clean
# (coder/cleanup.py); in front, the jobs service.
set -eu
# The coder's own processes ignore the user site (~/.local): a package that a session put
# there with `pip install --user` would otherwise shadow the image's own and could stop the
# coder from starting. Sessions keep their own.
if [ -n "${GH_TOKEN:-}" ]; then
  gh auth setup-git >/dev/null 2>&1 || echo "gh auth setup-git failed" >&2
fi
git config --global user.name "${GIT_AUTHOR_NAME:-coder}"
git config --global user.email "${GIT_AUTHOR_EMAIL:-coder@invalid}"
git config --global init.defaultBranch main
python -s -m coder.setup || echo "coder setup failed" >&2
# The token the agent renewed since the settings were written (coder/setup_token.py).
if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && renewed=$(python -s -m coder.setup_token); then
  export CLAUDE_CODE_OAUTH_TOKEN="$renewed"
fi
unset renewed
# The model key of OpenCode's jobs is for the jobs service alone, which holds it out of its
# own environment (coder/opencode.py hold_key): no other process of this user has it.
llm_key="${CODER_LLM_API_KEY:-}"
unset CODER_LLM_API_KEY
# These need none of the keys, and a job's command can read what another process started with.
# exec: else this shell would wait beside each of them, keys included.
keyless() {
  exec env -u CODER_TOKEN -u CLAUDE_CODE_OAUTH_TOKEN -u CODEX_API_KEY -u OPENAI_API_KEY \
    -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN "$@"
}
if [ -n "${GH_TOKEN:-}" ] && [ "${CODER_SYNC_REPOS:-false}" = "true" ]; then
  keyless python -s -m coder.sync_repos --loop &
fi
keyless python -s -m coder.cleanup --loop &
keyless python -s -m coder.hub_report --loop &
# What the Lineup app sends to the coder's sessions: asks nothing until it is paired and
# turned on in the container (docs/sessions.md, "From the app").
python -I /app/clients/session_upload/session_remote.py run &
python -s -m coder.remote_control &
if [ -n "$llm_key" ]; then
  export CODER_LLM_API_KEY="$llm_key"
fi
exec python -s -m coder
