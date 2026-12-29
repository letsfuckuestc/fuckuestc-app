# FuckUESTC Native App (Android / Linux / Windows)

X (Twitter)-inspired native cross-platform Flutter 3.27+ client for [`bbs.fuckuestc.com`](https://bbs.fuckuestc.com) and Qingshuihepan (`https://bbs.uestc.edu.cn`).

## Core Architecture

- **Client 1 (`FuckUestcClient`)**: OAuth 2.0 PKCE (`fuckuestc-app`) + Device Code flow against `account.fuckuestc.com` and `bbs.fuckuestc.com` (37.9M-post Rust Tantivy search, structured feeds, bookmarks, history, likes ledger, R2 media).
- **Client 2 (`HepanDirectClient`)**: Isolated, host-pinned (`bbs.uestc.edu.cn`, `followRedirects: false`) HTTP client dispatching likes/dislikes (`POST /_/post/review`), replies (`POST /_/thread/reply`), and 60s-TTL live page refreshes (`GET /_/post/list`) directly from the user's own device IP — zero server proxying.
- **Silent Bookkeeping & Account Mismatch Guard**: Direct Hepan likes/dislikes check `directHepan.bbsUid == boundBbsUid` before enqueuing durable `POST /api/bbs/reactions/sync` retries via exponential backoff.
- **Independent Dual Proxy Routing**: Configure `direct | system | custom` (HTTP / SOCKS5) separately for FuckUESTC API vs Direct Hepan traffic.
- **X 3-Mode Theme + 6 Accents**: Light (`#FFFFFF`), Dim (`#15202B`), Lights Out (`#000000`) with `/animate` & `/gestures` timing/spring tokens.

## Local Development (Docker-Isolated)

On hosts running production services, run Flutter analysis and tests inside a resource-bounded container (`--memory=2g --cpus=2`):

```bash
make pub-get
make analyze
make test-core
```

Official Android APK, Linux AppImage/deb, and Windows zip/MSIX builds run via GitHub Actions (`.github/workflows/ci.yml` and `.github/workflows/release.yml`).
