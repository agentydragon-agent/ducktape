package policy

import (
	"time"

	"google.golang.org/grpc"

	"github.com/agentydragon/ducktape/agentplane/action_service/internal/serviceexec"
	pb "github.com/agentydragon/ducktape/agentplane/policy/api/policypb"
)

func RequiredServicePeers(action string) serviceexec.ServicePeerRequirements {
	return serviceexec.ServicePeerRequirements{Policy: true}
}

func NewExecutor(delegated, service serviceexec.Peers, budget time.Duration) (*serviceexec.Executor, error) {
	bindings, err := serviceexec.Bindings(delegated.Descriptor(&pb.PolicyService_ServiceDesc), "policy")
	if err != nil {
		return nil, err
	}
	return serviceexec.NewBound(delegated, service, budget, RequiredServicePeers, bindings, func(p serviceexec.Peers) grpc.ClientConnInterface { return p.Policy })
}
