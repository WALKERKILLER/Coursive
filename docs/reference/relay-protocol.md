# Relay protocol

This reference defines version 1 of the protocol between a device and a relay. [Device links](../specs/0060-device-links.md) state what a relay may do. The [server](../../daemon/internal/relay/server.go) and the [Cloudflare Worker](../../relay/cloudflare/src/index.js) implement it and pass the [same tests](../../daemon/internal/relay/relay_test.go).

## Roles

A **host** is a device that others come to. A **guest** is a device that comes. Both open WebSocket connections to the relay. The relay never opens a connection.

A host makes a random secret and keeps it. Its **room** is the lowercase hexadecimal SHA-256 digest of the secret's text. A guest learns the room from an invitation or from the host. The room lets a guest knock. Only the secret makes a device the host, and the relay checks it by hashing, without an account or stored state.

## Endpoints

| Request | Sender | Meaning |
| --- | --- | --- |
| `GET /v1/host/{room}` | Host | Wait for guests. The newest connection takes the room, and the relay closes an older one with code 4001. |
| `GET /v1/guest/{room}` | Guest | Ask to meet the host. |
| `GET /v1/accept/{room}/{id}` | Host | Meet the guest that a message named. One connection per guest. |

A host sends the relay's key as `Authorization: Bearer <key>` and its secret as `X-Relay-Secret`. A guest sends neither. The relay refuses a request that carries an `Origin`, so no web page can connect.

| Status | Meaning |
| --- | --- |
| 401 | The relay key is missing or wrong. |
| 403 | The secret does not own the room, or a web page asked. |
| 404 | No host is in the room, the guest is gone, or the path is unknown. |
| 429 | 32 guests are with this host already. |

## Messages

Text messages hold one JSON object. Binary messages hold data.

| Message | From | To | Meaning |
| --- | --- | --- | --- |
| `{"open": "<id>"}` | Relay | Host | A guest waits. |
| `{"ready": true}` | Relay | Guest | The host has accepted. Data may follow. |
| `{"ack": <bytes>}` | Device | Device | The reader took this many bytes. |

After `ready`, the relay copies every message from one device to the other in order, without reading it. When one side closes, the relay closes the other. A message holds at most 64 KiB of data.

A sender stops when 1 MiB is not acknowledged. A reader acknowledges after 256 KiB. The devices keep this window because a Worker cannot slow a sender down and would otherwise hold everything that a slow reader has not taken.

A meeting that does not complete within 10 seconds ends. Each device pings the relay every 20 seconds.

## What the relay learns

The data is the TLS 1.3 stream between two devices that check each other's certificate. The relay sees rooms, network addresses, times and sizes. It sees no certificate, device name, path or content. The TLS server name is the same for every device. A relay can refuse or delay data. Altered data ends the connection.
