// Package sdnotify reports the service's state to its supervisor through the
// sd_notify protocol (sd_notify(3)): one datagram to the Unix socket named in
// $NOTIFY_SOCKET. systemd sets it for Type=notify units, and Podman passes it
// into the container for Quadlet's Notify=true (--sdnotify=container), so a
// start then counts as done when the app says READY=1, not when the process
// exists. Without the variable (local dev, compose, tests) nothing is sent.
package sdnotify

import (
	"errors"
	"fmt"
	"net"
	"os"
	"strings"
)

// States the app reports.
const (
	// Ready: migrated, connected to the database and accepting connections.
	Ready = "READY=1"
	// Stopping: shutdown has begun.
	Stopping = "STOPPING=1"
)

// Notify sends state to $NOTIFY_SOCKET. It reports whether anything was sent:
// false with a nil error when the variable is unset.
func Notify(state string) (bool, error) {
	name := os.Getenv("NOTIFY_SOCKET")
	if name == "" {
		return false, nil
	}
	// An absolute path, or an abstract socket ('@', which Go's net package
	// maps to the leading NUL byte itself). sd_notify accepts nothing else
	// that this app could meet.
	if !strings.HasPrefix(name, "/") && !strings.HasPrefix(name, "@") {
		return false, fmt.Errorf("sdnotify: NOTIFY_SOCKET %q is neither an absolute path nor abstract", name)
	}
	conn, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: name, Net: "unixgram"})
	if err != nil {
		return false, fmt.Errorf("sdnotify: %w", err)
	}
	_, werr := conn.Write([]byte(state))
	cerr := conn.Close()
	if err := errors.Join(werr, cerr); err != nil {
		return false, fmt.Errorf("sdnotify: %w", err)
	}
	return true, nil
}
