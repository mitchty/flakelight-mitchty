#!/usr/bin/env sh
#-*-mode: Shell-script; coding: utf-8;-*-
# Description: Test every examples/*/flake.nix against this checkout, either
# as currently pinned or (--latest) against the latest floating versions of
# every upstream input, so we know examples still work without needing
# periodic flake.lock-only update commits to find out.
set "${SETOPTS:--eu}"

# Usage:
#   scripts/test-examples.sh [--latest] [example...]
#
# With no example names given, every examples/*/flake.nix is tested.
#
# Examples:
#   scripts/test-examples.sh              # test everything against this checkout
#   scripts/test-examples.sh basic        # just test one example
#   scripts/test-examples.sh --latest     # test everything against latest upstream inputs
root=$(git rev-parse --show-toplevel) || exit 126
cd "$root" || exit 126

latest=false
examples=""

for arg in "$@"; do
	case "$arg" in
	--latest)
		latest=true
		;;
	-h | --help)
		sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
		exit 0
		;;
	*)
		examples="$examples $arg"
		;;
	esac
done

if [ -z "$examples" ]; then
	list_file=$(mktemp)
	find examples -mindepth 2 -maxdepth 2 -name flake.nix | sort >"$list_file"
	while IFS= read -r flake; do
		examples="$examples $(basename "$(dirname "$flake")")"
	done <"$list_file"
	rm -f "$list_file"
fi

# Every example overrides its `flakelight-mitchty` input to this checkout, so
# in-progress module changes get exercised instead of whatever's published.
# With --latest, the module's own upstream inputs are further overridden to
# their latest floating refs one level down, since examples don't declare
# those directly themselves.
overrides="--override-input flakelight-mitchty path:$root"
if [ "$latest" = true ]; then
	overrides="$overrides --override-input flakelight-mitchty/flakelight github:nix-community/flakelight"
	overrides="$overrides --override-input flakelight-mitchty/flakelight-treefmt github:m15a/flakelight-treefmt"
	overrides="$overrides --override-input flakelight-mitchty/git-hooks github:cachix/git-hooks.nix"
	overrides="$overrides --override-input flakelight-mitchty/nixpkgs github:NixOS/nixpkgs/nixpkgs-unstable"
fi

failed=""

for example in $examples; do
	dir="examples/$example"

	if [ ! -f "$dir/flake.nix" ]; then
		printf "warn: skipping '%s' no %s/flake.nix found\n" "$example" "$dir" >&2
		failed="$failed $example"
		continue
	fi

	printf "testing: %s (latest=%s)\n" "$example" "$latest"

	status=0
	(
		cd "$dir"
		# shellcheck disable=SC2086
		nix flake check -L --no-write-lock-file $overrides
	) || status=$?

	if [ "$status" -ne 0 ]; then
		printf "fatal: %s failed to check\n" "$example" >&2
		failed="$failed $example"
	else
		printf "ok: %s\n" "$example" >&2
	fi
done

for example in $examples; do
	case " $failed " in
	*" $example "*)
		printf "failed: %s\n" "$example" >&2
		;;
	*)
		printf "ok: %s\n" "$example" >&2
		;;
	esac
done

if [ -n "$failed" ]; then
	printf "total failures: %s\n" "${failed}" >&2
	exit 1
fi
