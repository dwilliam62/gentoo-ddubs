#!/bin/bash
set -uo pipefail

[[ $EXECUTED_IN_CHROOT != "true" ]] \
	&& { echo "This script must not be executed directly!" >&2; exit 1; }

# Source the systems profile
set +u
# shellcheck source=/dev/null
source /etc/profile
set -u

# Set safe umask
umask 0077

# Export variables (used to determine processor count by some applications)
NPROC="$(nproc || echo 2)"
export NPROC
export NPROC_ONE="$((NPROC + 1))"

# Set default makeflags and emerge flags for parallel emerges, keeping any
# options that were already configured (e.g. --keep-going)
export MAKEFLAGS="-j$NPROC"
export EMERGE_DEFAULT_OPTS="${EMERGE_DEFAULT_OPTS-} --jobs=$NPROC_ONE --load-average=$NPROC"

# Unset critical variables
unset key

# Execute the requested command
exec "$@"
