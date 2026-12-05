#!/usr/bin/env bash

arche_calendar='^(20[0-9]{2})\.([1-9]|[1-4][0-9]|5[0-3])\.([1-9][0-9]{0,3})$'

arche_version_code() {
    local version=$1
    if [[ "$version" == 0.1.0 ]]; then
        printf '1\n'
    elif [[ "$version" =~ $arche_calendar ]]; then
        printf '%s\n' "$((BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 10000 + BASH_REMATCH[3]))"
    else
        printf 'Invalid Arche version: %s\n' "$version" >&2
        return 1
    fi
}

arche_release_notes() {
    awk -v version="$1" '
        /^## / {
            if (section) exit
            section = index($0, "## [" version "] - ") == 1
            next
        }
        section { print }
    ' CHANGELOG.md
}
