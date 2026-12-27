package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"flag"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"sync"
	"time"
)

// hold reads src as fast as it comes, keeps up to max bytes, and hands them on.
type hold struct {
	mu   sync.Mutex
	c    *sync.Cond
	q    [][]byte
	n    int
	max  int
	all  bool // hand nothing on until the whole body is here
	eof  bool
	err  error
	stop bool
}

func newHold(src io.Reader, max int, all bool) *hold {
	h := &hold{max: max, all: all}
	h.c = sync.NewCond(&h.mu)
	go func() {
		for {
			b := make([]byte, 32768)
			n, err := src.Read(b)
			h.mu.Lock()
			if n > 0 {
				h.q = append(h.q, b[:n])
				h.n += n
			}
			if err != nil {
				h.eof = true
				if err != io.EOF {
					h.err = err
				}
				h.c.Broadcast()
				h.mu.Unlock()
				return
			}
			h.c.Broadcast()
			for h.max > 0 && h.n >= h.max && !h.stop {
				h.c.Wait()
			}
			if h.stop {
				h.mu.Unlock()
				return
			}
			h.mu.Unlock()
		}
	}()
	return h
}

func (h *hold) Read(p []byte) (int, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for !h.stop && !h.eof && (len(h.q) == 0 || h.all) {
		h.c.Wait()
	}
	if h.stop {
		return 0, context.Canceled
	}
	if h.err != nil {
		return 0, h.err
	}
	if len(h.q) == 0 {
		return 0, io.EOF
	}
	n := copy(p, h.q[0])
	if n == len(h.q[0]) {
		h.q[0] = nil
		h.q = h.q[1:]
	} else {
		h.q[0] = h.q[0][n:]
	}
	h.n -= n
	h.c.Broadcast()
	return n, nil
}

func (h *hold) Close() error {
	h.mu.Lock()
	h.stop = true
	h.q = nil
	h.c.Broadcast()
	h.mu.Unlock()
	return nil
}

func selfSigned() tls.Certificate {
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	t := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(240 * time.Hour), DNSNames: []string{"edge.test"}}
	der, err := x509.CreateCertificate(rand.Reader, t, t, &k.PublicKey, k)
	if err != nil {
		log.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: k}
}

func edge(args []string) {
	fs := flag.NewFlagSet("edge", flag.ExitOnError)
	listen := fs.String("l", ":443", "")
	to := fs.String("to", "", "agent host:port")
	max := fs.Int("hold", 0, "MiB kept per request, 0 is no limit")
	all := fs.Bool("all", false, "forward only complete bodies")
	win := fs.Int("win", 16, "MiB H2 upload window per stream and per connection")
	linger := fs.Duration("linger", 0, "keep forwarding this long after the client gave up")
	fs.Parse(args)
	p := new(http.Protocols)
	p.SetUnencryptedHTTP2(true)
	tr := &http.Transport{Protocols: p, DisableCompression: true, IdleConnTimeout: 10 * time.Minute,
		DialContext: func(ctx context.Context, n, a string) (net.Conn, error) {
			log.Print("dial agent")
			return (&net.Dialer{}).DialContext(ctx, "tcp", *to)
		}}
	u, _ := url.Parse("http://" + *to)
	rp := &httputil.ReverseProxy{Transport: tr, FlushInterval: -1, ErrorLog: log.Default(),
		Rewrite: func(r *httputil.ProxyRequest) {
			r.SetURL(u)
			r.Out.Host = r.In.Host
			ip, _, _ := net.SplitHostPort(r.In.RemoteAddr)
			r.Out.Header.Set("CF-Connecting-IP", ip)
			r.Out.Header.Set("X-Forwarded-For", ip)
			r.Out.Header.Set("X-Forwarded-Proto", "https")
		}}
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.ContentLength > 100<<20 {
			w.WriteHeader(413)
			return
		}
		if r.ContentLength > 0 {
			hb := newHold(r.Body, *max<<20, *all)
			defer hb.Close()
			gone := r.Context()
			ctx, cancel := context.WithCancel(context.WithoutCancel(gone))
			defer cancel()
			context.AfterFunc(gone, func() {
				time.Sleep(*linger)
				cancel()
			})
			r = r.WithContext(ctx)
			r.Body = hb
		}
		rp.ServeHTTP(w, r)
	})
	srv := &http.Server{Addr: *listen, Handler: h,
		HTTP2:     &http.HTTP2Config{MaxReceiveBufferPerConnection: *win << 20, MaxReceiveBufferPerStream: *win << 20, MaxConcurrentStreams: 100},
		TLSConfig: &tls.Config{Certificates: []tls.Certificate{selfSigned()}}}
	log.Fatal(srv.ListenAndServeTLS("", ""))
}

func agent(args []string) {
	fs := flag.NewFlagSet("agent", flag.ExitOnError)
	listen := fs.String("l", ":7844", "")
	to := fs.String("to", "127.0.0.1:21000", "")
	sw := fs.Int("sw", 6, "MiB window per stream")
	cw := fs.Int("cw", 30, "MiB window per connection")
	fs.Parse(args)
	u, _ := url.Parse("http://" + *to)
	rp := &httputil.ReverseProxy{FlushInterval: -1, Transport: &http.Transport{DisableCompression: true, MaxIdleConnsPerHost: 100},
		Rewrite: func(r *httputil.ProxyRequest) {
			r.SetURL(u)
			r.Out.Host = r.In.Host
			for _, k := range []string{"X-Forwarded-For", "X-Forwarded-Proto", "Cf-Connecting-Ip"} {
				r.Out.Header[k] = r.In.Header[k]
			}
		},
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			log.Printf("%s %s: %v", r.Method, r.URL.Path, err)
			w.WriteHeader(502)
		}}
	p := new(http.Protocols)
	p.SetUnencryptedHTTP2(true)
	srv := &http.Server{Addr: *listen, Handler: rp, Protocols: p,
		HTTP2: &http.HTTP2Config{MaxReceiveBufferPerConnection: *cw << 20, MaxReceiveBufferPerStream: *sw << 20, MaxConcurrentStreams: 1000}}
	fmt.Println("agent up")
	log.Fatal(srv.ListenAndServe())
}
