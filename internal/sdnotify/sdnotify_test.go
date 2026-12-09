package sdnotify_test

import (
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/Uranury/oci-platform/internal/sdnotify"
)

// listen opens a datagram socket standing in for systemd's and points
// $NOTIFY_SOCKET at it. A short base directory: Unix socket paths are limited
// to ~104 bytes on macOS, and t.TempDir() there can be longer.
func listen(t *testing.T) *net.UnixConn {
	t.Helper()
	dir, err := os.MkdirTemp("", "sdn")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := os.RemoveAll(dir); err != nil {
			t.Error(err)
		}
	})
	path := filepath.Join(dir, "notify")
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: path, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := conn.Close(); err != nil {
			t.Error(err)
		}
	})
	t.Setenv("NOTIFY_SOCKET", path)
	return conn
}

func TestNotifySendsTheState(t *testing.T) {
	conn := listen(t)

	for _, state := range []string{sdnotify.Ready, sdnotify.Stopping} {
		sent, err := sdnotify.Notify(state)
		if err != nil || !sent {
			t.Fatalf("Notify(%q) = %v, %v; want true, nil", state, sent, err)
		}
		buf := make([]byte, 64)
		if err := conn.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
			t.Fatal(err)
		}
		n, err := conn.Read(buf)
		if err != nil {
			t.Fatal(err)
		}
		if got := string(buf[:n]); got != state {
			t.Errorf("socket got %q, want %q", got, state)
		}
	}
}

func TestNotifyWithoutSocketDoesNothing(t *testing.T) {
	t.Setenv("NOTIFY_SOCKET", "")

	sent, err := sdnotify.Notify(sdnotify.Ready)
	if err != nil || sent {
		t.Fatalf("Notify without NOTIFY_SOCKET = %v, %v; want false, nil", sent, err)
	}
}

func TestNotifyRejectsARelativePath(t *testing.T) {
	t.Setenv("NOTIFY_SOCKET", "relative/notify")

	if sent, err := sdnotify.Notify(sdnotify.Ready); err == nil || sent {
		t.Fatalf("Notify with a relative path = %v, %v; want false and an error", sent, err)
	}
}

func TestNotifyReportsAMissingSocket(t *testing.T) {
	t.Setenv("NOTIFY_SOCKET", filepath.Join(os.TempDir(), "sdn-missing-notify"))

	if sent, err := sdnotify.Notify(sdnotify.Ready); err == nil || sent {
		t.Fatalf("Notify to a missing socket = %v, %v; want false and an error", sent, err)
	}
}
