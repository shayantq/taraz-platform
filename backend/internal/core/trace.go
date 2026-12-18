package core

import (
	"context"
	"crypto/rand"
	"fmt"
)

type traceKey struct{}

func WithTrace(ctx context.Context) (context.Context, string) {
	var b [16]byte
	rand.Read(b[:])
	b[6] = b[6]&0x0f | 0x40
	b[8] = b[8]&0x3f | 0x80
	id := fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:])
	return context.WithValue(ctx, traceKey{}, id), id
}

func TraceID(ctx context.Context) string {
	trace, _ := ctx.Value(traceKey{}).(string)
	return trace
}
