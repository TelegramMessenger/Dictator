enum GuestPluginInstall {
    static let retryAfter = #"""
    from datetime import timezone
    from email.utils import parsedate_to_datetime

    def retry_after(headers):
        value = headers.get("Retry-After", "").strip()
        try:
            if value.isdecimal():
                return int(value)
            when = parsedate_to_datetime(value)
            return max(0, when.replace(tzinfo=when.tzinfo or timezone.utc).timestamp() - time.time())
        except (ValueError, OverflowError, TypeError):
            return 0
    """#

    static let python = #"""
    import sys
    import time
    from urllib.parse import urlsplit

    \#(retryAfter)

    RETRYABLE = (408, 429, 500, 502, 503, 504)

    def report_http(status, url):
        host = urlsplit(str(url)).hostname
        print(f"HTTP {status}" + (f" from {host}" if host else ""), file=sys.stderr, flush=True)

    def response_from(error):
        while error is not None:
            response = getattr(error, "response", None)
            if response is not None:
                return response
            error = error.__cause__ or error.__context__
        return None

    def retry_model(load, sleep=time.sleep):
        for attempt in range(4):
            try:
                return load()
            except Exception as error:
                response = response_from(error)
                status = response.status_code if response is not None else None
                if attempt == 3 or (status is not None and status not in RETRYABLE):
                    if status is not None:
                        report_http(status, response.url)
                    raise
                delay = retry_after(response.headers) if status == 429 else 0
                sleep(max(2 ** (attempt + 1), delay))

    def pip_install(args):
        from pip._internal.cli.main import main
        from pip._internal.network.session import PipSession

        send = PipSession.send

        def send_with_retry(self, request, **kwargs):
            for attempt in range(4):
                response = send(self, request, **kwargs)
                status = response.status_code
                if status < 400:
                    return response
                if attempt == 3 or status not in RETRYABLE:
                    report_http(status, response.url)
                    return response
                delay = retry_after(response.headers) if status == 429 else 0
                response.close()
                time.sleep(max(2 ** (attempt + 1), delay))

        PipSession.send = send_with_retry
        return main(["install", "--no-cache-dir", "--disable-pip-version-check", "--timeout", "30", "--retries", "0", *args])

    def packages_present(args):
        from importlib.metadata import distribution, PackageNotFoundError
        from pip._vendor.packaging.requirements import Requirement

        checked = set()

        def present(spec, extra=""):
            requirement = Requirement(spec)
            if requirement.marker and not requirement.marker.evaluate({"extra": extra}):
                return True
            try:
                package = distribution(requirement.name)
            except PackageNotFoundError:
                return False
            if not requirement.specifier.contains(package.version, prereleases=True):
                return False
            key = (requirement.name.lower(), frozenset(requirement.extras))
            if key in checked:
                return True
            checked.add(key)
            if package.read_text("RECORD") is not None and any(
                not file.locate().is_file() for file in package.files or ()
                if file.suffix != ".pyc"
            ):
                return False
            return all(
                present(dependency, feature)
                for feature in ("", *requirement.extras)
                for dependency in package.requires or ()
            )

        return all(present(arg) for arg in args if not arg.startswith("--"))

    if __name__ == "__main__":
        action, *args = sys.argv[1:]
        if action == "pip":
            sys.exit(pip_install(args))
        if action == "check":
            sys.exit(0 if packages_present(args) else 1)
        program, *arguments = args
        sys.argv[1:] = arguments
        retry_model(lambda: exec(program, {"__name__": "__main__"}))
    """#

    static let script = #"""
    plugin_work=$(mktemp -d /run/harness-plugin.XXXXXXXX) || exit 1
    trap 'rm -rf "$plugin_work"' EXIT
    cat > "$plugin_work/download.py" <<'HARNESS_DOWNLOAD'
    \#(python)
    HARNESS_DOWNLOAD

    plugin_mark() {
      mkdir -p "${1%/*}" && touch "$1"
    }

    plugin_fail() { fail "${PLUGIN_ERROR:-$1}"; }

    plugin_apt_present() {
      local package
      for package in "$@"; do
        [ "$(dpkg-query -W -f='${db:Status-Status}' -- "$package" 2>/dev/null)" = installed ] || return 1
      done
    }

    plugin_apt_detail() {
      awk '
        /^Err:[0-9]+ / { header = $0; if (!first) first = $0; next }
        header && /^ +/ {
          sub(/^ +/, "")
          if (header == first && !detail) detail = $0
          if (header ~ / https:\/\/deb\.debian\.org\/debian/ && stalled($0)) fallback = 1
          header = ""
        }
        /^[EW]: Failed to fetch / {
          if (!first) first = $0
          if ($0 ~ / https:\/\/deb\.debian\.org\/debian/ && stalled($0)) fallback = 1
        }
        /^E: / && !error { error = $0 }
        END {
          if (fallback) print "fallback"
          if (first) print first (detail ? " — " detail : "")
          else if (error) print error
        }
        function stalled(line) {
          return tolower(line) ~ /could not wait for server fd|timed out|timeout|connection (failed|reset)/
        }
      ' "$1"
    }

    plugin_apt_sources() {
      local scheme=$1 source target pattern
      mkdir -p "$plugin_work/$scheme/sources.list.d" || return 1
      : > "$plugin_work/$scheme/sources.list" || return 1
      for source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$source" ] || continue
        target="$plugin_work/$scheme/${source#/etc/apt/}"
        if [[ "$source" = *.sources ]]; then
          pattern='^[[:space:]]*URIs:'
        else
          pattern='^[[:space:]]*deb(-src)?[[:space:]]'
        fi
        sed -E "/$pattern/s@([[:space:]])https?://deb\.debian\.org/@\1$scheme://deb.debian.org/@g" "$source" > "$target" || return 1
      done
    }

    plugin_apt_retry() {
      local operation=$1 attempt details first="" can_fallback=0
      shift
      local options=(-o Acquire::Retries=0 -o Acquire::ForceIPv4=true -o Acquire::https::Timeout=15 -o Acquire::http::Timeout=20 -o DPkg::Lock::Timeout=60)
      PLUGIN_ERROR=""
      for attempt in 1 2 3 4; do
        local scheme=https
        if [ -f "$plugin_work/use-http" ]; then
          scheme=http
          if [ "$operation" = install ] && [ ! -f "$plugin_work/updated-http" ]; then
            plugin_apt_retry update --error-on=any || { PLUGIN_ERROR=${first:-$PLUGIN_ERROR}; return 1; }
          fi
        fi
        if LC_ALL=C command apt-get "${options[@]}" -o "Dir::Etc::sourcelist=$plugin_work/$scheme/sources.list" -o "Dir::Etc::sourceparts=$plugin_work/$scheme/sources.list.d" "$operation" "$@" 9>&- 2>&1 | tee -a "$LOG" > "$plugin_work/apt.log"; then
          [ "$operation" != update ] || touch "$plugin_work/updated-$scheme"
          return 0
        fi
        details=$(plugin_apt_detail "$plugin_work/apt.log")
        if [[ "$details" = fallback$'\n'* ]]; then
          can_fallback=1
          details=${details#*$'\n'}
        fi
        [ -n "$first" ] || first=$details
        if [ "$attempt" = 4 ]; then
          PLUGIN_ERROR=${first:-"apt-get $operation failed"}
          return 1
        fi
        sleep $((2 ** attempt))
        if [ "$attempt" -ge 2 ] && [ "$can_fallback" = 1 ] && [ ! -f "$plugin_work/use-http" ]; then
          plugin_apt_sources http && touch "$plugin_work/use-http" || return 1
          report "apt: HTTPS stalled at deb.debian.org, retrying over HTTP"
        fi
      done
    }

    plugin_apt() {
      local marker=$1
      shift
      PLUGIN_ERROR=""
      if ! plugin_apt_present "$@"; then
        rm -f "$marker"
        flock -x 9 || return 1
        if ! plugin_apt_present "$@"; then
          if [ -f "$plugin_work/update-failure" ]; then
            PLUGIN_ERROR=$(cat "$plugin_work/update-failure")
            return 1
          fi
          if [ ! -f "$plugin_work/updated-https" ] && [ ! -f "$plugin_work/updated-http" ]; then
            plugin_apt_sources https && plugin_apt_retry update --error-on=any || {
              printf '%s\n' "${PLUGIN_ERROR:-apt-get update failed}" > "$plugin_work/update-failure"
              return 1
            }
          fi
          plugin_apt_retry install -y --no-install-recommends "$@" || return 1
          plugin_apt_present "$@" || return 1
        fi
      fi
      plugin_mark "$marker"
    } 9>/run/harness-apt.lock

    plugin_venv_valid() {
      [ -f "$1/pyvenv.cfg" ] && "$1/bin/python" -c 'import pip, sys; assert sys.prefix == sys.argv[1] and sys.prefix != sys.base_prefix' "$1"
    }

    plugin_venv() {
      local folder=$1
      PLUGIN_ERROR=""
      if ! plugin_venv_valid "$folder" >> "$LOG" 2>&1; then
        rm -f "$folder/.install/venv" "$folder/.install/pip"
        rm -rf "$folder/bin" "$folder/lib" "$folder/lib64" "$folder/include" "$folder/pyvenv.cfg"
        python3 -m venv "$folder" >> "$LOG" 2>&1 && plugin_venv_valid "$folder" >> "$LOG" 2>&1 || return 1
      fi
      plugin_mark "$folder/.install/venv"
    }

    plugin_download() {
      local log status=0
      PLUGIN_ERROR=""
      log=$(mktemp "$plugin_work/fetch.XXXXXXXX") || return 1
      "$@" 2>&1 | tee -a "$LOG" > "$log" || status=$?
      if [ "$status" != 0 ]; then
        PLUGIN_ERROR=$(grep -Eo 'HTTP [45][0-9][0-9]( from [[:alnum:].:-]+)?' "$log" | tail -n 1 || true)
      fi
      rm -f "$log"
      return "$status"
    }

    plugin_pip() {
      local marker=$1 python=$2 attempt
      shift 2
      PLUGIN_ERROR=""
      if ! "$python" "$plugin_work/download.py" check "$@" >> "$LOG" 2>&1; then
        rm -f "$marker"
        for attempt in 1 2 3; do
          if plugin_download "$python" "$plugin_work/download.py" pip "$@"; then break; fi
          [ "$attempt" != 3 ] && [ -z "$PLUGIN_ERROR" ] || return 1
          sleep $((2 ** attempt))
        done
        if ! "$python" "$plugin_work/download.py" check "$@" >> "$LOG" 2>&1; then
          plugin_download "$python" "$plugin_work/download.py" pip --force-reinstall "$@" || return 1
          "$python" "$plugin_work/download.py" check "$@" >> "$LOG" 2>&1 || return 1
        fi
      fi
      plugin_mark "$marker"
    }

    plugin_model() {
      plugin_download env HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_XET=1 HF_HUB_ETAG_TIMEOUT=15 HF_HUB_DOWNLOAD_TIMEOUT=45 \
        "$1" "$plugin_work/download.py" model "${@:2}"
    }
    """#
}
