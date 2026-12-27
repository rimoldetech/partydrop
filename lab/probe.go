package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"sort"
	"strconv"
	"sync"
	"time"
)

// one sample per event: ms since epoch, bytes so far
type sample struct {
	T int64
	N int64
}

type rec struct {
	ID    string
	S     []sample
	Err   string
	Done  int64
	Start int64
}

func ms() int64 { return time.Now().UnixMilli() }

type counter struct {
	r    io.Reader
	mu   *sync.Mutex
	rec  *rec
	n    int64
	last int64
	size int64
	full chan struct{}
	rate int // KiB/s, 0 is unlimited
	t0   time.Time
}

func (c *counter) Read(p []byte) (int, error) {
	if c.rate > 0 {
		if c.t0.IsZero() {
			c.t0 = time.Now()
		}
		if len(p) > 16384 {
			p = p[:16384]
		}
		time.Sleep(time.Duration(float64(c.n)/float64(c.rate*1024)*float64(time.Second)) - time.Since(c.t0))
	}
	n, err := c.r.Read(p)
	c.n += int64(n)
	t := ms()
	c.mu.Lock()
	if t-c.last >= 100 || (c.size > 0 && c.n >= c.size && n > 0) {
		c.rec.S = append(c.rec.S, sample{t, c.n})
		c.last = t
	}
	c.mu.Unlock()
	if c.size > 0 && c.n >= c.size && c.full != nil {
		close(c.full)
		c.full = nil
	}
	return n, err
}

func sink(args []string) {
	fs := flag.NewFlagSet("sink", flag.ExitOnError)
	listen := fs.String("l", ":21000", "")
	fs.Parse(args)
	var mu sync.Mutex
	recs := map[string]*rec{}
	http.HandleFunc("/stats", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		json.NewEncoder(w).Encode(recs)
	})
	http.HandleFunc("/up", func(w http.ResponseWriter, r *http.Request) {
		id := r.Header.Get("X-Id")
		c := &rec{ID: id, Start: ms()}
		mu.Lock()
		recs[id] = c
		mu.Unlock()
		kbps, _ := strconv.Atoi(r.Header.Get("X-Slow-Kbytes"))
		cr := &counter{r: r.Body, mu: &mu, rec: c, size: r.ContentLength}
		b := make([]byte, 65536)
		t0 := time.Now()
		var err error
		for {
			var n int
			n, err = cr.Read(b)
			if err != nil {
				break
			}
			if kbps > 0 && n > 0 {
				want := time.Duration(float64(cr.n) / float64(kbps*1024) * float64(time.Second))
				time.Sleep(want - time.Since(t0))
			}
		}
		mu.Lock()
		if err != io.EOF {
			c.Err = err.Error()
		}
		c.S = append(c.S, sample{ms(), cr.n})
		c.Done = ms()
		mu.Unlock()
		if d, _ := time.ParseDuration(r.Header.Get("X-Wait")); d > 0 {
			time.Sleep(d)
		}
		w.Write([]byte("thank"))
	})
	log.Fatal(http.ListenAndServe(*listen, nil))
}

func at(s []sample, t int64) int64 {
	i := sort.Search(len(s), func(i int) bool { return s[i].T > t })
	if i == 0 {
		return 0
	}
	return s[i-1].N
}

func probe(args []string) {
	fs := flag.NewFlagSet("probe", flag.ExitOnError)
	u := fs.String("u", "", "url of the sink through the tunnel")
	st := fs.String("stats", "", "direct url of the sink")
	n := fs.Int("n", 1, "requests at once")
	mb := fs.Float64("mb", 8, "MiB each")
	slow := fs.Int("slow", 0, "KiB/s each request is read at by the origin")
	up := fs.Int("up", 0, "KiB/s each request is sent at by the client")
	abort := fs.Duration("abort", 0, "give up this long after the body is sent")
	wait := fs.Duration("wait", 0, "origin waits this long before answering")
	name := fs.String("name", "", "")
	fs.Parse(args)
	size := int64(*mb * 1048576)
	body := make([]byte, size)
	rand.Read(body)
	// warm up the connection, so the handshake is not part of the numbers
	cl := &http.Client{}
	for i := 0; i < 20; i++ {
		if r, err := cl.Get(*u + "/stats"); err == nil {
			io.Copy(io.Discard, r.Body)
			r.Body.Close()
			if r.StatusCode == 200 {
				if i > 0 {
					fmt.Println("warmup tries", i+1)
				}
				fmt.Println("proto", r.Proto, "ray", r.Header.Get("Cf-Ray"))
				break
			}
		}
		time.Sleep(2 * time.Second)
	}
	var mu sync.Mutex
	var wg sync.WaitGroup
	recs := make([]*rec, *n)
	out := make([]string, *n)
	t0 := ms()
	for i := range recs {
		id := fmt.Sprintf("%s-%d-%d", *name, t0, i)
		recs[i] = &rec{ID: id, Start: t0}
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			full := make(chan struct{})
			cr := &counter{r: bytes.NewReader(body), mu: &mu, rec: recs[i], size: size, full: full, rate: *up}
			rq, _ := http.NewRequestWithContext(ctx, "POST", *u+"/up", io.NopCloser(cr))
			rq.ContentLength = size
			rq.Header.Set("X-Id", id)
			rq.Header.Set("X-Wait", wait.String())
			rq.Header.Set("X-Slow-Kbytes", strconv.Itoa(*slow))
			if *abort > 0 {
				go func() {
					<-full
					time.Sleep(*abort)
					cancel()
				}()
			}
			r, err := cl.Do(rq)
			if err != nil {
				out[i] = "error: " + err.Error()
			} else {
				b, _ := io.ReadAll(r.Body)
				r.Body.Close()
				out[i] = fmt.Sprintf("%d %.40q", r.StatusCode, b)
			}
			recs[i].Done = ms()
		}(i)
	}
	wg.Wait()
	var srv map[string]*rec
	for try := 0; try < 150; try++ {
		time.Sleep(time.Second)
		r, err := http.Get(*st + "/stats")
		if err != nil {
			log.Fatal(err)
		}
		srv = map[string]*rec{}
		json.NewDecoder(r.Body).Decode(&srv)
		r.Body.Close()
		open := 0
		for _, c := range recs {
			if s := srv[c.ID]; s != nil && s.Done == 0 {
				open++
			}
		}
		if open == 0 {
			break
		}
	}
	fmt.Printf("== %s: %d x %.1f MiB slow=%d up=%d abort=%v wait=%v\n", *name, *n, *mb, *slow, *up, *abort, *wait)
	for i, c := range recs {
		s := srv[c.ID]
		if s == nil {
			fmt.Printf("#%d never reached the origin, answer %s\n", i, out[i])
			continue
		}
		var gap, gapT int64
		var sentAll int64
		for _, x := range c.S {
			if g := x.N - at(s.S, x.T); g > gap {
				gap, gapT = g, x.T-t0
			}
			if x.N >= size && sentAll == 0 {
				sentAll = x.T
			}
		}
		firstb := int64(-1)
		if len(s.S) > 0 {
			firstb = s.S[0].T - t0
		}
		fmt.Printf("#%d req at origin %dms, first body byte %dms, client sent all %dms, origin had then %.1f MiB, origin done %dms (%.1f MiB, err %q), client done %dms, lag after sent %dms, max held %.1f MiB at %dms, answer %s\n",
			i, s.Start-t0, firstb, sentAll-t0, float64(at(s.S, sentAll))/1048576, s.Done-t0, float64(s.S[len(s.S)-1].N)/1048576, s.Err, c.Done-t0, c.Done-sentAll, float64(gap)/1048576, gapT, out[i])
	}
	// timeline of the sum over all requests, one line per 500 ms at most 60 lines
	end := t0
	for _, c := range recs {
		if c.Done > end {
			end = c.Done
		}
	}
	step := (end - t0) / 6
	if step < 100 {
		step = 100
	}
	for t := t0 + step; t <= end; t += step {
		var a, b int64
		for _, c := range recs {
			a += at(c.S, t)
			if s := srv[c.ID]; s != nil {
				b += at(s.S, t)
			}
		}
		fmt.Printf("   t=%6dms sent %7.1f origin %7.1f held %6.1f MiB\n", t-t0, float64(a)/1048576, float64(b)/1048576, float64(a-b)/1048576)
	}
}
