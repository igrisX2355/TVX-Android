package main

// #include <stdlib.h>
import "C"
import (
	"time"
	"unsafe"
)

//export DukaFetch
func DukaFetch(symbol *C.char, since C.longlong) (out *C.char) {
	defer func() {
		if recover() != nil {
			out = C.CString("Dukascopy decoder failed")
		}
	}()
	return C.CString(live(C.GoString(symbol), int64(since), time.Now().UnixMilli()))
}

//export DukaFree
func DukaFree(data *C.char) { C.free(unsafe.Pointer(data)) }

//export DukaArchive
func DukaArchive(symbol, kind *C.char, start, end C.longlong) (out *C.char) {
	defer func() {
		if recover() != nil {
			out = C.CString("Dukascopy archive decoder failed")
		}
	}()
	return C.CString(archive(client, endpoint, C.GoString(symbol), C.GoString(kind), int64(start), int64(end)))
}
