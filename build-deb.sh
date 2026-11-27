#! /bin/bash

# Build the python-magnetgeo Debian packages from a git tag.
# Adapted from my-magnettools/build-deb.sh (same workflow and options):
# the upstream version comes from pyproject.toml instead of CMakeLists.txt.
#
# Release workflow (see docker/README.md for the Docker image):
#   1. set version = "x.y.z" in pyproject.toml and commit
#   2. ./build-deb.sh -c x.y.z        # new debian/changelog entry x.y.z-1
#   3. review debian/changelog, commit, then tag:
#        git tag -a vx.y.z -m "python_magnetgeo x.y.z"
#        git tag -a debian/x.y.z-1 -m "Debian x.y.z-1"
#   4. ./build-deb.sh                 # pdebuild in the cowbuilder chroot
# Later fixes for the same upstream version: commit them, then
#   ./build-deb.sh -p                 # debian/patches + changelog x.y.z-2
#   ./build-deb.sh

# set -x # force debug
set -eo pipefail # add flag to stop when command returns an error

# Debian source package name (debian/control "Source:")
PACKAGE=python-magnetgeo

# LNCMI apt repository, used to reuse an already published orig tarball
: ${REPO_URL:="http://euler.lncmig.local/~christophe.trophime@LNCMIG.local/debian"}

usage(){
   echo ""
   echo "Description:"
   echo "               Builds the debian packages from tag v<x.y.z>:"
   echo "               upstream sources from the tag, debian/ from HEAD"
   echo ""
   echo "Usage:"
   echo "               $(basename "$0") [ <option> ] ... ]"
   echo ""
   echo "Options:"
   echo "-a <arch>      Specify the architecture to build for (eg. amd64, arm64)"
   echo "-d <dist>      Specify the distribution to use (default: trixie)"
   echo "-v <x.y.z>     Specify upstream version to build (default: from debian/changelog)"
   echo "-t             Only create (or fetch) the orig tarball"
   echo "-c <x.y.z>     Add a debian/changelog entry for new upstream version x.y.z,"
   echo "               from the commit subjects since the last v* tag"
   echo "-p             Regenerate debian/patches from the upstream commits since tag v<x.y.z>,"
   echo "               except those listed in debian/patches-skip, and start the next"
   echo "               debian/changelog revision when the current one is tagged"
   echo ""
   echo "Environment:"
   echo "REPO_URL            LNCMI apt repository (default: $REPO_URL)"
   echo "LNCMI_APT_KEY_FILE  public key of that repository"
   echo "                    (default: ../apt-depot/lncmi-repo-ci-public-key.asc)"
   echo ""
   exit $1
}

ACTION=build
while getopts "ha:d:v:c:pt" option ; do
   case $option in
       h ) usage 0 ;;
       a ) ARCH=$OPTARG ;;
       d ) DIST=$OPTARG ;;
       v ) VERSION=$OPTARG ;;
       c ) ACTION=changelog; NEW_VERSION=$OPTARG ;;
       p ) ACTION=patches ;;
       t ) ACTION=tarball ;;
       ? ) usage 1 ;;
   esac
done
# shift to have the good number of other args
shift $((OPTIND - 1))

die(){ echo "Error: $*" >&2; exit 1; }
warn(){ echo "Warning: $*" >&2; }

# temporary directories, removed on exit
CLEANUP=()
trap 'rm -rf "${CLEANUP[@]}"' EXIT
# mktempdir <var>: create a temporary directory and store its path in <var>
# (not through $(...), whose subshell would not update CLEANUP)
mktempdir(){ local d; d=$(mktemp -d); CLEANUP+=("$d"); printf -v "$1" '%s' "$d"; }

TOPDIR=$(git rev-parse --show-toplevel)
cd "$TOPDIR"

# add parameters
: ${VERSION:="$(dpkg-parsechangelog -S Version | sed 's/-[^-]*$//')"}
: ${DIST:="trixie"}
: ${ARCH:="amd64"}
: ${LNCMI_APT_KEY_FILE:="$TOPDIR/../apt-depot/lncmi-repo-ci-public-key.asc"}

TAG=v${VERSION}
ORIG=$(dirname "$TOPDIR")/${PACKAGE}_${VERSION}.orig.tar.gz

# version declared in the [project] table of pyproject.toml, at a given
# commit, or in the working tree when called without argument
pyproject_version(){
    if [ -n "${1:-}" ]; then git show "$1":pyproject.toml; else cat pyproject.toml; fi \
        | awk '/^\[/ {p = ($0 == "[project]")} p && /^version *=/ {gsub(/^version *= *"|".*$/, ""); print; exit}'
}

check_tag(){
    git rev-parse -q --verify "refs/tags/$TAG" >/dev/null \
        || die "missing tag $TAG (create it on the release commit: git tag -a $TAG)"
    local pv=$(pyproject_version "$TAG")
    [ "$pv" = "$VERSION" ] \
        || die "pyproject.toml at $TAG says $pv, debian/changelog says $VERSION"
}

# Download the orig tarball already published in the LNCMI repository, if
# any: a regenerated one would differ and the repository would reject it.
# Checked through the signed InRelease -> Sources.gz -> orig tarball chain.
# Called as "fetch_published_orig && ...", where set -e does not apply:
# every step checks its own errors.
fetch_published_orig(){
    local name tmp sha dir osha
    name=$(basename "$ORIG")
    mktempdir tmp

    if ! curl -fsS -m 30 "$REPO_URL/dists/$DIST/InRelease" -o "$tmp/InRelease"; then
        warn "cannot reach $REPO_URL, not checking for a published $name"
        return 1
    fi
    [ -r "$LNCMI_APT_KEY_FILE" ] \
        || die "cannot read LNCMI_APT_KEY_FILE=$LNCMI_APT_KEY_FILE to verify $REPO_URL"
    gpg --dearmor < "$LNCMI_APT_KEY_FILE" > "$tmp/key.gpg" \
        || die "cannot read the key in $LNCMI_APT_KEY_FILE"
    gpgv --quiet --keyring "$tmp/key.gpg" --output "$tmp/Release" "$tmp/InRelease" 2>/dev/null \
        || die "bad signature on $REPO_URL/dists/$DIST/InRelease"

    sha=$(awk '/^SHA256:/ {s=1; next} /^[^ ]/ {s=0} s && $3 == "main/source/Sources.gz" {print $1}' "$tmp/Release")
    [ -n "$sha" ] || return 1
    curl -fsS -m 60 "$REPO_URL/dists/$DIST/main/source/Sources.gz" -o "$tmp/Sources.gz" \
        || die "cannot download $REPO_URL/dists/$DIST/main/source/Sources.gz"
    echo "$sha  $tmp/Sources.gz" | sha256sum -c --quiet - || die "Sources.gz does not match InRelease"

    read -r dir osha < <(gzip -dc "$tmp/Sources.gz" | awk -v P="$PACKAGE" -v F="$name" '
        /^Package:/            {pkg = $2; dir = ""; osha = ""}
        /^Directory:/          {dir = $2}
        /^Checksums-Sha256:/   {s = 1; next}
        /^[^ ]/                {s = 0}
        s && $3 == F           {osha = $1}
        /^$/ && pkg == P && osha != "" {print dir, osha; exit}
        END { if (pkg == P && osha != "") print dir, osha }') || true
    [ -n "$osha" ] || return 1

    echo "-- Downloading the published $name"
    curl -fsS -m 300 "$REPO_URL/$dir/$name" -o "$ORIG.part" \
        || { rm -f "$ORIG.part"; die "cannot download $REPO_URL/$dir/$name"; }
    echo "$osha  $ORIG.part" | sha256sum -c --quiet - || { rm -f "$ORIG.part"; die "$name does not match Sources.gz"; }
    mv "$ORIG.part" "$ORIG"
}

# The orig tarball must be identical for every Debian revision of a version:
# reuse it, else fetch the published one, else create it from the tag.
ensure_orig(){
    if [ -f "$ORIG" ]; then
        echo "-- Reusing $ORIG"
        return
    fi
    fetch_published_orig && return
    # Only a first revision (-1) creates its tarball: later ones must reuse
    # the published one, a recreated tarball would be rejected
    local debversion
    debversion=$(dpkg-parsechangelog -S Version)
    [ "${debversion##*-}" = "1" ] \
        || die "$debversion must reuse the published $(basename "$ORIG"), which could not be fetched; copy it to $ORIG"
    echo "-- Creating $ORIG from $TAG"
    git archive --format=tar --prefix="${PACKAGE}-${VERSION}/" "$TAG" -- . ':!debian' \
        | gzip -n -9 > "$ORIG.part"
    mv "$ORIG.part" "$ORIG"
}

do_tarball(){
    check_tag
    ensure_orig
    echo "$ORIG"
}

# upstream_changes: set UPSTREAM_CHANGES to the files changed since $TAG that
# belong to the source tarball, at the tag or at HEAD: git archive decides,
# so debian/ and the export-ignore paths of .gitattributes are left out
upstream_changes(){
    mapfile -t UPSTREAM_CHANGES < <(LC_ALL=C comm -12 \
        <(git diff --name-only "$TAG" HEAD -- . ':!debian' | LC_ALL=C sort -u) \
        <({ git archive "$TAG" | tar -t; git archive HEAD | tar -t; } | grep -v '/$' | LC_ALL=C sort -u))
}

# git pathspecs for UPSTREAM_CHANGES (file names taken literally)
upstream_pathspecs(){
    printf ':(literal)%s\n' "${UPSTREAM_CHANGES[@]}"
}

# Commits that must not become patches, one per line in debian/patches-skip:
#   <commit> [comment]        (# starts a comment)
SKIP_FILE=debian/patches-skip

# read_skipped: set SKIPPED to the full ids of the commits in $SKIP_FILE
read_skipped(){
    SKIPPED=()
    [ -f "$SKIP_FILE" ] || return 0
    local c rest sha
    while read -r c rest; do
        [ -n "$c" ] || continue
        sha=$(git rev-parse -q --verify "${c}^{commit}") || die "$SKIP_FILE: unknown commit $c"
        SKIPPED+=("$sha")
    done < <(sed 's/#.*//' "$SKIP_FILE")
}

# upstream_commits: set UPSTREAM_COMMITS to the commits since $TAG that change
# files of the source tarball, oldest first, without the skipped ones
upstream_commits(){
    upstream_changes
    read_skipped
    UPSTREAM_COMMITS=()
    [ ${#UPSTREAM_CHANGES[@]} -gt 0 ] || return 0
    local c
    while read -r c; do
        [[ " ${SKIPPED[*]} " == *" $c "* ]] || UPSTREAM_COMMITS+=("$c")
    done < <(upstream_pathspecs | xargs -d '\n' git rev-list --reverse "$TAG"..HEAD --)
}

# commit ids recorded in the "From <id>" line of the patches of a tree-ish
# (default: the working tree)
patched_commits(){
    if [ -n "${1:-}" ]; then
        git archive "$1" debian/patches 2>/dev/null | tar -xO --wildcards '*.patch' 2>/dev/null || true
    else
        cat debian/patches/*.patch 2>/dev/null || true
    fi | sed -n 's/^From \([0-9a-f]\{40\}\) .*/\1/p'
}

do_build(){
    check_tag
    # pdebuild does not create the cowbuilder base (path as in ~/.pbuilderrc)
    local base="/var/cache/pbuilder/${DIST}-${ARCH}/base.cow"
    [ -d "$base" ] \
        || die "no cowbuilder base for ${DIST}-${ARCH} ($base); create it first with:
    $TOPDIR/../apt-depot/distro.sh create_cowbuilder $DIST $ARCH
(for a suite not yet in the LNCMI repo: distro.sh create_repo $DIST $ARCH)"
    [ -z "$(git status --porcelain -- debian)" ] \
        || die "debian/ has uncommitted changes; they would be ignored (debian/ is taken from HEAD)"
    [ "$(dpkg-parsechangelog -S Distribution)" != "UNRELEASED" ] \
        || warn "debian/changelog distribution is UNRELEASED"

    # upstream commits since the tag neither patched nor listed in $SKIP_FILE
    upstream_commits
    local patched c missing=()
    patched=$(patched_commits)
    for c in "${UPSTREAM_COMMITS[@]}"; do
        grep -qx "$c" <<< "$patched" || missing+=("$(git log -1 --format='%h %s' "$c")")
    done
    [ ${#missing[@]} -eq 0 ] \
        || warn "upstream commit(s) since $TAG neither in debian/patches nor in $SKIP_FILE, not built (see -p):$(printf '\n    %s' "${missing[@]}")"

    ensure_orig

    local work
    mktempdir work
    local src="$work/${PACKAGE}-${VERSION}"
    mkdir -p "$src"
    tar -C "$src" --strip-components=1 -xzf "$ORIG"
    cp "$ORIG" "$work/"
    git archive HEAD debian | tar -C "$src" -x

    cd "$src"
    # sudo-rs ignores 'sudo -E': keep DIST/ARCH and load the user's pbuilderrc explicitly
    DIST=${DIST} ARCH=${ARCH} pdebuild --pbuilderroot "sudo --preserve-env=DIST,ARCH" \
        --configfile "$HOME/.pbuilderrc"
}

do_changelog(){
    [ -z "$(git status --porcelain -- debian/changelog debian/patches "$SKIP_FILE")" ] \
        || die "debian/changelog, debian/patches or $SKIP_FILE has uncommitted changes"
    # the patches will be dropped: their commits must be in the new version
    local c
    for c in $(patched_commits); do
        git merge-base --is-ancestor "$c" HEAD \
            || die "debian/patches has a patch from commit $c, which is not in HEAD: it would be lost in v$NEW_VERSION"
    done
    local pv=$(pyproject_version)
    [ "$pv" = "$NEW_VERSION" ] \
        || die "pyproject.toml says version = \"$pv\": set version = \"$NEW_VERSION\" first"
    ! git rev-parse -q --verify "refs/tags/v$NEW_VERSION" >/dev/null \
        || die "tag v$NEW_VERSION already exists"

    local prev
    prev=$(git describe --tags --abbrev=0 --match 'v*') || die "no v* tag before HEAD"
    echo "-- New entry ${NEW_VERSION}-1 from the commits since $prev"
    dch -v "${NEW_VERSION}-1" -D unstable "New upstream release ${NEW_VERSION}"

    # Commits that change files of the new tarball (git archive of HEAD,
    # which v$NEW_VERSION will tag) or delete files: debian/, export-ignore
    # paths (tooling, notes...) and commits in $SKIP_FILE are left out
    local files=() commits=()
    mapfile -t files < <(LC_ALL=C comm -12 \
        <(git diff --name-only "$prev" HEAD -- . ':!debian' | LC_ALL=C sort -u) \
        <({ git archive HEAD | tar -t; git diff --name-only --diff-filter=D "$prev" HEAD; } \
              | grep -v '/$' | LC_ALL=C sort -u))
    read_skipped
    if [ ${#files[@]} -gt 0 ]; then
        while read -r c; do
            [[ " ${SKIPPED[*]} " == *" $c "* ]] || commits+=("$c")
        done < <(printf ':(literal)%s\n' "${files[@]}" \
                     | xargs -d '\n' git rev-list --reverse --no-merges "$prev"..HEAD --)
    fi

    # their subjects, without version bumps
    for c in "${commits[@]}"; do git log -1 --format='%s' "$c"; done \
        | sed -E 's/^\[ci skip\] *//' \
        | { grep -viE '^(up|bump|update|upgrade)\b.*\bversion\b|^new release|^up to [0-9.]+' || true; } \
        | while read -r line; do dch -a -- "$line"; done

    # a new upstream version has no patches: the tag v$NEW_VERSION, made on
    # HEAD, contains every commit the previous revisions carried as patches
    if ls debian/patches/*.patch >/dev/null 2>&1 || [ -s debian/patches/series ]; then
        rm -f debian/patches/*.patch
        : > debian/patches/series
        echo "-- debian/patches emptied: its fixes are part of v${NEW_VERSION}"
    fi
    if [ -f "$SKIP_FILE" ] && grep -qvE '^[[:space:]]*(#|$)' "$SKIP_FILE"; then
        local header
        header=$(grep -E '^[[:space:]]*#' "$SKIP_FILE" || true)
        printf '%s\n' "$header" > "$SKIP_FILE"
        echo "-- $SKIP_FILE reset: its commits are all before v${NEW_VERSION}"
    fi

    echo "-- Review debian/changelog, then commit (git add debian) and tag:"
    echo "   git tag -a v${NEW_VERSION} -m \"python_magnetgeo ${NEW_VERSION}\""
    echo "   git tag -a debian/${NEW_VERSION}-1 -m \"Debian ${NEW_VERSION}-1\""
}

do_patches(){
    check_tag
    [ -z "$(git status --porcelain -- debian/patches debian/changelog)" ] \
        || die "debian/patches or debian/changelog has uncommitted changes"
    mkdir -p debian/patches
    rm -f debian/patches/*.patch

    # one patch per commit, limited to the files of the source tarball:
    # commits touching nothing else (docker/, contrib/...) give no patch
    upstream_commits
    local n=0 c
    for c in "${UPSTREAM_COMMITS[@]}"; do
        n=$((n + 1))
        upstream_pathspecs | xargs -d '\n' git format-patch --quiet --no-signature --no-numbered \
            --start-number "$n" -o debian/patches -1 "$c" --
    done
    (cd debian/patches && ls *.patch 2>/dev/null || true) > debian/patches/series
    echo "-- $n patch(es) from $TAG..HEAD in debian/patches (${#SKIPPED[@]} commit(s) skipped by $SKIP_FILE)"

    # changelog: once the current revision is released (tagged), start the
    # next one, listing the patches it does not have yet
    local top rev prev new=()
    top=$(dpkg-parsechangelog -S Version)
    rev=${top##*-}
    if ! git rev-parse -q --verify "refs/tags/debian/$top" >/dev/null; then
        echo "-- debian/changelog: $top is not tagged yet, entry left as is"
    elif ! [[ "$rev" =~ ^[0-9]+$ ]]; then
        echo "-- debian/changelog: cannot compute the revision after $top, add the entry with dch"
    else
        prev=$(patched_commits "debian/$top")
        for c in "${UPSTREAM_COMMITS[@]}"; do
            grep -qx "$c" <<< "$prev" || new+=("$c")
        done
        if [ ${#new[@]} -gt 0 ]; then
            local next="${top%-*}-$((rev + 1))"
            echo "-- debian/changelog: new entry $next"
            dch -v "$next" -D unstable -- "$(git log -1 --format=%s "${new[0]}")"
            for c in "${new[@]:1}"; do
                dch -a -- "$(git log -1 --format=%s "$c")"
            done
        fi
    fi
    echo "-- Review debian/patches and debian/changelog; to drop a patch for good,"
    echo "   add its commit to $SKIP_FILE and run -p again. Then commit."
}

do_$ACTION

# # upload new package to Lncmi package repository
# cd /var/cache/pbuilder/$DIST-$ARCH/results
# dupload -t euler_$DIST
