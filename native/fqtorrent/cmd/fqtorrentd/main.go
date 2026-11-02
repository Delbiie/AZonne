// fqtorrentd runs the engine as a process, for trying it on a computer:
//   go run ./cmd/fqtorrentd '{"cacheDir":"/tmp/fq"}'
package main

import (
	"fmt"
	"os"
	"os/signal"

	"fqtorrent"
)

func main() {
	cfg := ""
	if len(os.Args) > 1 {
		cfg = os.Args[1]
	}
	e, out := fqtorrent.StartJSON(cfg)
	fmt.Println(out)
	if e == nil {
		os.Exit(1)
	}
	c := make(chan os.Signal, 1)
	signal.Notify(c, os.Interrupt)
	<-c
	e.Stop()
}
