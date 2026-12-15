package main

import (
	"bytes"
	"crypto/rand"
	"github.com/gorilla/websocket"
	"image/jpeg"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"
)

func TestBridgeCipher(t *testing.T) {
	salt := make([]byte, 64)
	rand.Read(salt)
	token := strings.Repeat("x", 43)
	sender := newStream(token, salt, "host")
	r := newStream(token, salt, "host")
	p := sender.encode(2, []byte("frame"))
	if _, b, e := r.decode(p); e != nil || string(b) != "frame" {
		t.Fatal("round trip")
	}
	for _, s := range []stream{r, newStream(token, salt, "phone"), newStream(token, salt[1:], "host"), newStream("wrong", salt, "host")} {
		if _, _, e := s.decode(p); e == nil {
			t.Fatal("accepted replay, reflection or wrong key")
		}
	}
	p[0] ^= 1
	s := newStream(token, salt, "host")
	if _, _, e := s.decode(p); e == nil {
		t.Fatal("accepted modified ciphertext")
	}
}
func TestDeployedBridge(t *testing.T) {
	endpoint := os.Getenv("BRIDGE_TEST_URL")
	if endpoint == "" {
		t.Skip("requires an isolated synthetic enrollment")
	}
	b, e := os.ReadFile(os.Getenv("BRIDGE_TEST_TOKEN_FILE"))
	if e != nil {
		t.Fatal(e)
	}
	host := Host{demo: true, token: string(b)}
	dial := func(role, token string, status int) *websocket.Conn {
		c, r, e := websocket.DefaultDialer.Dial(endpoint+"/"+role, http.Header{"Authorization": []string{"Bearer " + capability(token, role)}})
		if r == nil || r.StatusCode != status {
			if r != nil {
				t.Log("status", r.StatusCode)
			}
			t.Fatalf("%s expected %d: %v", role, status, e)
		}
		if c != nil {
			c.SetReadDeadline(time.Now().Add(10 * time.Second))
		}
		return c
	}
	dial("host", "invalid", 403)
	dial("phone", host.token, 503)
	h := dial("host", host.token, 101)
	defer h.Close()
	h.WriteMessage(1, []byte("keep"))
	_, alive, e := h.ReadMessage()
	if e != nil || string(alive) != "alive" {
		t.Fatal("heartbeat", e)
	}
	go host.join(h)
	p := dial("phone", host.token, 101)
	defer p.Close()
	dial("phone", host.token, 409)
	nonce := make([]byte, 32)
	rand.Read(nonce)
	p.WriteMessage(2, nonce)
	_, other, e := p.ReadMessage()
	if e != nil || len(other) != 32 {
		t.Fatal("hello", e)
	}
	salt := append(nonce, other...)
	sc := sealedConn{Conn: p, in: newStream(host.token, salt, "host"), out: newStream(host.token, salt, "phone")}
	for _, op := range []string{"frame", "mic", "mute", "frame"} {
		if err := sc.WriteMessage(1, []byte(`{"op":"`+op+`"}`)); err != nil {
			t.Fatal(err)
		}
		if op == "mic" {
			sc.WriteMessage(2, make([]byte, 4800))
		}
		if op == "frame" {
			k, data, e := sc.ReadMessage()
			if k != 2 || e != nil {
				t.Fatal("frame", e)
			}
			if _, e = jpeg.Decode(bytes.NewReader(data)); e != nil {
				t.Fatal(e)
			}
		}
	}
}
