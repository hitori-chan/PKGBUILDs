#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# repo.sh build PKGBASE...: makepkg each PKGBASE in turn into pkg/<this machine's arch>, its local repository. It
#   refuses while an Arch update is pending: a package built against an older library breaks on an updated machine.
#   An 'any' package skips makepkg's dependency check.
# repo.sh publish ARCH: syncs the release ARCH, the pacman repository [hitori-chan], from the local repository
#   pkg/ARCH through a copy of the release in pkg/release-ARCH: a package goes up once it is its PKGBUILD's version
#   on origin/main, else the release keeps what it has. Each fork commit a PKGBUILD there pins is tagged
#   pkg/<release> on GitHub first, so its source stays fetchable after a rebase. DRY=1 lists the changes.
set -eu
cd "$(dirname "$0")"
P=$PWD DB=hitori-chan R=hitori-chan/PKGBUILDs

# echo what a PKGBUILD on origin/main sets: pb PKGBASE 'SHELL WORDS'
pb() { git show "origin/main:$1/PKGBUILD" 2> /dev/null | bash -c 'set +eu; . /dev/stdin > /dev/null 2>&1; eval "echo $0"' "$2"; }
# "FILENAME NAME BASE VERSION" of each package in a repository database
ls_db() { bsdtar -xOf "$1" '*/desc' | awk '/^%FILENAME%$/ { getline f } /^%NAME%$/ { getline n }
	/^%BASE%$/ { getline b } /^%VERSION%$/ { getline v; print f, n, b, v }'; }

build() {
	O=$P/pkg/$(uname -m) U=$P/pkg/updb
	# pending updates, as checkupdates finds them: the sync databases refreshed into a copy beside the local one
	rm -rf "$U" && mkdir -p "$U/sync" "$O" && ln -s /var/lib/pacman/local "$U/local"
	fakeroot -- pacman -Sy --disable-sandbox --dbpath "$U" --logfile /dev/null > /dev/null
	! pacman -Qu --dbpath "$U" || { echo 'updates pending: pacman -Syu first' >&2; exit 1; }
	for b; do
		cd "$P/$b"
		d=
		makepkg --printsrcinfo | grep -qx '	arch = any' && d=-d
		BUILDDIR=$P/pkg/build PKGDEST=$O SRCDEST=$P/src makepkg -fc --noconfirm $d > "$P/pkg/$b.log" 2>&1 ||
			{ tail -n 20 "$P/pkg/$b.log" >&2; exit 1; }
		rm -f "$O"/*-debug-*.pkg.tar.zst
		for f in $(PKGDEST=$O makepkg --packagelist); do
			[ ! -f "$f" ] || { repo-add -q -R "$O/$DB.db.tar.zst" "$f" && echo "${f##*/}"; }
		done
	done
}

tag() {
	git ls-tree --name-only origin/main | while read -r b; do
		# a PKGBUILD that pins a commit of a fork here: the fork, the commit, the release (pkgver's rN, else pkgver)
		set -- $(pb "$b" '${url:--} ${_commit:--} ${pkgver:--}')
		case $1 in https://github.com/hitori-chan/*) [ "$2" != - ] || continue ;; *) continue ;; esac
		f=${1#https://github.com/}
		case $3 in *.r*.g*) r=${3#*.r} && r=r${r%%.g*} ;; *) r=$3 ;; esac
		t=$(gh api "repos/$f/git/ref/tags/pkg/$r" -q .object.sha 2> /dev/null) || t=
		if [ -z "$t" ]; then
			gh api "repos/$f/git/refs" -f ref="refs/tags/pkg/$r" -f sha="$2" > /dev/null
		elif [ "$t" != "$2" ]; then
			echo "$b: pkg/$r is $t, the PKGBUILD pins $2" >&2 && exit 1
		fi
	done
}

publish() {
	S=$P/pkg/$1 M=$P/pkg/release-$1
	git fetch -q origin
	if [ ! -e "$M/$DB.db" ]; then
		gh release download "$1" -R "$R" -D "$M"
		for x in db files; do mv "$M/$DB.$x" "$M/$DB.$x.tar.zst" && ln -s "$DB.$x.tar.zst" "$M/$DB.$x"; done
	fi
	cd "$M"
	# the local packages at their PKGBUILD's version that the copy lacks (GitHub turns an asset name's ':' into '.'),
	# and the copy's packages whose PKGBUILD is gone
	get=$(ls_db "$S/$DB.db" | while read -r f n b v; do
		case $n in *-debug) continue ;; esac
		[ -e "$(echo "$f" | tr : .)" ] || [ "$v" != "$(pb "$b" '${epoch:+$epoch:}$pkgver-$pkgrel')" ] || echo "$f"
	done)
	gone=$(ls_db $DB.db | while read -r f n b _; do git cat-file -e "origin/main:$b/PKGBUILD" 2> /dev/null || echo "$n $f"; done)
	[ "${DRY:-0}" = 0 ] || { echo "get:" $get && echo "drop:" $(echo "$gone" | cut -d' ' -f1) && exit; }
	for f in $get; do
		g=$(echo "$f" | tr : .)
		ln "$S/$f" "$g" 2> /dev/null || cp "$S/$f" "$g"
		repo-add -q -R $DB.db.tar.zst "$g"
	done
	echo "$gone" | while read -r n f; do
		[ -z "$n" ] || { repo-remove -q $DB.db.tar.zst "$n" && rm "$f"; }
	done
	tag
	# the packages, then the database, then what it no longer names: a client never sees an entry without its file
	have=$(gh release view "$1" -R "$R" --json assets -q '.assets[] | "\(.name) \(.size)"')
	for f in *.pkg.tar.zst; do
		echo "$have" | grep -qxF "$f $(stat -c %s "$f")" || gh release upload "$1" -R "$R" --clobber "$f"
	done
	gh release upload "$1" -R "$R" --clobber $DB.db $DB.files
	echo "$have" | while read -r a _; do
		[ -z "$a" ] || [ -e "$a" ] || gh release delete-asset "$1" "$a" -R "$R" -y
	done
	echo $get
}

case ${1-}:$# in
build:*) shift && build "$@" ;;
publish:2) publish "$2" ;;
*) sed -n 3,9p "$0" >&2 && exit 2 ;;
esac
