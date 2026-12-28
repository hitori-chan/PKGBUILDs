#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# sonames.sh FILE.pkg.tar.zst...: the libraries that the packages of one build link and none of them names in its
#   depends by soname (libdisplay-info.so, which makepkg turns into libdisplay-info.so=3-64), where the library's
#   package offers that. With a plain name pacman updates the library alone and the package no longer starts. Run
#   where the build ran: the owners are the installed packages. Exit 1 if there are any. (repo.sh build, `m pkg`)
set -eu
export LC_ALL=C
[ $# -gt 0 ] || { sed -n '/^# sonames/,/^set /{/^#/p}' "$0" >&2; exit 2; }
T=$(mktemp -d) && trap 'rm -rf "$T"' EXIT
for f; do bsdtar -xOf "$f" .PKGINFO | sed -n 's/^pkgname = //p'; done > "$T/own"
s=0
for f; do
	rm -rf "$T/x" && mkdir "$T/x"
	bsdtar -xf "$f" -C "$T/x" --no-same-permissions
	chmod -R u+rwX "$T/x"
	sed -n 's/^depend = //p' "$T/x/.PKGINFO" > "$T/dep"
	n=$(sed -n 's/^pkgname = //p' "$T/x/.PKGINFO")
	[ -d "$T/x/usr" ] || continue
	find "$T/x/usr" -type f \( -name '*.so*' -o -perm -u+x \) -exec readelf -d {} + 2> /dev/null |
		sed -n 's/.*(NEEDED).*\[\(.*\.so\..*\)\]/\1/p' | sort -u > "$T/need"
	while read -r l; do
		o=$(pacman -Qqo "/usr/lib/$l" 2> /dev/null) || continue
		# the toolchain's and the GL dispatch's never move
		case $o in glibc | libgcc | libstdc++ | gcc-libs | libglvnd) continue ;; esac
		! grep -qxF "$o" "$T/own" || continue
		b=${l%%.so.*}.so
		pacman -Qi "$o" | sed -n 's/^Provides *: //p' | tr -s ' ' '\n' | grep -q "^$b=" || continue
		grep -q "^$b\(=\|$\)" "$T/dep" || { echo "$n links $l and does not name $b ($o) in its depends" && s=1; }
	done < "$T/need"
done
exit $s
