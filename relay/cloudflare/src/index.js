// The Coursive relay for Cloudflare Workers.
// Protocol: https://github.com/WALKERKILLER/Coursive/blob/dev/docs/reference/relay-protocol.md
//
// Two devices dial out to the relay and it copies what one sends to the other.
// They encrypt it for each other, so the relay sees ciphertext and stores
// nothing. One Durable Object is one room. It sleeps while nobody sends.
import { DurableObject } from "cloudflare:workers";

const MAX_GUESTS = 32;
const MAX_MESSAGE = 65 * 1024;
const REPLACED = 4001;
const ROOM = /^[0-9a-f]{64}$/;

const answer = (status, text = "") => new Response(text, { status, headers: { "Cache-Control": "no-store" } });

async function digest(text) {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)));
}

const hex = (bytes) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname;
    if (request.method !== "GET") return answer(405);
    if (path === "/") return answer(200, "Coursive relay\n");
    const [version, role, room, id, ...rest] = path.slice(1).split("/");
    const known = role === "accept" ? id : (role === "guest" || role === "host") && id === undefined;
    if (version !== "v1" || !known || rest.length || !ROOM.test(room ?? "")) return answer(404);
    if (role !== "guest") {
      // Without a key anyone could use this relay at its owner's cost.
      if (!env.RELAY_KEY) return answer(401);
      const [given, want] = await Promise.all([
        digest(request.headers.get("Authorization") ?? ""),
        digest(`Bearer ${env.RELAY_KEY}`),
      ]);
      if (!crypto.subtle.timingSafeEqual(given, want)) return answer(401);
      if (hex(await digest(request.headers.get("X-Relay-Secret") ?? "")) !== room) return answer(403);
    }
    // No web page has a reason to connect.
    if (request.headers.has("Origin")) return answer(403);
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return answer(426);
    return env.ROOM.get(env.ROOM.idFromName(room)).fetch(request);
  },
};

const isOpen = (socket) => socket.readyState === WebSocket.OPEN;

function close(socket, code = 1000, reason = "") {
  try {
    socket.close(code, reason);
  } catch {
    // It is gone already.
  }
}

export class Room extends DurableObject {
  // Everything is kept on the sockets, because memory does not survive sleep.
  find(tag) {
    return this.ctx.getWebSockets(tag).find(isOpen);
  }

  async fetch(request) {
    const [, , role, , id] = new URL(request.url).pathname.split("/");
    if (role === "host") {
      // The newest wins: after a network change the old one may linger.
      for (const old of this.ctx.getWebSockets("host")) close(old, REPLACED, "replaced");
      return this.welcome(["host"], {});
    }
    if (role === "guest") {
      const host = this.find("host");
      if (!host) return answer(404);
      if (this.ctx.getWebSockets("guest").filter(isOpen).length >= MAX_GUESTS) return answer(429);
      const guest = crypto.randomUUID();
      const response = this.welcome(["guest", `guest:${guest}`], { peer: `host:${guest}` });
      host.send(JSON.stringify({ open: guest }));
      return response;
    }
    const guest = this.find(`guest:${id}`);
    if (!guest || this.ctx.getWebSockets(`host:${id}`).length) return answer(404);
    const response = this.welcome([`host:${id}`], { peer: `guest:${id}` });
    guest.send(JSON.stringify({ ready: true }));
    return response;
  }

  welcome(tags, about) {
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, tags);
    server.serializeAttachment(about);
    return new Response(null, { status: 101, webSocket: client });
  }

  webSocketMessage(socket, message) {
    const { peer } = socket.deserializeAttachment() ?? {};
    if (!peer) return; // The host has nothing to say here.
    const other = this.find(peer);
    const size = typeof message === "string" ? message.length : message.byteLength;
    if (!other || size > MAX_MESSAGE) close(socket, 1008);
    else other.send(message);
  }

  webSocketClose(socket) {
    this.leave(socket);
  }

  webSocketError(socket) {
    this.leave(socket);
  }

  leave(socket) {
    close(socket);
    const { peer } = socket.deserializeAttachment() ?? {};
    if (peer) for (const other of this.ctx.getWebSockets(peer)) close(other);
  }
}
