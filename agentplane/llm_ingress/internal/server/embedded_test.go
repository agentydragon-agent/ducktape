package server

import (
	"context"
	"net"
	"net/http"
	"os"
	"testing"
	"time"

	"github.com/agentydragon/ducktape/agentplane/identity/auth"
	"google.golang.org/grpc/health"
	healthpb "google.golang.org/grpc/health/grpc_health_v1"
)

func unset(t *testing.T, name string) {
	t.Helper()
	value, set := os.LookupEnv(name)
	if err := os.Unsetenv(name); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if set {
			_ = os.Setenv(name, value)
		} else {
			_ = os.Unsetenv(name)
		}
	})
}

func TestEmbeddingDoesNotRequireInferenceConfigOrModelKeyWhenDisabled(t *testing.T) {
	unset(t, configFileEnv)
	t.Setenv(liteLLMKeyEnv, "")
	service, err := LoadEmbeddedIfConfigured()
	if err != nil {
		t.Fatal(err)
	}
	if service != nil {
		t.Fatal("loaded inference without its settings file")
	}
}

func TestIdentityReadinessGateIsExplicitAndTracksTheSnapshot(t *testing.T) {
	_, status := newModelConfigServerWithHealth(auth.Public(), &modelConfigService{})
	service := &EmbeddedService{healthStatus: status}
	check := func(want healthpb.HealthCheckResponse_ServingStatus) {
		t.Helper()
		response, err := status.Check(t.Context(), &healthpb.HealthCheckRequest{})
		if err != nil || response.GetStatus() != want {
			t.Fatalf("overall health = %v, %v; want %v", response.GetStatus(), err, want)
		}
	}
	// The standalone service used the default SERVING status; the central proxy opts into the gate.
	check(healthpb.HealthCheckResponse_SERVING)

	release := make(chan struct{})
	if err := service.GateIdentityReadiness(t.Context(), func(ctx context.Context) error {
		select {
		case <-release:
			return nil
		case <-ctx.Done():
			return ctx.Err()
		}
	}); err != nil {
		t.Fatal(err)
	}
	check(healthpb.HealthCheckResponse_NOT_SERVING)
	close(release)
	waitForHealth(t, status, healthpb.HealthCheckResponse_SERVING)
	if service.Ready() {
		t.Fatal("inference listener became ready before entering its accept loop")
	}
	service.listenerReady.Store(true)
	if !service.Ready() {
		t.Fatal("inference listener did not become ready after identity and listener readiness")
	}
	service.stopHealthGate()
	check(healthpb.HealthCheckResponse_SERVING)
}

func TestReadyListenerMarksTheAcceptLoop(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	ready := make(chan struct{})
	wrapped := &readyListener{Listener: listener, ready: func() { close(ready) }}
	accepted := make(chan error, 1)
	go func() {
		_, err := wrapped.Accept()
		accepted <- err
	}()
	select {
	case <-ready:
	case <-time.After(time.Second):
		t.Fatal("accept loop did not mark the listener ready")
	}
	_ = listener.Close()
	select {
	case <-accepted:
	case <-time.After(time.Second):
		t.Fatal("accept loop did not stop after closing its listener")
	}
}

func waitForHealth(t *testing.T, status *health.Server, want healthpb.HealthCheckResponse_ServingStatus) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		response, err := status.Check(t.Context(), &healthpb.HealthCheckRequest{})
		if err == nil && response.GetStatus() == want {
			return
		}
		time.Sleep(time.Millisecond)
	}
	response, err := status.Check(t.Context(), &healthpb.HealthCheckRequest{})
	t.Fatalf("overall health = %v, %v; want %v", response.GetStatus(), err, want)
}

func TestShutdownDoesNotChangeStandaloneHealthContract(t *testing.T) {
	grpcServer, status := newModelConfigServerWithHealth(auth.Public(), &modelConfigService{})
	service := &EmbeddedService{healthStatus: status}
	if err := service.Shutdown(t.Context(), &http.Server{}, grpcServer); err != nil {
		t.Fatal(err)
	}
	if service.Ready() {
		t.Fatal("listener remained ready after shutdown")
	}
	response, err := status.Check(t.Context(), &healthpb.HealthCheckRequest{})
	if err != nil || response.GetStatus() != healthpb.HealthCheckResponse_SERVING {
		t.Fatalf("standalone overall health after shutdown = %v, %v; want SERVING", response.GetStatus(), err)
	}
}
