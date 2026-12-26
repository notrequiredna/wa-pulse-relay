# wa-pulse-relay

Encrypted runtime container for **AS Cloud WA Pulse** (multi-account always-online presence & low-latency delivery relay) on a 5-hour auto-restart cycle.

## Security Model
- `payload/runtime.enc` holds the **AES-256-GCM encrypted** (zlib-compressed + SHA-256 verified) runtime bundle. Zero plaintext source code lives in this repository.
- `payload/sessions.enc` (synced during runs) holds **AES-256-GCM encrypted** multi-account session auth blobs keyed by opaque random slot IDs. Zero phone numbers, names, or JIDs are stored in plaintext or exposed via public status endpoints.
- Public status endpoints return **only aggregate counts** (`linkedCount`, `onlineCount`, `avgDeliveryMs`, `messagesDelivered`).

## Required Repository Secrets (`Settings -> Secrets and variables -> Actions`)
| Secret | Purpose |
| --- | --- |
| `WA_PAYLOAD_KEY` | 32-byte hex key used by `boot.mjs` to decrypt `payload/runtime.enc` in RAM (`tmpfs`). |
| `WA_GH_PAT` | Classic/Fine-Grained PAT for `notrequiredna` (`repo` + `workflow` scopes) to persist `endpoint.txt`, `payload/sessions.enc`, and trigger the next 5h run. |
| `WA_SESSION_KEY` | Optional separate 32-byte hex key for `sessions.enc` (defaults to `WA_PAYLOAD_KEY`). |
| `WA_RELAY_SECRET` | Optional shared HMAC secret matching `WA_RELAY_SECRET` on Vercel for instant signed endpoint updates & admin endpoints. |
| `VERCEL_APP_URL` | Optional (defaults to `https://asllm.vercel.app`). |
