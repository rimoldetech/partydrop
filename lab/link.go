package main

import (
	"flag"
	"log"
	"os"
	"os/exec"
	"runtime"
	"syscall"
	"time"
	"unsafe"
)

func openTun(ns, name, addr, peer string) *os.File {
	type res struct {
		f   *os.File
		err error
	}
	c := make(chan res)
	go func() {
		runtime.LockOSThread() // never unlocked: the thread stays in the namespace and dies with the goroutine
		nf, err := os.Open("/var/run/netns/" + ns)
		if err != nil {
			c <- res{nil, err}
			return
		}
		if _, _, e := syscall.RawSyscall(308, nf.Fd(), 0, 0); e != 0 {
			c <- res{nil, e}
			return
		}
		fd, err := syscall.Open("/dev/net/tun", syscall.O_RDWR|syscall.O_NONBLOCK, 0)
		if err != nil {
			c <- res{nil, err}
			return
		}
		var ifr [40]byte
		copy(ifr[:15], name)
		*(*uint16)(unsafe.Pointer(&ifr[16])) = 0x0001 | 0x1000 // IFF_TUN | IFF_NO_PI
		if _, _, e := syscall.RawSyscall(syscall.SYS_IOCTL, uintptr(fd), 0x400454ca, uintptr(unsafe.Pointer(&ifr[0]))); e != 0 {
			c <- res{nil, e}
			return
		}
		c <- res{os.NewFile(uintptr(fd), name), nil}
	}()
	r := <-c
	if r.err != nil {
		log.Fatal(ns, " ", r.err)
	}
	for _, args := range [][]string{
		{"addr", "add", addr, "peer", peer, "dev", name},
		{"link", "set", name, "up", "txqueuelen", "10000"},
	} {
		if out, err := exec.Command("ip", append([]string{"-n", ns}, args...)...).CombinedOutput(); err != nil {
			log.Fatal(string(out))
		}
	}
	return r.f
}

type pkt struct {
	b  []byte
	at time.Time
}

func pump(from, to *os.File, mbit float64, delay, queue time.Duration) {
	ch := make(chan pkt, 200000)
	go func() {
		for p := range ch {
			if d := time.Until(p.at); d > 0 {
				time.Sleep(d)
			}
			to.Write(p.b)
		}
	}()
	var last time.Time
	buf := make([]byte, 65536)
	for {
		n, err := from.Read(buf)
		if err != nil {
			log.Fatal(err)
		}
		now := time.Now()
		if last.Before(now) {
			last = now
		}
		if mbit > 0 {
			if last.Sub(now) > queue {
				continue // queue full
			}
			last = last.Add(time.Duration(float64(n) * 8 / mbit * 1000))
		}
		ch <- pkt{append([]byte(nil), buf[:n]...), last.Add(delay)}
	}
}

func link(args []string) {
	fs := flag.NewFlagSet("link", flag.ExitOnError)
	nsa := fs.String("a", "", "namespace a")
	nsb := fs.String("b", "", "namespace b")
	dev := fs.String("dev", "tl0", "device name")
	ipa := fs.String("ipa", "", "")
	ipb := fs.String("ipb", "", "")
	ab := fs.Float64("ab", 0, "Mbit/s a to b, 0 is unlimited")
	ba := fs.Float64("ba", 0, "Mbit/s b to a")
	rtt := fs.Duration("rtt", 0, "round trip")
	q := fs.Duration("queue", 200*time.Millisecond, "bottleneck queue")
	fs.Parse(args)
	fa := openTun(*nsa, *dev, *ipa, *ipb)
	fb := openTun(*nsb, *dev, *ipb, *ipa)
	go pump(fa, fb, *ab, *rtt/2, *q)
	pump(fb, fa, *ba, *rtt/2, *q)
}
