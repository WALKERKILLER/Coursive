export const fetch = globalThis.fetch.bind(globalThis);
export const { Headers, Request, Response, FormData } = globalThis;
// The SDK's Node dispatcher configures sockets. WebKit owns its connections.
export class EnvHttpProxyAgent {}
export function setGlobalDispatcher() {}
