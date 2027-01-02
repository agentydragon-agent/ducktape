package serviceexec

import (
	"fmt"

	"github.com/agentydragon/ducktape/agentplane/action_service/api/action_servicepb"
	"google.golang.org/genproto/googleapis/rpc/code"
	"google.golang.org/grpc/status"
)

type Refusal struct {
	Kind    action_servicepb.ExecutionErrorKind
	Message string
}

func (r *Refusal) Error() string { return r.Message }

func Refuse(kind action_servicepb.ExecutionErrorKind, format string, args ...any) error {
	return &Refusal{Kind: kind, Message: fmt.Sprintf(format, args...)}
}

// ReadFailure is safe to return as a failed Action because reads do not mutate backend state.
func ReadFailure(source string, err error) error {
	return Refuse(action_servicepb.ExecutionErrorKind_EXECUTION_ERROR_KIND_SOURCE_UNAVAILABLE, "%s read failed: %s", source, status.Convert(err).Code())
}

// rpcReadFailure classifies read failures without exposing backend error detail.
func rpcReadFailure(source string, err error) error {
	rpcCode := status.Code(err)
	kind := rpcErrorKind(code.Code(rpcCode), action_servicepb.ExecutionErrorKind_EXECUTION_ERROR_KIND_SOURCE_UNAVAILABLE)
	return Refuse(kind, "%s read failed: %s", source, rpcCode)
}

func rpcErrorKind(rpcCode code.Code, fallback action_servicepb.ExecutionErrorKind) action_servicepb.ExecutionErrorKind {
	switch rpcCode {
	case code.Code_NOT_FOUND:
		return action_servicepb.ExecutionErrorKind_EXECUTION_ERROR_KIND_TARGET_NOT_FOUND
	case code.Code_UNAUTHENTICATED, code.Code_PERMISSION_DENIED:
		return action_servicepb.ExecutionErrorKind_EXECUTION_ERROR_KIND_BACKEND_REFUSED
	case code.Code_INVALID_ARGUMENT, code.Code_OUT_OF_RANGE:
		return action_servicepb.ExecutionErrorKind_EXECUTION_ERROR_KIND_INVALID_ARGUMENTS
	default:
		return fallback
	}
}
