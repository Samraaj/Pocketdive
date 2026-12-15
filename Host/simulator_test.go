package main

import (
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

func TestSimulatorHost(t *testing.T) {
	dir := os.Getenv("RELAY_FIXTURE_DIR")
	if dir == "" {
		t.Skip("test-only host")
	}
	b, e := os.ReadFile(dir + "/mock-token")
	if e != nil {
		t.Fatal(e)
	}
	id := identity(true, false)
	id.Token = string(b)
	h := &Host{token: id.Token, demo: true}
	key, e := x509.ParseECPrivateKey(id.Key)
	if e != nil {
		t.Fatal(e)
	}
	pin := sha256.Sum256(id.Cert)
	invitation := fmt.Sprintf("R1:127.0.0.1:darwin:VGVzdA:%s:%s", b64.EncodeToString(pin[:]), id.Token)
	if e = os.WriteFile(dir+"/invite", []byte(invitation), 0600); e != nil {
		t.Fatal(e)
	}
	if os.Getenv("LOCAL_FIXTURE") == "1" {
		ln, e := tls.Listen("tcp4", "127.0.0.1:49721", &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{id.Cert}, PrivateKey: key}}})
		if e != nil {
			t.Fatal(e)
		}
		go http.Serve(ln, h)
	}
	if addr := os.Getenv("BRIDGE_TEST_URL"); addr != "" {
		go h.standby(addr)
	}
	checkAt := time.Now().Add(30 * time.Second)
	for !h.busy.Load() {
		if time.Now().After(checkAt) {
			t.Fatal("no client")
		}
		time.Sleep(100 * time.Millisecond)
	}
	time.Sleep(5 * time.Second)
}
