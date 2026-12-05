#!/usr/bin/env bash
# Verify that a cross-compiled ARMv7 binary has the expected ELF properties.
#
# Usage:
#   verify-arm-binary.sh --linux <binary>    Target: armv7-unknown-linux-gnueabihf
#                                          (ARMv7 hard-float, glibc dynamic linking)
#   verify-arm-binary.sh --android <binary>  Target: armv7-linux-androideabi
#                                          (Android, armeabi-v7a, bionic dynamic linking)
#
# Checks performed:
#   * `file` identifies a 32-bit ARM ELF executable (ELF 32-bit, ARM, EABI5)
#   * `readelf -h` reports "Class: ELF32" and "Machine: ARM"
#   * Linux: hard-float ABI ("Tag_ABI_VFP_args: VFP registers") and the glibc
#     dynamic loader (/lib/ld-linux-armhf.so.3) as PT_INTERP
#   * Linux: dynamic dependencies include libc.so.6
#   * Android: ARMv7 ABI attributes (v7 / Tag_ABI_V7) and an Android (bionic)
#     dynamic linker as PT_INTERP

set -uo pipefail

usage() {
    cat <<'EOF'
Usage: verify-arm-binary.sh --linux <binary>
       verify-arm-binary.sh --android <binary>

Verifies ARMv7 ELF binaries produced by cross-compilation:
  --linux   target armv7-unknown-linux-gnueabihf (ARMv7 hard-float)
  --android target armv7-linux-androideabi (Android armeabi-v7a)
EOF
}

fail() {
    printf '::error::%s\n' "$*" >&2
    exit 1
}

mode=""
bin=""

while [ $# -gt 0 ]; do
    case "$1" in
        --linux|--android)
            if [ -n "$mode" ]; then
                echo "only one mode may be given" >&2
                exit 1
            fi
            mode="${1#--}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            if [ -n "$bin" ]; then
                echo "unexpected argument: $1" >&2
                exit 1
            fi
            bin="$1"
            shift
            ;;
    esac
done

if [ -z "$mode" ] || [ -z "$bin" ]; then
    usage >&2
    exit 1
fi

if [ ! -f "$bin" ]; then
    fail "binary not found: $bin"
fi

if ! command -v file >/dev/null 2>&1; then
    fail "file is required but was not found"
fi

if ! command -v readelf >/dev/null 2>&1; then
    fail "readelf is required but was not found"
fi

echo "==> file output for $bin"
FILE_OUT="$(file "$bin")" || fail "file failed on $bin"
echo "$FILE_OUT"
echo "$FILE_OUT" | grep -qE "ELF 32-bit LSB (pie )?executable, ARM" ||
    fail "file output does not identify a 32-bit ARM ELF executable: $FILE_OUT"
echo "$FILE_OUT" | grep -q "EABI5" ||
    fail "file output does not identify EABI5 (expected for ARM): $FILE_OUT"

echo "==> readelf -h"
READELF_H_OUT="$(readelf -h "$bin")" || fail "readelf -h failed on $bin"
echo "$READELF_H_OUT" | grep -q "Class:.*ELF32" ||
    fail "readelf -h does not report Class: ELF32: $READELF_H_OUT"
echo "$READELF_H_OUT" | grep -q "Machine:.*ARM" ||
    fail "readelf -h does not report Machine: ARM: $READELF_H_OUT"

if [ "$mode" = "linux" ]; then
    echo "==> readelf -A (hard-float ABI)"
    ATTRS_OUT="$(readelf -A "$bin")" || fail "readelf -A failed on $bin"
    echo "$ATTRS_OUT"
    echo "$ATTRS_OUT" | grep -q "Tag_ABI_VFP_args: VFP registers" ||
        fail "Linux ARMv7 binary is not hard-float (expected Tag_ABI_VFP_args: VFP registers): $ATTRS_OUT"

    echo "==> readelf -lW (dynamic loader)"
    PROG_OUT="$(readelf -lW "$bin")" || fail "readelf -lW failed on $bin"
    echo "$PROG_OUT"
    echo "$PROG_OUT" | grep -q "INTERP" ||
        fail "missing PT_INTERP program header in $bin"
    echo "$PROG_OUT" | grep -q "/lib/ld-linux-armhf.so.3" ||
        fail "PT_INTERP must request the hard-float glibc loader /lib/ld-linux-armhf.so.3: $PROG_OUT"

    echo "==> readelf -d (dynamic dependencies)"
    DYN_OUT="$(readelf -d "$bin")" || fail "readelf -d failed on $bin"
    echo "$DYN_OUT"
    echo "$DYN_OUT" | grep -q "NEEDED" ||
        fail "no NEEDED dynamic dependencies found in $bin"
    echo "$DYN_OUT" | grep -q "libc.so.6" ||
        fail "libc.so.6 was not found in the NEEDED list of $bin"
else
    echo "==> readelf -A (Android ARMv7 ABI)"
    ATTRS_OUT="$(readelf -A "$bin")" || fail "readelf -A failed on $bin"
    echo "$ATTRS_OUT"
    echo "$ATTRS_OUT" | grep -qE "Tag_ABI_V7|Tag_CPU_arch: v7|Tag_CPU_name: \"7" ||
        fail "readelf -A does not show ARMv7 ABI attributes (armeabi-v7a): $ATTRS_OUT"

    echo "==> readelf -lW (Android dynamic linker)"
    PROG_OUT="$(readelf -lW "$bin")" || fail "readelf -lW failed on $bin"
    echo "$PROG_OUT"
    echo "$PROG_OUT" | grep -q "INTERP" ||
        fail "missing PT_INTERP program header in $bin"
    echo "$PROG_OUT" | grep -q "linker" ||
        fail "PT_INTERP must point to the Android bionic linker: $PROG_OUT"
    if echo "$PROG_OUT" | grep -q "ld-linux"; then
        fail "Android binary must not request a Linux dynamic loader: $PROG_OUT"
    fi
fi

echo "ARMv7 binary verification passed: $bin"
