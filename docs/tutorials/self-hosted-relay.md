# Run your own relay

A relay connects your devices when they are not on the same network and one cannot reach the other. It forwards encrypted data that it cannot read, and stores nothing. This tutorial sets one up on Cloudflare or on a server of your own.

You need one relay for all your devices. First make up a relay key, for example with `openssl rand -hex 32`. It keeps strangers from using your relay.

## On Cloudflare

You need a Cloudflare account. The free plan is enough for the usual case ([limits](#limits-of-the-free-plan)).

1. Open the deploy page and follow it. It copies the relay into a repository of yours, asks for `RELAY_KEY` and publishes the Worker.

   [![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/WALKERKILLER/Coursive/tree/dev/relay/cloudflare)

2. Copy the address of the Worker, such as `https://coursive-relay.example.workers.dev`. Opening it shows `Coursive relay`.

Addresses under `workers.dev` cannot be reached from every network, including many in mainland China. Add a domain of your own under **Settings → Domains & Routes** of the Worker and use that address instead.

To deploy from a checkout, run this in `relay/cloudflare`:

```sh
npm ci
npx wrangler deploy
npx wrangler secret put RELAY_KEY
```

### Limits of the free plan

Cloudflare allows [100,000 requests and 13,000 GB-s a day](https://developers.cloudflare.com/durable-objects/platform/pricing/). Twenty messages count as one request, so data is not the limit. Time is: a room counts while devices talk and for about ten seconds after. Two devices that stay connected through the relay all day use up to 10,800 GB-s. Direct connections and a computer that only waits use almost nothing. When the limit is reached, the relay stops until midnight UTC and your devices sync when they next meet.

## On a server

You need a server with a public address, Docker, and a domain that points to it.

1. Get the code and enter the folder.

   ```sh
   git clone --depth 1 https://github.com/WALKERKILLER/Coursive.git
   cd Coursive/relay/server
   ```

2. Create a file named `.env` with your domain and key.

   ```sh
   RELAY_DOMAIN=relay.example.com
   RELAY_KEY=your-relay-key
   ```

3. Start it. Caddy gets and renews the certificate.

   ```sh
   docker compose up -d --build
   ```

4. Open `https://relay.example.com`. It shows `Coursive relay`.

Without Docker, build `./cmd/coursive-cloud` in `daemon`, set `COURSIVE_RELAY_KEY` and run `coursive-cloud relay`. It listens on `127.0.0.1:8787`. Put a proxy with HTTPS and WebSocket support in front of it. Coursive accepts only `https://` addresses.

## In Coursive

Do this on the computer that your other devices connect to. They need no setup of their own.

1. Open 设置 → 数据与同步 → 我的设备 and choose 使用中继 under 不在同一网络时.
2. Enter the relay's address and key. Coursive connects before it saves them.
3. Add a new device with a QR code as usual. It can be on any network.

A device that you paired earlier learns of the relay the next time it connects on the same network. The same applies after you change the relay's address. Devices still connect directly when they can, and use the relay otherwise. The device's entry on that page says when a relay is in use.

## What the relay's operator can see

The operator sees when your devices connect, from which addresses and how much they send. Names, files and notes are encrypted between your devices. The [protocol](../reference/relay-protocol.md) has the details.
