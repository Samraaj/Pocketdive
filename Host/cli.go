// SPDX-License-Identifier: GPL-3.0-only

package main

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"

	qr "github.com/skip2/go-qrcode"
)

func runCLI(demo, local bool, displays string, viewOnly, syncVoice bool) error {
	ids := []uint32{}
	for _, raw := range strings.Split(displays, ",") {
		raw = strings.TrimSpace(raw)
		if raw == "" {
			continue
		}
		id, err := strconv.ParseUint(raw, 10, 32)
		if err != nil || len(ids) >= 16 {
			return pairingFailed
		}
		ids = append(ids, uint32(id))
	}
	if len(ids) == 0 {
		ids = []uint32{0}
	}
	if demo {
		ids = []uint32{1, 2}
	}
	voice := &pocketVoice{enabled: syncVoice && !viewOnly, updates: make(chan string, 8)}
	approvals := make(chan string, 1)
	ctx, cancel, armed := watchCLI(os.Stdin, voice, approvals)
	defer cancel()
	room, link := newPocketRoom(local)
	fmt.Println("Aiyako host (Linux CLI)")
	fmt.Println("Scan the QR with your phone, open the link, then type the 6 digits shown on your phone.")
	fmt.Println()
	if code, err := qr.New(link, qr.Medium); err == nil {
		fmt.Print(code.ToSmallString(true))
	}
	fmt.Println(link)
	fmt.Println()
	if local {
		fmt.Println("Using local signaling origin: http://127.0.0.1:5173")
	}
	if viewOnly {
		fmt.Println("Voice disabled (-no-voice).")
	} else if cableAvailable() {
		fmt.Println("Virtual mic ready: Aiyako Phone Mic (PipeWire monitor/source).")
	} else {
		fmt.Println("Voice unavailable: pw-cli/pw-cat not found; screen/camera can still work.")
	}
	fmt.Println()

	var recovery *pocketRecovery
	started := false
	defer func() {
		if started {
			fmt.Println("Session ended.")
			if recovery != nil {
				recovery.end()
			}
		}
	}()
	for {
		if recovery != nil {
			var err error
			room, err = recovery.wait(ctx)
			if err != nil {
				return nil
			}
		}
		next, nextLink := newPocketRoom(local)
		_, secret, _ := strings.Cut(nextLink, "#pocket=")
		onReady := func(ctx context.Context) error {
			if started {
				fmt.Println("Phone reconnected.")
				recovery = &pocketRecovery{room: next, previous: recovery.room, last: recovery.last}
				return nil
			}
			started = true
			fmt.Println("Phone paired. Confirming local session...")
			select {
			case <-armed:
				recovery = &pocketRecovery{room: next}
				fmt.Println("Session active. Screen sharing on; mic/camera follow phone controls. (q to quit)")
				return nil
			case <-time.After(6 * time.Second):
				return pairingFailed
			case <-ctx.Done():
				return ctx.Err()
			}
		}
		confirmed := func() { recovery.previous = nil }
		err := connectPocket(ctx, room, link, secret, approvals, onReady, confirmed, demo, viewOnly, ids, voice)
		if ctx.Err() != nil {
			return nil
		}
		if started && errors.Is(err, errRejoin) {
			fmt.Println("Rejoin failed; waiting for a fresh phone request...")
			continue
		}
		if !started || !errors.Is(err, transportLost) {
			return err
		}
		emit("photo", "-")
		fmt.Println("Connection interrupted. Waiting for phone to resume...")
		link = ""
	}
}

func watchCLI(parent *os.File, voice *pocketVoice, approvals chan<- string) (context.Context, context.CancelFunc, <-chan struct{}) {
	ctx, cancel := context.WithCancel(context.Background())
	armed := make(chan struct{}, 1)
	armed <- struct{}{} // terminal is the local owner
	go func() {
		in := bufio.NewScanner(parent)
		for in.Scan() {
			line := strings.TrimSpace(in.Text())
			if line == "" {
				continue
			}
			if len(line) == 6 && strings.Trim(line, "0123456789") == "" {
				select {
				case approvals <- line:
					fmt.Println("Code received. Confirming...")
				default:
					fmt.Println("A code is already pending; wait for timeout or rescan.")
				}
				continue
			}
			if strings.EqualFold(line, "q") || strings.EqualFold(line, "quit") || strings.EqualFold(line, "exit") {
				cancel()
				return
			}
			if voice.accept(line) {
				continue
			}
			fmt.Println("Enter the 6-digit code from the phone, or q to quit.")
		}
		cancel()
	}()
	return ctx, cancel, armed
}
