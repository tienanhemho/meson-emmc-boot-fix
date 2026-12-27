#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'Usage: %s [--check|--apply|--rollback] [BOOT_EMMC_MOUNTPOINT]\n' "$0"
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

mode=${1:---check}
boot=/boot
case "$mode" in
    --check|--apply|--rollback) (( $# <= 2 )) || fail 'Unexpected argument.'
        boot=${2:-/boot} ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 1 ;;
esac

boot_device=$(findmnt -n -o SOURCE --mountpoint "$boot") ||
    fail "$boot must be the mounted BOOT_EMMC partition."
disk=$(lsblk -dn -o PKNAME "$boot_device")
[[ $disk =~ ^mmcblk[0-9]+$ &&
   $(cat "/sys/class/block/$disk/device/type") == MMC &&
   $(lsblk -dn -o LABEL "$boot_device") == BOOT_EMMC &&
   $(findmnt -n -o FSTYPE --mountpoint "$boot") == vfat ]] ||
    fail "$boot_device is not a FAT BOOT_EMMC partition on internal MMC."

original=$boot/extlinux/extlinux.conf
stock=$boot/extlinux/extlinux-stock.conf
trial=$boot/extlinux/extlinux-emmc-nocopy.conf
compatible=$(tr '\000' '\n' </proc/device-tree/compatible)
if grep -Fx 'cyx,a95xf3-air' <<<"$compatible" >/dev/null; then
    dtb=dtb/amlogic/meson-sm1-a95xf3-air.dtb
    stock_hash=52db7186f7d2bac969ef464f07603ec797f7500e6847ae385cb847b328d8a4f9
    image_hash=00ef906a5451668f9d7ff0b09afd74c9745baf09120be92faad48851ceaf8130
    initrd_hash=db87c8100a649ae6984d962da9a2ef821b79b06c6e1b5b268e3f2265df1d2d88
    dtb_hash=8d22d17fe55827e8bb655b4bc13637408b0ca0b26124a11f89492f9a587e23de
    uboot_hash=3b220c37c28d726221a949463a22cd967af4c50ee13cf7833ad929865bffa4b7
    marker=a95x_boot.test=nocopy
elif grep -Fx 'amlogic,p281' <<<"$compatible" >/dev/null; then
    dtb=dtb/amlogic/meson-gxl-s905w-p281.dtb
    stock_hash=86a38dad081e8447770c8477ff53b7e5bb960df77f3739ae793ff8c3bf358100
    image_hash=7426d97e4d0789e3ac0a3c462c97ddbbd9761e8c7ad00763771deab90c184d06
    initrd_hash=f429f250a6b5c8bdd88b52bde4197257ed5a12e809456d152b8fc54c6121e5f1
    dtb_hash=a168f38ed8c70e3890b0e9fd3b36a92cde673f884e60c8ccccb82b531b1060e8
    uboot_hash=207cdbe16145bea4602d62cde4c5e1083f30c5742beef714bec259d15c94545c
    marker=p281_boot.test=nocopy
else
    fail 'This board needs its own verified boot profile.'
fi
padded=${dtb%.dtb}-nocopy.dtb

check_hash() {
    printf '%s  %s\n' "$1" "$2" | sha256sum --check --status
}

if [[ $mode == --rollback ]]; then
    (( EUID == 0 )) || fail 'Run rollback with sudo.'
    if check_hash "$stock_hash" "$original" 2>/dev/null; then
        printf 'The original configuration is already active.\n'
        exit 0
    fi
    [[ ! -e $original ]] || fail "$original exists and differs from the original backup."
    check_hash "$stock_hash" "$stock" || fail 'Original backup missing or does not match.'
    mv -T -- "$stock" "$original"
    sync -f "$boot"
    printf 'Original configuration restored. Reboot when ready.\n'
    exit 0
fi

printf 'Model: '
tr -d '\000' </proc/device-tree/model
printf '\nKernel: %s\nBoot partition: %s\n' "$(uname -r)" "$boot_device"

if (( $# == 2 )); then
    lsblk -nr -o LABEL "/dev/$disk" | grep -Fx ROOT_EMMC >/dev/null ||
        fail 'Target eMMC has no ROOT_EMMC partition.'
else
    root_device=$(findmnt -n -o SOURCE --mountpoint /)
    [[ $(lsblk -dn -o PKNAME "$root_device") == "$disk" &&
       $(lsblk -dn -o LABEL "$root_device") == ROOT_EMMC ]] ||
        fail 'The system must be running from ROOT_EMMC, or you must specify the mounted BOOT_EMMC partition.'
fi

# Check the boot files against the selected profile.
(
    cd "$boot"
    sha256sum --check <<HASHES
$image_hash  Image
$initrd_hash  uInitrd
$dtb_hash  $dtb
$uboot_hash  u-boot.emmc
2e572182b346640fefd28e1071c17a1a3414158bd91867b6d7f88130999ee1ae  emmc_autoscript
HASHES
) || fail 'The boot files differ from the tested set. No changes made.'

if [[ ! -e $original ]]; then
    check_hash "$stock_hash" "$stock" ||
        fail 'The default extlinux configuration is missing and no matching backup exists.'
    [[ -f $boot/boot.scr && -f $trial && -f $boot/$padded ]] ||
        fail 'Existing boot workaround is incomplete; use --rollback.'
    if grep -Fx -- "$marker" < <(tr ' ' '\n' </proc/cmdline) >/dev/null; then
        printf 'Workaround is configured and was used by the running kernel.\n'
    else
        printf 'Workaround files exist. Use --check after reboot to verify the running kernel.\n'
    fi
    exit 0
fi

check_hash "$stock_hash" "$original" || fail 'The active extlinux configuration differs from the tested one.'
[[ ! -e $boot/boot.scr.uimg && ! -e $stock ]] || fail 'An alternate boot script or stock backup already exists.'
if [[ $mode == --check ]]; then
    printf 'Boot profile matches. Run with --apply to prepare the workaround on %s.\n' "$boot"
    exit 0
fi

(( EUID == 0 )) || fail 'Run --apply with sudo.'
command -v mkimage >/dev/null || fail 'Install u-boot-tools first.'
work=$(mktemp -d "$boot/.a95x-boot.XXXXXX")
cleanup() {
    rm -f -- "$work/boot.cmd" "$work/boot.scr" "$work/padded.dtb" "$work/trial.conf"
    rmdir -- "$work"
}
trap cleanup EXIT

cp -- "$boot/$dtb" "$work/padded.dtb"
truncate -s +65536 "$work/padded.dtb"
sed -e "s|/$dtb|/$padded|" \
    -e "/^[[:space:]]*append /s/[[:space:]]*$/ $marker/" \
    "$original" >"$work/trial.conf"

cat >"$work/boot.cmd" <<'SCRIPT'
echo Trying eMMC boot without initramfs or FDT relocation
setenv initrd_high 0xffffffffffffffff
setenv fdt_high 0xffffffffffffffff
sysboot ${devtype} ${devnum}:${distro_bootpart} any ${pxefile_addr_r} /extlinux/extlinux-emmc-nocopy.conf
echo Trying original eMMC boot configuration
setenv initrd_high
setenv fdt_high
sysboot ${devtype} ${devnum}:${distro_bootpart} any ${pxefile_addr_r} /extlinux/extlinux-stock.conf
SCRIPT
SOURCE_DATE_EPOCH=1767225600 mkimage -A arm64 -O linux -T script -C none \
    -n 'A95X eMMC no-relocation test' -d "$work/boot.cmd" "$work/boot.scr" >/dev/null

for destination in "$trial" "$boot/$padded" "$boot/boot.scr"; do
    case "$destination" in
        "$trial") source_file=$work/trial.conf ;;
        "$boot/$padded") source_file=$work/padded.dtb ;;
        *) source_file=$work/boot.scr ;;
    esac
    if [[ -e $destination ]]; then
        cmp -s -- "$source_file" "$destination" ||
            fail "$destination already exists and has different contents."
    else
        mv -T -- "$source_file" "$destination"
    fi
done
sync -f "$boot"
mv -T -- "$original" "$stock"
sync -f "$boot"
printf 'Prepared the workaround. Reboot when ready, then run --check.\n'
