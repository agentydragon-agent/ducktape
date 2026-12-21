import type { DescService } from "@bufbuild/protobuf";
import { createClient, type CallOptions, type Client } from "@connectrpc/connect";
import { createConnectTransport } from "@connectrpc/connect-web";
import { fetchWithLogin, type Fetcher } from "./client";
import { followFrames, type FrameHandlers } from "./stream_reader";

const clients = new WeakMap<DescService, Map<string, WeakMap<Fetcher, Client<DescService>>>>();

export function binaryClient<S extends DescService>(
  service: S,
  baseUrl: string,
  fetcher: Fetcher = fetchWithLogin
): Client<S> {
  let clientsByBaseUrl = clients.get(service);
  if (clientsByBaseUrl === undefined) {
    clientsByBaseUrl = new Map();
    clients.set(service, clientsByBaseUrl);
  }

  let clientsByFetcher = clientsByBaseUrl.get(baseUrl);
  if (clientsByFetcher === undefined) {
    clientsByFetcher = new WeakMap();
    clientsByBaseUrl.set(baseUrl, clientsByFetcher);
  }

  const existing = clientsByFetcher.get(fetcher);
  if (existing !== undefined) return existing as Client<S>;

  const client = createClient(service, createConnectTransport({ baseUrl, useBinaryFormat: true, fetch: fetcher }));
  clientsByFetcher.set(fetcher, client);
  return client;
}

/** Rebuild the request from the last applied checkpoint on every connection. */
export function followConnect<T>(
  open: (options: CallOptions) => AsyncIterable<T>,
  { onOpen, ...handlers }: FrameHandlers<T> & { onOpen?: () => void }
): () => void {
  return followFrames<T>(async (signal, deliver) => {
    for await (const frame of open({ signal, onHeader: onOpen })) deliver(frame);
  }, handlers);
}
