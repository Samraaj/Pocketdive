import { DurableObject } from "cloudflare:workers";

// Hashes of role-specific capabilities only. No device IDs, pairing tokens or media keys.
export default {
  async fetch(req, env) {
    const role = new URL(req.url).pathname.slice(1);
    if (req.method !== 'GET' || !['host','phone'].includes(role) ||
        req.headers.get('Upgrade')?.toLowerCase() !== 'websocket' || req.headers.has('Origin')) {
      return new Response(null, {status:404});
    }
    const auth = req.headers.get('Authorization') || '';
    if (!/^Bearer [0-9a-f]{64}$/.test(auth) || !env.ACCESS) return new Response(null,{status:403});
    const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(auth.slice(7)));
    const entries = JSON.parse(env.ACCESS);
    const room = entries.find(entry => crypto.subtle.timingSafeEqual(hash, Uint8Array.from(entry[role].match(/../g), pair => parseInt(pair,16))));
    if (!room) return new Response(null,{status:403});
    const headers = new Headers(req.headers);
    headers.delete('Authorization');
    return env.ROOMS.getByName(room.host).fetch(new Request(req, {headers}));
  }
};

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("keep","alive"));
  }
  socket(role) {
    return this.ctx.getWebSockets(role).find(ws => ws.readyState === WebSocket.OPEN);
  }
  fetch(req) {
    const role = new URL(req.url).pathname.slice(1);
    if (this.socket(role)) return new Response(null,{status:409});
    const host = this.socket("host");
    if (role === "phone" && !host) return new Response(null,{status:503});
    const [outside,inside] = Object.values(new WebSocketPair());
    const id = host?.deserializeAttachment().id ?? crypto.randomUUID();
    inside.serializeAttachment({role,id});
    this.ctx.acceptWebSocket(inside,[role]);
    return new Response(null,{status:101, webSocket:outside});
  }
  peer(ws) {
    const {role,id} = ws.deserializeAttachment();
    const peer = this.socket(role === "phone" ? "host" : "phone");
    return peer?.deserializeAttachment().id === id ? peer : null;
  }
  webSocketMessage(ws,data) {
    const peer = this.peer(ws);
    const limit = ws.deserializeAttachment().role === "phone" ? 16384 : 4194304;
    if (!peer || typeof data === "string" || data.byteLength > limit) {
      ws.close(1008,"Unavailable"); peer?.close(1008,"Unavailable"); return;
    }
    peer.send(data);
  }
  webSocketClose(ws) {this.peer(ws)?.close(1000,"Disconnected");}
  webSocketError(ws) {this.peer(ws)?.close(1011,"Connection failed");}
}
