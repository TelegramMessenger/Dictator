import Foundation

public struct AgentVersion: Comparable, Equatable, CustomStringConvertible, Codable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ text: String) {
        guard let regex = try? NSRegularExpression(pattern: #"v?(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z][0-9A-Za-z.]*))?"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: text) else {
                return nil
            }
            return String(text[range])
        }
        guard let major = group(1).flatMap(Int.init), let minor = group(2).flatMap(Int.init) else {
            return nil
        }
        self.init(major: major, minor: minor, patch: group(3).flatMap(Int.init) ?? 0, prerelease: group(4))
    }

    public var isPrerelease: Bool {
        return prerelease != nil
    }

    public var description: String {
        return "v\(major).\(minor).\(patch)" + (prerelease.map { "-\($0)" } ?? "")
    }

    public static func < (lhs: AgentVersion, rhs: AgentVersion) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, _):
            return false
        case (_, nil):
            return true
        case let (left?, right?):
            let a = left.split(separator: ".")
            let b = right.split(separator: ".")
            for (x, y) in zip(a, b) where x != y {
                if let i = Int(x), let j = Int(y) {
                    return i < j
                }
                if Int(x) != nil {
                    return true
                }
                if Int(y) != nil {
                    return false
                }
                return x < y
            }
            return a.count < b.count
        }
    }
}

public enum HermesCompatibility {
    public static let tested = AgentVersion(major: 0, minor: 22, patch: 7)

    public static func isTested(_ version: AgentVersion) -> Bool {
        return version <= tested
    }
}

public struct HermesRelease: Codable, Equatable {
    public let tag: String
    public let commit: String?
    public let url: String
    public let publishedAt: Date?

    public init(tag: String, commit: String?, url: String, publishedAt: Date? = nil) {
        self.tag = tag
        self.commit = commit.flatMap { HermesInstaller.isCommit($0) ? $0 : nil }
        self.url = url
        self.publishedAt = publishedAt
    }

    public var version: AgentVersion? {
        return AgentVersion(tag)
    }
}

public final class HermesReleases {
    public typealias Fetch = (URLRequest) -> (status: Int, headers: [String: String], body: Data, url: URL?)?

    public static let repository = "NousResearch/hermes-agent"
    public static let checkInterval: TimeInterval = 24 * 60 * 60
    public static let apiURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let pageURL = URL(string: "https://github.com/\(repository)/releases/latest")!

    struct Cache: Codable, Equatable {
        var release: HermesRelease?
        var etag: String?
        var checked: Date?
    }

    private let cacheURL: URL?
    private let fetch: Fetch
    private let now: () -> Date
    private let lock = NSLock()
    private var cache: Cache

    public init(cacheURL: URL?, fetch: Fetch? = nil, now: @escaping () -> Date = Date.init) {
        self.cacheURL = cacheURL
        self.fetch = fetch ?? HermesReleases.urlSessionFetch
        self.now = now
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let stored = try? JSONDecoder().decode(Cache.self, from: data) {
            cache = stored
        } else {
            cache = Cache()
        }
    }

    public var cached: HermesRelease? {
        lock.lock()
        defer { lock.unlock() }
        return cache.release
    }

    public func latest(force: Bool = false) -> HermesRelease? {
        lock.lock()
        let current = cache
        lock.unlock()
        if !force, let checked = current.checked, now().timeIntervalSince(checked) < HermesReleases.checkInterval, current.release != nil {
            return current.release
        }
        var next = current
        next.checked = now()
        var request = URLRequest(url: HermesReleases.apiURL, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Dictator", forHTTPHeaderField: "User-Agent")
        if let etag = current.etag, current.release != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let response = fetch(request) {
            if response.status == 304, current.release != nil {
                store(next)
                return current.release
            }
            if response.status == 200, let release = HermesReleases.parse(api: response.body) {
                next.release = release
                next.etag = response.headers.first(where: { $0.key.lowercased() == "etag" })?.value
                store(next)
                return release
            }
        }
        var page = URLRequest(url: HermesReleases.pageURL, timeoutInterval: 15)
        page.httpMethod = "HEAD"
        page.setValue("Dictator", forHTTPHeaderField: "User-Agent")
        if let response = fetch(page), let url = response.url ?? response.headers.first(where: { $0.key.lowercased() == "location" }).flatMap({ URL(string: $0.value) }), let tag = HermesReleases.tag(fromReleaseURL: url) {
            let commit = current.release?.tag == tag ? current.release?.commit : nil
            let release = HermesRelease(tag: tag, commit: commit, url: url.absoluteString)
            next.release = release
            store(next)
            return release
        }
        return current.release
    }

    private func store(_ value: Cache) {
        lock.lock()
        cache = value
        lock.unlock()
        guard let cacheURL, let data = try? JSONEncoder().encode(value) else {
            return
        }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }

    static func parse(api body: Data) -> HermesRelease? {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let tag = object["tag_name"] as? String, HermesInstaller.isTag(tag),
              object["draft"] as? Bool != true, object["prerelease"] as? Bool != true else {
            return nil
        }
        let published = (object["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return HermesRelease(tag: tag, commit: object["target_commitish"] as? String, url: object["html_url"] as? String ?? "https://github.com/\(repository)/releases/tag/\(tag)", publishedAt: published)
    }

    static func tag(fromReleaseURL url: URL) -> String? {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "tag"), index + 1 < parts.count else {
            return nil
        }
        let tag = parts[index + 1]
        return HermesInstaller.isTag(tag) ? tag : nil
    }

    static func urlSessionFetch(_ request: URLRequest) -> (status: Int, headers: [String: String], body: Data, url: URL?)? {
        let done = DispatchSemaphore(value: 0)
        var result: (Int, [String: String], Data, URL?)?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    headers["\(key)"] = "\(value)"
                }
                result = (http.statusCode, headers, data ?? Data(), http.url)
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + request.timeoutInterval + 5)
        return result
    }
}

public enum HermesInstaller {
    public static let checkout = "$HOME/.hermes/hermes-agent"
    public static let mainScript = "https://raw.githubusercontent.com/\(HermesReleases.repository)/main/scripts/install.sh"

    public static func isTag(_ value: String) -> Bool {
        return value.range(of: #"^v?\d+\.\d+(\.\d+)?(-[0-9A-Za-z][0-9A-Za-z.]*)?$"#, options: .regularExpression) != nil
    }

    public static func isCommit(_ value: String) -> Bool {
        return value.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil
    }

    public static func scriptURL(_ release: HermesRelease?) -> String {
        guard let release, isTag(release.tag) else {
            return mainScript
        }
        return "https://raw.githubusercontent.com/\(HermesReleases.repository)/\(release.tag)/scripts/install.sh"
    }

    public static func arguments(channel: String, release: HermesRelease?) -> String {
        let safeChannel = channel == "main" ? "main" : "stable"
        var arguments = "--non-interactive --skip-browser --skip-computer-use --channel \(safeChannel)"
        if let commit = release?.commit, isCommit(commit), safeChannel == "stable" {
            arguments += " --commit \(commit)"
        }
        return arguments
    }

    public static let gitTries = 4
    public static let gitRetryDelay = 15
    public static let lowSpeedBytes = 1000
    public static let lowSpeedSeconds = 60

    public static func updateScript(_ release: HermesRelease, channel: String) -> String {
        let tag = isTag(release.tag) ? release.tag : "invalid-tag"
        let follow = channel == "main"
        let pin = follow ? "" : (release.commit.flatMap { isCommit($0) ? $0 : nil } ?? "")
        let refs = "+refs/tags/\(tag):refs/tags/\(tag)" + (follow ? " +refs/heads/main:refs/remotes/origin/main" : "")
        let target = follow ? "refs/remotes/origin/main^{commit}" : "refs/tags/\(tag)^{commit}"
        let installerArguments = arguments(channel: channel, release: release)
        return """
        set -o pipefail
        export GIT_TERMINAL_PROMPT=0 GIT_HTTP_LOW_SPEED_LIMIT=\(lowSpeedBytes) GIT_HTTP_LOW_SPEED_TIME=\(lowSpeedSeconds)
        say() { echo "dictator: $*"; }
        failures=$(mktemp) || exit 10
        trap 'rm -f "$failures"' EXIT
        retrying() {
          local label="$1" feed="$2" try
          shift 2
          for try in $(seq 1 \(gitTries)); do
            if [ "$try" = 1 ]; then
              git "$@" < "$feed"
            else
              git -c http.version=HTTP/1.1 "$@" < "$feed"
            fi 2>&1 | tee "$failures" && return 0
            [ "$try" = \(gitTries) ] && break
            say "$label failed (try $try of \(gitTries)); trying again over HTTP/1.1 in $((try * \(gitRetryDelay))) s"
            sleep $((try * \(gitRetryDelay)))
          done
          if grep -Eiq "HTTP[^0-9]*404|returned error: 404|couldn't find remote ref|repository .* not found" "$failures"; then
            say "release unavailable: $label failed for \(tag) (GitHub returned 404 or the ref is missing). Check the release and try again later."
            return 2
          fi
          say "$label failed \(gitTries) times"
          return 1
        }
        cd "\(checkout)" || { say "there is no Hermes checkout to update"; exit 10; }
        depth=""
        [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = true ] && depth=--depth=1
        say "fetching \(tag)${depth:+ without its history (the checkout is shallow)}"
        pin='\(pin)'
        target=""
        retrying "fetching \(tag)" /dev/null fetch --progress --no-tags --force $depth origin \(refs) || {
          [ "$?" = 2 ] && [ -n "$pin" ] || exit 10
          say "trying the pinned release commit $pin instead"
          target=$pin
          retrying "fetching $pin" /dev/null fetch --progress --no-tags $depth origin "$pin" || exit 10
        }
        if [ -z "$target" ]; then
          target=$(git rev-parse --verify -q '\(target)') || { say "the fetch didn't bring \(tag)"; exit 10; }
          if [ -n "$pin" ] && [ "$target" != "$pin" ]; then
            say "\(tag) points at $target, not at the release commit $pin; installing the release commit"
            retrying "fetching $pin" /dev/null fetch --progress --no-tags $depth origin "$pin" || exit 10
            target=$pin
          fi
        fi
        if [ -n "$(git ls-files --unmerged)" ]; then git reset -q || exit 13; fi
        if [ -n "$(git status --porcelain)" ]; then
          stash="hermes-install-autostash-$(date -u +%Y%m%d-%H%M%S)"
          say "parking local changes in the checkout as $stash"
          git stash push --include-untracked -m "$stash" || { say "couldn't park the local changes"; exit 13; }
        fi
        blobs=$(mktemp) || exit 13
        git diff-tree -r --no-renames HEAD "$target" 2>/dev/null | awk '$2 != "160000" && $5 != "D" { print $4 }' | sort -u > "$blobs" || { say "couldn't list the changed files"; exit 10; }
        count=$(awk 'END { print NR }' "$blobs")
        if [ "$count" -gt 0 ]; then
          say "downloading the $count files that \(tag) changes"
          retrying "downloading the changed files" "$blobs" -c fetch.negotiationAlgorithm=noop fetch --progress --no-tags --no-write-fetch-head --recurse-submodules=no --filter=blob:none --stdin origin || exit 10
        fi
        rm -f "$blobs"
        say "checking out \(tag) ($target)"
        retrying "checking out \(tag)" /dev/null -c advice.detachedHead=false checkout --force --detach "$target" || exit 13
        installer=$(mktemp) || exit 11
        if ! cp scripts/install.sh "$installer" 2>/dev/null; then
          url="https://raw.githubusercontent.com/\(HermesReleases.repository)/$target/scripts/install.sh"
          say "couldn't copy scripts/install.sh; downloading $url"
          code=$(curl -fsSL --connect-timeout 20 --max-time 180 --retry 2 --retry-delay 5 --retry-all-errors -w '%{http_code}' "$url" -o "$installer") || {
            if [ "$code" = 404 ]; then
              say "release unavailable: GitHub returned 404 for \(tag) at $url. Check the release and try again later."
            else
              say "couldn't download scripts/install.sh for \(tag) (HTTP $code)"
            fi
            exit 11
          }
        fi
        stages=$(bash "$installer" --manifest </dev/null 2>/dev/null | grep -o '"name":"[a-z-]*"' | cut -d '"' -f 4)
        if printf '%s\\n' $stages | grep -qx repository; then
          for stage in $stages; do
            [ "$stage" = repository ] && continue
            say "installer stage: $stage"
            bash "$installer" \(installerArguments) --stage "$stage" </dev/null && continue
            say "the installer's $stage stage failed (exit $?); running it once more in 10 s"
            sleep 10
            bash "$installer" \(installerArguments) --stage "$stage" </dev/null || exit $?
          done
        else
          say "this installer lists no stages; running it whole"
          bash "$installer" \(installerArguments) </dev/null || exit $?
        fi
        rm -f "$installer"
        say "\(tag) is installed"
        """
    }

    public static let probeCommand = #"cd "$HOME/.hermes/hermes-agent" 2>/dev/null && { echo "tag=$(git describe --tags --exact-match 2>/dev/null)"; echo "commit=$(git rev-parse HEAD 2>/dev/null)"; }; echo "line=$("$HOME/.local/bin/hermes" --version 2>&1 | head -n 1)"; echo "servers-begin"; awk '/^mcp_servers:/{inside=1; next} /^[^ #]/{inside=0} inside && /^  [A-Za-z0-9_.-]+:/{sub(/^  /, ""); sub(/:.*/, ""); print}' "$HOME/.hermes/config.yaml" 2>/dev/null; echo "servers-end""#

    public static let logMarkCommand = #"{ find "$HOME/.hermes/logs" -name '*.log' 2>/dev/null | while IFS= read -r file; do now=$(stat -c '%i %s' "$file" 2>/dev/null) || continue; lead=${now#* }; [ "$lead" -gt 256 ] && lead=256; printf '%s %s %s\n' "$now" "$(head -c "$lead" "$file" 2>/dev/null | cksum | cut -d ' ' -f 1)" "$file"; done > "$HOME/.harness/agent-update.logs" 2>/dev/null; true; }"#

    public static let logScanCommand = #"marks="$HOME/.harness/agent-update.logs"; find "$HOME/.hermes/logs" -name '*.log' 2>/dev/null | while IFS= read -r file; do now=$(stat -c '%i %s' "$file" 2>/dev/null) || continue; was=$(awk -v file="$file" '{ path = $0; sub(/^[0-9]+ [0-9]+ [0-9]+ /, "", path); if (path == file) print $1 " " $2 " " $3 }' "$marks" 2>/dev/null | tail -n 1); inode=${was%% *}; rest=${was#* }; size=${rest%% *}; sum=${rest#* }; lead=${size:-0}; [ "$lead" -gt 256 ] 2>/dev/null && lead=256; if [ -n "$was" ] && [ "$inode" = "${now% *}" ] && [ "$size" -le "${now#* }" ] && [ "$(head -c "$lead" "$file" | cksum | cut -d ' ' -f 1)" = "$sum" ]; then tail -c +$((size + 1)) "$file"; else cat "$file"; fi; done 2>/dev/null | grep -a -i -E 'mcp.*(fail|error|could not|couldn.t)|traceback' | grep -a -v -E 'agent\.tool_executor' | tail -n 20"#
}

public struct AgentInstall: Equatable {
    public let tag: String?
    public let commit: String?
    public let line: String
    public let servers: [String]

    public var version: AgentVersion? {
        return tag.flatMap(AgentVersion.init) ?? AgentVersion(line)
    }

    public var label: String {
        return version?.description ?? (line.isEmpty ? "unknown" : line)
    }

    public static func parse(_ output: String) -> AgentInstall {
        var tag: String?
        var commit: String?
        var line = ""
        var servers: [String] = []
        var inServers = false
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text == "servers-begin" {
                inServers = true
            } else if text == "servers-end" {
                inServers = false
            } else if inServers {
                if !text.isEmpty {
                    servers.append(text)
                }
            } else if text.hasPrefix("tag=") {
                let value = String(text.dropFirst(4))
                tag = HermesInstaller.isTag(value) ? value : nil
            } else if text.hasPrefix("commit=") {
                let value = String(text.dropFirst(7))
                commit = HermesInstaller.isCommit(value) ? value : nil
            } else if text.hasPrefix("line=") {
                line = String(text.dropFirst(5))
            }
        }
        return AgentInstall(tag: tag, commit: commit, line: line, servers: servers)
    }
}

public enum AgentUpdateStep: String, Equatable, CaseIterable {
    case waitingForIdle
    case restorePoint
    case updating
    case restarting
    case checking
    case rollingBack

    public var title: String {
        switch self {
        case .waitingForIdle: return CoreL10n.tr("agentUpdates.waiting.for.the.agent.to.finish")
        case .restorePoint: return CoreL10n.tr("agentUpdates.making.a.restore.point")
        case .updating: return CoreL10n.tr("agentUpdates.updating")
        case .restarting: return CoreL10n.tr("agentUpdates.restarting.the.agent")
        case .checking: return CoreL10n.tr("agentUpdates.checking.the.agent")
        case .rollingBack: return CoreL10n.tr("agentUpdates.rolling.back")
        }
    }
}

public enum AgentUpdateOutcome: Equatable {
    case updated(from: String, to: String)
    case upToDate(String)
    case rolledBack(failed: String, check: String, kept: String, blamesRelease: Bool)
    case aborted(String)

    public var message: String {
        switch self {
        case let .updated(from, to):
            return CoreL10n.tr("agentUpdates.hermes.is.updated.from.to", CoreL10n.argument(from), CoreL10n.argument(to))
        case let .upToDate(version):
            return CoreL10n.tr("agentUpdates.hermes.is.up.to.date", CoreL10n.argument(version))
        case let .rolledBack(failed, check, kept, _):
            return CoreL10n.tr("agentUpdates.hermes.failed.kept", CoreL10n.argument(failed), CoreL10n.argument(check), CoreL10n.argument(kept))
        case let .aborted(reason):
            return CoreL10n.tr("agentUpdates.hermes.wasn.t.updated", CoreL10n.argument(reason))
        }
    }

    public var englishMessage: String {
        switch self {
        case let .updated(from, to):
            return "Hermes is updated from \(from) to \(to)."
        case let .upToDate(version):
            return "Hermes \(version) is up to date."
        case let .rolledBack(failed, check, kept, _):
            return "Hermes \(failed) failed \(check); kept \(kept)."
        case let .aborted(reason):
            return "Hermes wasn't updated: \(reason)"
        }
    }
}

public protocol AgentUpdateDriver: AnyObject {
    var blocker: String? { get }
    var localizedBlocker: String? { get }
    var isIdle: Bool { get }
    func hasRoom() -> Bool
    func stopVM() -> Result<Void, HarnessFailure>
    func startVM() -> Result<Void, HarnessFailure>
    func makeRestorePoint() -> Result<Void, HarnessFailure>
    func restoreRestorePoint() -> Result<Void, HarnessFailure>
    func finishUpdate() -> Result<Void, HarnessFailure>
    func run(_ command: String, timeout: Int) -> Result<VMCommandResult, HarnessFailure>
    func smokeTurn() -> Result<Void, HarnessFailure>
    func pause(_ seconds: TimeInterval)
    func log(_ text: String)
    func startUpdateCommand(_ command: String) -> Result<Bool, HarnessFailure>
    func updateNetwork(open: Bool)
    var uptime: TimeInterval { get }
    func agentAnswersHealth() -> Bool?
}

extension AgentUpdateDriver {
    public var localizedBlocker: String? { blocker }

    public func startUpdateCommand(_ command: String) -> Result<Bool, HarnessFailure> {
        return .success(false)
    }

    public func updateNetwork(open: Bool) {
    }

    public var uptime: TimeInterval {
        return ProcessInfo.processInfo.systemUptime
    }

    public func agentAnswersHealth() -> Bool? {
        return nil
    }
}

public struct AgentUpdatePoll: Equatable {
    public var code: String
    public var size: Int
    public var received: Int64
    public var cpu: Int64
    public var end: Int
    public var output: String

    public init(code: String = "", size: Int = 0, received: Int64 = 0, cpu: Int64 = 0, end: Int = 0, output: String = "") {
        self.code = code
        self.size = size
        self.received = received
        self.cpu = cpu
        self.end = end
        self.output = output
    }

    static let prefix = "dictator-update-"
    static let marker = "dictator-update-output:"
    static let cpuFile = "/sys/fs/cgroup/system.slice/\(GuestGuardian.updateUnit)/cpu.stat"

    public static func command(offset: Int, limit: Int) -> String {
        let stop = offset + limit
        let log = AgentUpdater.logFile
        return "{ code=$(cat \(AgentUpdater.codeFile)); size=$(stat -c %s \(log) || echo 0); received=0; for counter in /sys/class/net/*/statistics/rx_bytes; do read -r bytes < \"$counter\" && received=$((received + bytes)); done; cpu=$(awk '$1 == \"usage_usec\" { print $2 }' \(cpuFile)); end=$((size < \(stop) ? size : \(stop))); [ \"$end\" -lt \(offset) ] && end=\(offset); echo \"\(prefix)code=$code\"; echo \"\(prefix)size=$size\"; echo \"\(prefix)received=$received\"; echo \"\(prefix)cpu=${cpu:-0}\"; echo \"\(prefix)end=$end\"; echo \(marker); [ \"$end\" -gt \(offset) ] && tail -c +\(offset + 1) \(log) | head -c $((end - \(offset))); true; } 2>/dev/null"
    }

    public static func parse(_ text: String) -> AgentUpdatePoll? {
        guard let split = text.range(of: marker + "\n") else {
            return nil
        }
        var fields: [String: String] = [:]
        for line in text[..<split.lowerBound].split(separator: "\n") where line.hasPrefix(prefix) {
            let pair = line.dropFirst(prefix.count).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if pair.count == 2 {
                fields[String(pair[0])] = pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        guard let size = fields["size"].flatMap(Int.init), let end = fields["end"].flatMap(Int.init) else {
            return nil
        }
        return AgentUpdatePoll(code: fields["code"] ?? "", size: size, received: fields["received"].flatMap { Int64($0) } ?? 0, cpu: fields["cpu"].flatMap { Int64($0) } ?? 0, end: end, output: String(text[split.upperBound...]))
    }
}

public struct AgentUpdateWatchdog {
    public static let stallLimit: TimeInterval = 10 * 60
    public static let limit: TimeInterval = 90 * 60
    public static let receivedStep: Int64 = 1 << 20
    public static let cpuStep: Int64 = 15_000_000

    public enum Verdict: Equatable {
        case running
        case stalled
        case tooLong
    }

    private var mark: AgentUpdatePoll?
    private var lastProgress: TimeInterval = 0

    public init() {
    }

    public mutating func note(_ poll: AgentUpdatePoll?, at elapsed: TimeInterval) -> Verdict {
        if let poll, AgentUpdateWatchdog.moved(from: mark, to: poll) {
            mark = poll
            lastProgress = elapsed
        }
        if elapsed >= AgentUpdateWatchdog.limit {
            return .tooLong
        }
        return elapsed - lastProgress >= AgentUpdateWatchdog.stallLimit ? .stalled : .running
    }

    static func moved(from mark: AgentUpdatePoll?, to poll: AgentUpdatePoll) -> Bool {
        guard let mark else {
            return true
        }
        return poll.size != mark.size
            || poll.received < mark.received || poll.received - mark.received >= receivedStep
            || poll.cpu < mark.cpu || poll.cpu - mark.cpu >= cpuStep
    }
}

public struct AgentUpdateOutput {
    public static let readLimit = 16384
    public static let journalLines = 400
    public static let lineLength = 240
    static let pendingLimit = 4096

    public private(set) var offset = 0
    public private(set) var latest: String?
    private var pending = ""
    private var journaled = 0

    public init() {
    }

    public mutating func take(_ poll: AgentUpdatePoll) -> [String] {
        if poll.size < offset {
            offset = 0
            pending = ""
            return []
        }
        guard poll.end > offset else {
            return []
        }
        offset = poll.end
        var parts = (pending + poll.output).components(separatedBy: "\n")
        pending = String(AgentUpdateOutput.lastSegment(parts.removeLast()).suffix(AgentUpdateOutput.pendingLimit))
        let lines = parts.compactMap(AgentUpdateOutput.clean)
        if let live = AgentUpdateOutput.clean(pending) ?? lines.last {
            latest = live
        }
        let room = AgentUpdateOutput.journalLines - journaled
        guard room > 0 else {
            return []
        }
        guard lines.count > room else {
            journaled += lines.count
            return lines
        }
        journaled = AgentUpdateOutput.journalLines
        return Array(lines.prefix(room)) + ["… more output is in \(AgentUpdater.logFile) in the VM"]
    }

    static func lastSegment(_ line: String) -> String {
        return line.split(separator: "\r", omittingEmptySubsequences: true).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? ""
    }

    static func clean(_ line: String) -> String? {
        let visible = String(String.UnicodeScalarView(lastSegment(line).unicodeScalars.filter { $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }))
        let text = visible.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            return nil
        }
        return text.count > lineLength ? String(text.prefix(lineLength)) + "…" : text
    }
}

public final class AgentUpdater {
    public static let networkWait = "for i in $(seq 1 45); do getent hosts github.com >/dev/null 2>&1 && exit 0; sleep 2; done; exit 1"
    public static let hosts = ["github.com", "api.github.com", "codeload.github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com", "pypi.org", "files.pythonhosted.org"]
    public static let idleWait: TimeInterval = 30 * 60
    public static let idlePoll: TimeInterval = 10
    public static let updatePoll: TimeInterval = 5
    public static let probeAttempts = 4
    public static let probeRetryDelay: TimeInterval = 15
    public static let healthWait: TimeInterval = 5 * 60
    public static let healthFirstDelay: TimeInterval = 2
    public static let healthLongestDelay: TimeInterval = 30
    public static let nightPause: TimeInterval = 12 * 60 * 60
    static let logFile = "$HOME/.harness/agent-update.log"
    static let codeFile = "$HOME/.harness/agent-update.code"
    static let tailCommand = "tail -n 60 \(AgentUpdater.logFile)"
    static let gatewayStateCommand = "systemctl show hermes-gateway.service -p ActiveState -p SubState -p NRestarts -p ExecMainStatus -p ActiveEnterTimestamp --no-pager 2>&1 | tr '\\n' ' '"

    private let driver: AgentUpdateDriver
    private var presentationValue: String?
    private var detail: (String) -> Void = { _ in }

    public init(driver: AgentUpdateDriver) {
        self.driver = driver
    }

    public func probe() -> AgentInstall? {
        guard case let .success(result) = driver.run(HermesInstaller.probeCommand, timeout: 120), result.code == 0 else {
            return nil
        }
        return AgentInstall.parse(result.output)
    }

    public func run(target: HermesRelease, channel: String = "stable", progress: (AgentUpdateStep) -> Void = { _ in }, detail: @escaping (String) -> Void = { _ in }) -> AgentUpdateOutcome {
        presentationValue = nil
        self.detail = detail
        defer { self.detail = { _ in } }
        if let blocker = driver.blocker {
            return aborted(CoreL10n.Message(english: blocker, localized: driver.localizedBlocker ?? blocker))
        }
        guard let targetVersion = target.version else {
            return aborted(CoreL10n.message("agentUpdate.reason.the.release.has.no.version", target.tag))
        }
        progress(.waitingForIdle)
        var waited: TimeInterval = 0
        while !driver.isIdle {
            guard waited < AgentUpdater.idleWait else {
                return aborted(CoreL10n.message("agentUpdate.reason.the.agent.stayed.busy.for.minutes.try.again", Int(AgentUpdater.idleWait / 60)))
            }
            driver.pause(AgentUpdater.idlePoll)
            waited += AgentUpdater.idlePoll
        }
        guard let before = probe() else {
            return aborted(CoreL10n.message("agentUpdate.reason.dictator.couldn.t.read.the.installed.version"))
        }
        if let installed = before.version, installed >= targetVersion {
            return .upToDate(installed.description)
        }
        guard driver.hasRoom() else {
            return aborted(CoreL10n.message("agentUpdate.reason.there.isn.t.enough.free.space.for.a"))
        }
        driver.log("updating Hermes \(before.label) → \(target.tag)\(target.commit.map { " (\($0.prefix(12)))" } ?? "")")
        progress(.restorePoint)
        if case let .failure(error) = driver.stopVM() {
            return aborted(CoreL10n.message("agentUpdate.reason.the.agent.didn.t.stop", error.localizedText))
        }
        if case let .failure(error) = driver.makeRestorePoint() {
            _ = driver.startVM()
            return aborted(CoreL10n.message("agentUpdate.reason.couldn.t.make.a.restore.point", error.localizedText))
        }
        if case let .failure(error) = driver.startVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.start.before.the.update", error.localizedText), kept: before.label, blamesRelease: false, progress: progress)
        }
        progress(.updating)
        if let failure = runUpdate(target, channel: channel) {
            return rollBack(failed: target.tag, check: failure.check, kept: before.label, blamesRelease: failure.blamesRelease, progress: progress)
        }
        progress(.restarting)
        if case let .failure(error) = driver.stopVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.stop.after.the.update", error.localizedText), kept: before.label, blamesRelease: false, progress: progress)
        }
        if case let .failure(error) = driver.startVM() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.to.start", error.localizedText), kept: before.label, blamesRelease: true, progress: progress)
        }
        progress(.checking)
        if let failure = check(target: targetVersion, before: before) {
            return rollBack(failed: target.tag, check: failure, kept: before.label, blamesRelease: true, progress: progress)
        }
        if case let .failure(error) = driver.finishUpdate() {
            return rollBack(failed: target.tag, check: CoreL10n.message("agentUpdate.reason.toRecordCompletedUpdate", error.localizedText), kept: before.label, blamesRelease: false, progress: progress)
        }
        driver.log("Hermes \(before.label) → \(targetVersion) passed every check")
        return .updated(from: before.label, to: targetVersion.description)
    }

    public func runReport(target: HermesRelease, channel: String = "stable", progress: (AgentUpdateStep) -> Void = { _ in }, detail: @escaping (String) -> Void = { _ in }) -> (outcome: AgentUpdateOutcome, message: String) {
        let outcome = run(target: target, channel: channel, progress: progress, detail: detail)
        return (outcome, presentationValue ?? outcome.message)
    }

    private func aborted(_ reason: CoreL10n.Message) -> AgentUpdateOutcome {
        presentationValue = CoreL10n.tr("agentUpdates.hermes.wasn.t.updated", reason.localized)
        return .aborted(reason.english)
    }

    static let setupExits: Set<String> = ["10", "11", "13"]

    static let prepareCommand = "mkdir -p \"$HOME/.harness\" && rm -f \(AgentUpdater.codeFile) \(AgentUpdater.logFile) && \(HermesInstaller.logMarkCommand) && echo ready"
    static let unitNetworkWait = "for i in $(seq 1 45); do getent hosts github.com >/dev/null 2>&1 && break; sleep 2; done"

    static func unitCommand(_ script: String) -> String {
        let encoded = Data(script.utf8).base64EncodedString()
        return "{ \(unitNetworkWait); bash -c \"$(echo \(encoded) | base64 -d)\" agent-update </dev/null; } > \(AgentUpdater.logFile) 2>&1; echo $? > \(AgentUpdater.codeFile)"
    }

    private func runUpdate(_ target: HermesRelease, channel: String) -> (check: CoreL10n.Message, blamesRelease: Bool)? {
        driver.updateNetwork(open: true)
        defer { driver.updateNetwork(open: false) }
        let script = HermesInstaller.updateScript(target, channel: channel)
        guard case let .success(prepared) = driver.run(AgentUpdater.prepareCommand, timeout: 30), prepared.code == 0 else {
            return (CoreL10n.message("agentUpdate.reason.to.start.the.update"), false)
        }
        switch driver.startUpdateCommand(AgentUpdater.unitCommand(script)) {
        case .success(true):
            break
        case let .failure(error):
            driver.log("the update command couldn't start in its own unit: \(error.message)")
            return (CoreL10n.message("agentUpdate.reason.to.start.the.update"), false)
        case .success(false):
            driver.log("the agent's computer can't run the update in its own unit yet; it runs the old way and the guard asks about each of its hosts")
            if case let .success(ready) = driver.run(AgentUpdater.networkWait, timeout: 110), ready.code != 0 {
                driver.log("the agent's computer couldn't look up github.com for 90 s after starting; updating anyway")
            }
            let encoded = Data(script.utf8).base64EncodedString()
            let launch = "mkdir -p \"$HOME/.harness\" && rm -f \(AgentUpdater.codeFile) && \(HermesInstaller.logMarkCommand) && (setsid bash -c 'echo \(encoded) | base64 -d > /tmp/agent-update.sh; bash /tmp/agent-update.sh > \(AgentUpdater.logFile) 2>&1; echo $? > \(AgentUpdater.codeFile)' </dev/null >/dev/null 2>&1 &) && echo started"
            guard case let .success(started) = driver.run(launch, timeout: 30), started.code == 0 else {
                return (CoreL10n.message("agentUpdate.reason.to.start.the.update"), false)
            }
        }
        var watchdog = AgentUpdateWatchdog()
        var output = AgentUpdateOutput()
        var shown: String?
        let started = driver.uptime
        var paused: TimeInterval = 0
        while true {
            driver.pause(AgentUpdater.updatePoll)
            paused += AgentUpdater.updatePoll
            let poll = (try? driver.run(AgentUpdatePoll.command(offset: output.offset, limit: AgentUpdateOutput.readLimit), timeout: 15).get()).flatMap { AgentUpdatePoll.parse($0.output) }
            if let poll {
                let lines = output.take(poll)
                if !lines.isEmpty {
                    driver.log("update output:\n" + lines.joined(separator: "\n"))
                }
                if let latest = output.latest, latest != shown {
                    shown = latest
                    detail(latest)
                }
                let code = poll.code.trimmingCharacters(in: .whitespacesAndNewlines)
                if !code.isEmpty {
                    guard code == "0" else {
                        let tail = logTail("the update command ended with exit \(code)")
                        if ["10", "11"].contains(code), tail.split(separator: "\n").last?.hasPrefix("dictator: release unavailable:") == true {
                            return (CoreL10n.message("agentUpdate.reason.releaseUnavailable", target.tag), false)
                        }
                        return (CoreL10n.message("agentUpdate.reason.the.update.command.exit", code), !AgentUpdater.setupExits.contains(code))
                    }
                    driver.log("the update command finished in \(AgentUpdater.minutes(max(paused, driver.uptime - started))) min")
                    _ = driver.run(HermesInstaller.logMarkCommand, timeout: 30)
                    return nil
                }
            }
            switch watchdog.note(poll, at: max(paused, driver.uptime - started)) {
            case .running:
                continue
            case .stalled:
                logTail("the update command showed no progress (output, downloads or work) for \(AgentUpdater.minutes(AgentUpdateWatchdog.stallLimit)) min")
                return (CoreL10n.message("agentUpdate.reason.the.update.command.made.no.progress.for", AgentUpdater.minutes(AgentUpdateWatchdog.stallLimit)), false)
            case .tooLong:
                logTail("the update command was still working after \(AgentUpdater.minutes(AgentUpdateWatchdog.limit)) min")
                return (CoreL10n.message("agentUpdate.reason.the.update.command.which.didn.t.finish.in", AgentUpdater.minutes(AgentUpdateWatchdog.limit)), false)
            }
        }
    }

    static func minutes(_ seconds: TimeInterval) -> Int {
        return Int(seconds / 60)
    }

    @discardableResult
    private func logTail(_ reason: String) -> String {
        let tail = (try? driver.run(AgentUpdater.tailCommand, timeout: 15).get().output) ?? ""
        driver.log("\(reason); the last lines it printed:\n\(tail.isEmpty ? "(nothing)" : tail)")
        return tail
    }

    private func waitForHealth() -> Bool {
        let started = driver.uptime
        var paused: TimeInterval = 0
        var delay = AgentUpdater.healthFirstDelay
        var tries = 0
        while let healthy = driver.agentAnswersHealth() {
            tries += 1
            let waited = max(paused, driver.uptime - started)
            if healthy {
                if tries > 1 {
                    driver.log("the agent answers /health again after \(Int(waited)) s")
                }
                return true
            }
            if tries == 1 {
                driver.log("the agent doesn't answer /health; waiting up to \(AgentUpdater.minutes(AgentUpdater.healthWait)) min for its gateway to come back")
            }
            guard waited < AgentUpdater.healthWait else {
                let state = (try? driver.run(AgentUpdater.gatewayStateCommand, timeout: 30).get().output) ?? ""
                driver.log("the agent didn't answer /health for \(Int(waited)) s (\(tries) tries); its gateway: \(state.isEmpty ? "unknown" : state)")
                return false
            }
            let step = min(delay, AgentUpdater.healthWait - waited)
            driver.pause(step)
            paused += step
            delay = min(delay * 2, AgentUpdater.healthLongestDelay)
        }
        return true
    }

    private func healthFailure() -> CoreL10n.Message? {
        guard !waitForHealth() else {
            return nil
        }
        return CoreL10n.message("agentUpdate.reason.a.test.reply", CoreL10n.message("agentUpdate.the.agent.isn.t.answering.health"))
    }

    private func probeAfterUpdate() -> AgentInstall? {
        for attempt in 1 ... AgentUpdater.probeAttempts {
            if let install = probe() {
                return install
            }
            if attempt < AgentUpdater.probeAttempts {
                driver.log("the version check got no answer (try \(attempt) of \(AgentUpdater.probeAttempts)); asking again in \(Int(AgentUpdater.probeRetryDelay)) s")
                driver.pause(AgentUpdater.probeRetryDelay)
            }
        }
        return nil
    }

    private func check(target: AgentVersion, before: AgentInstall) -> CoreL10n.Message? {
        if let failure = healthFailure() {
            return failure
        }
        guard let after = probeAfterUpdate() else {
            return CoreL10n.message("agentUpdate.reason.the.version.check.hermes.didn.t.answer")
        }
        guard after.version == target else {
            return CoreL10n.message("agentUpdate.reason.the.version.check.it.reports", after.label)
        }
        let missing = before.servers.filter { !after.servers.contains($0) }
        guard missing.isEmpty else {
            return CoreL10n.message("agentUpdate.reason.the.tools.check.missing", missing.joined(separator: ", "))
        }
        if case let .success(scan) = driver.run(HermesInstaller.logScanCommand, timeout: 30), !scan.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            driver.log("Hermes logs after the update:\n\(scan.output)")
            return CoreL10n.message("agentUpdate.reason.the.tools.check.errors.loading.tools")
        }
        if let failure = healthFailure() {
            return failure
        }
        if case let .failure(error) = driver.smokeTurn() {
            return CoreL10n.message("agentUpdate.reason.a.test.reply", error.localizedText)
        }
        return nil
    }

    private func rollBack(failed: String, check: CoreL10n.Message, kept: String, blamesRelease: Bool, progress: (AgentUpdateStep) -> Void) -> AgentUpdateOutcome {
        progress(.rollingBack)
        driver.log("Hermes \(failed) failed \(check.english); restoring \(kept)")
        _ = driver.stopVM()
        if case let .failure(error) = driver.restoreRestorePoint() {
            driver.log("the restore point couldn't be put back: \(error.message)")
            return aborted(CoreL10n.message("agentUpdate.reason.hermes.failed.and.the.restore.point.couldn.t", failed, check, error.localizedText))
        }
        if case let .failure(error) = driver.startVM() {
            driver.log("the agent didn't start after the rollback: \(error.message)")
        } else if case let .failure(error) = driver.smokeTurn() {
            driver.log("the agent answered badly after the rollback: \(error.message)")
        }
        presentationValue = CoreL10n.tr("agentUpdates.hermes.failed.kept", failed, check.localized, kept)
        return .rolledBack(failed: failed, check: check.english, kept: kept, blamesRelease: blamesRelease)
    }
}
