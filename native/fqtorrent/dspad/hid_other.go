//go:build !windows

package dspad

// NewBackend: raw HID is only read on Windows (Android has its own input).
func NewBackend() (Backend, error) { return nil, ErrUnsupported }
