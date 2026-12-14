//go:build windows

// MacRDP Host — Windows companion for MacRDP.
//
// Prepares a Windows PC to accept Remote Desktop connections from MacRDP:
// shows what is missing, fixes it with one click (each change asks for
// administrator rights through the normal Windows UAC prompt) and shows
// the address and user name to enter in MacRDP on the Mac.
//
// The interface is a local page served on 127.0.0.1 with a random token
// and shown in a Microsoft Edge app window. The program itself never runs
// elevated; only the PowerShell scripts that change settings do.
package main

import (
	"crypto/rand"
	"crypto/subtle"
	"embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

//go:embed ui/index.html ui/icon.png
var uiFS embed.FS

var version = "dev" // -ldflags "-X main.version=..."

var (
	token    string
	srvAddr  string
	lastPing atomic.Int64
	quitAt   atomic.Int64
	doneOnce sync.Once
	done     = make(chan struct{})
	actionMu sync.Mutex
)

func finish() { doneOnce.Do(func() { close(done) }) }

func main() {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		messageBox("MacRDP Host", "Ne mogu da pokrenem lokalni server / Cannot start local server:\n"+err.Error())
		return
	}
	token = randHex(24)
	srvAddr = ln.Addr().String()

	mux := http.NewServeMux()
	mux.HandleFunc("/", handleIndex)
	mux.HandleFunc("/icon.png", handleIcon)
	mux.HandleFunc("/api/status", apiOnly(handleStatus))
	mux.HandleFunc("/api/action", apiOnly(handleAction))
	mux.HandleFunc("/api/open", apiOnly(handleOpen))
	mux.HandleFunc("/api/ping", apiOnly(func(w http.ResponseWriter, r *http.Request) {
		lastPing.Store(time.Now().Unix())
		quitAt.Store(0)
		w.WriteHeader(http.StatusNoContent)
	}))
	mux.HandleFunc("/api/quit", apiOnly(func(w http.ResponseWriter, r *http.Request) {
		quitAt.Store(time.Now().Unix())
		w.WriteHeader(http.StatusNoContent)
	}))
	mux.HandleFunc("/rdp", handleRDP)

	srv := &http.Server{Handler: guard(mux), ReadHeaderTimeout: 10 * time.Second}
	go srv.Serve(ln)

	url := fmt.Sprintf("http://%s/?t=%s", srvAddr, token)
	lastPing.Store(time.Now().Unix())

	tracked := false
	if cmd := launchEdge(url); cmd != nil {
		ch := make(chan struct{})
		go func() { cmd.Wait(); close(ch) }()
		select {
		case <-ch:
			// Edge handed the window to an already running instance:
			// fall back to the heartbeat below.
		case <-time.After(4 * time.Second):
			tracked = true
			go func() { <-ch; finish() }()
		}
	} else {
		openDefault(url)
	}

	// Heartbeat watchdog (used when the window process cannot be tracked).
	go func() {
		for {
			time.Sleep(2 * time.Second)
			now := time.Now().Unix()
			if q := quitAt.Load(); q != 0 && now-q >= 5 {
				finish()
				return
			}
			if !tracked && now-lastPing.Load() > 180 {
				finish()
				return
			}
		}
	}()

	<-done
}

// ---------- HTTP ----------

func guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Only the exact local origin (blocks DNS rebinding).
		if r.Host != srvAddr {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Frame-Options", "DENY")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
		next.ServeHTTP(w, r)
	})
}

func tokenOK(s string) bool {
	return len(s) == len(token) && subtle.ConstantTimeCompare([]byte(s), []byte(token)) == 1
}

func apiOnly(fn http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || !tokenOK(r.Header.Get("X-Token")) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		lastPing.Store(time.Now().Unix())
		fn(w, r)
	}
}

func handleIndex(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" || !tokenOK(r.URL.Query().Get("t")) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	b, _ := uiFS.ReadFile("ui/index.html")
	page := strings.NewReplacer(
		"{{TOKEN}}", token,
		"{{LANG}}", defaultLang(),
		"{{VERSION}}", version,
	).Replace(string(b))
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	io.WriteString(w, page)
}

func handleIcon(w http.ResponseWriter, r *http.Request) {
	b, _ := uiFS.ReadFile("ui/icon.png")
	w.Header().Set("Content-Type", "image/png")
	w.Write(b)
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(v)
}

func handleStatus(w http.ResponseWriter, r *http.Request) {
	out, err := runPS(statusScript, nil, 45*time.Second)
	if err != nil {
		writeJSON(w, map[string]any{"error": err.Error()})
		return
	}
	var sys map[string]any
	if err := json.Unmarshal(out, &sys); err != nil {
		writeJSON(w, map[string]any{"error": "status: " + err.Error()})
		return
	}
	writeJSON(w, map[string]any{"sys": sys, "version": version})
}

var validSteps = map[string]bool{
	"rdp": true, "nla": true, "fw": true, "svc": true, "sleep": true,
	"passwordless": true, "adduser": true, "port": true, "off": true, "private": true,
}

func handleAction(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Steps []string `json:"steps"`
		Port  int      `json:"port"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&req); err != nil || len(req.Steps) == 0 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	for _, s := range req.Steps {
		if !validSteps[s] {
			http.Error(w, "bad step", http.StatusBadRequest)
			return
		}
		if s == "port" && !(req.Port == 3389 || (req.Port >= 1024 && req.Port <= 65535)) {
			writeJSON(w, map[string]any{"error": "port"})
			return
		}
	}
	if !actionMu.TryLock() {
		writeJSON(w, map[string]any{"error": "busy"})
		return
	}
	defer actionMu.Unlock()

	vars := map[string]string{
		"Do":   strings.Join(req.Steps, ","),
		"Port": strconv.Itoa(req.Port),
		"TU":   currentUser(),
	}
	out, err := runPSElevated(actionScript, vars, 3*time.Minute)
	if err != nil {
		if err == errCancelled {
			writeJSON(w, map[string]any{"error": "cancelled"})
			return
		}
		writeJSON(w, map[string]any{"error": err.Error()})
		return
	}
	var res map[string]any
	if err := json.Unmarshal(out, &res); err != nil {
		writeJSON(w, map[string]any{"error": "result: " + strings.TrimSpace(string(out))})
		return
	}
	writeJSON(w, res)
}

var openTargets = map[string]string{
	"guide-sr":    "https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/uputstvo.html?lang=sr#hosting",
	"guide-en":    "https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/uputstvo.html?lang=en#hosting-en",
	"site":        "https://gsk95.github.io/Mac-Remote-Desktop-OpenSource/",
	"github":      "https://github.com/GSK95/Mac-Remote-Desktop-OpenSource",
	"settings-rd": "ms-settings:remotedesktop",
	"activation":  "ms-settings:activation",
	"power":       "ms-settings:powersleep",
	"signin":      "ms-settings:signinoptions",
}

func handleOpen(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Target string `json:"target"`
	}
	json.NewDecoder(io.LimitReader(r.Body, 1024)).Decode(&req)
	u, ok := openTargets[req.Target]
	if !ok {
		http.Error(w, "bad target", http.StatusBadRequest)
		return
	}
	openDefault(u)
	w.WriteHeader(http.StatusNoContent)
}

var (
	reHost = regexp.MustCompile(`^[A-Za-z0-9.\-]{1,253}$`)
	reUser = regexp.MustCompile(`^[^\r\n\x00"]{1,256}$`)
	reFile = regexp.MustCompile(`[^A-Za-z0-9._-]+`)
)

// GET /rdp?t=TOKEN&host=..&port=..&user=..  → .rdp file for MacRDP
func handleRDP(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if !tokenOK(q.Get("t")) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	host, user := q.Get("host"), q.Get("user")
	port, _ := strconv.Atoi(q.Get("port"))
	if !reHost.MatchString(host) || (user != "" && !reUser.MatchString(user)) || port < 1 || port > 65535 {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	addr := host
	if port != 3389 {
		addr = fmt.Sprintf("%s:%d", host, port)
	}
	var b strings.Builder
	line := func(s string) { b.WriteString(s + "\r\n") }
	line("full address:s:" + addr)
	if user != "" {
		line("username:s:" + user)
	}
	line("screen mode id:i:2")
	line("session bpp:i:32")
	line("redirectclipboard:i:1")
	line("audiomode:i:0")
	line("authentication level:i:2")
	line("prompt for credentials:i:0")
	line("autoreconnection enabled:i:1")

	name := reFile.ReplaceAllString(os.Getenv("COMPUTERNAME"), "_")
	if name == "" {
		name = "Windows-PC"
	}
	w.Header().Set("Content-Type", "application/x-rdp")
	w.Header().Set("Content-Disposition", `attachment; filename="`+name+`.rdp"`)
	io.WriteString(w, b.String())
}

// ---------- helpers ----------

func randHex(n int) string {
	b := make([]byte, n)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

func currentUser() string {
	u, d := os.Getenv("USERNAME"), os.Getenv("USERDOMAIN")
	if d != "" {
		return d + `\` + u
	}
	return u
}

func hidden() *syscall.SysProcAttr {
	return &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000} // CREATE_NO_WINDOW
}

func findEdge() string {
	var c []string
	for _, env := range []string{"ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"} {
		if v := os.Getenv(env); v != "" {
			c = append(c, filepath.Join(v, `Microsoft\Edge\Application\msedge.exe`))
		}
	}
	for _, p := range c {
		if st, err := os.Stat(p); err == nil && !st.IsDir() {
			return p
		}
	}
	return ""
}

func launchEdge(url string) *exec.Cmd {
	edge := findEdge()
	if edge == "" {
		return nil
	}
	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		base = os.TempDir()
	}
	profile := filepath.Join(base, "MacRDP Host", "ui")
	os.MkdirAll(profile, 0o700)
	cmd := exec.Command(edge,
		"--app="+url,
		"--user-data-dir="+profile,
		"--window-size=1040,800",
		"--no-first-run",
		"--no-default-browser-check",
		"--disable-sync",
		"--disable-extensions",
		"--disable-features=Translate,msEdgeSidebarV2",
	)
	if err := cmd.Start(); err != nil {
		return nil
	}
	return cmd
}

func openDefault(u string) {
	cmd := exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", u)
	if strings.HasPrefix(u, "ms-settings:") {
		cmd = exec.Command("explorer.exe", u)
	}
	cmd.SysProcAttr = hidden()
	cmd.Start()
}
