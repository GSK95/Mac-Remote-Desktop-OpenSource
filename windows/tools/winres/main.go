// winres writes a COFF resource object (.syso) for the Windows build:
// application icon, manifest and version information. Runs on the build
// machine (macOS); the Go linker picks the .syso up automatically.
//
//	go run ./tools/winres -arch amd64 -version 1.0.0 -out rsrc_windows_amd64.syso icon16.png icon32.png ...
package main

import (
	"bytes"
	"encoding/binary"
	"flag"
	"fmt"
	"image/png"
	"os"
	"sort"
	"strconv"
	"strings"
	"unicode/utf16"
)

const (
	rtIcon      = 3
	rtGroupIcon = 14
	rtVersion   = 16
	rtManifest  = 24
	langEnUS    = 0x0409
)

const manifest = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity type="win32" name="MacRDP.Host" version="%s" processorArchitecture="*"/>
  <description>MacRDP Host</description>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/></application>
  </compatibility>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true/pm</dpiAware>
      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
    </windowsSettings>
  </application>
</assembly>
`

type res struct {
	typ, id int
	data    []byte
}

func main() {
	arch := flag.String("arch", "amd64", "amd64 or arm64")
	ver := flag.String("version", "1.0.0", "x.y.z")
	out := flag.String("out", "rsrc_windows_amd64.syso", "output file")
	flag.Parse()

	var resources []res

	// Icons (PNG-compressed entries, Vista+).
	var group bytes.Buffer
	pngs := flag.Args()
	binary.Write(&group, binary.LittleEndian, [3]uint16{0, 1, uint16(len(pngs))})
	for i, p := range pngs {
		data, err := os.ReadFile(p)
		check(err)
		cfg, err := png.DecodeConfig(bytes.NewReader(data))
		check(err)
		w, h := byte(cfg.Width), byte(cfg.Height)
		if cfg.Width >= 256 {
			w = 0
		}
		if cfg.Height >= 256 {
			h = 0
		}
		id := i + 1
		resources = append(resources, res{rtIcon, id, data})
		group.Write([]byte{w, h, 0, 0})
		binary.Write(&group, binary.LittleEndian, uint16(1))  // planes
		binary.Write(&group, binary.LittleEndian, uint16(32)) // bit count
		binary.Write(&group, binary.LittleEndian, uint32(len(data)))
		binary.Write(&group, binary.LittleEndian, uint16(id))
	}
	if len(pngs) > 0 {
		resources = append(resources, res{rtGroupIcon, 1, group.Bytes()})
	}

	v := parseVersion(*ver)
	resources = append(resources, res{rtVersion, 1, versionInfo(v, *ver)})
	resources = append(resources, res{rtManifest, 1, []byte(fmt.Sprintf(manifest, fmt.Sprintf("%d.%d.%d.%d", v[0], v[1], v[2], v[3])))})

	var machine, relType uint16
	switch *arch {
	case "amd64":
		machine, relType = 0x8664, 3 // IMAGE_REL_AMD64_ADDR32NB
	case "arm64":
		machine, relType = 0xAA64, 2 // IMAGE_REL_ARM64_ADDR32NB
	case "386":
		machine, relType = 0x14c, 7 // IMAGE_REL_I386_DIR32NB
	default:
		check(fmt.Errorf("unknown arch %s", *arch))
	}
	check(os.WriteFile(*out, coff(resources, machine, relType), 0o644))
}

func check(err error) {
	if err != nil {
		fmt.Fprintln(os.Stderr, "winres:", err)
		os.Exit(1)
	}
}

func parseVersion(s string) [4]uint16 {
	var v [4]uint16
	for i, p := range strings.SplitN(s, ".", 4) {
		n, _ := strconv.Atoi(p)
		v[i] = uint16(n)
	}
	return v
}

// ---------- VS_VERSIONINFO ----------

func u16z(s string) []byte {
	u := utf16.Encode([]rune(s + "\x00"))
	b := make([]byte, len(u)*2)
	for i, c := range u {
		binary.LittleEndian.PutUint16(b[2*i:], c)
	}
	return b
}

func pad4(b *bytes.Buffer) {
	for b.Len()%4 != 0 {
		b.WriteByte(0)
	}
}

// node builds one version-info block: header, key, value, children.
func node(key string, value []byte, valueLen uint16, text bool, children ...[]byte) []byte {
	var b bytes.Buffer
	b.Write([]byte{0, 0}) // wLength, filled below
	binary.Write(&b, binary.LittleEndian, valueLen)
	typ := uint16(0)
	if text {
		typ = 1
	}
	binary.Write(&b, binary.LittleEndian, typ)
	b.Write(u16z(key))
	pad4(&b)
	b.Write(value)
	for _, c := range children {
		pad4(&b)
		b.Write(c)
	}
	out := b.Bytes()
	binary.LittleEndian.PutUint16(out, uint16(len(out)))
	return out
}

func versionInfo(v [4]uint16, display string) []byte {
	ms := uint32(v[0])<<16 | uint32(v[1])
	ls := uint32(v[2])<<16 | uint32(v[3])
	var fixed bytes.Buffer
	for _, d := range []uint32{0xFEEF04BD, 0x00010000, ms, ls, ms, ls, 0x3F, 0, 0x00040004, 1, 0, 0, 0} {
		binary.Write(&fixed, binary.LittleEndian, d)
	}
	str := func(k, val string) []byte {
		vb := u16z(val)
		return node(k, vb, uint16(len(vb)/2), true)
	}
	keys := [][2]string{
		{"CompanyName", "MacRDP"},
		{"FileDescription", "MacRDP Host"},
		{"FileVersion", display},
		{"InternalName", "MacRDP-Host"},
		{"LegalCopyright", "MacRDP — open source"},
		{"OriginalFilename", "MacRDP-Host.exe"},
		{"ProductName", "MacRDP Host"},
		{"ProductVersion", display},
	}
	var strs [][]byte
	for _, kv := range keys {
		strs = append(strs, str(kv[0], kv[1]))
	}
	table := node("040904b0", nil, 0, true, strs...)
	sfi := node("StringFileInfo", nil, 0, true, table)
	trans := make([]byte, 4)
	binary.LittleEndian.PutUint16(trans, langEnUS)
	binary.LittleEndian.PutUint16(trans[2:], 1200)
	vfi := node("VarFileInfo", nil, 0, true, node("Translation", trans, 4, false))
	return node("VS_VERSION_INFO", fixed.Bytes(), uint16(fixed.Len()), false, sfi, vfi)
}

// ---------- COFF .rsrc ----------

func coff(rs []res, machine, relType uint16) []byte {
	// Group by type → id (single language each).
	types := map[int][]res{}
	for _, r := range rs {
		types[r.typ] = append(types[r.typ], r)
	}
	var typeIDs []int
	for t := range types {
		typeIDs = append(typeIDs, t)
	}
	sort.Ints(typeIDs)
	for _, t := range typeIDs {
		sort.Slice(types[t], func(i, j int) bool { return types[t][i].id < types[t][j].id })
	}

	dirSize := func(n int) int { return 16 + 8*n }
	// Layout: root dir, type dirs, name dirs (one entry each = language), data entries, data.
	off := dirSize(len(typeIDs))
	typeDirOff := map[int]int{}
	for _, t := range typeIDs {
		typeDirOff[t] = off
		off += dirSize(len(types[t]))
	}
	type key struct{ t, id int }
	nameDirOff := map[key]int{}
	for _, t := range typeIDs {
		for _, r := range types[t] {
			nameDirOff[key{t, r.id}] = off
			off += dirSize(1)
		}
	}
	dataEntryOff := map[key]int{}
	for _, t := range typeIDs {
		for _, r := range types[t] {
			dataEntryOff[key{t, r.id}] = off
			off += 16
		}
	}
	dataOff := map[key]int{}
	for _, t := range typeIDs {
		for _, r := range types[t] {
			off = (off + 7) &^ 7
			dataOff[key{t, r.id}] = off
			off += len(r.data)
		}
	}
	sec := make([]byte, (off+7)&^7)
	le := binary.LittleEndian
	writeDir := func(at, n int) {
		le.PutUint16(sec[at+14:], uint16(n)) // NumberOfIdEntries
	}
	writeDir(0, len(typeIDs))
	for i, t := range typeIDs {
		e := 16 + 8*i
		le.PutUint32(sec[e:], uint32(t))
		le.PutUint32(sec[e+4:], 0x80000000|uint32(typeDirOff[t]))
		writeDir(typeDirOff[t], len(types[t]))
		for j, r := range types[t] {
			k := key{t, r.id}
			e2 := typeDirOff[t] + 16 + 8*j
			le.PutUint32(sec[e2:], uint32(r.id))
			le.PutUint32(sec[e2+4:], 0x80000000|uint32(nameDirOff[k]))
			writeDir(nameDirOff[k], 1)
			e3 := nameDirOff[k] + 16
			le.PutUint32(sec[e3:], langEnUS)
			le.PutUint32(sec[e3+4:], uint32(dataEntryOff[k])) // leaf → data entry
			de := dataEntryOff[k]
			le.PutUint32(sec[de:], uint32(dataOff[k])) // RVA, relocated
			le.PutUint32(sec[de+4:], uint32(len(r.data)))
			copy(sec[dataOff[k]:], r.data)
		}
	}

	// Relocations: one per data entry (OffsetToData).
	var relocs []int
	for _, t := range typeIDs {
		for _, r := range types[t] {
			relocs = append(relocs, dataEntryOff[key{t, r.id}])
		}
	}

	const fileHdr, secHdr = 20, 40
	rawPtr := fileHdr + secHdr
	relPtr := rawPtr + len(sec)
	symPtr := relPtr + 10*len(relocs)

	var b bytes.Buffer
	w := func(v any) { binary.Write(&b, le, v) }
	// IMAGE_FILE_HEADER
	w(machine)
	w(uint16(1))
	w(uint32(0))
	w(uint32(symPtr))
	w(uint32(1)) // symbols
	w(uint16(0))
	w(uint16(0))
	// IMAGE_SECTION_HEADER
	b.Write([]byte(".rsrc\x00\x00\x00"))
	w(uint32(0))
	w(uint32(0))
	w(uint32(len(sec)))
	w(uint32(rawPtr))
	w(uint32(relPtr))
	w(uint32(0))
	w(uint16(len(relocs)))
	w(uint16(0))
	w(uint32(0x40000040)) // INITIALIZED_DATA | MEM_READ
	b.Write(sec)
	for _, r := range relocs {
		w(uint32(r))
		w(uint32(0)) // symbol index
		w(relType)
	}
	// Symbol: .rsrc, section 1, static
	b.Write([]byte(".rsrc\x00\x00\x00"))
	w(uint32(0))
	w(int16(1))
	w(uint16(0))
	b.WriteByte(3) // IMAGE_SYM_CLASS_STATIC
	b.WriteByte(0)
	w(uint32(4)) // empty string table
	return b.Bytes()
}
