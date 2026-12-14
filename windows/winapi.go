//go:build windows

package main

import (
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unicode/utf16"
	"unsafe"
)

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")
	shell32  = syscall.NewLazyDLL("shell32.dll")

	procMessageBoxW              = user32.NewProc("MessageBoxW")
	procGetUserDefaultUILanguage = kernel32.NewProc("GetUserDefaultUILanguage")
	procWaitForSingleObject      = kernel32.NewProc("WaitForSingleObject")
	procGetExitCodeProcess       = kernel32.NewProc("GetExitCodeProcess")
	procShellExecuteExW          = shell32.NewProc("ShellExecuteExW")
)

var errCancelled = errors.New("cancelled")

func messageBox(title, text string) {
	t, _ := syscall.UTF16PtrFromString(title)
	m, _ := syscall.UTF16PtrFromString(text)
	procMessageBoxW.Call(0, uintptr(unsafe.Pointer(m)), uintptr(unsafe.Pointer(t)), 0x10) // MB_ICONERROR
}

// "sr" for Serbian/Croatian/Bosnian UI languages (primary LANGID 0x1A), else "en".
func defaultLang() string {
	r, _, _ := procGetUserDefaultUILanguage.Call()
	if r&0x3ff == 0x1a {
		return "sr"
	}
	return "en"
}

func powershellPath() string {
	root := os.Getenv("SystemRoot")
	if root == "" {
		root = `C:\Windows`
	}
	return filepath.Join(root, `System32\WindowsPowerShell\v1.0\powershell.exe`)
}

func psQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", "''") + "'" }

// Builds the full script: variables, the output-file helper, the body.
func buildScript(body string, vars map[string]string, outFile string) string {
	var b strings.Builder
	b.WriteString("$OUT = " + psQuote(outFile) + "\n")
	for k, v := range vars {
		b.WriteString("$" + k + " = " + psQuote(v) + "\n")
	}
	b.WriteString(`function Save-Result($obj) {
  $json = $obj | ConvertTo-Json -Depth 5 -Compress
  [System.IO.File]::WriteAllText($OUT, $json, (New-Object System.Text.UTF8Encoding $false))
}
`)
	b.WriteString(body)
	return b.String()
}

func encodePS(script string) string {
	u := utf16.Encode([]rune(script))
	buf := make([]byte, len(u)*2)
	for i, c := range u {
		buf[2*i] = byte(c)
		buf[2*i+1] = byte(c >> 8)
	}
	return base64.StdEncoding.EncodeToString(buf)
}

func tempOut() (string, error) {
	f, err := os.CreateTemp("", "macrdp-host-*.json")
	if err != nil {
		return "", err
	}
	name := f.Name()
	f.Close()
	return name, nil
}

func readOut(path string) ([]byte, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if len(b) >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF {
		b = b[3:]
	}
	if len(strings.TrimSpace(string(b))) == 0 {
		return nil, errors.New("no result")
	}
	return b, nil
}

var psArgs = []string{"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden"}

// Runs a script as the current user (no elevation).
func runPS(body string, vars map[string]string, timeout time.Duration) ([]byte, error) {
	out, err := tempOut()
	if err != nil {
		return nil, err
	}
	defer os.Remove(out)
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	args := append(append([]string{}, psArgs...), "-EncodedCommand", encodePS(buildScript(body, vars, out)))
	cmd := exec.CommandContext(ctx, powershellPath(), args...)
	cmd.SysProcAttr = hidden()
	if msg, err := cmd.CombinedOutput(); err != nil {
		if b, e := readOut(out); e == nil {
			return b, nil
		}
		return nil, fmt.Errorf("powershell: %v %s", err, strings.TrimSpace(string(msg)))
	}
	return readOut(out)
}

type shellExecuteInfo struct {
	cbSize       uint32
	fMask        uint32
	hwnd         uintptr
	lpVerb       *uint16
	lpFile       *uint16
	lpParameters *uint16
	lpDirectory  *uint16
	nShow        int32
	hInstApp     uintptr
	lpIDList     uintptr
	lpClass      *uint16
	hkeyClass    uintptr
	dwHotKey     uint32
	hIcon        uintptr
	hProcess     syscall.Handle
}

const (
	seeMaskNoCloseProcess = 0x00000040
	seeMaskNoAsync        = 0x00000100
	seeMaskFlagNoUI       = 0x00000400
	errorCancelled        = 1223
)

// Runs a script elevated: Windows shows its UAC prompt for every call.
func runPSElevated(body string, vars map[string]string, timeout time.Duration) ([]byte, error) {
	out, err := tempOut()
	if err != nil {
		return nil, err
	}
	defer os.Remove(out)

	params := strings.Join(psArgs, " ") + " -EncodedCommand " + encodePS(buildScript(body, vars, out))
	verb, _ := syscall.UTF16PtrFromString("runas")
	file, _ := syscall.UTF16PtrFromString(powershellPath())
	par, _ := syscall.UTF16PtrFromString(params)
	sei := shellExecuteInfo{
		fMask:        seeMaskNoCloseProcess | seeMaskNoAsync | seeMaskFlagNoUI,
		lpVerb:       verb,
		lpFile:       file,
		lpParameters: par,
		nShow:        0, // SW_HIDE
	}
	sei.cbSize = uint32(unsafe.Sizeof(sei))
	r, _, e := procShellExecuteExW.Call(uintptr(unsafe.Pointer(&sei)))
	if r == 0 {
		if errno, ok := e.(syscall.Errno); ok && errno == errorCancelled {
			return nil, errCancelled
		}
		return nil, fmt.Errorf("ShellExecuteEx: %v", e)
	}
	if sei.hProcess == 0 {
		return nil, errors.New("no process handle")
	}
	defer syscall.CloseHandle(sei.hProcess)
	w, _, _ := procWaitForSingleObject.Call(uintptr(sei.hProcess), uintptr(timeout.Milliseconds()))
	if w != 0 { // WAIT_OBJECT_0
		return nil, errors.New("timeout")
	}
	var code uint32
	procGetExitCodeProcess.Call(uintptr(sei.hProcess), uintptr(unsafe.Pointer(&code)))
	b, err := readOut(out)
	if err != nil {
		return nil, fmt.Errorf("powershell exit %d: %v", code, err)
	}
	return b, nil
}
