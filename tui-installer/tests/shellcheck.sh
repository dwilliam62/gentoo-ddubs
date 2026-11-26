#!/bin/bash

# Find the directory this script is stored in. (from: http://stackoverflow.com/questions/59895)
function get_source_dir() {
	local source="${BASH_SOURCE[0]}"
	while [[ -h $source ]]
	do
		local tmp
		tmp="$(cd -P "$(dirname "${source}")" && pwd)"
		source="$(readlink "${source}")"
		[[ $source != /* ]] && source="${tmp}/${source}"
	done

	echo -n "$(realpath "$(dirname "${source}")")"
}

cd "$(get_source_dir)/.." || exit 1

# ./install and ./configure source the remaining scripts, so --check-sourced
# covers utils.sh, config.sh, functions.sh and main.sh through them.
# dispatch_chroot.sh is exec'd inside the chroot and never sourced, so it has to
# be listed on its own.
status=0
for file in ./install ./configure ./scripts/dispatch_chroot.sh; do
	shellcheck -s bash --check-sourced --external-sources "$file" || status=1
done
exit $status
