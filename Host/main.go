package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/gorilla/websocket"
	qr "github.com/skip2/go-qrcode"
	"github.com/zalando/go-keyring"
)

type Identity struct {
	Cert, Key []byte
	Token     string
}
type Event struct {
	Op   string
	X, Y float64
	Text string
}
type Host struct {
	token string
	demo  bool
	busy  atomic.Bool
}

var panel bool

func emit(event string, value any) {
	if panel {
		fmt.Printf("%s %v\n", event, value)
	}
}

var b64 = base64.RawURLEncoding

func check(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
func identity(demo, reset bool) Identity {
	const service = "local.relay.host"
	var id Identity
	if !demo && !reset {
		s, e := keyring.Get(service, "identity")
		if e == nil {
			check(json.Unmarshal([]byte(s), &id))
			return id
		}
		if !errors.Is(e, keyring.ErrNotFound) {
			check(e)
		}
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	check(err)
	cert := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "Relay"}, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().AddDate(5, 0, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	id.Cert, err = x509.CreateCertificate(rand.Reader, cert, cert, key.Public(), key)
	check(err)
	id.Key, err = x509.MarshalECPrivateKey(key)
	check(err)
	secret := make([]byte, 32)
	_, err = rand.Read(secret)
	check(err)
	id.Token = b64.EncodeToString(secret)
	if !demo {
		s, e := json.Marshal(id)
		check(e)
		check(keyring.Set(service, "identity", string(s)))
	}
	return id
}
func main() {
	address := flag.String("ip", "", "Private IPv4 address of this computer")
	pair := flag.Bool("pair", false, "Show the private pairing QR code")
	reset := flag.Bool("reset", false, "Replace identity and revoke all phones")
	demo := flag.Bool("demo", false, "Loopback simulator with synthetic frames and no desktop permissions")
	flag.BoolVar(&panel, "panel", false, "Private menu bar pipe")
	bridge := flag.String("bridge", "", "Optional WSS origin for a personal relay")
	enrollment := flag.Bool("enroll", false, "Export hashed cloud access verifiers for the current host")
	flag.Parse()
	if *enrollment {
		if *demo || panel {
			log.Fatal("enrollment requires a real host")
		}
		writeEnrollment(identity(false, false).Token)
		return
	}
	if panel {
		// The app owns this helper. Exit if its control pipe disappears.
		go func() { io.Copy(io.Discard, os.Stdin); os.Exit(0) }()
	}
	if *demo {
		*address = "127.0.0.1"
	}
	ip := net.ParseIP(*address)
	_, vpn, _ := net.ParseCIDR("100.64.0.0/10")
	if ip.To4() == nil || !(*demo || ip.IsPrivate() || vpn.Contains(ip)) {
		fmt.Println("Specify -ip and a private address assigned to this machine. Available addresses:")
		addrs, _ := net.InterfaceAddrs()
		for _, a := range addrs {
			p, _, _ := net.ParseCIDR(a.String())
			if p.To4() != nil && (p.IsPrivate() || vpn.Contains(p)) {
				fmt.Println(p)
			}
		}
		return
	}
	id := identity(*demo, *reset)
	key, e := x509.ParseECPrivateKey(id.Key)
	check(e)
	addr := net.JoinHostPort(ip.String(), "49721")
	ln, e := tls.Listen("tcp4", addr, &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{{Certificate: [][]byte{id.Cert}, PrivateKey: key}}})
	check(e)
	name, _ := os.Hostname()
	name = strings.TrimSuffix(name, ".local")
	if *demo {
		name = "Test Mac"
	}
	if *pair || *demo || panel {
		sum := sha256.Sum256(id.Cert)
		invite := strings.Join([]string{"R1", ip.String(), runtime.GOOS, b64.EncodeToString([]byte(name)), b64.EncodeToString(sum[:]), id.Token}, ":")
		if !*demo && !panel {
			q, e := qr.New(invite, qr.Medium)
			check(e)
			fmt.Print(q.ToSmallString(true))
			fmt.Println("Private invitation. Anyone with this code can control this computer until reset.")
		}
		if panel {
			emit("ready", invite)
		} else {
			fmt.Println(invite)
		}
	}
	log.Println("Relay on", addr, "· Ctrl+C to stop")
	host := &Host{token: id.Token, demo: *demo}
	if *bridge != "" {
		go host.standby(*bridge)
	}
	srv := http.Server{Handler: host, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 10 * time.Second, MaxHeaderBytes: 8192}
	check(srv.Serve(ln))
}
func (h *Host) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/session" || r.Header.Get("Origin") != "" || len(h.token) != 43 || subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+h.token)) != 1 {
		http.Error(w, "Unauthorized", 401)
		return
	}
	if !h.busy.CompareAndSwap(false, true) {
		http.Error(w, "Already in use", 409)
		return
	}
	defer h.busy.Store(false)
	up := websocket.Upgrader{}
	c, e := up.Upgrade(w, r, nil)
	if e != nil {
		return
	}
	addr, _, _ := net.SplitHostPort(r.RemoteAddr)
	h.session(c, addr, false)
}

type connection interface {
	Close() error
	ReadMessage() (int, []byte, error)
	WriteMessage(int, []byte) error
	SetReadLimit(int64)
	SetPongHandler(func(string) error)
	SetReadDeadline(time.Time) error
	SetWriteDeadline(time.Time) error
	WriteControl(int, []byte, time.Time) error
}

func (h *Host) session(c connection, addr string, remote bool) {
	defer c.Close()
	if panel {
		emit("session", addr)
		defer emit("session", "-")
		c.SetPongHandler(func(v string) error {
			if len(v) == 8 {
				ms := time.Since(time.Unix(0, int64(binary.BigEndian.Uint64([]byte(v))))).Milliseconds()
				if ms >= 0 && ms < 30000 {
					emit("delay", ms)
				}
			}
			return nil
		})
	}
	log.Print("Session opened")
	defer log.Print("Session closed")
	if !h.demo {
		defer stopAudio()
	}
	c.SetReadLimit(8192)
	var writes sync.Mutex
	send := func(t int, data []byte) error {
		writes.Lock()
		defer writes.Unlock()
		c.SetWriteDeadline(time.Now().Add(3 * time.Second))
		return c.WriteMessage(t, data)
	}
	fail := func(s string) { send(websocket.TextMessage, []byte(s)) }
	var x, y float64 = 0.5, 0.5
	// Keep screen capture off the input and microphone path.
	frames := make(chan [2]float64, 1)
	done := make(chan struct{})
	joined := make(chan struct{})
	defer func() { close(done); c.Close(); <-joined }()
	go func() {
		defer close(joined)
		var next, ping time.Time
		for {
			select {
			case <-done:
				return
			case pos := <-frames:
				if d := time.Until(next); d > 0 {
					time.Sleep(d)
				}
				select {
				case <-done:
					return
				default:
				}
				fps := 15
				if remote {
					fps = 8
				}
				next = time.Now().Add(time.Second / time.Duration(fps))
				if panel && !remote && time.Now().After(ping) {
					ping = time.Now().Add(2 * time.Second)
					stamp := binary.BigEndian.AppendUint64(nil, uint64(time.Now().UnixNano()))
					if c.WriteControl(websocket.PingMessage, stamp, time.Now().Add(time.Second)) != nil {
						c.Close()
						return
					}
				}
				var b []byte
				if h.demo {
					b = fake(pos[0], pos[1])
				} else {
					b = capture()
				}
				if len(b) == 0 {
					emit("error", "screen")
					fail("Screen unavailable. Check screen recording access and restart the host.")
					c.Close()
					return
				}
				if send(websocket.BinaryMessage, b) != nil {
					c.Close()
					return
				}
			}
		}
	}()
	speaking := false
	var meter time.Time
	for {
		c.SetReadDeadline(time.Now().Add(8 * time.Second))
		k, data, e := c.ReadMessage()
		if e != nil {
			return
		}
		if k == websocket.BinaryMessage {
			if !speaking {
				continue
			}
			if len(data) < 2 || len(data)%2 != 0 {
				return
			}
			if !h.demo && !play(data) {
				stopAudio()
				speaking = false
				emit("voice", 0)
				emit("error", "audio")
				fail("Audio unavailable. Check your virtual cable.")
			} else if panel && time.Since(meter) > 75*time.Millisecond {
				meter = time.Now()
				peak := 0
				for i := 0; i < len(data); i += 2 {
					v := int(int16(binary.LittleEndian.Uint16(data[i:])))
					if v < 0 {
						v = -v
					}
					if v > peak {
						peak = v
					}
				}
				emit("peak", peak)
			}
			continue
		}
		var v Event
		if json.Unmarshal(data, &v) != nil || !valid(v) {
			return
		}
		// The menu bar host is view and voice only, even for older clients.
		if (panel || remote) && v.Op != "frame" && v.Op != "mic" && v.Op != "mute" {
			continue
		}
		if h.demo && v.Op != "frame" {
			log.Printf("simulated %s", v.Op)
		}
		switch v.Op {
		case "frame":
			select {
			case frames <- [2]float64{x, y}:
			default:
			}
		case "mic":
			speaking = true
			emit("voice", 1)
		case "mute":
			emit("voice", 0)
			speaking = false
			if !h.demo {
				stopAudio()
			}
		default:
			if v.Op == "move" || v.Op == "click" {
				x, y = v.X, v.Y
			}
			if !h.demo && !input(v) {
				emit("error", "access")
				fail("Input blocked. Check desktop permissions.")
			}
		}
	}
}
func valid(v Event) bool {
	switch v.Op {
	case "move", "click":
		return v.X >= 0 && v.X <= 1 && v.Y >= 0 && v.Y <= 1
	case "type":
		return len(v.Text) > 0 && len(v.Text) <= 1024 && utf8.ValidString(v.Text) && !strings.ContainsRune(v.Text, 0)
	case "frame", "mic", "mute", "back", "enter":
		return true
	case "open", "voice":
		return runtime.GOOS == "darwin"
	}
	return false
}
func fake(x, y float64) []byte {
	im := image.NewRGBA(image.Rect(0, 0, 800, 500))
	for j := 0; j < 500; j++ {
		for i := 0; i < 800; i++ {
			im.SetRGBA(i, j, color.RGBA{15, uint8(55 + j/4), uint8(80 + i/6), 255})
		}
	}
	for j := 0; j < 12; j++ {
		for i := 0; i < 12; i++ {
			im.Set(int(x*799)+i, int(y*499)+j, color.White)
		}
	}
	var b bytes.Buffer
	jpeg.Encode(&b, im, nil)
	return b.Bytes()
}
