enum GuestConfigReuse {
    private static let matchingSettings = #"""
    import os, re, shlex, sys
    import yaml

    def matches(line, config):
        if not line.startswith("config set ") or "$'" in line:
            return False
        args = shlex.split(line)
        if len(args) != 4:
            return False
        key, value = args[2:]
        if not re.fullmatch(r"(?:model|providers|auxiliary|compression|tools|platform_toolsets|delegation|platforms|model_overrides|skills|agent|memory|mcp_servers|web)(?:\.[a-zA-Z0-9_-]+)+", key):
            return False
        actual = config
        for part in key.split("."):
            if not isinstance(actual, dict) or part not in actual:
                return False
            actual = actual[part]
        expected = yaml.safe_load(value)
        if isinstance(expected, bool) and value not in ("true", "false"):
            return False
        if type(expected) not in (str, int, float, bool, list):
            return False
        if isinstance(expected, list) and not all(type(v) is str for v in expected):
            return False
        return type(actual) is type(expected) and actual == expected

    path, stamp = sys.argv[1:]
    if os.path.getsize(path) > 2097152 or os.path.getsize(stamp) > 524288:
        sys.exit(1)
    with open(path, encoding="utf-8") as f:
        config = yaml.load(f, Loader=getattr(yaml, "CSafeLoader", yaml.SafeLoader))
    with open(stamp, encoding="utf-8") as f:
        next(f)
        for line in f:
            try:
                if matches(line, config):
                    sys.stdout.write(line)
            except (ValueError, yaml.YAMLError):
                continue
    """#

    static let begin = #"""
    confighash() { printf 'v2:'; sha256sum < "$HOME/.hermes/config.yaml" | cut -c1-64; }
    matched=''
    if [ ! -e "$applied.next" ] && [ -f "$applied" ] && [ -f "$HOME/.hermes/config.yaml" ]; then
        if [ "$(head -n 1 "$applied")" = "$(confighash)" ]; then
            matched=$(tail -n +2 "$applied")
        else
            matched=$(/usr/bin/python3 -I -c \#(GuestScripts.shellQuote(matchingSettings)) "$HOME/.hermes/config.yaml" "$applied" 2>/dev/null) || matched=''
        fi
    fi
    mkdir -p "$HOME/.harness"
    : > "$applied.next"
    hermes() {
        local line
        line=$(printf '%q ' "$@")
        if ! grep -Fxq -- "$line" <<< "$matched"; then
            "$HOME/.local/bin/hermes" "$@" >/dev/null || return $?
        fi
        printf '%s\n' "$line" >> "$applied.next"
    }
    """#

    static let finish = #"""
    { confighash; cat "$applied.next"; } > "$applied.tmp"
    mv -f "$applied.tmp" "$applied"
    rm -f "$applied.next"
    """#
}
