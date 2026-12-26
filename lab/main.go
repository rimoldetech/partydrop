// Test tools for uploads through a tunnel. Subcommands:
//
//	link   packet link between two network namespaces (rate, delay, queue)
//	edge   HTTPS/H2 front that buffers request bodies and forwards them over one h2c connection
//	agent  h2c -> local HTTP/1.1, the cloudflared end
//	sink   origin that counts request body bytes
//	probe  timed uploads against a sink through a tunnel
package main

import (
	"fmt"
	"os"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Println("usage: lab link|edge|agent|sink|probe [flags]")
		os.Exit(2)
	}
	a := os.Args[2:]
	switch os.Args[1] {
	case "link":
		link(a)
	case "edge":
		edge(a)
	case "agent":
		agent(a)
	case "sink":
		sink(a)
	case "probe":
		probe(a)
	default:
		os.Exit(2)
	}
}
