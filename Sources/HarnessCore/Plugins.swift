import CryptoKit
import Foundation

public struct HarnessPlugin {
    public let id: String
    public let name: String
    public let summary: String
    public let detail: String
    public let capability: String
    public let symbol: String
    public let downloadMB: Int
    public let version: Int
    public let minimumMemoryMB: UInt64
    public let installScript: String
    public var previousSignatures: Set<String> = []
    public var aptFirst: String?
    public var guide: String = ""
    public var failureLog: String?
    public var startsRunning: String?
    public var whisperModel: WhisperModel?

    public var json: [String: Any] {
        ["id": id, "name": name, "summary": summary, "capability": capability, "downloadMB": downloadMB]
    }
}

public enum WhisperModel: String, CaseIterable, Sendable {
    case tiny
    case base
    case small
    case medium
    case turbo = "large-v3-turbo"
    case large = "large-v3"

    var timeoutMultiplier: TimeInterval {
        switch self {
        case .tiny, .base: return 1
        case .small: return 2
        case .medium, .turbo: return 3
        case .large: return 4
        }
    }

    var voiceMessageTimeout: TimeInterval {
        min(180 * timeoutMultiplier, 540)
    }

    public var modelMB: Int {
        switch self {
        case .tiny: return 78
        case .base: return 148
        case .small: return 486
        case .medium: return 1531
        case .turbo: return 1622
        case .large: return 3091
        }
    }

    public var minimumMemoryMB: UInt64 {
        switch self {
        case .tiny, .base: return 4096
        case .small: return 5120
        case .medium, .turbo: return 6144
        case .large: return 8192
        }
    }

    var serviceMemoryMB: Int {
        switch self {
        case .tiny, .base: return 1200
        case .small: return 2048
        case .medium, .turbo: return 4096
        case .large: return 6144
        }
    }

    public func fits(memoryMB: UInt64) -> Bool {
        minimumMemoryMB <= max(memoryMB, WhisperModel.base.minimumMemoryMB)
    }
}

public enum HarnessPlugins {
    public static let whisperPort: UInt32 = 8643
    public static let whisperModelBytes = Int64(WhisperModel.base.modelMB) * 1_000_000
    public static let maximumAudioBytes = 25 * 1024 * 1024
    static let maximumHints = 100
    static let maximumHintBytes = 800

    public static let all: [HarnessPlugin] = [toolbox(), memory, whisper, speech, office, devkit, browser, search, desktop, tinyasr()]
    public static let defaults = [toolboxId, memoryId]

    public static func plugin(id: String) -> HarnessPlugin? {
        all.first { $0.id == id }
    }

    public static func signature(_ plugin: HarnessPlugin) -> String {
        let digest = SHA256.hash(data: Data((String(plugin.version) + plugin.installScript).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func isCurrent(_ plugin: HarnessPlugin, installed signature: String?) -> Bool {
        guard let signature else { return false }
        return signature == self.signature(plugin) || plugin.previousSignatures.contains(signature)
    }

    public static let toolboxId = "toolbox"
    static let toolboxVersion = 1
    static let toolboxApt = [
        "python-is-python3", "python3-pip", "python3-venv", "python3-requests", "python3-bs4", "python3-lxml", "python3-html5lib",
        "python3-pil", "python3-numpy", "python3-pandas", "python3-matplotlib", "python3-yaml", "python3-openpyxl", "python3-docx",
        "python3-pypdf", "python3-dateutil", "python3-tz", "python3-markdown", "jq", "ripgrep", "fd-find", "sqlite3", "ffmpeg",
        "imagemagick", "poppler-utils", "tesseract-ocr", "tesseract-ocr-eng", "tesseract-ocr-rus", "zip", "p7zip-full", "file",
        "bc", "less", "tree", "rsync", "fonts-dejavu-core"
    ]
    static let toolboxPip = ["yt-dlp", "markdownify"]

    public static func toolbox(extras: ToolboxExtras = ToolboxExtras()) -> HarnessPlugin {
        return HarnessPlugin(
            id: toolboxId,
            name: "Toolbox",
            summary: "Python, media and document tools, ready offline.",
            detail: "Preinstalls python (as python3) with requests, BeautifulSoup, lxml, Pillow, numpy, pandas, matplotlib and document libraries, plus ffmpeg, ImageMagick, poppler, Tesseract OCR, jq and ripgrep, into the VM's base snapshot. Installs on its own, survives resets, and adds the packages the agent asks for with install_packages.",
            capability: "toolbox",
            symbol: "wrench.and.screwdriver",
            downloadMB: 350,
            version: toolboxVersion,
            minimumMemoryMB: 0,
            installScript: """
            report "plugin toolbox: installing system packages"
            export DEBIAN_FRONTEND=noninteractive
            stages=/var/lib/harness/install/toolbox
            plugin_apt "$stages/apt" \(toolboxApt.joined(separator: " ")) || plugin_fail "toolbox packages"
            printf '[global]\\nbreak-system-packages = true\\n' > /etc/pip.conf
            report "plugin toolbox: installing python packages"
            plugin_pip "$stages/pip" python3 \(toolboxPip.map(GuestScripts.shellQuote).joined(separator: " ")) || plugin_fail "toolbox Python packages"
            for package in \(extras.apt.filter { !toolboxApt.contains($0) }.map(GuestScripts.shellQuote).joined(separator: " ")); do
              plugin_apt "$stages/apt-$package" "$package" || report "plugin toolbox: could not install $package: ${PLUGIN_ERROR:-apt install failed}"
            done
            for package in \(extras.pip.filter { !toolboxPip.contains($0) }.map(GuestScripts.shellQuote).joined(separator: " ")); do
              plugin_pip "$stages/pip-$package" python3 "$package" || report "plugin toolbox: could not install $package: ${PLUGIN_ERROR:-pip install failed}"
            done
            command -v python >/dev/null || ln -sf /usr/bin/python3 /usr/local/bin/python
            command -v fd >/dev/null || { command -v fdfind >/dev/null && ln -sf "$(command -v fdfind)" /usr/local/bin/fd; }
            report "plugin toolbox: $(python --version 2>&1), ffmpeg $(ffmpeg -version 2>/dev/null | head -n 1 | cut -d' ' -f3)"
            """,
            previousSignatures: extras.apt.allSatisfy { toolboxApt.contains($0) } && extras.pip.allSatisfy { toolboxPip.contains($0) } ? ["bad90e0b3b4c5042"] : []
        )
    }

    static let whisperServer = #"""
import inspect
import io
import json
import os
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

import av
import numpy
from faster_whisper import WhisperModel

MODEL = WhisperModel(os.environ.get("WHISPER_MODEL", "base"), device="cpu", compute_type="int8",
                     download_root="/opt/harness-whisper/models", local_files_only=True)
HOTWORDS = "hotwords" in inspect.signature(MODEL.transcribe).parameters
LOCK = threading.Lock()
LIMIT = 25 * 1024 * 1024
try:
    from faster_whisper.tokenizer import _LANGUAGE_CODES as CODES
except Exception:
    CODES = None


def candidates(query):
    raw = parse_qs(query).get("languages", [""])[0]
    result = []
    for code in raw.split(","):
        code = code.strip().lower()
        if code and code.isalpha() and (CODES is None or code in CODES) and code not in result:
            result.append(code)
    return result


def hints(query):
    raw = parse_qs(query).get("hints", [""])[0]
    return " ".join(raw.split())[:800]


def run(audio, languages, hints):
    kwargs = {"hotwords": hints} if hints and HOTWORDS else {}
    forced = languages[0] if len(languages) == 1 else None
    segments, info = MODEL.transcribe(audio, beam_size=1, vad_filter=True, language=forced, **kwargs)
    if len(languages) > 1 and info.language not in languages:
        probabilities = dict(info.all_language_probs or [])
        best = max(languages, key=lambda code: probabilities.get(code, 0.0))
        segments, info = MODEL.transcribe(audio, beam_size=1, vad_filter=True, language=best, **kwargs)
    return " ".join(segment.text.strip() for segment in segments).strip(), info.language


def decode(source):
    chunks = []
    resampler = av.audio.resampler.AudioResampler(format="s16", layout="mono", rate=16000)
    with av.open(source) as container:
        for frame in container.decode(container.streams.audio[0]):
            for output in resampler.resample(frame):
                chunks.append(output.to_ndarray().reshape(-1))
    for output in resampler.resample(None):
        chunks.append(output.to_ndarray().reshape(-1))
    if not chunks:
        return numpy.zeros(0, dtype=numpy.float32)
    return numpy.concatenate(chunks).astype(numpy.float32) / 32768.0


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.reply(200, {"ok": True})
        else:
            self.reply(404, {"error": "not found"})

    def do_POST(self):
        url = urlparse(self.path)
        if url.path != "/transcribe":
            return self.reply(404, {"error": "not found"})
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > LIMIT:
            return self.reply(413, {"error": "audio must be between 1 byte and 25 MB"})
        data = self.rfile.read(length)
        try:
            with io.BytesIO(data) as source:
                audio = decode(source)
            with LOCK:
                text, language = run(audio, candidates(url.query), hints(url.query))
        except Exception as error:
            return self.reply(422, {"error": "could not decode the audio: %s" % error})
        self.reply(200, {"text": text, "language": language})

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", 8643), Handler).serve_forever()
"""#

    static let whisper = whisper(model: .base)

    public static func whisper(model: WhisperModel) -> HarnessPlugin {
        let previous: String
        switch model {
        case .tiny: previous = "a1cda2a0a335e28d"
        case .base: previous = "1c028b2f77ea83d3"
        case .small: previous = "5a89a2dbb8d43e9b"
        case .medium: previous = "967d16e4dba1665c"
        case .turbo: previous = "87373cebbe541894"
        case .large: previous = "c877d50aeff4e9c1"
        }
        return HarnessPlugin(
            id: "whisper",
            name: "Whisper",
            summary: "Understands voice messages.",
            detail: "Installs faster-whisper with a multilingual model inside the VM. Voice messages you send to the assistant are transcribed on this Mac, offline, and the text goes to the agent.",
            capability: "voice",
            symbol: "waveform",
            downloadMB: model.modelMB + 102,
            version: 3,
            minimumMemoryMB: model.minimumMemoryMB,
            installScript: whisperInstallScript(model),
            previousSignatures: model == .base ? [previous, "c1e5fd6f9edf1e1b", "8ce55fa3f039f313"] : [previous],
            whisperModel: model
        )
    }

    private static func whisperInstallScript(_ model: WhisperModel) -> String {
        let whisperModelBytes = Int64(model.modelMB) * 1_000_000
        let repository = model == .turbo ? "mobiuslabsgmbh/faster-whisper-large-v3-turbo" : "Systran/faster-whisper-\(model.rawValue)"
        let verifyModel = """
        from pathlib import Path
        from faster_whisper import WhisperModel
        from faster_whisper.utils import download_model
        path = Path(download_model("\(repository)", cache_dir='/opt/harness-whisper/models', local_files_only=True))
        for name in ('config.json', 'model.bin', 'tokenizer.json'):
            assert (path / name).stat().st_size > 0
        WhisperModel(str(path), device='cpu', compute_type='int8', local_files_only=True)
        """
        let downloadModel = """
        from pathlib import Path
        import sys
        from huggingface_hub import snapshot_download
        marker = Path(sys.argv[1])
        repair = marker.is_file()
        marker.unlink(missing_ok=True)
        snapshot_download("\(repository)", cache_dir='/opt/harness-whisper/models', max_workers=2,
                          force_download=repair,
                          allow_patterns=['config.json', 'model.bin', 'preprocessor_config.json', 'tokenizer.json', 'vocabulary.*'])
        """
        return """
        progress() { report "plugin whisper: \(PluginInstallProgress.marker) $*"; }
        watcher=""
        watch_size() {
          ( last=-1; while sleep 1; do size=$(du -sb "$2" 2>/dev/null | cut -f1); size=${size:-0}; if [ "$size" != "$last" ]; then progress "stage=$1 bytes=$size${3:+ total=$3}"; last=$size; fi; done ) &
          watcher=$!
        }
        stop_watch() { if [ -n "$watcher" ]; then kill "$watcher" 2>/dev/null; wait "$watcher" 2>/dev/null; watcher=""; fi; }
        report "plugin whisper: installing python packages"
        progress "stage=environment"
        root=/opt/harness-whisper
        stages="$root/.install"
        plugin_apt "$stages/apt" python3-venv || plugin_fail "python3-venv"
        systemctl stop harness-whisper.service >/dev/null 2>&1 || true
        plugin_venv "$root" || fail "venv"
        progress "stage=pip"
        watch_size pip "$root/lib"
        plugin_pip "$stages/pip" "$root/bin/python" faster-whisper || { stop_watch; plugin_fail "pip install faster-whisper"; }
        stop_watch
        report "plugin whisper: checking the speech model"
        progress "stage=model bytes=0 total=\(whisperModelBytes)"
        verify_model() { HF_HUB_OFFLINE=1 "$root/bin/python" -c \(GuestScripts.shellQuote(verifyModel)) >>"$LOG" 2>&1; }
        model_marker="$stages/model-\(model.rawValue)"
        if ! verify_model; then
          watch_size model "$root/models/models--\(repository.replacingOccurrences(of: "/", with: "--"))" \(whisperModelBytes)
          plugin_model "$root/bin/python" \(GuestScripts.shellQuote(downloadModel)) "$model_marker" || { stop_watch; plugin_fail "model download"; }
          stop_watch
          verify_model || fail "the downloaded speech model did not load"
        fi
        plugin_mark "$model_marker" || fail "model marker"
        progress "stage=service"
        cat > /opt/harness-whisper/server.py <<'HARNESS_WHISPER_SERVER'
        \(whisperServer)
        HARNESS_WHISPER_SERVER
        cat > /etc/systemd/system/harness-whisper.service <<'HARNESS_UNIT'
        [Unit]
        Description=Agent harness Whisper transcription service
        [Service]
        User=nobody
        Environment=HF_HUB_OFFLINE=1
        Environment=WHISPER_MODEL=\(model.rawValue)
        MemoryMax=\(model.serviceMemoryMB)M
        ExecStart=/opt/harness-whisper/bin/python /opt/harness-whisper/server.py
        Restart=always
        RestartSec=2
        [Install]
        WantedBy=multi-user.target
        HARNESS_UNIT
        cat > /etc/systemd/system/harness-whisper-listener.service <<'HARNESS_UNIT'
        [Unit]
        Description=Expose Whisper to the host over vsock
        [Service]
        ExecStartPre=-/sbin/modprobe vmw_vsock_virtio_transport
        ExecStart=/usr/bin/socat VSOCK-LISTEN:\(whisperPort),reuseaddr,fork TCP:127.0.0.1:\(whisperPort)
        Restart=always
        RestartSec=1
        [Install]
        WantedBy=multi-user.target
        HARNESS_UNIT
        chmod -R a+rX /opt/harness-whisper
        systemctl daemon-reload
        systemctl enable harness-whisper.service harness-whisper-listener.service >>"$LOG" 2>&1 || fail "enable services"
        systemctl restart harness-whisper.service >>"$LOG" 2>&1 || fail "start service"
        ready=0
        for attempt in $(seq 1 90); do
          if curl -fsS --max-time 2 http://127.0.0.1:\(whisperPort)/health >/dev/null 2>&1; then ready=1; break; fi
          sleep 1
        done
        [ "$ready" = 1 ] || { journalctl -u harness-whisper.service -n 30 --no-pager >>"$LOG"; fail "whisper service did not start"; }
        report "plugin whisper: transcription service ready"
        """
    }

    public static let desktopId = "desktop"
    public static let desktopMarker = "/var/lib/harness/desktop"
    public static let computerUseMarker = "/var/lib/harness/computer-use"
    public static let desktopWidth = 1440
    public static let desktopHeight = 900

    static let desktopApt = [
        "linux-image-\(GuestArchitecture.debian)", "xserver-xorg-core", "xserver-xorg-input-libinput", "x11-xserver-utils", "xinit", "lightdm", "lightdm-gtk-greeter",
        "xfce4", "xfce4-terminal", "xfce4-taskmanager", "thunar", "mousepad", "ristretto", "dbus-x11", "at-spi2-core", "adwaita-icon-theme",
        "fonts-dejavu", "fonts-noto-core", "fonts-noto-color-emoji", "chromium", "xdotool", "wmctrl", "scrot", "xclip"
    ]

    static let desktop = HarnessPlugin(
        id: desktopId,
        name: "Desktop",
        summary: "A light Linux desktop you can watch and take over.",
        detail: "Installs an XFCE desktop with Chromium, a file manager and a terminal. Open it on the Computer page to see what the agent is doing and use it yourself. The agent can work in real apps and websites on it.",
        capability: "desktop",
        symbol: "display",
        downloadMB: 700,
        version: 1,
        minimumMemoryMB: 4096,
        installScript: """
        report "plugin desktop: installing the desktop"
        export DEBIAN_FRONTEND=noninteractive
        plugin_apt /var/lib/harness/install/desktop/apt \(desktopApt.joined(separator: " ")) || plugin_fail "desktop packages"
        mkdir -p /etc/lightdm/lightdm.conf.d /var/lib/harness /etc/systemd/system/hermes-gateway.service.d /etc/xdg/autostart
        printf '[Seat:*]\\nautologin-user=hermes\\nautologin-user-timeout=0\\nautologin-session=xfce\\nuser-session=xfce\\n' > /etc/lightdm/lightdm.conf.d/50-harness.conf
        printf '[Service]\\nEnvironment=DISPLAY=:0\\nEnvironment=XAUTHORITY=/home/hermes/.Xauthority\\n' > \(GuestAgentAccess.desktopDropIn)
        \(GuestAgentAccess.mirrorDesktop) || fail "desktop packages"
        printf '[Desktop Entry]\\nType=Application\\nName=Keep the screen on\\nExec=sh -c "xset s off -dpms s noblank"\\n' > /etc/xdg/autostart/harness-screen-on.desktop
        rm -f /etc/xdg/autostart/xfce4-power-manager.desktop /etc/xdg/autostart/light-locker.desktop /etc/xdg/autostart/xscreensaver.desktop
        systemctl set-default graphical.target >>"$LOG" 2>&1 || fail "graphical target"
        systemctl enable lightdm.service >>"$LOG" 2>&1 || true
        report "plugin desktop: switching to a kernel with screen and input drivers"
        generic=$(ls /boot/vmlinuz-*-\(GuestArchitecture.debian) 2>/dev/null | grep -v cloud | sed 's|/boot/vmlinuz-||' | sort -V | tail -n 1)
        [ -n "$generic" ] || fail "no desktop kernel"
        update-grub >>"$LOG" 2>&1 || fail "update-grub"
        menu=$(grep -o "gnulinux-advanced-[0-9a-fA-F-]*" /boot/grub/grub.cfg | head -n 1)
        entry=$(grep -o "gnulinux-$generic-advanced-[0-9a-fA-F-]*" /boot/grub/grub.cfg | head -n 1)
        [ -n "$menu" ] && [ -n "$entry" ] || fail "kernel menu entry for $generic"
        printf 'GRUB_DEFAULT="%s>%s"\\n' "$menu" "$entry" > /etc/default/grub.d/97-harness-desktop.cfg
        update-grub >>"$LOG" 2>&1 || fail "update-grub"
        report "plugin desktop: setting up computer use for the agent"
        rm -f \(computerUseMarker)
        if timeout 900 su - hermes -c '/home/hermes/.local/bin/hermes computer-use install' </dev/null >>"$LOG" 2>&1; then
          touch \(computerUseMarker)
          report "plugin desktop: computer use ready"
        else
          report "plugin desktop: built-in computer use isn't available on this VM; the agent drives the desktop with xdotool and screenshots instead"
        fi
        touch \(desktopMarker)
        report "plugin desktop: ready with kernel $generic"
        """,
        previousSignatures: ["aeba5ac47c728b9f", "9680dd12f3ffc5e2"]
    )

    public static func bootScript(internet: Bool, whisper: Bool, desktop: Bool = false) -> String? {
        var script = (internet ? internetScript + EgressGuest.bootScript : "#!/bin/bash\n") + EgressGuest.serviceBootScript + GuestAgentAccess.bootScript + GuestGuardian.bootScript(internet: internet) + diskScript + GuestMemory.zramScript + GuestHealth.bootScript + runtimeDirectoryScript + gatewayTimeoutScript + memoryTuningScript
        if desktop {
            script += desktopBootScript
        }
        if whisper {
            script += """
            if [ -d /opt/harness-whisper ]; then
            cat > /opt/harness-whisper/server.py.new <<'HARNESS_WHISPER_SERVER'
            \(whisperServer)
            HARNESS_WHISPER_SERVER
            if ! cmp -s /opt/harness-whisper/server.py.new /opt/harness-whisper/server.py; then
            mv /opt/harness-whisper/server.py.new /opt/harness-whisper/server.py
            chmod a+r /opt/harness-whisper/server.py
            systemctl restart harness-whisper.service
            echo "whisper: transcription service updated" | /usr/local/bin/harness-log
            else
            rm -f /opt/harness-whisper/server.py.new
            fi
            fi

            """
        }
        return script
    }

    public static let agentRuntimeDirectory = "/run/harness-hermes"

    public static let runtimeDirectoryScript = """
    if uid=$(id -u hermes 2>/dev/null); then
    [ -d /run/user ] || install -d -m 755 -o root -g root /run/user
    [ -d "/run/user/$uid" ] || install -d -m 700 -o hermes -g hermes "/run/user/$uid"
    install -d -m 700 -o hermes -g hermes \(agentRuntimeDirectory)
    mkdir -p /etc/systemd/system/hermes-gateway.service.d
    printf '[Service]\\nEnvironment=XDG_RUNTIME_DIR=\(agentRuntimeDirectory)\\n' > /etc/systemd/system/hermes-gateway.service.d/runtime-dir.conf
    fi

    """

    public static let gatewayTimeoutScript = """
    mkdir -p /etc/systemd/system/hermes-gateway.service.d
    printf '[Service]\\nTimeoutStartSec=300\\n' > /etc/systemd/system/hermes-gateway.service.d/timeout.conf
    systemctl daemon-reload

    """

    public static let desktopBootScript = """
    if [ -f \(desktopMarker) ]; then
    if [ -e /dev/dri/card0 ]; then echo "desktop: screen ready on kernel $(uname -r)" | /usr/local/bin/harness-log; else echo "desktop: no screen device on kernel $(uname -r); the desktop can't show" | /usr/local/bin/harness-log; fi
    fi

    """

    public static let diskScript = """
    if [ ! -f /etc/default/grub.d/98-harness-fsck.cfg ]; then
    printf 'GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT fsck.repair=yes"\\n' > /etc/default/grub.d/98-harness-fsck.cfg
    update-grub >/var/log/harness-grub.log 2>&1 && echo "disk: boot checks now repair the disk fully" | /usr/local/bin/harness-log
    fi
    dmesg | grep -E "EXT4-fs (error|warning)|I/O error|Out of memory|Killed process" | tail -n 5 | sed 's/^/kernel at boot: /' | /usr/local/bin/harness-log
    systemctl stop harness-disk-watch.service >/dev/null 2>&1 || true
    systemd-run --unit=harness-disk-watch --quiet /bin/bash -c 'dmesg -w -l err,crit,alert,emerg,warn | grep --line-buffered -E "EXT4-fs|I/O error|Buffer I/O|blk_update_request|Out of memory|oom-kill|Killed process|hung_task|blocked for more than" | while IFS= read -r line; do echo "disk: $line" | /usr/local/bin/harness-log; done' || true

    """

    public static let internetScript = """
    #!/bin/bash
    mkdir -p /etc/systemd/network
    printf '[Match]\\nName=en*\\n\\n[Network]\\nDHCP=yes\\n' > /etc/systemd/network/99-harness-internet.network
    systemctl restart systemd-networkd >/dev/null 2>&1 || true
    echo "internet: DHCP requested on the NAT device" | /usr/local/bin/harness-log

    """

    static func parallelJobs(_ plugins: [HarnessPlugin], stagger: Bool = false, reportsDone: Bool = false) -> String {
        return plugins.map { plugin in
            let job = """
            (
              LOG=/var/log/harness-plugin-\(plugin.id).log
              fail() { tail -n 30 "$LOG" | /usr/local/bin/harness-log; printf '%s\\n' "$1" > "$plugin_work/\(plugin.id).failure"; report "plugin \(plugin.id): failed: $1"; exit 1; }
            \(plugin.installScript)
            )
            """
            guard reportsDone else {
                return job + " &\npids+=($!)"
            }
            return """
            (
            \(job)
            status=$?
            if [ "$status" = 0 ]; then
              mkdir -p \(addonMarkers) && touch \(addonMarkers)/\(plugin.id)
              report "plugin \(plugin.id): installed"
            fi
            exit "$status"
            ) &
            pids+=($!)
            """
        }.joined(separator: stagger ? "\nsleep 1\n" : "\n")
    }

    static func setupOrder(_ plugins: [HarnessPlugin]) -> [HarnessPlugin] {
        return plugins.filter { $0.id != toolboxId } + plugins.filter { $0.id == toolboxId }
    }

    static func aptFirst(_ plugins: [HarnessPlugin]) -> String {
        guard plugins.count > 1 else { return "" }
        return plugins.compactMap { plugin in
            plugin.aptFirst.map { snippet in
                """
                ( LOG=/var/log/harness-plugin-\(plugin.id).log
                \(snippet)
                ) || true
                """
            }
        }.joined(separator: "\n")
    }

    static let fastDpkg = """
    { mkdir -p /etc/dpkg/dpkg.cfg.d && echo force-unsafe-io > /etc/dpkg/dpkg.cfg.d/harness-setup; } 2>/dev/null
    mandb_auto=0
    [ -e /var/lib/man-db/auto-update ] && mandb_auto=1 && rm -f /var/lib/man-db/auto-update
    """

    static let restoreDpkg = """
    rm -f /etc/dpkg/dpkg.cfg.d/harness-setup 2>/dev/null
    [ "$mandb_auto" = 1 ] && touch /var/lib/man-db/auto-update
    """

    public static func setupScript(together plugins: [HarnessPlugin]) -> String {
        let ordered = setupOrder(plugins)
        return """
        #!/bin/bash
        set -uo pipefail
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        export DEBIAN_FRONTEND=noninteractive
        \(GuestPluginInstall.script)
        \(fastDpkg)
        \(aptFirst(ordered))
        apt-get() { flock /run/harness-apt.lock apt-get "$@"; }
        pids=()
        \(parallelJobs(ordered, stagger: true, reportsDone: true))
        for pid in "${pids[@]}"; do
          wait "$pid"
        done
        unset -f apt-get
        \(restoreDpkg)

        """
    }

    static let maintenanceLogPort = "harness-plugin-log"

    static let maintenanceNetwork = """
    for service in harness-egress harness-resolver; do
      if [ -f "/etc/systemd/system/$service.service" ]; then
        systemctl start --no-block "$service.service" >>"$LOG" 2>&1 || true
      fi
    done
    wait_online() {
      local deadline=$((SECONDS + $1))
      local remaining=$1
      while [ "$remaining" -gt 0 ]; do
        timeout "$remaining" getent ahostsv4 deb.debian.org >/dev/null 2>&1 && return 0
        sleep 0.5
        remaining=$((deadline - SECONDS))
      done
      return 1
    }
    if ! wait_online 3; then
      mkdir -p /run/systemd/network
      printf '[Match]\\nName=en*\\n\\n[Network]\\nDHCP=yes\\n' > /run/systemd/network/00-harness-maintenance.network
      systemctl restart systemd-networkd >>"$LOG" 2>&1 || true
      if [ "$(systemctl is-enabled systemd-resolved.service 2>/dev/null)" = masked ]; then
    \(GuestGuardian.installResolver)
        systemctl daemon-reload
        systemctl restart --no-block harness-resolver.service >>"$LOG" 2>&1 || true
      fi
      wait_online 60 || fail "no network"
    fi
    """

    private static func maintenanceScript(plugins: [HarnessPlugin], subject: String, log: String, install: String) -> String {
        let ids = plugins.map(\.id).joined(separator: " ")
        let logs = plugins.map { "/var/log/harness-plugin-\($0.id).log" }
        let files = ([log] + logs.filter { $0 != log }).map(GuestScripts.shellQuote).joined(separator: " ")
        return """
        #!/bin/bash
        set -uo pipefail
        LOG=\(log)
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        fail() {
          if [ "$1" = "no network" ]; then
            (
              set -x
              ip addr
              ip route
              cat /etc/resolv.conf
              grep '^hosts:' /etc/nsswitch.conf
              systemctl --no-pager --lines=3 status systemd-networkd systemd-resolved harness-resolver harness-egress
              ss -lnut '( sport = :\(EgressGuest.relayPort) or sport = :\(EgressGuest.dnsPort) )'
            ) 2>&1 | tee -a "$LOG" | /usr/local/bin/harness-log
          else
            tail -n 30 "$LOG" | /usr/local/bin/harness-log
          fi
          report "\(GuestScripts.provisionFailed) \(ids): $1"
          exit 1
        }
        \(GuestPluginInstall.script)
        provision() {
        report "\(subject): waiting for the network"
        \(maintenanceNetwork)
        export DEBIAN_FRONTEND=noninteractive
        \(fastDpkg)
        restore_dpkg() {
        \(restoreDpkg)
        }
        trap restore_dpkg EXIT
        \(install)
        apt-get clean
        report "\(GuestScripts.provisionSucceeded) \(ids)"
        }
        touch \(files)
        provision &
        installer=$!
        if [ -c /dev/virtio-ports/\(maintenanceLogPort) ]; then
          tail -v -n +1 -f --pid="$installer" \(files) > /dev/virtio-ports/\(maintenanceLogPort)
        fi
        wait "$installer"
        result=$?
        sync
        poweroff
        exit "$result"

        """
    }

    public static func maintenanceScript(together plugins: [HarnessPlugin]) -> String {
        let ordered = setupOrder(plugins)
        let ids = ordered.map(\.id).joined(separator: " ")
        let jobs = parallelJobs(ordered, stagger: true)
        return maintenanceScript(plugins: ordered, subject: "plugins", log: "/var/log/harness-plugins.log", install: """
        \(aptFirst(ordered))
        apt-get() { flock /run/harness-apt.lock apt-get "$@"; }
        pids=()
        \(jobs)
        ids=(\(ids))
        failed=""
        for index in "${!pids[@]}"; do
          if ! wait "${pids[$index]}" && [ -z "$failed" ]; then
            id=${ids[$index]}
            reason=$(cat "$plugin_work/$id.failure" 2>/dev/null) || reason="the installer stopped without saying why"
            failed="$id: $reason"
          fi
        done
        unset -f apt-get
        if [ -n "$failed" ]; then
          report "\(GuestScripts.provisionFailed) $failed"
          exit 1
        fi
        mkdir -p \(addonMarkers)
        for id in "${ids[@]}"; do touch \(addonMarkers)/$id; done
        """)
    }

    public static let defaultMarkers = "/var/lib/harness/defaults"

    public static func backgroundScript(_ plugins: [HarnessPlugin], packs: [HarnessPlugin] = []) -> String {
        let ordered = setupOrder(plugins)
        let checks = ordered.map { plugin in
            let accepted = ([signature(plugin)] + plugin.previousSignatures.sorted()).joined(separator: "|")
            return "case \"$(cat \(defaultMarkers)/\(plugin.id) 2>/dev/null)\" in \(accepted)) report \"plugin \(plugin.id): present\" ;; *) todo=\"$todo \(plugin.id)\" ;; esac"
        }.joined(separator: "\n")
        let signatures = ordered.map { "\($0.id)) echo \(signature($0)) ;;" }.joined(separator: "\n")
        let first = ordered.compactMap { plugin in
            plugin.aptFirst.map { snippet in
                """
                if wanted \(plugin.id); then
                ( LOG=/var/log/harness-plugin-\(plugin.id).log
                \(snippet)
                ) || true
                fi
                """
            }
        }.joined(separator: "\n")
        let jobs = ordered.map { plugin in
            """
            if wanted \(plugin.id); then
            (
            (
              LOG=/var/log/harness-plugin-\(plugin.id).log
              fail() { tail -n 30 "$LOG" | /usr/local/bin/harness-log;\(plugin.failureLog.map { " tail -n 30 \($0) 2>/dev/null | /usr/local/bin/harness-log;" } ?? "") touch /run/harness-background-failed-\(plugin.id); report "plugin \(plugin.id): failed: $1"; exit 1; }
            \(plugin.installScript)
            )
            status=$?
            if [ "$status" = 0 ]; then
              mkdir -p \(addonMarkers) \(defaultMarkers) && touch \(addonMarkers)/\(plugin.id) && echo \(signature(plugin)) > \(defaultMarkers)/\(plugin.id)
            \(plugin.startsRunning.map { "  systemctl daemon-reload; \($0) || true" } ?? "")
              report "plugin \(plugin.id): installed"
            elif [ ! -f /run/harness-background-failed-\(plugin.id) ]; then
              reason="the installer stopped with code $status"
              report "plugin \(plugin.id): failed: $reason"
            fi
            exit "$status"
            ) &
            pids+=($!)
            sleep 1
            fi
            """
        }.joined(separator: "\n")
        return """
        #!/bin/bash
        set -uo pipefail
        report() { echo "$*"; echo "$*" | /usr/local/bin/harness-log; }
        export DEBIAN_FRONTEND=noninteractive
        LOG=/var/log/harness-background.log
        todo=""
        wanted() { case " $todo " in *" $1 "*) return 0 ;; esac; return 1; }
        giveup() { for id in $todo; do report "plugin $id: failed: $1"; done; exit 0; }
        \(checks)
        [ -n "$todo" ] || exit 0
        for attempt in $(seq 1 \(Int(backgroundAgentWait))); do
          curl -fsS --max-time 2 http://127.0.0.1:\(GuestScripts.agentPort)/health >/dev/null 2>&1 && break
          sleep 1
        done
        expected_signature() { case "$1" in
        \(signatures)
        esac; }
        \(GoldenPacks.script(packs))
        online=0
        for attempt in $(seq 1 120); do
          if getent hosts deb.debian.org >/dev/null 2>&1; then online=1; break; fi
          sleep 1
        done
        [ "$online" = 1 ] || giveup "the VM had no network"
        dpkg --configure -a >>"$LOG" 2>&1 || true
        \(GuestPluginInstall.script)
        \(fastDpkg)
        \(first)
        apt-get() { flock /run/harness-apt.lock apt-get "$@"; }
        pids=()
        \(jobs)
        for pid in "${pids[@]}"; do
          wait "$pid"
        done
        unset -f apt-get
        \(restoreDpkg)
        apt-get clean
        exit 0
        """
    }

    public static func backgroundLauncher(_ plugins: [HarnessPlugin], packs: [HarnessPlugin] = []) -> String {
        guard !plugins.isEmpty else {
            return ""
        }
        return """
        rm -f /run/harness-background-failed-*
        cat > /run/harness-background.sh <<'HARNESS_BACKGROUND'
        \(backgroundScript(plugins, packs: packs))
        HARNESS_BACKGROUND
        systemctl stop harness-background.service >/dev/null 2>&1 || true
        systemctl reset-failed harness-background.service >/dev/null 2>&1 || true
        systemd-run --unit=harness-background --collect --quiet -p Nice=10 -p RuntimeMaxSec=\(Int(backgroundLimit)) /bin/bash /run/harness-background.sh || echo "plugins: the background install didn't start" | /usr/local/bin/harness-log

        """
    }

    static let backgroundLimit: TimeInterval = 3600
    static let backgroundAgentWait: TimeInterval = 300

    public static func maintenanceScript(for plugin: HarnessPlugin) -> String {
        maintenanceScript(plugins: [plugin], subject: "plugin \(plugin.id)", log: "/var/log/harness-plugin-\(plugin.id).log", install: """
        \(plugin.installScript)
        mkdir -p \(addonMarkers) && touch \(addonMarkers)/\(plugin.id)
        """)
    }
}

public struct PluginStore: Equatable {
    public struct Record: Codable, Equatable {
        public var version: Int
        public var installedAt: Date
        public var signature: String?
        public var diskOnly: Bool?
        public var whisperModelID: String?
    }

    public var installed: [String: Record] = [:]

    public init() {
    }

    public static func load(from url: URL) -> PluginStore {
        var store = PluginStore()
        store.installed = StateFile.load([String: Record].self, from: url, dates: true) ?? [:]
        return store
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(installed).write(to: url, options: .atomic)
    }

    public func isInstalled(_ id: String) -> Bool {
        installed[id] != nil
    }

    public var capabilities: [String] {
        HarnessPlugins.all.filter { isInstalled($0.id) }.map(\.capability)
    }

    public var whisperModel: WhisperModel {
        installed["whisper"]?.whisperModelID.flatMap(WhisperModel.init(rawValue:)) ?? .base
    }

    public var minimumMemoryMB: UInt64 {
        let floor = HarnessPlugins.all.filter { isInstalled($0.id) }.map(\.minimumMemoryMB).max() ?? 0
        return isInstalled("whisper") ? max(floor, whisperModel.minimumMemoryMB) : floor
    }
}

public struct HarnessFailure: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String
    public var retryable = false
    private let translation: String?

    public var localizedMessage: String { translation ?? CoreL10n.diagnostic(message) }
    public var localizedText: CoreL10n.Message { CoreL10n.Message(english: message, localized: localizedMessage) }
    public var errorDescription: String? { localizedMessage }

    public init(_ message: String, retryable: Bool = false) {
        self.message = message
        self.retryable = retryable
        self.translation = nil
    }

    public init(_ message: CoreL10n.Message, retryable: Bool = false) {
        self.message = message.english
        self.translation = message.localized
        self.retryable = retryable
    }

    public init(_ error: Error, retryable: Bool = false) {
        if let failure = error as? HarnessFailure {
            self.init(failure.localizedText, retryable: retryable)
        } else {
            self.init(CoreL10n.Message(english: "\(error)", localized: HarnessMessage.text(error)), retryable: retryable)
        }
    }

    public static func == (lhs: HarnessFailure, rhs: HarnessFailure) -> Bool {
        lhs.message == rhs.message && lhs.retryable == rhs.retryable
    }

    public var description: String { message }
}

public struct HarnessTranscript: Equatable {
    public let text: String
    public let language: String?

    public init(text: String, language: String? = nil) {
        self.text = text
        self.language = language
    }
}

public enum PluginClient {
    public static func transcribe(audio: Data, languages: [String] = [], hints: [String] = [], timeout seconds: TimeInterval = 180, connect: () throws -> Int32) -> Result<HarnessTranscript, HarnessFailure> {
        guard !audio.isEmpty, audio.count <= HarnessPlugins.maximumAudioBytes else {
            return .failure(HarnessFailure("The voice message is empty or too long."))
        }
        let fd: Int32
        do {
            fd = try connect()
        } catch {
            return .failure(HarnessFailure("Whisper isn't running in the VM yet."))
        }
        defer { close(fd) }
        var timeout = timeval(tv_sec: max(Int(seconds.rounded(.up)), 1), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let codes = languages.filter { !$0.isEmpty && $0.allSatisfy { $0.isLetter && $0.isASCII } }
        var path = codes.isEmpty ? "/transcribe" : "/transcribe?languages=" + codes.joined(separator: ",")
        var kept: [String] = []
        var size = 0
        for hint in hints.prefix(HarnessPlugins.maximumHints) where !hint.isEmpty {
            size += hint.utf8.count + (kept.isEmpty ? 0 : 2)
            guard size <= HarnessPlugins.maximumHintBytes else { break }
            kept.append(hint)
        }
        if !kept.isEmpty {
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&+=#,")
            path += (codes.isEmpty ? "?hints=" : "&hints=") + (kept.joined(separator: ", ").addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }
        let head = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(HarnessPlugins.whisperPort)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(audio.count)\r\nConnection: close\r\n\r\n"
        let writer = SocketWriter(fd: fd)
        writer.write(Data(head.utf8))
        writer.write(audio)
        guard !writer.failed else {
            return .failure(HarnessFailure("Couldn't send the audio to Whisper."))
        }
        guard let response = try? HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readResponse() else {
            return .failure(HarnessFailure("Whisper didn't answer."))
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        guard response.status == 200, let text = object?["text"] as? String else {
            return .failure(HarnessFailure(object?["error"] as? String ?? "Whisper failed (\(response.status))."))
        }
        return .success(HarnessTranscript(text: text, language: object?["language"] as? String))
    }
}

public struct ToolboxExtras: Codable, Equatable {
    public var apt: [String] = []
    public var pip: [String] = []

    public init(apt: [String] = [], pip: [String] = []) {
        self.apt = apt
        self.pip = pip
    }

    public static func load(from url: URL) -> ToolboxExtras {
        return StateFile.load(ToolboxExtras.self, from: url) ?? ToolboxExtras()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static let aptName = try! NSRegularExpression(pattern: "^[a-z0-9][a-z0-9.+-]{0,62}$")
    static let pipName = try! NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9._-]{0,62}(\\[[A-Za-z0-9,._-]+\\])?([=<>!~]=?[A-Za-z0-9.*+-]{1,30})?$")

    public static func valid(_ name: String, pip: Bool) -> Bool {
        let regex = pip ? pipName : aptName
        return regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    public static let requestKeys: Set<String> = ["apt", "pip"]
    public static let maxRequested = 40
    public static let maxRequestDescription = 1200

    public static func requested(_ arguments: [String: Any]) -> Result<ToolboxExtras, HarnessFailure> {
        if let unknown = arguments.keys.filter({ !requestKeys.contains($0) && !ToolRouter.hostOnlyParameters.contains($0) }).sorted().first {
            return .failure(HarnessFailure("install_packages takes only apt and pip; \(unknown) is not an argument"))
        }
        var lists: [[String]] = []
        for key in ["apt", "pip"] {
            guard let value = arguments[key], !(value is NSNull) else {
                lists.append([])
                continue
            }
            guard let items = value as? [Any], items.allSatisfy({ $0 is String }) else {
                return .failure(HarnessFailure("\(key) is a list of package names"))
            }
            lists.append(items.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }
        let extras = ToolboxExtras(apt: lists[0], pip: lists[1])
        guard !extras.apt.isEmpty || !extras.pip.isEmpty, extras.apt.count + extras.pip.count <= maxRequested else {
            return .failure(HarnessFailure("pass 1 to \(maxRequested) package names in apt and/or pip"))
        }
        if let bad = extras.apt.first(where: { !valid($0, pip: false) || $0.contains(where: \.isNewline) }) ?? extras.pip.first(where: { !valid($0, pip: true) || $0.contains(where: \.isNewline) }) {
            return .failure(HarnessFailure("\(bad) is not a package name"))
        }
        guard extras.requestDescription.count <= maxRequestDescription else {
            return .failure(HarnessFailure("the package list is too long to show the user in full; install fewer packages at a time"))
        }
        return .success(extras)
    }

    public var requestDescription: String {
        return [("apt", apt), ("pip", pip)].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1.joined(separator: ", "))" }.joined(separator: "; ")
    }

    public var requestFingerprint: String {
        let canonical = "apt:" + apt.sorted().joined(separator: ",") + ";pip:" + pip.sorted().joined(separator: ",")
        return InjectionGuard.fingerprint(Data(canonical.utf8))
    }
}
