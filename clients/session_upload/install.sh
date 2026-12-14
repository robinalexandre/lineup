#!/bin/sh
# Sets this computer up for Lineup (docs/sessions.md, "Adding a computer"). The Lineup app
# shows the line that runs it, with a setup code valid ten minutes:
#
#     curl -fsSL https://agent.example.com/hub/v1/computers/install.sh | sh -s -- ABCDE-FGHJK
#
# It finds a Python 3.9 or later (python3, python, or py -3 on Windows' Git Bash), downloads
# install.py from the same hub and runs it with the arguments given. Without a code, the
# same line updates a computer already set up. Everything sits in a function called on the
# last line, so a download cut short runs nothing.

# Written by the hub when it serves this file (hub_computer_setup.py); empty in the repository.
HUB_URL=''

lineup_setup() {
    if [ -z "$HUB_URL" ]; then
        echo "No hub address: copy the whole line from the Lineup app." >&2
        return 2
    fi
    python=""
    for candidate in python3 python "py -3"; do
        # shellcheck disable=SC2086 # "py -3" is two words on purpose
        if $candidate -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' \
            >/dev/null 2>&1; then
            python=$candidate
            break
        fi
    done
    if [ -z "$python" ]; then
        echo "Lineup needs Python 3.9 or later on this computer: install it, then run the line again." >&2
        return 1
    fi
    folder=$(mktemp -d 2>/dev/null || mktemp -d -t lineup) || return 1
    trap 'rm -rf "$folder"' EXIT
    if ! curl -fsSL "$HUB_URL/computers/install" -o "$folder/install.py"; then
        echo "Could not download the installer from $HUB_URL: check the address and the network." >&2
        return 1
    fi
    # shellcheck disable=SC2086
    $python -I "$folder/install.py" --url "$HUB_URL" "$@" </dev/null
}

lineup_setup "$@"
