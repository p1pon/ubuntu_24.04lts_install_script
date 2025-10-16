#!/bin/bash

# Ubuntu 20.04 LTS Installer with French, ZRAM, BTRFS, Snapper, and GRUB Snapshots

# Check if running as root
if [ "$(id -u)" -ne 0 ]; then
    echo "This script must be run as root. Use 'sudo ./script.sh'"
    exit 1
fi

# Set variables
TARGET_DISK="/dev/sda"  # CHANGE THIS TO YOUR TARGET DISK
HOSTNAME="ubuntu-focal"
USERNAME="utilisateur"
USERPASS="changeme"
ROOTPASS="changeme"
TIMEZONE="Europe/Paris"
KEYBOARD="fr"
LANG="fr_FR.UTF-8"

# Update live session
apt-get update

# Install required packages
apt-get install -y \
    btrfs-progs \
    snapper \
    grub-btrfs \
    zram-config \
    language-pack-fr \
    locales

# Set locale
locale-gen $LANG
update-locale LANG=$LANG

# Partition and format disk
echo "Partitioning $TARGET_DISK..."
sgdisk -Z $TARGET_DISK
sgdisk -n 1:0:+512M -t 1:ef00 $TARGET_DISK  # EFI
sgdisk -n 2:0:0 -t 2:8300 $TARGET_DISK      # Root

# Create filesystems
mkfs.vfat -F32 "${TARGET_DISK}1"
mkfs.btrfs -f "${TARGET_DISK}2"

# Mount root
mount "${TARGET_DISK}2" /mnt

# Create BTRFS subvolumes
btrfs subvolume create /mnt/@
btrfs subvolume create /mnt/@home
btrfs subvolume create /mnt/@snapshots
btrfs subvolume create /mnt/@var_log

# Unmount and remount with subvolumes
umount /mnt
mount -o subvol=@ "${TARGET_DISK}2" /mnt
mkdir -p /mnt/{home,.snapshots,var/log}
mount -o subvol=@home "${TARGET_DISK}2" /mnt/home
mount -o subvol=@snapshots "${TARGET_DISK}2" /mnt/.snapshots
mount -o subvol=@var_log "${TARGET_DISK}2" /mnt/var/log

# Mount EFI
mkdir -p /mnt/boot/efi
mount "${TARGET_DISK}1" /mnt/boot/efi

# Install base system
debconf-set-selections <<< "locales locales/default_environment_locale select $LANG"
debconf-set-selections <<< "locales locales/locales_to_be_generated multiselect $LANG UTF-8"
debconf-set-selections <<< "keyboard-configuration keyboard-configuration/layout select $KEYBOARD"
debconf-set-selections <<< "keyboard-configuration keyboard-configuration/variant select French"

debconf-set-selections <<< "ubuntu-minimal ubuntu-minimal/restart select now"
apt-get install -y ubuntu-minimal

# Configure fstab
echo "UUID=$(blkid -s UUID -o value "${TARGET_DISK}1") /boot/efi vfat defaults 0 1" >> /mnt/etc/fstab
echo "UUID=$(blkid -s UUID -o value "${TARGET_DISK}2") / btrfs subvol=@,compress=zstd,ssd,noatime 0 0" >> /mnt/etc/fstab
echo "UUID=$(blkid -s UUID -o value "${TARGET_DISK}2") /home btrfs subvol=@home,compress=zstd,ssd,noatime 0 0" >> /mnt/etc/fstab
echo "UUID=$(blkid -s UUID -o value "${TARGET_DISK}2") /.snapshots btrfs subvol=@snapshots,compress=zstd,ssd,noatime 0 0" >> /mnt/etc/fstab
echo "UUID=$(blkid -s UUID -o value "${TARGET_DISK}2") /var/log btrfs subvol=@var_log,compress=zstd,ssd,noatime 0 0" >> /mnt/etc/fstab

# Configure snapper
cat > /mnt/etc/snapper/configs/root <<EOF
# subvolume to snapshot
SUBVOLUME="/"

# filesystem type
FSTYPE="btrfs"

# btrfs qgroup for space aware cleanup algorithms
QGROUP="1/0"

# fraction of free space for free space for snapshots
SPACE_LIMIT="0.1"

# users and groups allowed to work with config
ALLOW_USERS=""
ALLOW_GROUPS=""

# sync users and groups from ALLOW_USERS and ALLOW_GROUPS to .snapshots directory
SYNC_ACL="yes"

# start comparing pre- and post-snapshot in background after creating
# post-snapshot
BACKGROUND_COMPARISON="yes"

# run daily number cleanup
NUMBER_CLEANUP="yes"

# limit for number cleanup
NUMBER_MIN_AGE="1800"
NUMBER_LIMIT="50"
NUMBER_LIMIT_IMPORTANT="10"

# create hourly snapshots
TIMELINE_CREATE="yes"

# cleanup hourly snapshots after some time
TIMELINE_CLEANUP="yes"

# limits for timeline cleanup
TIMELINE_MIN_AGE="1800"
TIMELINE_LIMIT_HOURLY="10"
TIMELINE_LIMIT_DAILY="10"
TIMELINE_LIMIT_WEEKLY="0"
TIMELINE_LIMIT_MONTHLY="10"
TIMELINE_LIMIT_YEARLY="10"

# cleanup empty pre-post-pairs
EMPTY_PRE_POST_CLEANUP="yes"

# limits for empty pre-post-pair cleanup
EMPTY_PRE_POST_MIN_AGE="1800"
EOF

# Configure GRUB for snapshots
cat > /mnt/etc/default/grub <<EOF
GRUB_DEFAULT="0"
GRUB_TIMEOUT="5"
GRUB_DISTRIBUTOR="Ubuntu"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"
GRUB_CMDLINE_LINUX=""
GRUB_BTRFS_SNAPSHOT_BOOTENTRY="true"
GRUB_BTRFS_SNAPSHOT_BOOTENTRY_NAME="Ubuntu 20.04 LTS - Snapshot"
GRUB_BTRFS_SNAPSHOT_BOOTENTRY_PATH="/.snapshots"
GRUB_BTRFS_SNAPSHOT_BOOTENTRY_PREFIX="snapshot"
EOF

# Chroot and finish setup
mount -t proc proc /mnt/proc
mount -t sysfs sys /mnt/sys
mount -o bind /dev /mnt/dev

chroot /mnt /bin/bash <<EOF
# Set timezone
ln -sf /usr/share/zoneinfo/$TIMEZONE /etc/localtime
echo "$TIMEZONE" > /etc/timezone

# Set hostname
echo "$HOSTNAME" > /etc/hostname

# Set root password
echo "root:$ROOTPASS" | chpasswd

# Create user
useradd -m -s /bin/bash $USERNAME
echo "$USERNAME:$USERPASS" | chpasswd
usermod -aG sudo $USERNAME

# Install additional packages
apt-get update
apt-get install -y \
    zram-config \
    grub-btrfs \
    snapper \
    language-pack-fr \
    locales

# Enable zram
systemctl enable zram-config

# Update initramfs
update-initramfs -u -k all

# Update GRUB
update-grub

# Enable snapper timers
systemctl enable snapper-timeline.timer
systemctl enable snapper-cleanup.timer

# Create first snapshot
snapper -c root create --description "First snapshot"
EOF

# Unmount everything
umount -R /mnt

echo "Installation complete! Reboot your system."
