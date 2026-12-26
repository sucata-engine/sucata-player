#+build !windows
package network

import "core:c/libc"

SIGPIPE :: 13

ignore_broken_pipe :: proc() {
	libc.signal(SIGPIPE, transmute(proc "c" (libc.int))libc.SIG_IGN)
}
