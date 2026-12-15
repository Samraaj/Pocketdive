package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/gorilla/websocket"
	"net/http"
	"net/url"
	"time"
)

func capability(token, role string) string {
	h := hmac.New(sha256.New, []byte(token))
	h.Write([]byte("relay/1/" + role))
	return hex.EncodeToString(h.Sum(nil))
}
func verifier(token, role string) string {
	d := sha256.Sum256([]byte(capability(token, role)))
	return hex.EncodeToString(d[:])
}
func writeEnrollment(token string) {
	b, _ := json.Marshal(map[string]string{"host": verifier(token, "host"), "phone": verifier(token, "phone")})
	fmt.Println(string(b))
}

type stream struct {
	cipher.AEAD
	sequence uint64
}

func newStream(token string, salt []byte, role string) stream {
	key, err := hkdf.Key(sha256.New, []byte(token), salt, "relay/1/"+role+"/traffic", 32)
	check(err)
	block, err := aes.NewCipher(key)
	check(err)
	a, err := cipher.NewGCM(block)
	check(err)
	return stream{a, 0}
}
func (s *stream) nonce() []byte {
	var nonce [12]byte
	binary.BigEndian.PutUint64(nonce[4:], s.sequence)
	s.sequence++
	return nonce[:]
}
func (s *stream) encode(kind int, data []byte) []byte {
	return s.Seal(nil, s.nonce(), append([]byte{byte(kind)}, data...), nil)
}
func (s *stream) decode(data []byte) (int, []byte, error) {
	p, err := s.Open(nil, s.nonce(), data, nil)
	if err != nil || len(p) < 1 || (p[0] != 1 && p[0] != 2) {
		return 0, nil, errors.New("invalid relay message")
	}
	return int(p[0]), p[1:], nil
}

type sealedConn struct {
	*websocket.Conn
	in, out stream
	first   []byte
}

func (c *sealedConn) SetReadLimit(n int64) { c.Conn.SetReadLimit(n + 17) }
func (c *sealedConn) ReadMessage() (int, []byte, error) {
	if c.first != nil {
		p := c.first
		c.first = nil
		return websocket.TextMessage, p, nil
	}
	for {
		kind, data, e := c.Conn.ReadMessage()
		if e != nil {
			return 0, nil, e
		}
		if kind == websocket.TextMessage && string(data) == "alive" {
			continue
		}
		if kind != websocket.BinaryMessage {
			return 0, nil, errors.New("unexpected relay frame")
		}
		return c.in.decode(data)
	}
}
func (c *sealedConn) WriteMessage(k int, b []byte) error {
	return c.Conn.WriteMessage(websocket.BinaryMessage, c.out.encode(k, b))
}
func (h *Host) standby(origin string) {
	u, e := url.Parse(origin)
	if e != nil || u.Scheme != "wss" || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path != "" {
		emit("bridge", "invalid")
		return
	}
	delay := time.Second
	for {
		dial := websocket.Dialer{HandshakeTimeout: 10 * time.Second}
		c, resp, e := dial.Dial(origin+"/host", http.Header{"Authorization": []string{"Bearer " + capability(h.token, "host")}})
		if e == nil {
			delay = time.Second
			emit("bridge", "ready")
			h.join(c)
			c.Close()
			emit("bridge", "retry")
			time.Sleep(350 * time.Millisecond)
			continue
		}
		emit("bridge", "retry")
		if resp != nil {
			resp.Body.Close()
			if resp.StatusCode == 403 {
				emit("bridge", "denied")
				delay = 60 * time.Second
			}
		}
		time.Sleep(delay)
		delay = min(60*time.Second, delay*2)
	}
}

// Authenticate the initial request before claiming the session or capturing anything.
func (h *Host) join(c *websocket.Conn) {
	c.SetReadLimit(8192 + 17)
	stop := make(chan struct{})
	done := make(chan struct{})
	go func() {
		defer close(done)
		timer := time.NewTicker(25 * time.Second)
		defer timer.Stop()
		for {
			select {
			case <-stop:
				return
			case <-timer.C:
				c.SetWriteDeadline(time.Now().Add(5 * time.Second))
				if c.WriteMessage(websocket.TextMessage, []byte("keep")) != nil {
					c.Close()
					return
				}
			}
		}
	}()
	var phone []byte
	for {
		c.SetReadDeadline(time.Now().Add(60 * time.Second))
		kind, data, e := c.ReadMessage()
		if e == nil && kind == websocket.TextMessage && string(data) == "alive" {
			continue
		}
		if e == nil && kind == websocket.BinaryMessage && len(data) == 32 {
			phone = data
		}
		break
	}
	close(stop)
	<-done
	if phone == nil {
		return
	}
	host := make([]byte, 32)
	if _, e := rand.Read(host); e != nil {
		return
	}
	c.SetWriteDeadline(time.Now().Add(4 * time.Second))
	if c.WriteMessage(websocket.BinaryMessage, host) != nil {
		return
	}
	salt := append(phone, host...)
	sc := &sealedConn{Conn: c, in: newStream(h.token, salt, "phone"), out: newStream(h.token, salt, "host")}
	sc.SetReadDeadline(time.Now().Add(5 * time.Second))
	k, p, e := sc.ReadMessage()
	var v Event
	if e != nil || k != websocket.TextMessage || json.Unmarshal(p, &v) != nil || v.Op != "frame" {
		return
	}
	if !h.busy.CompareAndSwap(false, true) {
		sc.WriteMessage(websocket.TextMessage, []byte("Busy: another session is active."))
		return
	}
	defer h.busy.Store(false)
	sc.first = p
	h.session(sc, "Cloudflare", true)
}
