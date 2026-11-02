// The C bridge the app loads as libfqtorrent.so (dart:ffi):
//   char* fqt_start(const char* configJson)  // {"port":…, "token":…} or {"error":…}
//   void  fqt_stop(void)
//   void  fqt_free(char*)
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"sync"
	"unsafe"

	"fqtorrent"
)

var (
	mu  sync.Mutex
	eng *fqtorrent.Engine
)

//export fqt_start
func fqt_start(cfg *C.char) *C.char {
	mu.Lock()
	defer mu.Unlock()
	if eng != nil {
		eng.Stop()
		eng = nil
	}
	e, out := fqtorrent.StartJSON(C.GoString(cfg))
	eng = e
	return C.CString(out)
}

//export fqt_stop
func fqt_stop() {
	mu.Lock()
	defer mu.Unlock()
	if eng != nil {
		eng.Stop()
		eng = nil
	}
}

//export fqt_free
func fqt_free(p *C.char) { C.free(unsafe.Pointer(p)) }

func main() {}
