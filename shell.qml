import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Networking
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import QtQuick
import QtQuick.Layouts

ShellRoot {
    // Active popup view: "" (closed), "overview", "wifi", "bluetooth", "settings"
    property string activePopup: ""

    // Dynamic Dank Material Shell (DMS) Theming & Geometry
    property string accentColor: "#89b4fa"      // Material 3 Accent
    property string surfaceColor: "#181825"     // Surface background
    property string surfaceElevated: "#25273a"  // Elevated cards
    property int barTopMargin: 0                // Floating top margin
    property int barSideMargin: 12              // Floating side margins
    property int barHeight: 30                  // Bar height
    property int barRadius: 15                  // Bar pill roundness (height/2 = fully circular ends)
    property int barBottomGap: 4                // Gap below bar to tiled windows
    property bool showWindowTitle: true         // Toggle window title
    property string settingsTab: "theme"        // "theme", "bar", "system"

    // Models for WiFi & Bluetooth
    property var wifiListModel: []
    property string currentConnectedSsid: ""
    property int currentConnectedSignal: 0
    property var btPairedList: []
    property var btConnectedList: []

    // Hardware states
    property int currentBrightness: 85
    property int currentVolume: 20
    property bool isAudioMuted: false

    // Dynamic Workspaces List & Focused Workspace
    property var activeWorkspacesList: [1]
    property int focusedWorkspaceId: 1

    // Custom Launcher & Clipboard Manager Palette State
    property bool isPaletteOpen: false
    property string paletteTab: "apps" // "apps" or "clipboard"
    property string paletteSearch: ""
    property int paletteSelectedIndex: 0
    property var allAppsList: []
    property var filteredAppsList: []
    property var appUsage: ({})
    property var allEmojiList: []
    property var filteredEmojiList: []
    property real timerEndEpoch: 0
    property string timerLabel: ""
    property var screenTimeData: ({})
    property int stVersion: 0
    property int stTickCount: 0
    property int mprisIndex: 0
    property string wallpaperPath: ""
    property string wallpaperPrevPath: ""
    property var wallpaperList: []
    property string wallpaperDir: "/home/neo/Pictures/wallpapers"
    property var allClipsList: []
    property var filteredClipsList: []

    Component.onCompleted: {
        usageLoaderProc.running = true;
        stLoaderProc.running = true;
        wallpaperLoaderProc.running = true;
        wallpaperScannerProc.running = true;
    }

    Process {
        id: wsQueryProc
        command: ["sh", "-c", "hyprctl activeworkspace -j 2>/dev/null; echo '---SPLIT---'; hyprctl workspaces -j 2>/dev/null"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text || !text.includes("---SPLIT---")) return;
                try {
                    let parts = text.split("---SPLIT---");
                    let activeWs = JSON.parse(parts[0]);
                    let allWs = JSON.parse(parts[1]);
                    let focId = (activeWs && activeWs.id) ? activeWs.id : 1;
                    focusedWorkspaceId = focId;

                    let ids = new Set();
                    if (focId > 0) ids.add(focId);
                    if (Array.isArray(allWs)) {
                        for (let w of allWs) {
                            let wid = (w && w.id && w.id > 0) ? w.id : (w ? parseInt(w.name) : 0);
                            if (w && w.windows > 0 && !isNaN(wid) && wid > 0) {
                                ids.add(wid);
                            }
                        }
                    }
                    let arr = Array.from(ids);
                    arr.sort((a, b) => a - b);
                    activeWorkspacesList = arr.length > 0 ? arr : [1];
                } catch(e) {}
            }
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            wsQueryProc.running = true;
        }
        function onFocusedWorkspaceChanged() {
            wsQueryProc.running = true;
        }
    }

    // Hardware Sysfs Files
    FileView {
        id: batCapFile
        path: "/sys/class/power_supply/BAT0/capacity"
        preload: true
    }

    FileView {
        id: batStatFile
        path: "/sys/class/power_supply/BAT0/status"
        preload: true
    }

    FileView {
        id: netOperFile
        path: "/sys/class/net/wlan0/operstate"
        preload: true
    }

    FileView {
        id: btRfkillFile
        path: "/sys/class/rfkill/rfkill3/state"
        preload: true
    }

    FileView {
        id: brightFile
        path: "/sys/class/backlight/intel_backlight/brightness"
        preload: true
    }

    FileView {
        id: brightMaxFile
        path: "/sys/class/backlight/intel_backlight/max_brightness"
        preload: true
    }

    // Refresh hardware monitors periodically
    Timer {
        id: refreshTimer
        interval: 3000
        running: true
        repeat: true
        onTriggered: {
            bar.batteryLevel = parseInt(batCapFile.text().trim()) || 100;
            bar.batteryStatus = batStatFile.text().trim();
            bar.isWifiActive = (netOperFile.text().trim() === "up") || Networking.wifiEnabled;
            let btState = btRfkillFile.text().trim();
            bar.isBtActive = (btState === "1") || (Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false);

            let curB = parseInt(brightFile.text().trim()) || 800;
            let maxB = parseInt(brightMaxFile.text().trim()) || 976;
            currentBrightness = Math.round((curB / maxB) * 100);

            volQueryProc.running = true;
            wsQueryProc.running = true;
        }
    }

    // Volume Query Process
    Process {
        id: volQueryProc
        command: ["pamixer", "--get-volume"]
        stdout: StdioCollector {
            onTextChanged: {
                let v = parseInt(text.trim());
                if (!isNaN(v)) currentVolume = v;
            }
        }
    }

    // Mute Query Process
    Process {
        id: muteQueryProc
        command: ["pamixer", "--get-mute"]
        stdout: StdioCollector {
            onTextChanged: {
                isAudioMuted = (text.trim() === "true");
            }
        }
    }

    // WiFi Scanner Process
    Process {
        id: wifiScanner
        command: ["sh", "-c", "nmcli -t -f ACTIVE,SSID,SIGNAL,SECURITY dev wifi list --rescan no 2>/dev/null"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                let lines = text.trim().split("\n");
                let list = [];
                let seen = {};
                let connSsid = "";
                let connSig = 0;

                for (let l of lines) {
                    let parts = l.split(":");
                    if (parts.length >= 3) {
                        let active = parts[0] === "yes";
                        let ssid = parts[1].trim();
                        let signal = parseInt(parts[2]) || 0;
                        let sec = parts.slice(3).join(":") || "";

                        if (!ssid || seen[ssid]) continue;
                        seen[ssid] = true;

                        if (active) {
                            connSsid = ssid;
                            connSig = signal;
                        }

                        list.push({
                            active: active,
                            ssid: ssid,
                            signal: signal,
                            security: sec
                        });
                    }
                }
                wifiListModel = list;
                currentConnectedSsid = connSsid;
                currentConnectedSignal = connSig;
            }
        }
    }

    // Bluetooth Scanner Process
    Process {
        id: btScanner
        command: ["sh", "-c", "bluetoothctl devices 2>/dev/null; echo '---CONNECTED---'; bluetoothctl devices Connected 2>/dev/null"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                let sections = text.split("---CONNECTED---");
                let pairedRaw = sections[0] || "";
                let connRaw = sections[1] || "";

                let connMap = {};
                for (let l of connRaw.trim().split("\n")) {
                    let m = l.match(/^Device\s+([0-9A-F:]+)\s+(.+)$/i);
                    if (m) connMap[m[1]] = m[2];
                }

                let paired = [];
                let conn = [];
                let seen = {};

                for (let l of pairedRaw.trim().split("\n")) {
                    let m = l.match(/^Device\s+([0-9A-F:]+)\s+(.+)$/i);
                    if (m) {
                        let mac = m[1];
                        let name = m[2];
                        if (seen[mac]) continue;
                        seen[mac] = true;
                        let isConn = !!connMap[mac];
                        let item = { mac: mac, name: name, connected: isConn };
                        paired.push(item);
                        if (isConn) conn.push(item);
                    }
                }

                btPairedList = paired;
                btConnectedList = conn;
            }
        }
    }

    // General Action Process Runner
    Process {
        id: actionRunner
    }

    function scanWifi(rescan) {
        if (rescan) {
            actionRunner.exec(["nmcli", "dev", "wifi", "rescan"]);
        }
        wifiScanner.running = true;
    }

    function scanBt() {
        btScanner.running = true;
    }

    function togglePopup(tab) {
        if (activePopup === tab) {
            activePopup = "";
        } else {
            isPaletteOpen = false;
            activePopup = tab;
            if (tab === "wifi") {
                scanWifi(false);
            } else if (tab === "bluetooth") {
                scanBt();
            } else if (tab === "overview") {
                scanWifi(false);
                scanBt();
                volQueryProc.running = true;
                muteQueryProc.running = true;
            } else if (tab === "settings") {
                // Opened DMS Settings Hub
            } else if (tab === "media") {
                // Media Controls & Screen Time Hub
            }
        }
    }

    function setBrightness(pct) {
        let val = Math.max(5, Math.min(100, Math.round(pct)));
        currentBrightness = val;
        actionRunner.exec(["brightnessctl", "set", val + "%"]);
    }

    function setVolume(pct) {
        let val = Math.max(0, Math.min(100, Math.round(pct)));
        currentVolume = val;
        actionRunner.exec(["pamixer", "--set-volume", val.toString()]);
    }

    function toggleMute() {
        actionRunner.exec(["pamixer", "--toggle-mute"]);
        isAudioMuted = !isAudioMuted;
    }

    // App Scanner Process for Custom Launcher
    Process {
        id: appScannerProc
        command: ["python3", "-c", '
import os, glob, json

dirs = ["/usr/share/applications", os.path.expanduser("~/.local/share/applications")]
apps = []
seen = set()

icon_cache = {}
for p in glob.glob("/usr/share/icons/**/*.png", recursive=True) + glob.glob("/usr/share/icons/**/*.xpm", recursive=True) + glob.glob("/usr/share/pixmaps/*"):
    base = os.path.splitext(os.path.basename(p))[0]
    if base not in icon_cache or p.endswith(".png"):
        icon_cache[base] = p

for d in dirs:
    if not os.path.isdir(d): continue
    for path in glob.glob(os.path.join(d, "**/*.desktop"), recursive=True):
        try:
            name, exec_cmd, icon, nodisplay, comment = "", "", "", False, ""
            with open(path, "r", errors="ignore") as f:
                in_main = False
                for line in f:
                    line = line.strip()
                    if line == "[Desktop Entry]":
                        in_main = True
                        continue
                    elif line.startswith("[") and in_main:
                        break
                    if in_main:
                        if line.startswith("Name=") and not name:
                            name = line[5:]
                        elif line.startswith("Exec=") and not exec_cmd:
                            exec_cmd = line[5:]
                        elif line.startswith("Icon=") and not icon:
                            icon = line[5:]
                        elif line.startswith("Comment=") and not comment:
                            comment = line[8:]
                        elif line.startswith("NoDisplay=true"):
                            nodisplay = True
            if name and exec_cmd and not nodisplay and name not in seen:
                clean_exec = " ".join([p for p in exec_cmd.split() if not p.startswith("%")])
                seen.add(name)
                icon_path = ""
                if icon:
                    if os.path.isabs(icon) and os.path.exists(icon) and not icon.endswith((".svg", ".svgz")):
                        icon_path = "file://" + icon
                    elif icon in icon_cache:
                        icon_path = "file://" + icon_cache[icon]
                apps.append({"name": name, "exec": clean_exec, "icon": icon, "icon_path": icon_path, "comment": comment})
        except Exception:
            pass
apps.sort(key=lambda x: x["name"].lower())
print(json.dumps(apps))
']
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                try {
                    allAppsList = JSON.parse(text);
                    filterApps();
                } catch(e) {}
            }
        }
    }

    // App Usage Tracker (persists launch counts, sorts launcher by most used)
    Process {
        id: usageLoaderProc
        command: ["sh", "-c", "cat \"$HOME/.cache/quickshell/app-usage.json\" 2>/dev/null || echo {}"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                try {
                    appUsage = JSON.parse(text);
                } catch(e) {
                    appUsage = ({});
                }
                filterApps();
            }
        }
    }

    Process {
        id: usageWriterProc
    }

    // Screen Time Tracker (hyprtime-style, per-app seconds/day)
    Process {
        id: stLoaderProc
        command: ["sh", "-c", "cat \"$HOME/.cache/quickshell/screentime.json\" 2>/dev/null || echo {}"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                try {
                    screenTimeData = JSON.parse(text);
                } catch(e) {
                    screenTimeData = ({});
                }
                stVersion++;
            }
        }
    }

    Process {
        id: stWriterProc
    }

    // Wallpaper State
    Process {
        id: wallpaperLoaderProc
        command: ["sh", "-c", "cat \"$HOME/.cache/quickshell/wallpaper-current\" 2>/dev/null"]
        stdout: StdioCollector {
            onTextChanged: {
                let p = (text || "").trim();
                if (p) wallpaperPath = p;
            }
        }
    }

    Process {
        id: wallpaperScannerProc
        command: ["sh", "-c", "ls -1 \"$HOME/Pictures/wallpapers\" 2>/dev/null | grep -Ei '\\.(jpg|jpeg|png|webp|gif|bmp)$'"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                wallpaperList = text.trim().split("\n").filter(l => !!l);
            }
        }
    }

    Process {
        id: wallpaperWriterProc
    }

    // Screen Time Ticker (runs always, 1s per focused app)
    Timer {
        id: stTicker
        interval: 1000
        repeat: true
        running: true
        onTriggered: trackScreenTick()
    }

    // Emoji Scanner (GitHub gemoji shortcode pack, cached; unicodedata fallback)
    Process {
        id: emojiScannerProc
        command: ["python3", "-c", '
import json, os, urllib.request, unicodedata
path = os.path.expanduser("~/.cache/quickshell/emoji-gemoji.json")
out = []
try:
    if not os.path.isfile(path) or os.path.getsize(path) < 1000:
        urllib.request.urlretrieve("https://raw.githubusercontent.com/github/gemoji/master/db/emoji.json", path)
    src = json.load(open(path))
    for e in src:
        ch = e.get("emoji", "")
        al = e.get("aliases", []) or []
        if not ch or not al:
            continue
        out.append({"char": ch, "name": al[0], "keywords": " ".join(al[1:] + (e.get("tags", []) or []))})
except Exception:
    out = []
if not out:
    for lo, hi in [(0x2600, 0x27BF), (0x1F000, 0x1FAFF)]:
        for cp in range(lo, hi + 1):
            c = chr(cp)
            try:
                name = unicodedata.name(c)
            except ValueError:
                continue
            out.append({"char": c, "name": name.lower().replace(" ", "_"), "keywords": ""})
print(json.dumps(out))
']
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                try {
                    allEmojiList = JSON.parse(text);
                } catch(e) {
                    allEmojiList = [];
                }
                filterEmoji();
            }
        }
    }

    // Timer Ticker
    Timer {
        id: timerTicker
        interval: 1000
        repeat: true
        running: false
        onTriggered: updateTimerState()
    }

    // Clipboard History Scanner Process
    Process {
        id: clipScannerProc
        command: ["sh", "-c", "cliphist list | head -n 100"]
        stdout: StdioCollector {
            onTextChanged: {
                if (!text) return;
                let lines = text.trim().split("\n");
                let items = [];
                for (let l of lines) {
                    if (!l) continue;
                    let tabIdx = l.indexOf("\t");
                    if (tabIdx !== -1) {
                        let id = l.substring(0, tabIdx);
                        let val = l.substring(tabIdx + 1);
                        items.push({ id: id, text: val });
                    }
                }
                allClipsList = items;
                filterClips();
            }
        }
    }

    function filterApps() {
        let q = paletteSearch.trim().toLowerCase();
        let list = q
            ? allAppsList.filter(a =>
                a.name.toLowerCase().includes(q) ||
                (a.comment && a.comment.toLowerCase().includes(q)) ||
                (a.exec && a.exec.toLowerCase().includes(q))
            )
            : allAppsList;
        filteredAppsList = list.slice().sort((a, b) => {
            let ca = appUsage[a.name] || 0;
            let cb = appUsage[b.name] || 0;
            if (ca !== cb) return cb - ca;
            return a.name.localeCompare(b.name);
        });
        let timerMs = q ? parseTimerQuery(q) : -1;
        if (q === "timer" || q.startsWith("timer ")) {
            let isDefault = timerMs < 0;
            if (isDefault) timerMs = 600000;
            filteredAppsList = [{
                isTimer: true,
                name: "Start timer",
                comment: formatTimerDuration(timerMs) + (isDefault ? "  ·  custom: 'timer 1h30m', 'timer 90s'" : ""),
                duration: timerMs
            }].concat(filteredAppsList);
        }
        paletteSelectedIndex = 0;
    }

    function filterClips() {
        let q = paletteSearch.trim().toLowerCase();
        if (!q) {
            filteredClipsList = allClipsList;
        } else {
            filteredClipsList = allClipsList.filter(c => c.text.toLowerCase().includes(q));
        }
        paletteSelectedIndex = 0;
    }

    function filterEmoji() {
        let q = paletteSearch.trim().toLowerCase();
        if (!q) {
            filteredEmojiList = allEmojiList;
        } else {
            filteredEmojiList = allEmojiList.filter(e =>
                e.name.toLowerCase().includes(q) ||
                (e.keywords && e.keywords.toLowerCase().includes(q))
            );
        }
        paletteSelectedIndex = 0;
    }

    // ===== Timer Logic =====
    function parseTimerQuery(q) {
        let m = q.trim().toLowerCase().match(/^timer\s+((?:\d+h)?(?:\d+m)?(?:\d+s)?|\d+)$/);
        if (!m || !m[1]) return -1;
        let s = m[1];
        if (/^\d+$/.test(s)) {
            let v = parseInt(s) * 1000;
            return v > 0 ? v : -1;
        }
        let ms = 0;
        let re = /(\d+)([hms])/g;
        let part;
        while ((part = re.exec(s)) !== null) {
            ms += parseInt(part[1]) * (part[2] === "h" ? 3600000 : (part[2] === "m" ? 60000 : 1000));
        }
        return ms > 0 ? ms : -1;
    }

    function formatTimerDuration(ms) {
        let h = Math.floor(ms / 3600000);
        let m = Math.floor((ms % 3600000) / 60000);
        let s = Math.floor((ms % 60000) / 1000);
        let parts = [];
        if (h) parts.push(h + "h");
        if (m) parts.push(m + "m");
        if (s || parts.length === 0) parts.push(s + "s");
        return parts.join(" ");
    }

    function formatTimerRemaining(ms) {
        let total = Math.max(0, Math.ceil(ms / 1000));
        let h = Math.floor(total / 3600);
        let m = Math.floor((total % 3600) / 60);
        let s = total % 60;
        let mm = (h > 0 || m >= 10) ? String(m).padStart(2, "0") : String(m);
        let ss = String(s).padStart(2, "0");
        return h > 0 ? h + ":" + mm + ":" + ss : mm + ":" + ss;
    }

    function startTimer(ms) {
        if (ms <= 0) return;
        timerEndEpoch = Date.now() + ms;
        timerTicker.running = true;
        updateTimerState();
    }

    function cancelTimer() {
        timerEndEpoch = 0;
        timerLabel = "";
        timerTicker.running = false;
    }

    function updateTimerState() {
        let remaining = timerEndEpoch - Date.now();
        if (remaining <= 0) {
            cancelTimer();
            actionRunner.exec(["sh", "-c", "notify-send -u critical -a Timer 'Timer finished' \"Time's up!\" ; paplay /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga"]);
        } else {
            timerLabel = formatTimerRemaining(remaining);
        }
    }

    // ===== Screen Time Tracker =====
    function trackScreenTick() {
        let cls = (Hyprland.activeToplevel && Hyprland.activeToplevel.class) ? Hyprland.activeToplevel.class.trim() : "";
        if (!cls) return;
        let today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        if (!screenTimeData[today]) screenTimeData[today] = ({});
        screenTimeData[today][cls] = (screenTimeData[today][cls] || 0) + 1;
        stTickCount++;
        stVersion++;
        if (stTickCount % 30 === 0) flushScreenTime();
    }

    function flushScreenTime() {
        let keys = Object.keys(screenTimeData).sort();
        while (keys.length > 14) {
            delete screenTimeData[keys.shift()];
        }
        stWriterProc.command = ["python3", "-c", "import json,sys,os; d=os.path.expanduser('~/.cache/quickshell'); os.makedirs(d,exist_ok=True); json.dump(json.loads(sys.argv[1]),open(os.path.join(d,'screentime.json'),'w'))", JSON.stringify(screenTimeData)];
        stWriterProc.running = true;
    }

    function stTodayList() {
        let v = stVersion;
        let today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        let day = screenTimeData[today] || ({});
        let arr = [];
        for (let k in day) arr.push({ name: k, secs: day[k] });
        arr.sort((a, b) => b.secs - a.secs);
        return arr.slice(0, 8);
    }

    function stTodayTotal() {
        let v = stVersion;
        let today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        let day = screenTimeData[today] || ({});
        let total = 0;
        for (let k in day) total += day[k];
        return total;
    }

    function resetScreenTimeToday() {
        let today = Qt.formatDate(new Date(), "yyyy-MM-dd");
        delete screenTimeData[today];
        stVersion++;
        flushScreenTime();
    }

    // ===== Media / Time Formatting =====
    function fmtMediaTime(secs) {
        secs = Math.max(0, Math.floor(secs || 0));
        let h = Math.floor(secs / 3600);
        let m = Math.floor((secs % 3600) / 60);
        let s = secs % 60;
        let ss = String(s).padStart(2, "0");
        return h > 0 ? h + ":" + String(m).padStart(2, "0") + ":" + ss : m + ":" + ss;
    }

    function fmtScreenTime(secs) {
        secs = Math.floor(secs || 0);
        let h = Math.floor(secs / 3600);
        let m = Math.floor((secs % 3600) / 60);
        if (h > 0) return h + "h " + m + "m";
        if (m > 0) return m + "m";
        return secs + "s";
    }

    function currentMprisPlayer() {
        let v = mprisIndex;
        if (!Mpris.players || Mpris.players.length === 0) return null;
        return Mpris.players[Math.min(Math.max(0, mprisIndex), Mpris.players.length - 1)];
    }

    function seekTo(frac) {
        let p = mediaPopup.player;
        if (!p || !p.canSeek || !p.length) return;
        p.position = Math.max(0, Math.min(p.length, frac * p.length));
    }

    // ===== Wallpaper =====
    function setWallpaper(path) {
        if (!path) return;
        wallpaperPrevPath = wallpaperPath;
        wallpaperPath = path;
        wallpaperWriterProc.command = ["sh", "-c", "printf '%s' \"$1\" > \"$HOME/.cache/quickshell/wallpaper-current\"", "sh", path];
        wallpaperWriterProc.running = true;
    }

    function setRandomWallpaper() {
        if (wallpaperList.length === 0) return;
        let next = wallpaperPath;
        while (wallpaperList.length > 1 && next === wallpaperPath) {
            next = wallpaperDir + "/" + wallpaperList[Math.floor(Math.random() * wallpaperList.length)];
        }
        setWallpaper(next);
    }

    function openLauncher() {
        activePopup = "";
        paletteTab = "apps";
        searchBoxInput.text = "";
        paletteSelectedIndex = 0;
        appScannerProc.running = true;
        isPaletteOpen = true;
    }

    function openClipboard() {
        activePopup = "";
        paletteTab = "clipboard";
        searchBoxInput.text = "";
        paletteSelectedIndex = 0;
        clipScannerProc.running = true;
        isPaletteOpen = true;
    }

    function openEmoji() {
        activePopup = "";
        paletteTab = "emoji";
        searchBoxInput.text = "";
        if (allEmojiList.length === 0) {
            emojiScannerProc.running = true;
        }
        filterEmoji();
        isPaletteOpen = true;
    }

    function toggleLauncher() {
        if (isPaletteOpen && paletteTab === "apps") {
            isPaletteOpen = false;
        } else {
            openLauncher();
        }
    }

    function toggleClipboard() {
        if (isPaletteOpen && paletteTab === "clipboard") {
            isPaletteOpen = false;
        } else {
            openClipboard();
        }
    }

    function launchCurrentPaletteItem() {
        if (paletteTab === "apps") {
            if (filteredAppsList.length > 0 && paletteSelectedIndex >= 0 && paletteSelectedIndex < filteredAppsList.length) {
                let app = filteredAppsList[paletteSelectedIndex];
                if (app.isTimer) {
                    startTimer(app.duration);
                } else {
                    actionRunner.exec(["sh", "-c", app.exec + " &"]);
                    appUsage[app.name] = (appUsage[app.name] || 0) + 1;
                    usageWriterProc.command = ["python3", "-c", "import json,sys,os; d=os.path.expanduser('~/.cache/quickshell'); os.makedirs(d,exist_ok=True); json.dump(json.loads(sys.argv[1]),open(os.path.join(d,'app-usage.json'),'w'))", JSON.stringify(appUsage)];
                    usageWriterProc.running = true;
                }
                isPaletteOpen = false;
            }
        } else if (paletteTab === "clipboard") {
            if (filteredClipsList.length > 0 && paletteSelectedIndex >= 0 && paletteSelectedIndex < filteredClipsList.length) {
                let clip = filteredClipsList[paletteSelectedIndex];
                actionRunner.exec(["sh", "-c", "printf '%s\\t' '" + clip.id + "' | cliphist decode | wl-copy"]);
                isPaletteOpen = false;
            }
        } else {
            if (filteredEmojiList.length > 0 && paletteSelectedIndex >= 0 && paletteSelectedIndex < filteredEmojiList.length) {
                let em = filteredEmojiList[paletteSelectedIndex];
                actionRunner.exec(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", em.char]);
                isPaletteOpen = false;
            }
        }
    }

    // IPC Handlers for External Binds (Hyprland / Scripts)
    IpcHandler {
        target: "launcher"
        function toggle() { toggleLauncher(); }
        function open() { openLauncher(); }
        function close() { isPaletteOpen = false; }
    }

    IpcHandler {
        target: "clipboard"
        function toggle() { toggleClipboard(); }
        function open() { openClipboard(); }
        function close() { isPaletteOpen = false; }
    }

    IpcHandler {
        target: "wallpaper"
        function set(path: string) { setWallpaper(path); }
        function random() { setRandomWallpaper(); }
    }

    // =========================================================================
    // WALLPAPER (background layer, replaces swaybg/hyprpaper/waypaper)
    // =========================================================================
    PanelWindow {
        id: wallpaperWindow
        anchors {
            top: true
            left: true
            right: true
            bottom: true
        }
        exclusionMode: ExclusionMode.Ignore
        color: "#11111b"
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "qs-wallpaper"
        visible: true

        Image {
            id: wallpaperImg
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            source: wallpaperPath ? "file://" + wallpaperPath : ""

            onSourceChanged: {
                if (wallpaperPrevPath && wallpaperPrevPath !== wallpaperPath) {
                    wallpaperFadeImg.source = "file://" + wallpaperPrevPath;
                    wallpaperFadeImg.opacity = 1;
                }
            }
            onStatusChanged: {
                if (status === Image.Ready && wallpaperFadeImg.opacity > 0) {
                    wallpaperFadeImg.opacity = 0;
                }
            }
        }

        Image {
            id: wallpaperFadeImg
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            opacity: 0

            Behavior on opacity {
                NumberAnimation { duration: 400 }
            }
        }
    }

    // =========================================================================
    // TOP BAR WINDOW
    // =========================================================================
    PanelWindow {
        id: bar
        anchors {
            top: true
            left: true
            right: true
        }
        margins {
            top: barTopMargin
            left: barSideMargin
            right: barSideMargin
        }
        implicitHeight: barHeight
        // Compositor reserves exclusiveZone + top margin; bar bottom edge = barTopMargin + barHeight
        exclusiveZone: barHeight
        color: "transparent"

        function switchWorkspace(wsNum) {
            focusedWorkspaceId = wsNum;
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsNum + " })");
            wsQueryProc.running = true;
        }

        function launchMenu() {
            toggleLauncher();
        }

        // State properties
        property int batteryLevel: 100
        property string batteryStatus: "Full"
        property bool isWifiActive: true
        property bool isBtActive: true

        Component.onCompleted: {
            batteryLevel = parseInt(batCapFile.text().trim()) || 100;
            batteryStatus = batStatFile.text().trim();
            isWifiActive = (netOperFile.text().trim() === "up") || Networking.wifiEnabled;
            let btState = btRfkillFile.text().trim();
            isBtActive = (btState === "1") || (Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false);

            let curB = parseInt(brightFile.text().trim()) || 800;
            let maxB = parseInt(brightMaxFile.text().trim()) || 976;
            currentBrightness = Math.round((curB / maxB) * 100);

            volQueryProc.running = true;
            muteQueryProc.running = true;
            scanWifi(false);
            scanBt();
            wsQueryProc.running = true;
            appScannerProc.running = true;
            clipScannerProc.running = true;
        }

        // Floating pill container
        Rectangle {
            id: barBackground
            anchors.fill: parent
            color: surfaceColor
            radius: barRadius
            clip: true

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                // ==================== LEFT: Launcher & Workspaces ====================
                RowLayout {
                    spacing: 8
                    Layout.alignment: Qt.AlignVCenter

                    // App Launcher Button
                    Rectangle {
                        id: launcherBtn
                        implicitWidth: 28
                        implicitHeight: 24
                        radius: 12
                        color: launcherMouse.containsMouse ? "#45475a" : "#313244"

                        Text {
                            anchors.centerIn: parent
                            text: ""
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 17
                            color: launcherMouse.containsMouse ? "#cdd6f4" : accentColor
                        }

                        MouseArea {
                            id: launcherMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: toggleLauncher()
                        }
                    }

                    // Dynamic Workspace Switcher
                    // Dynamic Workspace Switcher (shows only workspaces with windows + active)
                    Row {
                        spacing: 3

                        Repeater {
                            model: activeWorkspacesList

                            Rectangle {
                                id: wsButton
                                required property int modelData
                                required property int index

                                property bool isFocused: focusedWorkspaceId === modelData

                                implicitWidth: 24
                                implicitHeight: 24
                                radius: 12
                                color: isFocused ? accentColor : (wsMouse.containsMouse ? "#313244" : "transparent")

                                Text {
                                    anchors.centerIn: parent
                                    text: wsButton.modelData.toString()
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    font.bold: wsButton.isFocused
                                    color: wsButton.isFocused ? "#11111b" : (wsMouse.containsMouse ? "#cdd6f4" : "#a6adc8")
                                }

                                MouseArea {
                                    id: wsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        bar.switchWorkspace(wsButton.modelData);
                                    }
                                }
                            }
                        }
                    }
                }

                // Spacer
                Item {
                    Layout.fillWidth: true
                }

                // ==================== MIDDLE: Focused Window Title / Workspace (Settings & Focus Hub) ====================
                Rectangle {
                    id: titlePill
                    Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                    implicitHeight: 24
                    implicitWidth: Math.min(windowTitleText.implicitWidth + 20, 400)
                    radius: 12
                    color: (activePopup === "settings" || activePopup === "media") ? "#45475a" : (titlePillMouse.containsMouse ? "#313244" : surfaceElevated)
                    visible: true

                    Text {
                        id: windowTitleText
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, parent.implicitWidth - 16)
                        text: (showWindowTitle && Hyprland.activeToplevel && Hyprland.activeToplevel.title && Hyprland.activeToplevel.title.trim() !== "") ? Hyprland.activeToplevel.title : ("󰖚  " + focusedWorkspaceId)
                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: "#cdd6f4"
                        elide: Text.ElideRight
                        horizontalAlignment: Text.AlignHCenter
                    }

                    MouseArea {
                        id: titlePillMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.MiddleButton) {
                                togglePopup("media");
                            } else {
                                togglePopup("settings");
                            }
                        }
                    }
                }

                // Spacer
                Item {
                    Layout.fillWidth: true
                }

                // ==================== RIGHT: Timer, WiFi, BT, Battery, Time ====================
                RowLayout {
                    spacing: 8
                    Layout.alignment: Qt.AlignVCenter

                    // Timer Pill (active countdown, click to cancel)
                    Rectangle {
                        id: timerPill
                        visible: timerEndEpoch > 0
                        implicitHeight: 24
                        implicitWidth: timerRow.implicitWidth + 12
                        radius: 12
                        color: timerPillMouse.containsMouse ? "#f38ba8" : "#313244"

                        RowLayout {
                            id: timerRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                text: "󰄒"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#fab387"
                            }

                            Text {
                                text: timerLabel
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                font.bold: true
                                color: "#cdd6f4"
                            }
                        }

                        MouseArea {
                            id: timerPillMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: cancelTimer()
                        }
                    }

                    // WiFi Indicator Pill
                    Rectangle {
                        id: wifiPill
                        implicitHeight: 24
                        implicitWidth: wifiRow.implicitWidth + 12
                        radius: 12
                        color: (activePopup === "wifi") ? "#45475a" : (wifiMouse.containsMouse ? "#313244" : surfaceElevated)

                        RowLayout {
                            id: wifiRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                text: bar.isWifiActive ? "󰤨" : "󰤭"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: bar.isWifiActive ? "#a6e3a1" : "#f38ba8"
                            }

                            Text {
                                text: currentConnectedSsid !== "" ? currentConnectedSsid : (bar.isWifiActive ? "WiFi" : "Off")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#cdd6f4"
                                elide: Text.ElideRight
                                Layout.maximumWidth: 100
                            }
                        }

                        MouseArea {
                            id: wifiMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: togglePopup("wifi")
                        }
                    }

                    // Bluetooth Indicator Pill
                    Rectangle {
                        id: btPill
                        implicitHeight: 24
                        implicitWidth: btRow.implicitWidth + 12
                        radius: 12
                        color: (activePopup === "bluetooth") ? "#45475a" : (btMouse.containsMouse ? "#313244" : surfaceElevated)

                        RowLayout {
                            id: btRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                text: bar.isBtActive ? "󰂯" : "󰂲"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: bar.isBtActive ? accentColor : "#6c7086"
                            }

                            Text {
                                text: btConnectedList.length > 0 ? btConnectedList[0].name : (bar.isBtActive ? "BT" : "Off")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#cdd6f4"
                                elide: Text.ElideRight
                                Layout.maximumWidth: 80
                            }
                        }

                        MouseArea {
                            id: btMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: togglePopup("bluetooth")
                        }
                    }

                    // Battery Indicator (Opens Android Quick Settings Overview)
                    Rectangle {
                        implicitHeight: 24
                        implicitWidth: batRow.implicitWidth + 12
                        radius: 12
                        color: (activePopup === "overview") ? "#45475a" : (batMouse.containsMouse ? "#313244" : surfaceElevated)

                        RowLayout {
                            id: batRow
                            anchors.centerIn: parent
                            spacing: 5

                            Text {
                                text: {
                                    if (bar.batteryStatus.toLowerCase().includes("charging")) {
                                        return "󰂄";
                                    }
                                    if (bar.batteryLevel >= 90) return "󰁹";
                                    if (bar.batteryLevel >= 70) return "󰂀";
                                    if (bar.batteryLevel >= 50) return "󰁾";
                                    if (bar.batteryLevel >= 30) return "󰁼";
                                    if (bar.batteryLevel >= 15) return "󰁺";
                                    return "󰂃";
                                }
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: {
                                    if (bar.batteryStatus.toLowerCase().includes("charging")) return "#a6e3a1";
                                    if (bar.batteryLevel <= 20) return "#f38ba8";
                                    return "#f9e2af";
                                }
                            }

                            Text {
                                text: bar.batteryLevel + "%"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#cdd6f4"
                            }
                        }

                        MouseArea {
                            id: batMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: togglePopup("overview")
                        }
                    }

                    // Time Indicator (Opens Android Quick Settings Overview)
                    Rectangle {
                        implicitHeight: 24
                        implicitWidth: timeRow.implicitWidth + 14
                        radius: 12
                        color: (activePopup === "overview") ? accentColor : (timeMouse.containsMouse ? "#45475a" : "#313244")

                        RowLayout {
                            id: timeRow
                            anchors.centerIn: parent
                            spacing: 6

                            Text {
                                text: "󰥔"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: (activePopup === "overview") ? "#11111b" : "#fab387"
                            }

                            Text {
                                text: Qt.formatDateTime(clock.date, "hh:mm A")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                font.bold: true
                                color: (activePopup === "overview") ? "#11111b" : "#cdd6f4"

                                SystemClock {
                                    id: clock
                                    precision: SystemClock.Minutes
                                }
                            }
                        }

                        MouseArea {
                            id: timeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: togglePopup("overview")
                        }
                    }
                }
            }
        }
    }

    // Native Hyprland focus grab: dismiss popups on clicking outside/empty region
    HyprlandFocusGrab {
        id: popupFocusGrab
        active: activePopup !== "" || isPaletteOpen
        windows: [bar, quickSettingsPopup, mediaPopup, palettePopup]
        onCleared: {
            activePopup = "";
            isPaletteOpen = false;
        }
    }

    // =========================================================================
    // ANDROID / DMS-INSPIRED MATERIAL YOU QUICK SETTINGS PANEL
    // =========================================================================
    PanelWindow {
        id: quickSettingsPopup
        anchors {
            top: true
            right: true
        }
        margins {
            top: barHeight + barTopMargin
            right: barSideMargin
        }
        implicitWidth: 380
        // Overview (status) view fits its content; detailed views keep the taller fixed height
        implicitHeight: (activePopup === "overview" || activePopup === "") ? overviewView.implicitHeight + 36 : 520
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.aboveWindows: true
        WlrLayershell.namespace: "qs-quicksettings"
        visible: activePopup !== ""

        // Main Material You Surface Card
        ClippingRectangle {
            anchors.fill: parent
            radius: 26
            color: surfaceColor
            border.color: "#313244"
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 18
                spacing: 14

                // =============================================================
                // VIEW 1: MAIN ANDROID QUICK SETTINGS OVERVIEW
                // =============================================================
                ColumnLayout {
                    id: overviewView
                    visible: activePopup === "overview"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 14

                    // Top Status Bar: Clock + System Icons
                    RowLayout {
                        Layout.fillWidth: true

                        ColumnLayout {
                            spacing: 0
                            Text {
                                text: Qt.formatDateTime(clock.date, "hh:mm")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 22
                                font.bold: true
                                color: "#cdd6f4"
                            }
                            Text {
                                text: Qt.formatDateTime(clock.date, "dddd, MMMM d")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#a6adc8"
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Quick Control Icons
                        RowLayout {
                            spacing: 8

                            Rectangle {
                                implicitWidth: 32
                                implicitHeight: 32
                                radius: 16
                                color: settingsMouse.containsMouse ? "#45475a" : "#25273a"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒓"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: (activePopup === "settings") ? accentColor : "#cdd6f4"
                                }
                                MouseArea {
                                    id: settingsMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: togglePopup("settings")
                                }
                            }

                            Rectangle {
                                implicitWidth: 32
                                implicitHeight: 32
                                radius: 16
                                color: "#25273a"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰌾"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 13
                                    color: "#cdd6f4"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: actionRunner.exec(["hyprlock"])
                                }
                            }

                            Rectangle {
                                implicitWidth: 32
                                implicitHeight: 32
                                radius: 16
                                color: "#25273a"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅖"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 13
                                    color: "#f38ba8"
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: activePopup = ""
                                }
                            }
                        }
                    }

                    // 2x2 Android Quick Settings Tiles Grid
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        rowSpacing: 10
                        columnSpacing: 10

                        // 1. Internet Tile
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 60
                            radius: 18
                            color: bar.isWifiActive ? "#89b4fa" : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 18
                                    color: bar.isWifiActive ? "#11111b" : "#313244"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰤨"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 16
                                        color: bar.isWifiActive ? "#89b4fa" : "#a6adc8"
                                    }
                                }

                                ColumnLayout {
                                    spacing: 1
                                    Layout.fillWidth: true
                                    Text {
                                        text: "Internet"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 13
                                        font.bold: true
                                        color: bar.isWifiActive ? "#11111b" : "#cdd6f4"
                                    }
                                    Text {
                                        text: currentConnectedSsid !== "" ? currentConnectedSsid : (bar.isWifiActive ? "Active" : "Off")
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: bar.isWifiActive ? "#313244" : "#a6adc8"
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 95
                                    }
                                }

                                Text {
                                    text: "󰅂"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: bar.isWifiActive ? "#11111b" : "#6c7086"
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: togglePopup("wifi")
                            }
                        }

                        // 2. Bluetooth Tile
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 60
                            radius: 18
                            color: bar.isBtActive ? "#cba6f7" : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 18
                                    color: bar.isBtActive ? "#11111b" : "#313244"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰂯"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 16
                                        color: bar.isBtActive ? "#cba6f7" : "#a6adc8"
                                    }
                                }

                                ColumnLayout {
                                    spacing: 1
                                    Layout.fillWidth: true
                                    Text {
                                        text: "Bluetooth"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 13
                                        font.bold: true
                                        color: bar.isBtActive ? "#11111b" : "#cdd6f4"
                                    }
                                    Text {
                                        text: btConnectedList.length > 0 ? btConnectedList[0].name : (bar.isBtActive ? "On" : "Off")
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: bar.isBtActive ? "#313244" : "#a6adc8"
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 95
                                    }
                                }

                                Text {
                                    text: "󰅂"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: bar.isBtActive ? "#11111b" : "#6c7086"
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: togglePopup("bluetooth")
                            }
                        }

                        // 3. Audio Mute Tile
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 60
                            radius: 18
                            color: !isAudioMuted ? "#a6e3a1" : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 18
                                    color: !isAudioMuted ? "#11111b" : "#313244"
                                    Text {
                                        anchors.centerIn: parent
                                        text: !isAudioMuted ? "󰕾" : "󰝟"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 16
                                        color: !isAudioMuted ? "#a6e3a1" : "#f38ba8"
                                    }
                                }

                                ColumnLayout {
                                    spacing: 1
                                    Text {
                                        text: "Sound"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 13
                                        font.bold: true
                                        color: !isAudioMuted ? "#11111b" : "#cdd6f4"
                                    }
                                    Text {
                                        text: isAudioMuted ? "Muted" : (currentVolume + "%")
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: !isAudioMuted ? "#313244" : "#a6adc8"
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: toggleMute()
                            }
                        }

                        // 4. DMS Settings Tile
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 60
                            radius: 18
                            color: activePopup === "settings" ? accentColor : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10

                                Rectangle {
                                    implicitWidth: 36
                                    implicitHeight: 36
                                    radius: 18
                                    color: activePopup === "settings" ? "#11111b" : "#313244"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰒓"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 16
                                        color: activePopup === "settings" ? accentColor : "#f9e2af"
                                    }
                                }

                                ColumnLayout {
                                    spacing: 1
                                    Layout.fillWidth: true
                                    Text {
                                        text: "Settings"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 13
                                        font.bold: true
                                        color: activePopup === "settings" ? "#11111b" : "#cdd6f4"
                                    }
                                    Text {
                                        text: "DMS Controls"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: activePopup === "settings" ? "#313244" : "#a6adc8"
                                    }
                                }

                                Text {
                                    text: "󰅂"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: activePopup === "settings" ? "#11111b" : "#6c7086"
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: togglePopup("settings")
                            }
                        }
                    }

                    // Sleek Line Brightness Slider
                    Rectangle {
                        id: brightSlider
                        Layout.fillWidth: true
                        implicitHeight: 48
                        radius: 14
                        color: "#25273a"

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            anchors.topMargin: 8
                            anchors.bottomMargin: 8
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true

                                Text {
                                    text: "󰃠"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: "#f9e2af"
                                }

                                Text {
                                    text: "Brightness"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: currentBrightness + "%"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#f9e2af"
                                }
                            }

                            // Slider Line Track
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 6

                                Rectangle {
                                    id: brightTrack
                                    anchors.fill: parent
                                    radius: 3
                                    color: "#313244"

                                    Rectangle {
                                        height: parent.height
                                        width: parent.width * (Math.max(5, Math.min(100, currentBrightness)) / 100)
                                        radius: 3
                                        color: "#f9e2af"
                                        Behavior on width { NumberAnimation { duration: 60 } }
                                    }

                                    // Slider Line Thumb Handle
                                    Rectangle {
                                        width: 12
                                        height: 12
                                        radius: 6
                                        color: "#f9e2af"
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: Math.max(0, Math.min(parent.width - width, (parent.width * (currentBrightness / 100)) - (width / 2)))
                                    }
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            function updatePos(mouse) {
                                let margin = 16;
                                let trackWidth = width - (margin * 2);
                                let relX = Math.max(0, Math.min(trackWidth, mouse.x - margin));
                                let pct = (relX / trackWidth) * 100;
                                setBrightness(pct);
                            }
                            onClicked: mouse => updatePos(mouse)
                            onPositionChanged: mouse => {
                                if (pressed) updatePos(mouse);
                            }
                            onWheel: wheel => {
                                let delta = wheel.angleDelta.y > 0 ? 5 : -5;
                                setBrightness(currentBrightness + delta);
                            }
                        }
                    }

                    // Sleek Line Volume Slider
                    Rectangle {
                        id: volSlider
                        Layout.fillWidth: true
                        implicitHeight: 48
                        radius: 14
                        color: "#25273a"

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            anchors.topMargin: 8
                            anchors.bottomMargin: 8
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true

                                Text {
                                    text: isAudioMuted ? "󰝟" : (currentVolume > 50 ? "󰕾" : "󰖀")
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: isAudioMuted ? "#f38ba8" : "#89b4fa"
                                }

                                Text {
                                    text: isAudioMuted ? "Media Muted" : "Media Volume"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: isAudioMuted ? "0%" : (currentVolume + "%")
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: isAudioMuted ? "#f38ba8" : "#89b4fa"
                                }
                            }

                            // Slider Line Track
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 6

                                Rectangle {
                                    id: volTrack
                                    anchors.fill: parent
                                    radius: 3
                                    color: "#313244"

                                    Rectangle {
                                        height: parent.height
                                        width: isAudioMuted ? 0 : parent.width * (Math.max(0, Math.min(100, currentVolume)) / 100)
                                        radius: 3
                                        color: isAudioMuted ? "#f38ba8" : "#89b4fa"
                                        Behavior on width { NumberAnimation { duration: 60 } }
                                    }

                                    // Slider Line Thumb Handle
                                    Rectangle {
                                        width: 12
                                        height: 12
                                        radius: 6
                                        color: isAudioMuted ? "#f38ba8" : "#89b4fa"
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: isAudioMuted ? 0 : Math.max(0, Math.min(parent.width - width, (parent.width * (currentVolume / 100)) - (width / 2)))
                                    }
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            function updatePos(mouse) {
                                let margin = 16;
                                let trackWidth = width - (margin * 2);
                                let relX = Math.max(0, Math.min(trackWidth, mouse.x - margin));
                                let pct = (relX / trackWidth) * 100;
                                setVolume(pct);
                            }
                            onClicked: mouse => updatePos(mouse)
                            onPositionChanged: mouse => {
                                if (pressed) updatePos(mouse);
                            }
                            onWheel: wheel => {
                                let delta = wheel.angleDelta.y > 0 ? 5 : -5;
                                setVolume(currentVolume + delta);
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Bottom Battery Hero Pill
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 48
                        radius: 16
                        color: "#25273a"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14

                            Text {
                                text: {
                                    if (bar.batteryStatus.toLowerCase().includes("charging")) return "󰂄";
                                    if (bar.batteryLevel >= 90) return "󰁹";
                                    if (bar.batteryLevel >= 50) return "󰁾";
                                    return "󰁺";
                                }
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 16
                                color: bar.batteryStatus.toLowerCase().includes("charging") ? "#a6e3a1" : "#f9e2af"
                            }

                            ColumnLayout {
                                spacing: 0
                                Text {
                                    text: "Battery: " + bar.batteryLevel + "%"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }
                                Text {
                                    text: bar.batteryStatus.toLowerCase().includes("charging") ? "Charging rapidly" : "Standard discharge"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 10
                                    color: "#a6adc8"
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitHeight: 26
                                implicitWidth: 70
                                radius: 13
                                color: "#313244"
                                Text {
                                    anchors.centerIn: parent
                                    text: "Healthy"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 10
                                    color: "#a6e3a1"
                                }
                            }
                        }
                    }
                }

                // =============================================================
                // VIEW 2: DETAILED WIFI INTERFACE (ANDROID STYLE)
                // =============================================================
                ColumnLayout {
                    visible: activePopup === "wifi"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // Sub-page Navigation Header
                    RowLayout {
                        Layout.fillWidth: true

                        Rectangle {
                            implicitWidth: 32
                            implicitHeight: 32
                            radius: 16
                            color: backWifiMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰁍"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 14
                                color: "#cdd6f4"
                            }
                            MouseArea {
                                id: backWifiMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = "overview"
                            }
                        }

                        Text {
                            text: "Internet"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 16
                            font.bold: true
                            color: "#cdd6f4"
                            Layout.leftMargin: 6
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 15
                            color: closeWifiMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#f38ba8"
                            }
                            MouseArea {
                                id: closeWifiMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = ""
                            }
                        }
                    }

                    // Android Material Master Switch
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 56
                        radius: 18
                        color: "#25273a"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14

                            Rectangle {
                                implicitWidth: 36
                                implicitHeight: 36
                                radius: 18
                                color: bar.isWifiActive ? "#89b4fa" : "#313244"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰤨"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 16
                                    color: bar.isWifiActive ? "#11111b" : "#a6adc8"
                                }
                            }

                            ColumnLayout {
                                spacing: 1
                                Layout.leftMargin: 6
                                Text {
                                    text: "Wi-Fi"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    font.bold: true
                                    color: "#cdd6f4"
                                }
                                Text {
                                    text: bar.isWifiActive ? "Turned on" : "Turned off"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6adc8"
                                }
                            }

                            Item { Layout.fillWidth: true }

                            // Android Switch
                            Rectangle {
                                implicitWidth: 48
                                implicitHeight: 26
                                radius: 13
                                color: bar.isWifiActive ? "#89b4fa" : "#313244"

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: bar.isWifiActive ? parent.width - width - 3 : 3
                                    implicitWidth: 20
                                    implicitHeight: 20
                                    radius: 10
                                    color: bar.isWifiActive ? "#11111b" : "#a6adc8"
                                    Behavior on x { NumberAnimation { duration: 150 } }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (bar.isWifiActive) {
                                            actionRunner.exec(["nmcli", "radio", "wifi", "off"]);
                                            bar.isWifiActive = false;
                                        } else {
                                            actionRunner.exec(["nmcli", "radio", "wifi", "on"]);
                                            bar.isWifiActive = true;
                                            scanWifi(false);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Connected Network Hero Card
                    Rectangle {
                        visible: currentConnectedSsid !== "" && bar.isWifiActive
                        Layout.fillWidth: true
                        implicitHeight: 62
                        radius: 16
                        color: "#313244"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14

                            Text {
                                text: "󰤨"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 20
                                color: "#a6e3a1"
                            }

                            ColumnLayout {
                                spacing: 2
                                Layout.leftMargin: 6

                                Text {
                                    text: currentConnectedSsid
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 13
                                    font.bold: true
                                    color: "#cdd6f4"
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 160
                                }

                                Text {
                                    text: "Connected • " + currentConnectedSignal + "% signal"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6e3a1"
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: 80
                                radius: 14
                                color: disconnWifiMouse.containsMouse ? "#f38ba8" : "#45475a"

                                Text {
                                    anchors.centerIn: parent
                                    text: "Disconnect"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: disconnWifiMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                }

                                MouseArea {
                                    id: disconnWifiMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        actionRunner.exec(["nmcli", "dev", "disconnect", "wlan0"]);
                                        currentConnectedSsid = "";
                                        scanWifi(false);
                                    }
                                }
                            }
                        }
                    }

                    // Available Networks Section Title
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 4

                        Text {
                            text: "Available networks"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            font.bold: true
                            color: "#bac2de"
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: scanWifiMouse.containsMouse ? "#45475a" : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "󰑐"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#89b4fa"
                            }

                            MouseArea {
                                id: scanWifiMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: scanWifi(true)
                            }
                        }
                    }

                    // Available Networks List
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: wifiListModel

                        delegate: Rectangle {
                            required property var modelData
                            visible: !modelData.active
                            width: ListView.view.width
                            implicitHeight: visible ? 42 : 0
                            radius: 12
                            color: itemMouse.containsMouse ? "#313244" : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12

                                Text {
                                    text: {
                                        let sig = modelData.signal;
                                        if (sig >= 75) return "󰤨";
                                        if (sig >= 50) return "󰤥";
                                        if (sig >= 25) return "󰤢";
                                        return "󰤟";
                                    }
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: "#89b4fa"
                                }

                                Text {
                                    text: modelData.ssid
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    color: "#cdd6f4"
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 170
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    visible: modelData.security && modelData.security !== ""
                                    text: "󰌾"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6adc8"
                                    Layout.rightMargin: 4
                                }

                                Rectangle {
                                    implicitHeight: 24
                                    implicitWidth: 62
                                    radius: 12
                                    color: itemBtnMouse.containsMouse ? "#89b4fa" : "#45475a"

                                    Text {
                                        anchors.centerIn: parent
                                        text: "Connect"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 10
                                        font.bold: true
                                        color: itemBtnMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                    }

                                    MouseArea {
                                        id: itemBtnMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            actionRunner.exec(["nmcli", "dev", "wifi", "connect", modelData.ssid]);
                                            scanWifi(false);
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: itemMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    actionRunner.exec(["nmcli", "dev", "wifi", "connect", modelData.ssid]);
                                    scanWifi(false);
                                }
                            }
                        }
                    }
                }

                // =============================================================
                // VIEW 3: DETAILED BLUETOOTH INTERFACE (ANDROID STYLE)
                // =============================================================
                ColumnLayout {
                    visible: activePopup === "bluetooth"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // Sub-page Navigation Header
                    RowLayout {
                        Layout.fillWidth: true

                        Rectangle {
                            implicitWidth: 32
                            implicitHeight: 32
                            radius: 16
                            color: backBtMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰁍"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 14
                                color: "#cdd6f4"
                            }
                            MouseArea {
                                id: backBtMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = "overview"
                            }
                        }

                        Text {
                            text: "Bluetooth"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 16
                            font.bold: true
                            color: "#cdd6f4"
                            Layout.leftMargin: 6
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 15
                            color: closeBtMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#f38ba8"
                            }
                            MouseArea {
                                id: closeBtMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = ""
                            }
                        }
                    }

                    // Android Material Master Switch
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 56
                        radius: 18
                        color: "#25273a"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14

                            Rectangle {
                                implicitWidth: 36
                                implicitHeight: 36
                                radius: 18
                                color: bar.isBtActive ? "#89b4fa" : "#313244"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰂯"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 16
                                    color: bar.isBtActive ? "#11111b" : "#a6adc8"
                                }
                            }

                            ColumnLayout {
                                spacing: 1
                                Layout.leftMargin: 6
                                Text {
                                    text: "Bluetooth"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    font.bold: true
                                    color: "#cdd6f4"
                                }
                                Text {
                                    text: bar.isBtActive ? "Turned on" : "Turned off"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6adc8"
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitWidth: 48
                                implicitHeight: 26
                                radius: 13
                                color: bar.isBtActive ? "#89b4fa" : "#313244"

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: bar.isBtActive ? parent.width - width - 3 : 3
                                    implicitWidth: 20
                                    implicitHeight: 20
                                    radius: 10
                                    color: bar.isBtActive ? "#11111b" : "#a6adc8"
                                    Behavior on x { NumberAnimation { duration: 150 } }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (bar.isBtActive) {
                                            actionRunner.exec(["bluetoothctl", "power", "off"]);
                                            bar.isBtActive = false;
                                        } else {
                                            actionRunner.exec(["bluetoothctl", "power", "on"]);
                                            bar.isBtActive = true;
                                            scanBt();
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Connected Device Hero Card
                    Rectangle {
                        visible: btConnectedList.length > 0 && bar.isBtActive
                        Layout.fillWidth: true
                        implicitHeight: 62
                        radius: 16
                        color: "#313244"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14

                            Text {
                                text: "󰥰"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 20
                                color: "#89b4fa"
                            }

                            ColumnLayout {
                                spacing: 2
                                Layout.leftMargin: 6

                                Text {
                                    text: btConnectedList.length > 0 ? btConnectedList[0].name : ""
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 13
                                    font.bold: true
                                    color: "#cdd6f4"
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 160
                                }

                                Text {
                                    text: "Connected"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6e3a1"
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitHeight: 28
                                implicitWidth: 80
                                radius: 14
                                color: disconnBtMouse.containsMouse ? "#f38ba8" : "#45475a"

                                Text {
                                    anchors.centerIn: parent
                                    text: "Disconnect"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: disconnBtMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                }

                                MouseArea {
                                    id: disconnBtMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (btConnectedList.length > 0) {
                                            actionRunner.exec(["bluetoothctl", "disconnect", btConnectedList[0].mac]);
                                            scanBt();
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Paired Devices Title
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: 4

                        Text {
                            text: "Paired devices"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            font.bold: true
                            color: "#bac2de"
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 26
                            implicitHeight: 26
                            radius: 13
                            color: scanBtMouse.containsMouse ? "#45475a" : "transparent"

                            Text {
                                anchors.centerIn: parent
                                text: "󰑐"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#89b4fa"
                            }

                            MouseArea {
                                id: scanBtMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: scanBt()
                            }
                        }
                    }

                    // Paired Devices List
                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: btPairedList

                        delegate: Rectangle {
                            required property var modelData
                            width: ListView.view.width
                            implicitHeight: 44
                            radius: 12
                            color: btItemMouse.containsMouse ? "#313244" : "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12

                                Text {
                                    text: modelData.connected ? "󰥰" : "󰂯"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 15
                                    color: modelData.connected ? "#89b4fa" : "#a6adc8"
                                }

                                ColumnLayout {
                                    spacing: 1
                                    Layout.leftMargin: 4

                                    Text {
                                        text: modelData.name
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 12
                                        color: "#cdd6f4"
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 170
                                    }

                                    Text {
                                        text: modelData.mac
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 10
                                        color: "#a6adc8"
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    implicitHeight: 24
                                    implicitWidth: modelData.connected ? 72 : 62
                                    radius: 12
                                    color: btItemBtnMouse.containsMouse ? (modelData.connected ? "#f38ba8" : "#89b4fa") : "#45475a"

                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.connected ? "Disconnect" : "Connect"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 10
                                        font.bold: true
                                        color: btItemBtnMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                    }

                                    MouseArea {
                                        id: btItemBtnMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            actionRunner.exec(["bluetoothctl", modelData.connected ? "disconnect" : "connect", modelData.mac]);
                                            scanBt();
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: btItemMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    actionRunner.exec(["bluetoothctl", modelData.connected ? "disconnect" : "connect", modelData.mac]);
                                    scanBt();
                                }
                            }
                        }
                    }
                }

                // =============================================================
                // VIEW 4: DANK MATERIAL SHELL (DMS) SETTINGS HUB
                // =============================================================
                ColumnLayout {
                    visible: activePopup === "settings"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // Settings Header
                    RowLayout {
                        Layout.fillWidth: true

                        Rectangle {
                            implicitWidth: 32
                            implicitHeight: 32
                            radius: 16
                            color: backSetMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰁍"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 14
                                color: "#cdd6f4"
                            }
                            MouseArea {
                                id: backSetMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = "overview"
                            }
                        }

                        ColumnLayout {
                            spacing: 1
                            Layout.leftMargin: 6
                            Text {
                                text: "DMS Settings"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 16
                                font.bold: true
                                color: "#cdd6f4"
                            }
                            Text {
                                text: "Dank Material Shell Controls"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 10
                                color: "#a6adc8"
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            implicitWidth: 30
                            implicitHeight: 30
                            radius: 15
                            color: closeSetMouse.containsMouse ? "#45475a" : "#25273a"
                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: "#f38ba8"
                            }
                            MouseArea {
                                id: closeSetMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: activePopup = ""
                            }
                        }
                    }

                    // Material 3 Navigation Segmented Chips
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Repeater {
                            model: [
                                { id: "theme", label: "🎨 Theme" },
                                { id: "bar", label: "󰮯 Bar" },
                                { id: "system", label: "⚙ System" },
                                { id: "wallpaper", label: "󰉉 Wall" }
                            ]

                            Rectangle {
                                id: tabBtn
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: 32
                                radius: 16
                                color: settingsTab === tabBtn.modelData.id ? accentColor : "#25273a"

                                Text {
                                    anchors.centerIn: parent
                                    text: tabBtn.modelData.label
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    font.bold: settingsTab === tabBtn.modelData.id
                                    color: settingsTab === tabBtn.modelData.id ? "#11111b" : "#cdd6f4"
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        settingsTab = tabBtn.modelData.id;
                                        if (tabBtn.modelData.id === "wallpaper") wallpaperScannerProc.running = true;
                                    }
                                }
                            }
                        }
                    }

                    // TAB 1: THEME & MATERIAL 3 ACCENTS
                    ColumnLayout {
                        visible: settingsTab === "theme"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 12

                        // Accent Color Palette
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 96
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "Material 3 Accent"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 14
                                    Repeater {
                                        model: [
                                            { name: "Blue", color: "#89b4fa" },
                                            { name: "Mauve", color: "#cba6f7" },
                                            { name: "Green", color: "#a6e3a1" },
                                            { name: "Peach", color: "#fab387" },
                                            { name: "Pink", color: "#f5c2e7" }
                                        ]

                                        Rectangle {
                                            id: colorDot
                                            required property var modelData
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: 17
                                            color: colorDot.modelData.color
                                            border.color: accentColor === colorDot.modelData.color ? "#cdd6f4" : "transparent"
                                            border.width: 2

                                            Text {
                                                anchors.centerIn: parent
                                                text: "✓"
                                                visible: accentColor === colorDot.modelData.color
                                                font.pixelSize: 13
                                                font.bold: true
                                                color: "#11111b"
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: accentColor = colorDot.modelData.color
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Background Dark Mode Style
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 84
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "Surface Theme"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 8
                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: surfaceColor === "#181825" ? accentColor : "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "Catppuccin Mocha"
                                            font.pixelSize: 11
                                            font.bold: true
                                            color: surfaceColor === "#181825" ? "#11111b" : "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                surfaceColor = "#181825";
                                                surfaceElevated = "#25273a";
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: surfaceColor === "#0f0f17" ? accentColor : "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "Pure AMOLED Black"
                                            font.pixelSize: 11
                                            font.bold: true
                                            color: surfaceColor === "#0f0f17" ? "#11111b" : "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                surfaceColor = "#0f0f17";
                                                surfaceElevated = "#181825";
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // TAB 2: BAR GEOMETRY (DANK BAR)
                    ColumnLayout {
                        visible: settingsTab === "bar"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 12

                        // Top Float Gap (Screen Top Margin)
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 88
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "Float Distance from Top Screen Edge"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 8
                                    Repeater {
                                        model: [
                                            { label: "Subtle (10px)", val: 10 },
                                            { label: "Floating (14px)", val: 14 },
                                            { label: "Spacious (20px)", val: 20 }
                                        ]
                                        Rectangle {
                                            id: topGapBtn
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: 30
                                            radius: 15
                                            color: barTopMargin === topGapBtn.modelData.val ? accentColor : "#313244"
                                            Text {
                                                anchors.centerIn: parent
                                                text: topGapBtn.modelData.label
                                                font.pixelSize: 10
                                                font.bold: barTopMargin === topGapBtn.modelData.val
                                                color: barTopMargin === topGapBtn.modelData.val ? "#11111b" : "#cdd6f4"
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: barTopMargin = topGapBtn.modelData.val
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Bar Corner Roundness
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 88
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "Bar Corner Radius (Roundness)"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 8
                                    Repeater {
                                        model: [
                                            { label: "Soft (8px)", val: 8 },
                                            { label: "Rounded (12px)", val: 12 },
                                            { label: "Full Capsule (15px)", val: 15 }
                                        ]
                                        Rectangle {
                                            id: radiusBtn
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: 30
                                            radius: 15
                                            color: barRadius === radiusBtn.modelData.val ? accentColor : "#313244"
                                            Text {
                                                anchors.centerIn: parent
                                                text: radiusBtn.modelData.label
                                                font.pixelSize: 10
                                                font.bold: barRadius === radiusBtn.modelData.val
                                                color: barRadius === radiusBtn.modelData.val ? "#11111b" : "#cdd6f4"
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: barRadius = radiusBtn.modelData.val
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Window Title Pill Toggle
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 52
                            radius: 16
                            color: "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 14

                                Text {
                                    text: "Show Focused Window Title Pill"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                Item { Layout.fillWidth: true }

                                Rectangle {
                                    implicitWidth: 44
                                    implicitHeight: 24
                                    radius: 12
                                    color: showWindowTitle ? accentColor : "#313244"

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: showWindowTitle ? parent.width - width - 2 : 2
                                        implicitWidth: 20
                                        implicitHeight: 20
                                        radius: 10
                                        color: showWindowTitle ? "#11111b" : "#a6adc8"
                                        Behavior on x { NumberAnimation { duration: 150 } }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: showWindowTitle = !showWindowTitle
                                    }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // TAB 3: SYSTEM & HYPRLAND ACTIONS
                    ColumnLayout {
                        visible: settingsTab === "system"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 12

                        // Compositor Actions
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 90
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "Hyprland Compositor Actions"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 8

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰖲 Toggle Blur"
                                            font.pixelSize: 11
                                            color: "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: actionRunner.exec(["sh", "-c", "hyprctl keyword decoration:blur:enabled $(hyprctl getoption decoration:blur:enabled | grep -q 'int: 1' && echo 0 || echo 1)"])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰅃 Reload Hypr"
                                            font.pixelSize: 11
                                            color: "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: actionRunner.exec(["hyprctl", "reload"])
                                        }
                                    }
                                }
                            }
                        }

                        // External System Managers
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 90
                            radius: 16
                            color: "#25273a"

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 8

                                Text {
                                    text: "System Control Utilities"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: "#cdd6f4"
                                }

                                RowLayout {
                                    spacing: 8

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰓃 Pavucontrol"
                                            font.pixelSize: 10
                                            color: "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: actionRunner.exec(["pavucontrol"])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰂯 Blueman"
                                            font.pixelSize: 10
                                            color: "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: actionRunner.exec(["blueman-manager"])
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: 16
                                        color: "#313244"
                                        Text {
                                            anchors.centerIn: parent
                                            text: "󰤨 Network"
                                            font.pixelSize: 10
                                            color: "#cdd6f4"
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: actionRunner.exec(["nm-connection-editor"])
                                        }
                                    }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }
                    }

                    // TAB 4: WALLPAPER
                    ColumnLayout {
                        visible: settingsTab === "wallpaper"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 10

                        // Header: current wallpaper + random button
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 44
                            radius: 14
                            color: "#25273a"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 8
                                spacing: 8

                                Text {
                                    text: "󰉉"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 14
                                    color: accentColor
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        text: "Wallpaper"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 12
                                        font.bold: true
                                        color: "#cdd6f4"
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: wallpaperPath ? wallpaperPath.split("/").pop() : "None"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 10
                                        color: "#a6adc8"
                                        elide: Text.ElideMiddle
                                    }
                                }

                                Rectangle {
                                    implicitHeight: 30
                                    implicitWidth: wpRandomRow.implicitWidth + 16
                                    radius: 15
                                    color: wpRandomMouse.containsMouse ? accentColor : "#313244"

                                    RowLayout {
                                        id: wpRandomRow
                                        anchors.centerIn: parent
                                        spacing: 5

                                        Text {
                                            text: "󰒝"
                                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                                            font.pixelSize: 12
                                            color: wpRandomMouse.containsMouse ? "#11111b" : "#fab387"
                                        }
                                        Text {
                                            text: "Random"
                                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                                            font.pixelSize: 11
                                            font.bold: true
                                            color: wpRandomMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                        }
                                    }
                                    MouseArea {
                                        id: wpRandomMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: setRandomWallpaper()
                                    }
                                }
                            }
                        }

                        // Thumbnail Grid
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            GridView {
                                id: wallpaperGrid
                                anchors.fill: parent
                                clip: true
                                boundsBehavior: Flickable.StopAtBounds
                                cellWidth: 104
                                cellHeight: 70
                                model: wallpaperList

                                delegate: Rectangle {
                                    id: wpCell
                                    required property var modelData
                                    required property int index
                                    width: wallpaperGrid.cellWidth - 6
                                    height: wallpaperGrid.cellHeight - 6
                                    radius: 6
                                    color: "#313244"
                                    border.color: (wallpaperPath === wallpaperDir + "/" + wpCell.modelData) ? accentColor : "transparent"
                                    border.width: 2

                                    Image {
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        sourceSize.width: 160
                                        sourceSize.height: 104
                                        source: "file://" + wallpaperDir + "/" + wpCell.modelData
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: setWallpaper(wallpaperDir + "/" + wpCell.modelData)
                                    }
                                }
                            }

                            // Empty state
                            ColumnLayout {
                                visible: wallpaperList.length === 0
                                anchors.centerIn: parent
                                spacing: 8

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: "󰉉"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 24
                                    color: "#45475a"
                                }

                                Text {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: "No images in ~/Pictures/wallpapers"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: "#a6adc8"
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // MEDIA CONTROLS & SCREEN TIME HUB (click the window title pill)
    // =========================================================================
    PanelWindow {
        id: mediaPopup
        anchors {
            top: true
        }
        margins {
            top: barHeight + barTopMargin
        }
        implicitWidth: 460
        implicitHeight: 560
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.aboveWindows: true
        WlrLayershell.namespace: "qs-media"
        visible: activePopup === "media"

        property var player: currentMprisPlayer()

        ClippingRectangle {
            anchors.fill: parent
            radius: 18
            color: surfaceColor
            border.color: "#313244"
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                // Header
                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        text: "Focus"
                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                        font.pixelSize: 15
                        font.bold: true
                        color: "#cdd6f4"
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: 26
                        radius: 13
                        color: mediaCloseMouse.containsMouse ? "#45475a" : surfaceElevated

                        Text {
                            anchors.centerIn: parent
                            text: "󰅖"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            color: "#a6adc8"
                        }
                        MouseArea {
                            id: mediaCloseMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: activePopup = ""
                        }
                    }
                }

                // ===== Timer Section =====
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: timerCol.implicitHeight + 20
                    radius: 12
                    color: surfaceElevated

                    ColumnLayout {
                        id: timerCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true

                            Text {
                                text: "󰄒"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 14
                                color: "#fab387"
                            }

                            Text {
                                text: timerEndEpoch > 0 ? timerLabel : "Timer"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 20
                                font.bold: true
                                color: timerEndEpoch > 0 ? "#cdd6f4" : "#6c7086"
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                visible: timerEndEpoch > 0
                                implicitHeight: 24
                                implicitWidth: cancelTimerRow.implicitWidth + 14
                                radius: 12
                                color: cancelTimerMouse.containsMouse ? "#f38ba8" : "#313244"

                                RowLayout {
                                    id: cancelTimerRow
                                    anchors.centerIn: parent
                                    spacing: 4
                                    Text {
                                        text: "󰆴"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: cancelTimerMouse.containsMouse ? "#11111b" : "#f38ba8"
                                    }
                                    Text {
                                        text: "Cancel"
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: cancelTimerMouse.containsMouse ? "#11111b" : "#f38ba8"
                                    }
                                }
                                MouseArea {
                                    id: cancelTimerMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: cancelTimer()
                                }
                            }
                        }

                        // Presets (hidden while a timer runs)
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            visible: timerEndEpoch === 0

                            Repeater {
                                model: [{ label: "5m", ms: 300000 }, { label: "10m", ms: 600000 }, { label: "25m", ms: 1500000 }, { label: "45m", ms: 2700000 }, { label: "1h", ms: 3600000 }]

                                Rectangle {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    implicitHeight: 26
                                    radius: 13
                                    color: presetMouse.containsMouse ? "#45475a" : "#313244"

                                    Text {
                                        anchors.centerIn: parent
                                        text: parent.modelData.label
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        font.bold: true
                                        color: "#cdd6f4"
                                    }
                                    MouseArea {
                                        id: presetMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: startTimer(parent.modelData.ms)
                                    }
                                }
                            }
                        }
                    }
                }

                // ===== Media Player Section =====
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: mediaCol.implicitHeight + 20
                    radius: 12
                    color: surfaceElevated

                    ColumnLayout {
                        id: mediaCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 10
                        spacing: 8

                        // No player state
                        RowLayout {
                            Layout.fillWidth: true
                            visible: !mediaPopup.player

                            Text {
                                text: "󰎈"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 14
                                color: "#6c7086"
                            }
                            Text {
                                text: "No media playing"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                color: "#a6adc8"
                            }
                        }

                        // Player info + switcher
                        RowLayout {
                            Layout.fillWidth: true
                            visible: !!mediaPopup.player

                            Rectangle {
                                visible: Mpris.players.length > 1
                                implicitHeight: 22
                                implicitWidth: 22
                                radius: 11
                                color: prevPlayerMouse.containsMouse ? "#45475a" : "#313244"
                                enabled: Mpris.players.length > 1
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅈"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 10
                                    color: prevPlayerMouse.containsMouse ? "#cdd6f4" : "#a6adc8"
                                }
                                MouseArea {
                                    id: prevPlayerMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: parent.enabled
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        mprisIndex = (mprisIndex - 1 + Mpris.players.length) % Mpris.players.length;
                                    }
                                }
                            }

                            Text {
                                text: mediaPopup.player ? mediaPopup.player.identity : ""
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                font.bold: true
                                color: "#a6adc8"
                                elide: Text.ElideRight
                                Layout.maximumWidth: 160
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                visible: Mpris.players.length > 1
                                implicitHeight: 22
                                implicitWidth: 22
                                radius: 11
                                color: nextPlayerMouse.containsMouse ? "#45475a" : "#313244"
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰅁"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 10
                                    color: nextPlayerMouse.containsMouse ? "#cdd6f4" : "#a6adc8"
                                }
                                MouseArea {
                                    id: nextPlayerMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        mprisIndex = (mprisIndex + 1) % Mpris.players.length;
                                    }
                                }
                            }
                        }

                        Text {
                            visible: !!mediaPopup.player
                            Layout.fillWidth: true
                            text: mediaPopup.player && mediaPopup.player.trackTitle ? mediaPopup.player.trackTitle : "Unknown title"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            font.bold: true
                            color: "#cdd6f4"
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: !!mediaPopup.player && mediaPopup.player.trackArtists && mediaPopup.player.trackArtists.join(", ") !== ""
                            Layout.fillWidth: true
                            text: mediaPopup.player ? mediaPopup.player.trackArtists.join(", ") : ""
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 11
                            color: "#a6adc8"
                            elide: Text.ElideRight
                        }

                        // Progress bar (click/drag to seek)
                        Item {
                            visible: !!mediaPopup.player && mediaPopup.player.length > 0
                            Layout.fillWidth: true
                            implicitHeight: 18

                            Rectangle {
                                id: progressTrack
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: 5
                                radius: 2.5
                                color: "#313244"

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    radius: 2.5
                                    width: {
                                        let p = mediaPopup.player;
                                        if (!p || !p.length) return 0;
                                        return parent.width * Math.min(1, Math.max(0, p.position / p.length));
                                    }
                                    color: accentColor
                                }

                                Rectangle {
                                    visible: !!mediaPopup.player && mediaPopup.player.canSeek
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: {
                                        let p = mediaPopup.player;
                                        if (!p || !p.length) return 0;
                                        return Math.max(0, Math.min(parent.width - 10, parent.width * (p.position / p.length) - 5));
                                    }
                                    width: 10
                                    height: 10
                                    radius: 5
                                    color: "#cdd6f4"
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                anchors.topMargin: -6
                                anchors.bottomMargin: -6
                                enabled: !!mediaPopup.player && mediaPopup.player.canSeek && mediaPopup.player.length > 0
                                cursorShape: Qt.PointingHandCursor
                                hoverEnabled: true
                                onPressed: (mouse) => seekTo(mouse.x / width)
                                onPositionChanged: (mouse) => {
                                    if (pressed) seekTo(mouse.x / width);
                                }
                            }
                        }

                        // Time labels
                        RowLayout {
                            visible: !!mediaPopup.player && mediaPopup.player.length > 0
                            Layout.fillWidth: true

                            Text {
                                text: mediaPopup.player ? fmtMediaTime(mediaPopup.player.position) : "0:00"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 10
                                color: "#a6adc8"
                            }

                            Item { Layout.fillWidth: true }

                            Text {
                                text: mediaPopup.player ? "-" + fmtMediaTime(mediaPopup.player.length - mediaPopup.player.position) : ""
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 10
                                color: "#a6adc8"
                            }
                        }

                        // Transport buttons
                        RowLayout {
                            Layout.fillWidth: true
                            visible: !!mediaPopup.player
                            spacing: 8

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                implicitHeight: 32
                                implicitWidth: 32
                                radius: 16
                                color: prevTrackMouse.containsMouse ? "#45475a" : "#313244"
                                opacity: mediaPopup.player && mediaPopup.player.canGoPrevious ? 1 : 0.4
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒮"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 15
                                    color: "#cdd6f4"
                                }
                                MouseArea {
                                    id: prevTrackMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (mediaPopup.player && mediaPopup.player.canGoPrevious) mediaPopup.player.previous();
                                    }
                                }
                            }

                            Rectangle {
                                implicitHeight: 38
                                implicitWidth: 38
                                radius: 19
                                color: playPauseMouse.containsMouse ? accentColor : "#45475a"
                                Text {
                                    anchors.centerIn: parent
                                    text: (mediaPopup.player && mediaPopup.player.isPlaying) ? "󰏤" : "󰐊"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 17
                                    color: playPauseMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                }
                                MouseArea {
                                    id: playPauseMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (mediaPopup.player && mediaPopup.player.canTogglePlaying) mediaPopup.player.togglePlaying();
                                    }
                                }
                            }

                            Rectangle {
                                implicitHeight: 32
                                implicitWidth: 32
                                radius: 16
                                color: nextTrackMouse.containsMouse ? "#45475a" : "#313244"
                                opacity: mediaPopup.player && mediaPopup.player.canGoNext ? 1 : 0.4
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒭"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 15
                                    color: "#cdd6f4"
                                }
                                MouseArea {
                                    id: nextTrackMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (mediaPopup.player && mediaPopup.player.canGoNext) mediaPopup.player.next();
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }
                    }
                }

                // ===== Screen Time Section =====
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: "󰔟"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: accentColor
                        }

                        Text {
                            text: "Screen Time Today"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            font.bold: true
                            color: "#cdd6f4"
                        }

                        Item { Layout.fillWidth: true }

                        Text {
                            text: fmtScreenTime(stTodayTotal())
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            font.bold: true
                            color: accentColor
                        }

                        Rectangle {
                            implicitHeight: 22
                            implicitWidth: 22
                            radius: 11
                            color: stResetMouse.containsMouse ? "#f38ba8" : surfaceElevated
                            Text {
                                anchors.centerIn: parent
                                text: "󰃢"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: stResetMouse.containsMouse ? "#11111b" : "#f38ba8"
                            }
                            MouseArea {
                                id: stResetMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: resetScreenTimeToday()
                            }
                        }
                    }

                    // Empty state
                    Text {
                        visible: stTodayList().length === 0
                        text: "No screen time tracked yet today"
                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                        font.pixelSize: 11
                        color: "#a6adc8"
                    }

                    ListView {
                        id: stListView
                        visible: stTodayList().length > 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds
                        spacing: 6
                        model: stTodayList()

                        delegate: Rectangle {
                            id: stRow
                            required property var modelData
                            required property int index
                            width: stListView.width
                            implicitHeight: 30
                            radius: 6
                            color: stRowMouse.containsMouse ? surfaceElevated : "transparent"

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 2

                                RowLayout {
                                    Layout.fillWidth: true

                                    Text {
                                        text: stRow.modelData.name
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        font.bold: true
                                        color: "#cdd6f4"
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: stListView.width - 70
                                    }

                                    Item { Layout.fillWidth: true }

                                    Text {
                                        text: fmtScreenTime(stRow.modelData.secs)
                                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                                        font.pixelSize: 11
                                        color: "#a6adc8"
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 4
                                    radius: 2
                                    color: "#313244"

                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        radius: 2
                                        width: {
                                            let arr = stTodayList();
                                            let maxSecs = arr.length > 0 ? arr[0].secs : 1;
                                            return parent.width * Math.max(0.02, stRow.modelData.secs / maxSecs);
                                        }
                                        color: accentColor
                                        opacity: Math.max(0.35, 1 - stRow.index * 0.12)
                                    }
                                }
                            }

                            MouseArea {
                                id: stRowMouse
                                anchors.fill: parent
                                hoverEnabled: true
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // NOTIFICATION DAEMON (freedesktop spec, built-in)
    // =========================================================================
    NotificationServer {
        id: notifServer
        keepOnReload: false
        bodySupported: true
        actionsSupported: true
        persistenceSupported: true
        onNotification: (notif) => {
            notif.tracked = true;
        }
    }

    Connections {
        target: notifServer.trackedNotifications
        function onValuesChanged() {
            notifPopup.visible = notifServer.trackedNotifications.values.length > 0;
            notifPopup.implicitHeight = Math.min(470, Math.max(60, notifList.contentHeight + 16));
        }
    }

    Connections {
        target: notifList
        function onContentHeightChanged() {
            notifPopup.implicitHeight = Math.min(470, Math.max(60, notifList.contentHeight + 16));
        }
    }

    PanelWindow {
        id: notifPopup
        anchors {
            top: true
            right: true
        }
        margins {
            top: barHeight + barTopMargin + 10
            right: barSideMargin
        }
        implicitWidth: 350
        implicitHeight: 72
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.aboveWindows: true
        WlrLayershell.namespace: "qs-notifications"
        visible: false

        ListView {
            id: notifList
            anchors.fill: parent
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            spacing: 10
            verticalLayoutDirection: ListView.BottomToTop
            model: notifServer.trackedNotifications

            delegate: Rectangle {
                id: notifCard
                required property var modelData
                width: notifList.width
                implicitHeight: notifCol.implicitHeight + 22
                radius: 14
                color: surfaceColor
                border.color: "#313244"
                border.width: 1

                Timer {
                    interval: {
                        let t = notifCard.modelData.expireTimeout;
                        if (notifCard.modelData.urgency === NotificationUrgency.Critical || notifCard.modelData.resident) return 0;
                        return t > 0 ? t : 5000;
                    }
                    running: interval > 0
                    repeat: false
                    onTriggered: notifCard.modelData.dismiss()
                }

                ColumnLayout {
                    id: notifCol
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        IconImage {
                            visible: !!notifCard.modelData.appIcon
                            source: notifCard.modelData.appIcon
                            implicitSize: 28
                            asynchronous: true
                            mipmap: true
                        }

                        Text {
                            visible: !notifCard.modelData.appIcon
                            text: "󰂚"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 18
                            color: accentColor
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                visible: !!notifCard.modelData.summary
                                Layout.fillWidth: true
                                text: notifCard.modelData.summary
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                font.bold: true
                                color: "#cdd6f4"
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: !!notifCard.modelData.body
                                Layout.fillWidth: true
                                text: notifCard.modelData.body
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#a6adc8"
                                wrapMode: Text.WordWrap
                            }
                        }

                        Rectangle {
                            implicitHeight: 22
                            implicitWidth: 22
                            radius: 11
                            color: notifCloseMouse.containsMouse ? "#f38ba8" : "#45475a"

                            Text {
                                anchors.centerIn: parent
                                text: "󰅖"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: notifCloseMouse.containsMouse ? "#11111b" : "#a6adc8"
                            }
                            MouseArea {
                                id: notifCloseMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: notifCard.modelData.dismiss()
                            }
                        }
                    }

                    // Action buttons
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        visible: notifCard.modelData.actions.length > 0

                        Repeater {
                            model: notifCard.modelData.actions

                            Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: 26
                                radius: 13
                                color: notifActionMouse.containsMouse ? accentColor : "#313244"

                                Text {
                                    anchors.centerIn: parent
                                    text: parent.modelData.text
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    font.bold: true
                                    color: notifActionMouse.containsMouse ? "#11111b" : "#cdd6f4"
                                    elide: Text.ElideRight
                                    width: parent.width - 10
                                    horizontalAlignment: Text.AlignHCenter
                                }
                                MouseArea {
                                    id: notifActionMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        parent.modelData.invoke();
                                        notifCard.modelData.dismiss();
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // CUSTOM APP LAUNCHER & CLIPBOARD MANAGER PALETTE
    // =========================================================================
    PanelWindow {
        id: palettePopup
        anchors {
            top: true
        }
        margins {
            top: barHeight + barTopMargin
        }
        implicitWidth: 540
        implicitHeight: 480
        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: isPaletteOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        WlrLayershell.aboveWindows: true
        WlrLayershell.namespace: "qs-palette"
        visible: isPaletteOpen

        ClippingRectangle {
            anchors.fill: parent
            radius: 18
            color: surfaceColor
            border.color: "#313244"
            border.width: 1

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 10
                // Header: Mode Switcher & Actions
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    // Apps Tab
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: appTabRow.implicitWidth + 18
                        radius: 14
                        color: (paletteTab === "apps") ? accentColor : (appTabMouse.containsMouse ? "#45475a" : surfaceElevated)

                        RowLayout {
                            id: appTabRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                text: ""
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 17
                                color: (paletteTab === "apps") ? "#11111b" : "#cdd6f4"
                            }
                            Text {
                                text: "Apps" + (allAppsList.length > 0 ? " (" + filteredAppsList.length + ")" : "")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                font.bold: true
                                color: (paletteTab === "apps") ? "#11111b" : "#cdd6f4"
                            }
                        }
                        MouseArea {
                            id: appTabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                paletteTab = "apps";
                                searchBoxInput.text = "";
                                searchBoxInput.forceActiveFocus();
                            }
                        }
                    }

                    // Clipboard Tab
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: clipTabRow.implicitWidth + 18
                        radius: 14
                        color: (paletteTab === "clipboard") ? accentColor : (clipTabMouse.containsMouse ? "#45475a" : surfaceElevated)

                        RowLayout {
                            id: clipTabRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                text: "󰅍"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 13
                                color: (paletteTab === "clipboard") ? "#11111b" : "#cdd6f4"
                            }
                            Text {
                                text: "Clipboard" + (allClipsList.length > 0 ? " (" + filteredClipsList.length + ")" : "")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                font.bold: true
                                color: (paletteTab === "clipboard") ? "#11111b" : "#cdd6f4"
                            }
                        }
                        MouseArea {
                            id: clipTabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                paletteTab = "clipboard";
                                searchBoxInput.text = "";
                                clipScannerProc.running = true;
                                searchBoxInput.forceActiveFocus();
                            }
                        }
                    }

                    // Emoji Tab
                    Rectangle {
                        implicitHeight: 28
                        implicitWidth: emojiTabRow.implicitWidth + 18
                        radius: 14
                        color: (paletteTab === "emoji") ? accentColor : (emojiTabMouse.containsMouse ? "#45475a" : surfaceElevated)

                        RowLayout {
                            id: emojiTabRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                text: "😀"
                                font.pixelSize: 13
                            }
                            Text {
                                text: "Emoji" + (allEmojiList.length > 0 ? " (" + allEmojiList.length + ")" : "")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                font.bold: true
                                color: (paletteTab === "emoji") ? "#11111b" : "#cdd6f4"
                            }
                        }
                        MouseArea {
                            id: emojiTabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                paletteTab = "emoji";
                                if (allEmojiList.length === 0) {
                                    emojiScannerProc.running = true;
                                }
                                searchBoxInput.text = "";
                                filterEmoji();
                                searchBoxInput.forceActiveFocus();
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Wipe Clipboard History Button
                    Rectangle {
                        visible: paletteTab === "clipboard" && allClipsList.length > 0
                        implicitHeight: 26
                        implicitWidth: wipeBtnRow.implicitWidth + 14
                        radius: 13
                        color: wipeBtnMouse.containsMouse ? "#45475a" : surfaceElevated

                        RowLayout {
                            id: wipeBtnRow
                            anchors.centerIn: parent
                            spacing: 5
                            Text {
                                text: "󰃢"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                color: "#f38ba8"
                            }
                            Text {
                                text: "Wipe"
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 11
                                color: "#f38ba8"
                            }
                        }
                        MouseArea {
                            id: wipeBtnMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                actionRunner.exec(["cliphist", "wipe"]);
                                allClipsList = [];
                                filteredClipsList = [];
                            }
                        }
                    }

                    // Close Button
                    Rectangle {
                        implicitHeight: 26
                        implicitWidth: 26
                        radius: 13
                        color: closePaletteMouse.containsMouse ? "#45475a" : surfaceElevated

                        Text {
                            anchors.centerIn: parent
                            text: "󰅖"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            color: "#a6adc8"
                        }
                        MouseArea {
                            id: closePaletteMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: isPaletteOpen = false
                        }
                    }
                }

                // Search Bar Input Field
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 38
                    radius: 12
                    color: surfaceElevated
                    border.color: searchBoxInput.activeFocus ? accentColor : "#313244"
                    border.width: 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            text: "󰍉"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 14
                            color: accentColor
                        }

                        TextInput {
                            id: searchBoxInput
                            Layout.fillWidth: true
                            color: "#cdd6f4"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            focus: isPaletteOpen
                            selectByMouse: true
                            clip: true

                            Text {
                                anchors.fill: parent
                                text: paletteTab === "apps" ? "Search apps or type 'timer 10m'..." : (paletteTab === "clipboard" ? "Type to search clipboard history..." : "Type to search emojis...")
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                color: "#6c7086"
                                visible: !searchBoxInput.text && !searchBoxInput.activeFocus
                            }

                            onTextChanged: {
                                paletteSearch = text;
                                if (paletteTab === "apps") {
                                    filterApps();
                                } else if (paletteTab === "clipboard") {
                                    filterClips();
                                } else {
                                    filterEmoji();
                                }
                            }

                            Keys.onDownPressed: {
                                let maxIdx = (paletteTab === "apps" ? filteredAppsList.length : filteredClipsList.length) - 1;
                                if (paletteSelectedIndex < maxIdx) {
                                    paletteSelectedIndex++;
                                    paletteListView.positionViewAtIndex(paletteSelectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onUpPressed: {
                                if (paletteSelectedIndex > 0) {
                                    paletteSelectedIndex--;
                                    paletteListView.positionViewAtIndex(paletteSelectedIndex, ListView.Contain);
                                }
                            }

                            Keys.onReturnPressed: launchCurrentPaletteItem()
                            Keys.onEnterPressed: launchCurrentPaletteItem()
                            Keys.onEscapePressed: isPaletteOpen = false

                            Keys.onTabPressed: (event) => {
                                event.accepted = true;
                                if (paletteTab === "apps") {
                                    openClipboard();
                                } else if (paletteTab === "clipboard") {
                                    openEmoji();
                                } else {
                                    openLauncher();
                                }
                            }
                        }

                        // Clear input icon
                        Text {
                            visible: searchBoxInput.text.length > 0
                            text: "󰅖"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: "#a6adc8"
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: searchBoxInput.text = ""
                            }
                        }
                    }
                }

                // Results List
                ListView {
                    id: paletteListView
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    spacing: 4

                    model: paletteTab === "apps" ? filteredAppsList : (paletteTab === "clipboard" ? filteredClipsList : filteredEmojiList)

                    delegate: Rectangle {
                        id: paletteItemCard
                        required property var modelData
                        required property int index

                        property bool isSelected: paletteSelectedIndex === index

                        width: paletteListView.width
                        implicitHeight: 44
                        radius: 12
                        color: isSelected ? "#313244" : (itemCardMouse.containsMouse ? "#25273a" : "transparent")
                        border.color: isSelected ? accentColor : "transparent"
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10

                            // Icon Container
                            Item {
                                implicitWidth: 26
                                implicitHeight: 26

                                Image {
                                    id: appIconImg
                                    visible: paletteTab === "apps" && !!modelData.icon_path && status === Image.Ready
                                    anchors.centerIn: parent
                                    width: 24
                                    height: 24
                                    source: (paletteTab === "apps" && modelData.icon_path) ? modelData.icon_path : ""
                                    asynchronous: true
                                    mipmap: true
                                }

                                Text {
                                    visible: paletteTab === "apps" && !modelData.isTimer && (!modelData.icon_path || appIconImg.status !== Image.Ready)
                                    anchors.centerIn: parent
                                    text: "󰀻"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 16
                                    color: paletteItemCard.isSelected ? accentColor : "#a6adc8"
                                }

                                Text {
                                    visible: paletteTab === "apps" && !!modelData.isTimer
                                    anchors.centerIn: parent
                                    text: "󰄒"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 15
                                    color: paletteItemCard.isSelected ? accentColor : "#fab387"
                                }

                                Text {
                                    visible: paletteTab === "emoji"
                                    anchors.centerIn: parent
                                    text: modelData.char || ""
                                    font.pixelSize: 17
                                }

                                Text {
                                    visible: paletteTab === "clipboard"
                                    anchors.centerIn: parent
                                    text: "󰅍"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 15
                                    color: paletteItemCard.isSelected ? accentColor : "#a6adc8"
                                }
                            }

                            // Text Column
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: paletteTab === "clipboard" ? modelData.text.replace(/[\r\n]+/g, " ") : modelData.name
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 12
                                    font.bold: true
                                    color: paletteItemCard.isSelected ? "#cdd6f4" : "#a6adc8"
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: paletteTab === "apps" && !!modelData.comment
                                    Layout.fillWidth: true
                                    text: modelData.comment || ""
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 10
                                    color: "#a6adc8"
                                    elide: Text.ElideRight
                                }
                            }

                            // Action badge / delete button
                            Rectangle {
                                visible: paletteTab === "clipboard" && (paletteItemCard.isSelected || itemCardMouse.containsMouse)
                                implicitHeight: 22
                                implicitWidth: 22
                                radius: 11
                                color: delCardMouse.containsMouse ? "#f38ba8" : "#45475a"

                                Text {
                                    anchors.centerIn: parent
                                    text: "󰆴"
                                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                                    font.pixelSize: 11
                                    color: delCardMouse.containsMouse ? "#11111b" : "#f38ba8"
                                }
                                MouseArea {
                                    id: delCardMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        actionRunner.exec(["sh", "-c", "printf '%s\\t' '" + modelData.id + "' | cliphist delete"]);
                                        allClipsList = allClipsList.filter(c => c.id !== modelData.id);
                                        filterClips();
                                    }
                                }
                            }
                        }

                        MouseArea {
                            id: itemCardMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                paletteSelectedIndex = index;
                                launchCurrentPaletteItem();
                            }
                        }
                    }
                }
            }

            // Empty state (apps / clipboard / emoji)
            ColumnLayout {
                visible: paletteListView.count === 0
                anchors.centerIn: parent
                spacing: 8

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: "󰍛"
                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                    font.pixelSize: 24
                    color: "#45475a"
                }

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    text: paletteTab === "apps" ? "No apps found" : (paletteTab === "clipboard" ? "No clips found" : "No emojis found")
                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                    font.pixelSize: 11
                    color: "#a6adc8"
                }
            }
        }
    }
}