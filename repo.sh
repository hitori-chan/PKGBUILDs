#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# repo.sh build PKGBASE...: makepkg each PKGBASE in turn into pkg/<this machine's arch>, its local repository, in a
#   clean Arch root of its own (pkg/root, brought up to date first): nothing is installed here, no sudo, and the
#   packages link what `pacman -Syu` brings next, also when only their old builds hold it back. A PKGBASE finds the
#   ones before it. The log is pkg/PKGBASE.log. A package that links a library whose soname it does not name fails
#   (sonames.sh). Install: sudo pacman -Syu --config pkg/pacman.conf
# repo.sh check: resolves each package of the local repository against Arch's current ones: a soname that moved on
#   names the package to rebuild.
# repo.sh publish ARCH: syncs the release ARCH, the pacman repository [hitori-chan], from the local repository
#   pkg/ARCH (checked first, on a machine of that arch) through a copy of the release in pkg/release-ARCH: a package
#   goes up once it is its PKGBUILD's version on origin/main, else the release keeps what it has. Each fork commit a
#   PKGBUILD there pins is tagged pkg/<release> on GitHub first, so its source stays fetchable after a rebase.
#   DRY=1 lists the changes.
set -eu
cd "$(dirname "$0")"
P=$PWD DB=hitori-chan R=hitori-chan/PKGBUILDs
O=$P/pkg/$(uname -m) CONF=$P/pkg/pacman.conf

# echo what a PKGBUILD on origin/main sets: pb PKGBASE 'SHELL WORDS'
pb() { git show "origin/main:$1/PKGBUILD" 2> /dev/null | bash -c 'set +eu; . /dev/stdin > /dev/null 2>&1; eval "echo $0"' "$2"; }
# "FILENAME NAME BASE VERSION" of each package in a repository database
ls_db() { bsdtar -xOf "$1" '*/desc' | awk '/^%FILENAME%$/ { getline f } /^%NAME%$/ { getline n }
	/^%BASE%$/ { getline b } /^%VERSION%$/ { getline v; print f, n, b, v }'; }

# this machine's pacman.conf with the local repository above the others. Without DownloadUser: that user has no way
# into a home directory
conf() {
	mkdir -p "$O" "$P/src"
	[ -e "$O/$DB.db" ] || repo-add -q "$O/$DB.db.tar.zst"
	awk -v name="[$DB]" -v dir="$O" '
		/^\[/ { skip = $0 == name }
		/^\[/ && $0 != "[options]" && !put { put = 1; print name "\nSigLevel = Optional TrustAll\nServer = file://" dir "\n" }
		!skip && !/^[[:space:]]*(#|$|DownloadUser)/' /etc/pacman.conf > "$CONF"
}

# "repo.sh CMD ARG..." as the root of a user namespace: root and the system's users are this user's subordinate IDs,
# user 1000 is this user (who owns what makepkg writes)
ns() {
	u=$(awk -F: -v u="$(id -un)" '$1 == u { print $2; exit }' /etc/subuid)
	g=$(awk -F: -v u="$(id -un)" '$1 == u { print $2; exit }' /etc/subgid)
	[ -n "$u" ] && [ -n "$g" ] || { echo "no subordinate IDs for $(id -un): usermod --add-subuids, --add-subgids" >&2; exit 1; }
	unshare --map-users="0:$u:1000" --map-users="1000:$(id -u):1" --map-users="1001:$((u + 1000)):64000" \
		--map-groups="0:$g:1000" --map-groups="1000:$(id -g):1" --map-groups="1001:$((g + 1000)):64000" \
		--setuid 0 --setgid 0 --mount --pid --fork --kill-child "$P/repo.sh" "$@"
}
# in the namespace: the kernel's file systems on the root DIR, a mount point
mounts() {
	mount -t proc proc "$1/proc"
	mount --rbind /sys "$1/sys"
	mount --rbind /dev "$1/dev"
	mount -t tmpfs -o mode=755 run "$1/run"
}
# in the namespace: pacman on the root DIR, with this machine's keyring and package cache
pac() {
	d=$1 && shift
	pacman -r "$d" --config "$CONF" --cachedir "$P/pkg/cache" --cachedir /var/cache/pacman/pkg \
		--hookdir "$d/etc/pacman.d/hooks" --noconfirm --disable-sandbox "$@"
}
in_ns() {
	b=$1 B=$P/pkg/root T=$P/pkg/tmp
	mkdir -p "$B/dev" "$B/proc" "$B/sys" "$B/run" "$B/etc/pacman.d/hooks" "$B/var/lib/pacman" "$P/pkg/cache"
	# a rebuild may keep its version: never the cache's older file of that name
	for f in "$O"/*.pkg.tar.zst; do rm -f "$P/pkg/cache/${f##*/}"; done
	mount --bind "$B" "$B"
	mounts "$B"
	pac "$B" -Syu --needed base-devel git
	pacman --config "$CONF" -b "$B/var/lib/pacman" --cachedir "$P/pkg/cache" --noconfirm -Sc > /dev/null

	# the build's own layer over it, gone after it
	rm -rf --one-file-system "$T" && mkdir -p "$T/up" "$T/work" "$T/root"
	mount -t overlay overlay -o "lowerdir=$B,upperdir=$T/up,workdir=$T/work" "$T/root"
	r=$T/root
	mounts "$r"
	cp -L /etc/resolv.conf "$r/etc/"
	# the root's own makepkg.conf: this machine's may build for its CPU alone (-march=native)
	echo 'OPTIONS+=(!debug)' > "$r/etc/makepkg.conf.d/repo.conf"
	echo 'build:x:1000:1000::/build:/bin/bash' >> "$r/etc/passwd"
	echo 'build:x:1000:' >> "$r/etc/group"
	mkdir "$r/build" "$r/repo" && chown 1000:1000 "$r/build"
	mount --bind "$P" "$r/repo"
	# every tool counts its jobs from the CPUs it may use: one a free GiB
	j=$(awk '/^MemAvailable/ { print int($2 / 1048576) + 1 }' /proc/meminfo) n=$(nproc)
	[ "$j" -lt "$n" ] || j=$n
	run() {
		taskset -c "0-$((j - 1))" nice -n 10 chroot --userspec=1000:1000 --groups= "$r" env -i HOME=/build LANG=C.UTF-8 \
			MAKEFLAGS="-j$j" SRCDEST=/repo/src PKGDEST="/repo/pkg/${O##*/}" BUILDDIR=/build bash -lc "cd '/repo/$b' && $1"
	}
	# the global dependencies, as makepkg checks them (a split package's own may name its siblings)
	set -- $(run 'makepkg --printsrcinfo' | awk '/^pkgname/ { exit } $1 ~ /^(|make|check)depends(_|$)/ { print $3 }')
	[ $# = 0 ] || set -- $(chroot "$r" pacman -T "$@" || :)
	[ $# = 0 ] || pac "$r" -S --asdeps "$@"
	s=0 && run 'makepkg -f --noconfirm' || s=$?
	[ $s != 0 ] || run '/repo/sonames.sh $(for f in $(makepkg --packagelist); do [ ! -f $f ] || echo $f; done)' || s=$?
	umount -l "$r" && rm -rf --one-file-system "$T"
	return $s
}

build() {
	exec 9> "$P/pkg/.lock" && flock 9
	for b; do
		[ -f "$P/$b/PKGBUILD" ] || { echo "no $b/PKGBUILD" >&2; exit 1; }
		conf
		ns _ns "$b" > "$P/pkg/$b.log" 2>&1 || { tail -n 20 "$P/pkg/$b.log" >&2; exit 1; }
		for f in $(cd "$P/$b" && PKGDEST=$O makepkg --packagelist); do
			[ ! -f "$f" ] || { repo-add -q -R "$O/$DB.db.tar.zst" "$f" && echo "${f##*/}"; }
		done
	done
}

check() {
	conf
	U=$(mktemp -d) && trap 'rm -rf "$U"' EXIT && mkdir "$U/local"
	fakeroot -- pacman -Sy --disable-sandbox --config "$CONF" --dbpath "$U" --logfile /dev/null > /dev/null
	ls_db "$O/$DB.db" | {
		s=0
		while read -r _ n _ v; do
			pacman -Sp --config "$CONF" --dbpath "$U" "$DB/$n" > "$U/out" 2>&1 ||
				{ s=1 && echo "$n $v:" && sed -n 's/^:: /  /p' "$U/out"; } >&2
		done
		exit $s
	}
}

tag() {
	# -C: from a subdirectory, publish's, ls-tree lists that directory alone
	git -C "$P" ls-tree --name-only origin/main | while read -r b; do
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
	[ "$1" != "$(uname -m)" ] || check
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
		w=$(pb "$b" '${epoch:+$epoch:}$pkgver-$pkgrel')
		if [ "$v" != "$w" ]; then
			[ -z "$w" ] || echo "$n: $v in pkg/${S##*/}, $w on origin/main: not published" >&2
		else
			[ -e "$(echo "$f" | tr : .)" ] || echo "$f"
		fi
	done)
	# a base's PKGBUILD gone, or a package it no longer makes (mesa's vulkan-gfxstream stayed at r397)
	gone=$(ls_db $DB.db | while read -r f n b _; do
		case " $(pb "$b" '${pkgname[@]}') " in *" $n "*) ;; *) echo "$n $f" ;; esac
	done)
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

# no && after a function's call: it would turn set -e off inside
case ${1-}:$# in
build:[!1]*) shift; build "$@" ;;
check:1) check ;;
publish:2) publish "$2" ;;
_ns:2) in_ns "$2" ;; # build's own, in its namespace
*) sed -n '/^# repo.sh build/,/^set /{/^#/p}' "$0" >&2; exit 2 ;;
esac
