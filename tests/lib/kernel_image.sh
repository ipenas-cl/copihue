# Disk images of the QEMU kernels of the suite (bash; sourced by tests/run_tests.sh and by the run.sh
# of tests/assign, ginit, memfix, ms64, pic and sret).
#
# A boot sector of the suite (tests/usermode/boot.lap, tests/ctx/boot.lap) reads a fixed number of
# sectors after itself to 0x8000 with int 0x13: `mov ah, 0x02`, then `mov al, <sectors>`. The disk is
# that sector and then the kernel, padded to those sectors. The sectors come from that line of the
# boot sector's source, the one place that says how many there are. What does not fit is not read,
# and the kernel would run cut off without a word; here it is an error that says by how much. An
# image above 90% of its room is a warning with its size (on stderr).
#
#   kernel_disk LABEL BOOT_SRC BOOT_BIN KERNEL_BIN DISK   the common disk: the kernel at 0x8000
#   kernel_fits LABEL BOOT_SRC KERNEL_BIN                 its size check alone
#   kernel_pad PAD BOOT_SRC                               the zero pad, for another layout (tests/pic)
#   kernel_place LABEL FILE PAD OFFSET LIMIT WHAT FIX     one part of that layout, at OFFSET in PAD
#   image_fits LABEL FILE LIMIT WHAT FIX                  the size check of any part
#
# Each returns 1 when the image does not fit, with the message in KERNEL_IMAGE_ERROR (the caller
# counts the failure its own way); LABEL names the source and the build, e.g. "tests/sret/kernel.lap
# --checked -O0".

KERNEL_IMAGE_ERROR=
BOOT_SECTORS=

boot_sectors() {  # $1 = boot sector source; sets BOOT_SECTORS, the sectors it reads
  BOOT_SECTORS=$(sed -n '/asm("mov ah, 0x02")/{n;s/.*asm("mov al, \([0-9]*\)");.*/\1/p;}' "$1")
  [ -n "$BOOT_SECTORS" ] || { KERNEL_IMAGE_ERROR="$1: no 'mov al, <sectors>' after 'mov ah, 0x02'"; return 1; }
}

image_fits() {  # $1 = label, $2 = file, $3 = limit in bytes, $4 = what the limit is, $5 = how to fix it
  local size
  size=$(wc -c < "$2" | tr -d ' ')
  if [ "$size" -gt "$3" ]; then
    KERNEL_IMAGE_ERROR="$1: the kernel image is $size bytes, $((size - $3)) more than $4; $5"
    return 1
  fi
  if [ $((size * 10)) -gt $(($3 * 9)) ]; then
    echo "warning: $1: the kernel image is $size bytes, $((size * 100 / $3))% of $4" >&2
  fi
  return 0
}

kernel_pad() {  # $1 = pad file, $2 = boot sector source
  boot_sectors "$2" || return 1
  dd if=/dev/zero of="$1" bs=512 count="$BOOT_SECTORS" 2>/dev/null
}

kernel_place() {  # $1 = label, $2 = file, $3 = pad, $4 = offset, $5 = limit, $6 = what, $7 = fix
  image_fits "$1" "$2" "$5" "$6" "$7" || return 1
  dd if="$2" of="$3" bs=1 seek="$4" conv=notrunc 2>/dev/null
}

kernel_fits() {  # $1 = label, $2 = boot sector source, $3 = kernel image
  boot_sectors "$2" || return 1
  image_fits "$1" "$3" $((BOOT_SECTORS * 512)) \
    "the $((BOOT_SECTORS * 512)) bytes ($BOOT_SECTORS sectors) the boot sector reads" \
    "build it with -O2, split the test, or raise the sectors the boot sector reads (mov al, $BOOT_SECTORS after mov ah, 0x02 in $2; the pad follows it; at most 17 fit on the first track of the floppy)"
}

kernel_disk() {  # $1 = label, $2 = boot sector source, $3 = boot sector, $4 = kernel image, $5 = disk
  kernel_fits "$1" "$2" "$4" && kernel_pad "$5.pad" "$2" || return 1
  dd if="$4" of="$5.pad" conv=notrunc 2>/dev/null
  cat "$3" "$5.pad" > "$5"
}
