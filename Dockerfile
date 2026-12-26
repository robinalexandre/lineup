# Lineup's web app (web/lineup), built apart: only its dist/ reaches the agent's image.
# Static files, the same on every platform: built on the builder's own, never emulated.
FROM --platform=$BUILDPLATFORM node:22.23.4-slim AS lineup-web
WORKDIR /web
ENV PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1
COPY web/lineup/package.json web/lineup/package-lock.json web/lineup/.npmrc ./
RUN npm ci --no-audit --no-fund
COPY web/lineup/ ./
RUN npm run build

FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

# Always installed: "crypt" (git-crypt repositories) and "hub" (the Lineup app's pushes
# straight to Apple). Optional parts of the agent (pyproject.toml): "documents" for PDFs, forms and drawings.
# Add "video" for MP4 animations (some 40 MB more): --build-arg EXTRAS=documents,video.
# Add "subscription" for Claude on a Claude plan (docs/subscription.md) or GitHub Copilot on a
# Copilot plan (docs/copilot-subscription.md): their SDKs only, under 10 MB; Claude Code or the
# Copilot CLI itself is fetched at the first start into the data volume, pinned and checked
# (engine_cli.py): EXTRAS=documents,subscription.
# "voice" transcribes the voice messages sent in a chat (docs/chat.md).
# Add "investments" for a Trade Republic portfolio, read-only (docs/investments.md).
# Empty for the smallest image: --build-arg EXTRAS= --build-arg FONT_PACKAGES=
ARG EXTRAS=documents
# Fonts for the PDFs and drawings the agent makes: DejaVu covers Latin with accents, Greek,
# Cyrillic and currency signs in 3 MB. For other scripts see docs/documents.md.
ARG FONT_PACKAGES=fonts-dejavu-core
# Other Debian packages a feature needs: adb for the TV navigator (docs/home-devices.md).
ARG SYSTEM_PACKAGES=

WORKDIR /app
# "documents" lays its PDFs out with WeasyPrint, which needs Pango (some 30 MB).
RUN case ",$EXTRAS," in *,documents,*) \
        PDF_PACKAGES="libpango-1.0-0 libpangoft2-1.0-0 libharfbuzz-subset0";; esac \
    && if [ -n "$FONT_PACKAGES$SYSTEM_PACKAGES$PDF_PACKAGES" ]; then apt-get update \
    && apt-get install -y --no-install-recommends $FONT_PACKAGES $SYSTEM_PACKAGES $PDF_PACKAGES \
    && rm -rf /var/lib/apt/lists/*; fi
COPY pyproject.toml README.md ./
COPY src ./src
# Served at /lineup/ (lineup_web.py, LINEUP_WEB_DIR).
COPY --from=lineup-web /web/dist ./web/lineup/dist
# The setup page and root's side of it, for a deploy that runs only this image
# (deploy/hostinger.yml); some 200 KB, standard library only.
COPY scripts/setup.py scripts/setup_web.py scripts/setup_qr.py ./scripts/
COPY scripts/setup_web ./scripts/setup_web
COPY deploy/setup_drop.py ./deploy/
# What the remote browser runs with there (its start scripts, proxy rules, page's door),
# copied into a volume by that deploy's "files" service; some 25 KB.
COPY compose/browser ./compose/browser
# The computers' scripts, served to a computer set up from the app (hub_computer_setup.py);
# some 600 KB, standard library only.
COPY clients/session_upload/*.py clients/session_upload/install.sh ./clients/session_upload/
# claude-agent-sdk from its source package, which has no Claude Code in it (the wheels
# carry some 190 MB of it): the agent installs the pinned one itself (engine_cli.py).
# /app/kb-store: the volume the agent shares with kb (compose/kb.yml), the agent's to write.
# "curation" always: the kit's kb, under 1 MB, files the pictures sent in a chat and the
# nightly review's lessons in the notes (docs/knowledge.md, docs/review.md).
RUN pip install --no-binary=claude-agent-sdk ".[crypt,hub,curation${EXTRAS:+,$EXTRAS}]" && useradd --create-home --uid 10001 agent \
    && mkdir /app/data /app/kb-store && chown agent /app/data /app/kb-store

USER agent
EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health')"

# --loop asyncio, not uvloop: uvloop spawns through libuv, which blocks the loop until the
# child execs, and runs Python's after-fork code in the child, where a lock another thread
# held at the fork can deadlock it, freezing the agent for good as a turn starts a
# subprocess (the subscription engine's Claude Code run). asyncio's spawn
# (_posixsubprocess) runs no Python between fork and exec.
CMD ["uvicorn", "lineup_agent.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--loop", "asyncio"]
