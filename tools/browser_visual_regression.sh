#!/bin/sh
set -eu

mode="${1:-check}"
case "${mode}" in
    check|update) ;;
    *) echo "usage: $0 [check|update]" >&2; exit 2 ;;
esac

work_dir="$(mktemp -d)"
cleanup() {
    rm "${work_dir}/fixture.html" 2>/dev/null || true
    rm "${work_dir}/firefox.png" 2>/dev/null || true
    rm "${work_dir}/chromium.png" 2>/dev/null || true
    rm "${work_dir}/fonts/ZigMathSTIX.woff2" 2>/dev/null || true
    rmdir "${work_dir}/fonts" 2>/dev/null || true
    rmdir "${work_dir}" 2>/dev/null || true
}
trap cleanup EXIT HUP INT TERM
mkdir -p "${work_dir}/fonts"
./build.sh visual-fixture -Dvisual-output="${work_dir}/fixture.html"
cp src/assets/fonts/ZigMathSTIX.woff2 "${work_dir}/fonts/ZigMathSTIX.woff2"

checked=0
chromium="${ZIG_MATH_CHROMIUM:-}"
if [ -z "${chromium}" ]; then
    for candidate in chromium chromium-browser google-chrome; do
        if command -v "${candidate}" >/dev/null 2>&1; then
            chromium="$(command -v "${candidate}")"
            break
        fi
    done
fi

if [ -n "${chromium}" ]; then
    "${chromium}" --headless --disable-gpu --no-sandbox \
        --virtual-time-budget=10000 --run-all-compositor-stages-before-draw \
        --window-size=1280,1800 --screenshot="${work_dir}/chromium.png" \
        "file://${work_dir}/fixture.html" >/dev/null 2>&1
    name=chromium
    actual="$(sha256sum "${work_dir}/${name}.png" | cut -d' ' -f1)"
    baseline="tests/visual/baselines/${name}.sha256"
    if [ "${mode}" = update ]; then
        printf '%s\n' "${actual}" > "${baseline}"
    elif [ ! -f "${baseline}" ] || [ "$(tr -d '[:space:]' < "${baseline}")" != "${actual}" ]; then
        echo "${name} visual baseline mismatch: ${actual}" >&2
        echo "review with: $0 update" >&2
        exit 1
    fi
    echo "${name} visual baseline: ${actual}"
    checked=$((checked + 1))
fi

if [ -n "${ZIG_MATH_FIREFOX:-}" ]; then
    "${ZIG_MATH_FIREFOX}" --headless --screenshot "${work_dir}/firefox.png" \
        --window-size 1280,1800 "file://${work_dir}/fixture.html" >/dev/null 2>&1
    name=firefox
    actual="$(sha256sum "${work_dir}/${name}.png" | cut -d' ' -f1)"
    baseline="tests/visual/baselines/${name}.sha256"
    if [ "${mode}" = update ]; then
        printf '%s\n' "${actual}" > "${baseline}"
    elif [ ! -f "${baseline}" ] || [ "$(tr -d '[:space:]' < "${baseline}")" != "${actual}" ]; then
        echo "${name} visual baseline mismatch: ${actual}" >&2
        exit 1
    fi
    echo "${name} visual baseline: ${actual}"
    checked=$((checked + 1))
fi

if [ "${checked}" -eq 0 ]; then
    echo "no supported headless browser found" >&2
    exit 1
fi
