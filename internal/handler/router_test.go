package handler_test

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"github.com/Uranury/oci-platform/internal/auth"
	"github.com/Uranury/oci-platform/internal/handler"
	"github.com/Uranury/oci-platform/web"
)

// TestFrontendFiles needs no database: none of these requests reach a handler.
func TestFrontendFiles(t *testing.T) {
	t.Parallel()
	web := fstest.MapFS{
		"index.html":           {Data: []byte("<html>")},
		"favicon.svg":          {Data: []byte("<svg/>")},
		"sw.js":                {Data: []byte("self")},
		"manifest.webmanifest": {Data: []byte("{}")},
		"assets/index-abc.js":  {Data: []byte("1")},
	}
	h := handler.NewRouter(nil, nil, nil, nil, nil, auth.NewJWTIssuer("test-secret-test-secret-test-secret", time.Minute), web)

	tests := []struct {
		method, path string
		status       int
		cache        string
		ctype        string // checked when set
	}{
		{"GET", "/", http.StatusOK, "no-cache", ""},
		{"GET", "/favicon.svg", http.StatusOK, "no-cache", ""},
		// The service worker must revalidate, or a deploy would never reach it.
		{"GET", "/sw.js", http.StatusOK, "no-cache", "text/javascript; charset=utf-8"},
		{"GET", "/manifest.webmanifest", http.StatusOK, "no-cache", "application/manifest+json"},
		{"GET", "/assets/index-abc.js", http.StatusOK, "public, max-age=31536000, immutable", ""},
		{"HEAD", "/assets/index-abc.js", http.StatusOK, "public, max-age=31536000, immutable", ""},
		{"GET", "/missing.js", http.StatusNotFound, "", ""}, // http.FileServer drops it on errors
		{"POST", "/nope", http.StatusNotFound, "", ""},
	}
	for _, tt := range tests {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(tt.method, tt.path, nil))
		if rec.Code != tt.status {
			t.Errorf("%s %s: status %d, want %d", tt.method, tt.path, rec.Code, tt.status)
		}
		if got := rec.Header().Get("Cache-Control"); got != tt.cache {
			t.Errorf("%s %s: Cache-Control %q, want %q", tt.method, tt.path, got, tt.cache)
		}
		if got := rec.Header().Get("Content-Type"); tt.ctype != "" && got != tt.ctype {
			t.Errorf("%s %s: Content-Type %q, want %q", tt.method, tt.path, got, tt.ctype)
		}
	}
}

// TestSecurityHeaders: every response, the page, a static file, an error and
// an API answer, carries the CSP and nosniff.
func TestSecurityHeaders(t *testing.T) {
	t.Parallel()
	web := fstest.MapFS{"index.html": {Data: []byte("<html>")}}
	h := handler.NewRouter(nil, nil, nil, nil, nil, auth.NewJWTIssuer("test-secret-test-secret-test-secret", time.Minute), web)

	for _, path := range []string{"/", "/missing.js", "/healthz", "/workouts"} {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("GET", path, nil))
		csp := rec.Header().Get("Content-Security-Policy")
		for _, want := range []string{"default-src 'self'", "script-src 'self'", "object-src 'none'", "frame-ancestors 'none'"} {
			if !strings.Contains(csp, want) {
				t.Errorf("GET %s: CSP %q lacks %q", path, csp, want)
			}
		}
		if strings.Contains(csp, "unsafe-") {
			t.Errorf("GET %s: CSP %q allows unsafe-*", path, csp)
		}
		if got := rec.Header().Get("X-Content-Type-Options"); got != "nosniff" {
			t.Errorf("GET %s: X-Content-Type-Options %q, want nosniff", path, got)
		}
	}
}

// TestInvalidPathIs404: scanners send overlong-UTF-8 traversal probes
// ("/..%c0%af..%c0%af"). No file can have a name that isn't valid UTF-8, and
// the embedded frontend answers such a name with "invalid argument", which
// http.FileServer turns into a 500 that the request log reports at ERROR.
// Uses the real embed.FS: fstest.MapFS answers "not found" instead.
func TestInvalidPathIs404(t *testing.T) {
	t.Parallel()
	fsys, _, err := web.Static()
	if err != nil {
		t.Fatal(err)
	}
	h := handler.NewRouter(nil, nil, nil, nil, nil, auth.NewJWTIssuer("test-secret-test-secret-test-secret", time.Minute), fsys)

	for _, tt := range []struct{ method, path string }{
		{"GET", "/..%c0%af..%c0%af..%c0%afetc/passwd"},
		{"GET", "/%ff"},
		{"HEAD", "/assets/%c0%af"},
	} {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(tt.method, tt.path, nil))
		if rec.Code != http.StatusNotFound {
			t.Errorf("%s %s: status %d, want 404", tt.method, tt.path, rec.Code)
		}
	}
}
