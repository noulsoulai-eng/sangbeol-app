//go:build !windows

package main

import (
	"fmt"
	"time"
)

// Used only for testing on non-Windows machines.
func run() {
	ok, running := serve()
	fmt.Println("serving:", ok, "already running:", running, "http://"+addr+"/")
	if ok {
		waitIdle(2 * time.Minute)
	}
}
