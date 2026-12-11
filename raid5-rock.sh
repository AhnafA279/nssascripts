#!/usr/bin/env bash
# Rocky Linux, Lab 4 Activity 4. Run in the storage VM.
set -euo pipefail
die() { echo "$*" >&2; exit 1; }
inventory() { lsblk -o NAME,PATH,SIZE,TYPE,FSTYPE,MOUNTPOINTS; }
verify() {
    hostname
    date
    cat /proc/mdstat
    inventory
    if [[ -b /dev/md1 ]]; then mdadm --detail /dev/md1; fi
    for dir in /media/samba{1..3}; do
        findmnt --mountpoint "$dir" || echo "$dir is not mounted"
    done
}
case "${1:-inspect}" in
    inspect) inventory; exit ;;
    verify) verify; exit ;;
    build) ;;
    *) die 'Usage: bash raid5.sh [inspect|build|verify]' ;;
esac
[[ $EUID == 0 ]] || die 'Use sudo bash raid5.sh build'
for cmd in mdadm parted partprobe udevadm mkfs.ext4; do
    command -v "$cmd" >/dev/null || die "Missing $cmd. Install dependencies: sudo dnf install mdadm parted e2fsprogs"
done
exec 9>/run/raid5-practice.lock
flock -n 9 || die 'Another build is running.'
[[ ! -e /dev/md1 && ! -e /sys/block/md1 ]] || die '/dev/md1 exists. Use verify to inspect it.'
inventory
echo 'Lab layout: /dev/md1, three 2 GiB GPT partitions, ext4, /media/samba1 through samba3.'
read -r -p 'Enter three NEW empty disk paths, separated by spaces: ' -a input
[[ ${#input[@]} == 3 ]] || die 'Exactly three disks are required.'
disks=()
for path in "${input[@]}"; do
    disk=$(realpath -e -- "$path")
    [[ $disk == /dev/* && -b $disk ]] || die "Invalid device: $path"
    [[ $(lsblk -dnro TYPE "$disk") == disk ]] || die "$disk is not a whole disk."
    [[ $(lsblk -nrpo NAME "$disk") == "$disk" ]] || die "$disk has partitions or dependent devices."
    [[ -z $(lsblk -dnro MOUNTPOINTS "$disk") ]] || die "$disk is mounted."
    signatures=$(wipefs --noheadings --output TYPE "$disk")
    [[ -z $signatures ]] || die "$disk already contains a disk or filesystem signature."
    (( $(blockdev --getro "$disk") == 0 )) || die "$disk is read-only."
    (( $(blockdev --getsize64 "$disk") >= 4000000000 )) || die "$disk is too small for this layout."
    for seen in "${disks[@]}"; do [[ $disk != "$seen" ]] || die 'Duplicate disk.'; done
    disks+=("$disk")
done
for dir in /media/samba{1..3}; do
    [[ ! -L $dir ]] || die "$dir is a symbolic link."
    if [[ -e $dir ]]; then
        [[ -d $dir ]] || die "$dir is not a directory."
        ! mountpoint -q "$dir" || die "$dir is mounted."
        [[ -z $(ls -A "$dir") ]] || die "$dir is not empty."
    fi
done
echo "Create RAID 5 on: ${disks[*]}"
read -r -p 'Compare these with the new VMware disks. Type BUILD to continue: ' answer
[[ $answer == BUILD ]] || die 'Cancelled.'
mdadm --create /dev/md1 --level=5 --raid-devices=3 "${disks[@]}"
udevadm settle
sector_size=$(blockdev --getss /dev/md1)
alignment=$((1024 * 1024 / sector_size))
partition_size=$((2 * 1024 * 1024 * 1024 / sector_size))
parted -s /dev/md1 mklabel gpt
for i in 1 2 3; do
    start=$((alignment + (i - 1) * partition_size))
    end=$((start + partition_size - 1))
    parted -s /dev/md1 mkpart "data$i" ext4 "${start}s" "${end}s"
done
partprobe /dev/md1
udevadm settle
for i in 1 2 3; do
    part=/dev/md1p$i
    [[ -b $part ]] || die "Missing $part. Inspect with lsblk."
    mkfs.ext4 "$part"
    mkdir -p "/media/samba$i"
    mount "$part" "/media/samba$i"
done
verify
