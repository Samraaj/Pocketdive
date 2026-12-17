// SPDX-License-Identifier: GPL-3.0-only

package main

import (
	"bytes"
	"image"
	"image/jpeg"
	"io"
	"os/exec"
	"sync"
	"sync/atomic"

	"github.com/kbinani/screenshot"
	"golang.org/x/image/draw"
)

const linuxMicNode = "aiyako-phone-mic"

var (
	audioMu    sync.Mutex
	audioCmd   *exec.Cmd
	audioIn    io.WriteCloser
	audioPeakV atomic.Int32
	audioReady bool
)

func capture() []byte { return captureDisplay(0) }

func captureDisplay(id uint32) []byte {
	n := screenshot.NumActiveDisplays()
	idx := int(id)
	if n <= 0 {
		return nil
	}
	if idx < 0 || idx >= n {
		idx = 0
	}
	r := screenshot.GetDisplayBounds(idx)
	if r.Empty() {
		return nil
	}
	src, err := screenshot.CaptureRect(r)
	if err != nil {
		return nil
	}
	var img image.Image = src
	if r.Dx() > 1280 {
		dst := image.NewRGBA(image.Rect(0, 0, 1280, 1280*r.Dy()/r.Dx()))
		draw.ApproxBiLinear.Scale(dst, dst.Bounds(), src, src.Bounds(), draw.Src, nil)
		img = dst
	}
	var b bytes.Buffer
	if err := jpeg.Encode(&b, img, &jpeg.Options{Quality: 64}); err != nil {
		return nil
	}
	return b.Bytes()
}

func cableAvailable() bool {
	if _, err := exec.LookPath("pw-cat"); err != nil {
		return false
	}
	if _, err := exec.LookPath("pw-cli"); err != nil {
		return false
	}
	return true
}

func ensureAudioNode() {
	audioMu.Lock()
	ready := audioReady
	audioMu.Unlock()
	if ready {
		return
	}
	cmd := exec.Command("pw-cli", "create-node", "adapter",
		"{ factory.name=support.null-audio-sink node.name="+linuxMicNode+
			" node.description=\"Aiyako Phone Mic\" media.class=Audio/Sink object.linger=true audio.position=[MONO] }")
	_ = cmd.Run()
	audioMu.Lock()
	audioReady = true
	audioMu.Unlock()
}

func play(b []byte) bool {
	if len(b) == 0 || !cableAvailable() {
		return false
	}
	ensureAudioNode()
	audioPeakV.Store(int32(audioPeak(b)))
	audioMu.Lock()
	defer audioMu.Unlock()
	if audioIn == nil {
		cmd := exec.Command("pw-cat", "--playback", "--target", linuxMicNode,
			"--rate", "24000", "--channels", "1", "--format", "s16",
			"--media-category", "Playback", "--media-role", "Communication", "-")
		stdin, err := cmd.StdinPipe()
		if err != nil {
			return false
		}
		if err := cmd.Start(); err != nil {
			return false
		}
		audioCmd = cmd
		audioIn = stdin
	}
	_, err := audioIn.Write(b)
	if err != nil {
		_ = audioIn.Close()
		if audioCmd != nil && audioCmd.Process != nil {
			_ = audioCmd.Process.Kill()
			_, _ = audioCmd.Process.Wait()
		}
		audioIn = nil
		audioCmd = nil
		return false
	}
	return true
}

func stopAudio() {
	audioMu.Lock()
	defer audioMu.Unlock()
	if audioIn != nil {
		_ = audioIn.Close()
		audioIn = nil
	}
	if audioCmd != nil {
		if audioCmd.Process != nil {
			_ = audioCmd.Process.Kill()
			_, _ = audioCmd.Process.Wait()
		}
		audioCmd = nil
	}
	audioPeakV.Store(0)
}

func takeRenderPeak() int {
	return int(audioPeakV.Load())
}
