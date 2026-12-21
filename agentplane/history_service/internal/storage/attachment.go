package storage

import (
	sessionpb "github.com/agentydragon/ducktape/agentplane/proto/session"
	"google.golang.org/protobuf/encoding/protojson"
	"google.golang.org/protobuf/proto"
)

// DecodeAttachment reads the binary snapshot when available. Only rows
// written by legacy replicas need JSON; never mask corrupt binary data.
func DecodeAttachment(wire, legacy []byte) (*sessionpb.Attached, error) {
	attached := &sessionpb.Attached{}
	switch {
	case wire != nil:
		return attached, proto.Unmarshal(wire, attached)
	case legacy != nil:
		return attached, protojson.Unmarshal(legacy, attached)
	default:
		return nil, nil
	}
}
