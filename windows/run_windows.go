//go:build windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"
	"unsafe"
)

func msg(text string) {
	p := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW")
	t, _ := syscall.UTF16PtrFromString(text)
	c, _ := syscall.UTF16PtrFromString("중대 상벌점")
	p.Call(0, uintptr(unsafe.Pointer(t)), uintptr(unsafe.Pointer(c)), 0x40)
}

func findBrowser() string {
	bases := []string{os.Getenv("ProgramFiles(x86)"), os.Getenv("ProgramFiles"), os.Getenv("LOCALAPPDATA")}
	rels := []string{`Microsoft\Edge\Application\msedge.exe`, `Google\Chrome\Application\chrome.exe`}
	for _, r := range rels {
		for _, b := range bases {
			if b == "" {
				continue
			}
			p := filepath.Join(b, r)
			if _, err := os.Stat(p); err == nil {
				return p
			}
		}
	}
	return ""
}

func run() {
	url := "http://" + addr + "/"
	ok, running := serve()
	if !ok && !running {
		msg("17123번 포트를 다른 프로그램이 쓰고 있어서 열 수 없어요. 컴퓨터를 다시 켠 뒤 실행해 주세요.")
		return
	}
	prof := filepath.Join(os.Getenv("LOCALAPPDATA"), "JungdaeSangbeol", "browser")
	if b := findBrowser(); b != "" {
		cmd := exec.Command(b, "--app="+url, "--user-data-dir="+prof, "--no-first-run", "--no-default-browser-check", "--window-size=1320,880")
		if err := cmd.Start(); err == nil {
			if ok {
				cmd.Wait()
				waitIdle(3 * time.Minute)
			}
			return
		}
	}
	exec.Command("rundll32", "url.dll,FileProtocolHandler", url).Start()
	if ok {
		waitIdle(10 * time.Minute)
	}
}
