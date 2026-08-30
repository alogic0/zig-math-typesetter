#!/bin/sh
set -eu

typesetter_zig_version="0.17.0-dev.1756+613c03321"
typesetter_zig_exe="${ZIG_EXE:-${HOME}/.zig/${typesetter_zig_version}/files/zig}"

if [ ! -x "${typesetter_zig_exe}" ]; then
    if [ -n "${ZIG_EXE:-}" ]; then
        echo "configured Zig compiler not found: ${typesetter_zig_exe}" >&2
        exit 1
    fi
    typesetter_path_zig="$(command -v zig || true)"
    if [ -n "${typesetter_path_zig}" ] && [ -x "${typesetter_path_zig}" ]; then
        typesetter_zig_exe="${typesetter_path_zig}"
    else
        echo "required Zig compiler not found: ${typesetter_zig_exe}" >&2
        exit 1
    fi
fi

typesetter_actual_zig_version="$("${typesetter_zig_exe}" version)"
if [ "${typesetter_actual_zig_version}" != "${typesetter_zig_version}" ]; then
    echo "required Zig version ${typesetter_zig_version}, found ${typesetter_actual_zig_version} at ${typesetter_zig_exe}" >&2
    exit 1
fi

exec "${typesetter_zig_exe}" build "$@"
