import Foundation

/// The shell dispatchers `cadence install-hooks` writes into
/// `~/.cadence/githooks`.
///
/// These live in CadenceKit rather than the CLI so they can be tested. The
/// chaining logic below is subtle enough to have already shipped one fork bomb
/// in review, and a hook that misbehaves breaks every `git checkout` on the
/// machine at once.
public enum HookScripts {

    public static let names = ["post-checkout", "pre-push"]

    public static func script(for name: String, binary: String) -> String? {
        switch name {
        case "post-checkout": return postCheckout(binary: binary)
        case "pre-push": return prePush(binary: binary)
        default: return nil
        }
    }

    /// Resolves the repository's own hook and execs it, so installing a global
    /// `core.hooksPath` does not silently disable repo-local hooks.
    ///
    /// The repo hook is built from `--git-common-dir`, NOT from
    /// `git rev-parse --git-path hooks/<name>`. `--git-path` honours
    /// `core.hooksPath`, so it resolves to this very script and the exec becomes
    /// unbounded recursion - a fork bomb on every checkout in every repository.
    /// The `!= "$0"` comparison is a second line of defence on the same hazard.
    private static func chainToRepoHook(_ name: String) -> String {
        """
        git_common_dir="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
        repo_hook="$git_common_dir/hooks/\(name)"
        if [ -n "$git_common_dir" ] && [ -x "$repo_hook" ] && [ "$repo_hook" != "$0" ]; then
            exec "$repo_hook" "$@"
        fi
        exit 0
        """
    }

    private static func postCheckout(binary: String) -> String {
        """
        #!/bin/sh
        # Installed by `cadence install-hooks`. Registers the branch you just
        # checked out on the Cadence board.
        #
        # Absolute path: git hooks fired by GUI clients do not inherit the login
        # shell's PATH.
        CADENCE_BIN="\(binary)"

        # $3 is 1 for a branch checkout, 0 for a file checkout.
        if [ "$3" = "1" ] && [ -x "$CADENCE_BIN" ]; then
            "$CADENCE_BIN" task track --quiet >/dev/null 2>&1 || true
        fi

        \(chainToRepoHook("post-checkout"))
        """
    }

    private static func prePush(binary: String) -> String {
        """
        #!/bin/sh
        # Installed by `cadence install-hooks`. Nudges the board to refresh PR
        # state shortly after a push, rather than waiting for the next poll.
        CADENCE_BIN="\(binary)"

        if [ -x "$CADENCE_BIN" ]; then
            "$CADENCE_BIN" sync --quiet >/dev/null 2>&1 || true
        fi

        \(chainToRepoHook("pre-push"))
        """
    }
}
