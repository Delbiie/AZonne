//go:build !windows

// dsdiag is a Windows tool; see main_windows.go.
package main

import "fmt"

func main() { fmt.Println("dsdiag runs on Windows only") }
