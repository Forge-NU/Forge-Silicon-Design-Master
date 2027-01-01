#!/usr/bin/env bash
# Per-user Git LFS, for projects that lock cells with Git LFS locks
# (FORGE_LOCK_BACKEND=lfs). VLAB hosts do not install git-lfs and users have
# no root, so unpack the official release for linux-amd64 into
#   $FORGE_EDA_STATE/git-lfs-<version>/git-lfs
# and link it as $FORGE_EDA_STATE/bin/git-lfs, which every forge command puts
# on PATH (forge/lib/common.sh), so "git lfs ..." works inside forge. It does
# not run "git lfs install" (Forge only uses locks, not LFS file storage, and
# its own git hooks), so your ~/.gitconfig is not changed.
#
# "forge install" runs this when FORGE_LOCK_BACKEND=lfs; safe to rerun.
# Offline: put the release tarball in $FORGE_EDA_STATE/archives/, or name it
# with FORGE_GIT_LFS_TARBALL=FILE. The tarball must match the SHA-256 below.
set -euo pipefail
source "$(dirname -- "$0")/../lib/common.sh"

LFS_VERSION=3.8.1
LFS_SHA256=e72cf723a4a660438862282e8aecf3885fc8123e88bfcad534cf6b941a354b75
LFS_FILE=git-lfs-linux-amd64-v$LFS_VERSION.tar.gz
LFS_URL=https://github.com/git-lfs/git-lfs/releases/download/v$LFS_VERSION/$LFS_FILE

[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || forge_die 'git-lfs: this installer is for x86_64 Linux only.'
for cmd in tar sha256sum; do command -v "$cmd" >/dev/null || forge_die "git-lfs: missing $cmd"; done
forge_home_path "$FORGE_EDA_STATE"
root=$FORGE_EDA_STATE/git-lfs-$LFS_VERSION
link=$FORGE_EDA_STATE/bin/git-lfs

make_link() {
    mkdir -p -- "$FORGE_EDA_STATE/bin"
    ln -sfn -- "../git-lfs-$LFS_VERSION/git-lfs" "$link"
}
if [[ -x $root/git-lfs ]]; then
    make_link
    echo "git-lfs: ok ($root, $("$link" version 2>/dev/null | head -n 1))"
    exit 0
fi

umask 077
mkdir -p -- "$FORGE_EDA_STATE"
[[ -O $FORGE_EDA_STATE ]] || forge_die 'git-lfs: the state folder is not owned by you.'
stage=$(mktemp -d "$FORGE_EDA_STATE/git-lfs-download.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT

tarball=${FORGE_GIT_LFS_TARBALL:-}
if [[ -z $tarball && -f $FORGE_EDA_STATE/archives/$LFS_FILE ]]; then
    tarball=$FORGE_EDA_STATE/archives/$LFS_FILE
fi
if [[ -n $tarball ]]; then
    [[ -f $tarball ]] || forge_die "git-lfs: no such file: $tarball"
    echo "git-lfs: using $tarball"
    cp -- "$tarball" "$stage/$LFS_FILE"
else
    command -v curl >/dev/null || forge_die 'git-lfs: missing curl'
    echo "git-lfs: downloading $LFS_URL"
    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --max-time 300 \
        "$LFS_URL" -o "$stage/$LFS_FILE" ||
        forge_die "git-lfs: could not download $LFS_URL. Download it on another computer, put it in $FORGE_EDA_STATE/archives/, and run forge install again."
fi
got=$(sha256sum "$stage/$LFS_FILE" | cut -d ' ' -f 1)
[[ $got == "$LFS_SHA256" ]] ||
    forge_die "git-lfs: the download does not match the expected SHA-256 ($got, expected $LFS_SHA256); not installed."

mkdir "$stage/x"
tar -xzf "$stage/$LFS_FILE" -C "$stage/x" --no-same-owner --no-same-permissions
bin=$stage/x/git-lfs-$LFS_VERSION/git-lfs
[[ -f $bin ]] || forge_die "git-lfs: the archive has no git-lfs-$LFS_VERSION/git-lfs."
chmod u+x -- "$bin"
"$bin" version 2>/dev/null | grep -q "git-lfs/$LFS_VERSION" || forge_die 'git-lfs: the unpacked program does not run on this computer.'
mv -T -- "$stage/x/git-lfs-$LFS_VERSION" "$root"
make_link
echo "git-lfs $LFS_VERSION ready: $link -> $root/git-lfs"
