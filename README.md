# Protobowl

A self-hostable real-time multiplayer quizbowl reader. This fork keeps the classic Protobowl interface while modernizing the question pipeline, answer checking, filtering, persistence, authentication, offline support, and single-process hosting.

## Quick start

The easiest self-hosted deployment is one command:

```bash
./deploy.sh
```

The script installs dependencies (including build tools), performs a first build automatically, and starts Protobowl at `http://localhost:5566/`. Node.js 24 is recommended; Node.js 22.5 or newer is required for the indexed low-memory question store. On subsequent runs, startup skips the build when the source has not changed.

To change the port:

```bash
PORT=8080 ./deploy.sh
```

Python 3.9+ and Poppler's `pdftotext` are only needed when importing additional packets, not for normal deployment.

The server serves the frontend, static assets, question API, and Socket.IO endpoint from one process. No separate static server, MongoDB server, external account provider, or external Protobowl host is required.

## Docker deployment

With Docker and Docker Compose installed:

```bash
docker compose up -d --build
```

Open `http://localhost:5566/`. Runtime state (accounts, rooms, reports, leaderboard, corrections, cookie secret, and the generated SQLite index) is stored in the compose-managed `protobowl-data` volume at `/runtime`. The bundled question corpus is baked into the image separately, so updating or recreating the volume never hides question data.

Set optional keys in the shell or a `.env` file before startup:

```bash
PROTOBOWL_ADMIN_KEY=change-me-long-random-key PROTOBOWL_MODERATOR_KEY=another-long-random-key docker compose up -d --build
```

For public internet hosting, place the container behind a normal HTTPS reverse proxy such as Caddy or nginx and forward both HTTP and WebSocket traffic. No application-specific proxy configuration is required beyond standard WebSocket upgrade headers.

## Manual deployment

If you prefer explicit commands:

```bash
npm install
npm start
```

`npm install` automatically installs the compiler dependencies in `tools/`; `npm start` automatically builds when `build/` is absent or outdated. Use `npm run build` when you want to force a rebuild.

## Question data

A normalized database is included at `data/questions.jsonl.gz`. It contains **43,584 unique tossups** from the legacy Protobowl corpus plus modern middle-school, high-school, college, and open packet sets through 2026, with category, subcategory, level, packet difficulty, tournament, year, round, and question-number metadata where available.

At startup the server builds `data/questions.sqlite` (about 53 MB) and queries that index rather than loading the whole corpus into memory. The generated SQLite file is not committed; delete it if you want to force a rebuild. On Node.js 24, a freshly started server is roughly 80–100 MB RSS rather than several hundred megabytes for the former in-memory architecture.

`PROTOBOWL_DATA_DIR` can override the runtime-data directory when desired. The runtime uses current Express 4 and Socket.IO 4 branches rather than the abandoned Express 3/Socket.IO 2 stack. Production dependencies audit cleanly at the time of this release; run `npm audit --omit=dev` after upgrading dependencies or deploying a public instance.

### Importing more questions

The importer supports:

- legacy `protobowl-offline` shards
- packet sets from quizbowlpackets.com by set ID
- local `.pdf`, `.docx`, and text packets

Examples:

```bash
# Legacy corpus only
python3 tools/import_questions.py --legacy --output data/questions.jsonl.gz --no-merge

# Add quizbowlpackets sets to an existing database
python3 tools/import_questions.py \
  --output data/questions.jsonl.gz \
  --set 3528 --set 3515 --set 3418

# Import a local packet
python3 tools/import_questions.py \
  --input /path/to/Round1.docx \
  --tournament "My Tournament" \
  --year 2026 \
  --difficulty HS \
  --packet-difficulty Regular
```

Set IDs are the numeric components of packet-archive URLs such as `https://quizbowlpackets.com/3528/`. The importer reads archive metadata to distinguish MS/HS/College/Open sets and novice/regular/hard/nationals/open packet difficulty. It handles numbered and unnumbered DOCX packets, answer-line underlining, writer/category metadata, unicode dashes, invisible PDF control characters, and unreadable individual packets.

For a much larger local corpus, the importer can enumerate the public archive itself. These examples checkpoint after every completed set, so interruption does not discard prior work:

```bash
# Recommended: every mainline academic all-subject MS/HS/college/open set.
# This excludes pop-culture archives, side events, single-packet vanity events,
# shootout/scrimmage formats, and non-all-subject packets where the archive exposes that metadata.
python3 tools/import_questions.py \
  --all-archive --quality academic \
  --output data/questions.jsonl.gz

# Literally every public MS, HS, college/open, and pop-culture set (very large and slow)
python3 tools/import_questions.py --all-archive --output data/questions.jsonl.gz

# Only the newest 25 high-school academic sets, for a smaller test run
python3 tools/import_questions.py \
  --archive-kind hs --quality academic --max-archive-sets 25 \
  --output data/questions.jsonl.gz
```

A complete archive import is deliberately optional: it downloads thousands of packets, can take hours, and produces a database far too large to commit comfortably to GitHub. The included corpus is the curated practical default; the SQLite runtime remains indexed even if you build a much larger local database.

DOCX files are preferred because underlining is preserved and converted to Protobowl `{bold}` answer requirements. PDF extraction requires `pdftotext`.

Set `PROTOBOWL_QUESTIONS=/path/to/questions.jsonl.gz` to use a database outside the default `data/` directory.

## Gameplay and filtering

The settings panel supports:

- level: MS, HS, College, Open
- canonical category and detailed subcategory
- packet difficulty: Novice, Regular, Hard, Nationals, Open
- tournament
- inclusive year-range sliders
- free-text question search
- custom category distributions

Canonical categories roll up detailed source labels for filtering; writer and tournament prefixes are stripped from detailed subcategory metadata before display. Preconfigured rooms include `/novice`, `/regular`, `/hard`, `/nationals`, `/collegenovice`, `/collegeregular`, `/collegenationals`, `/scibowl`, `/science`, `/literature`, `/history`, `/trash`, `/art`, `/philosophy`, `/msquizbowl`, `/hsquizbowl`, and `/college`.

Additional gameplay features include an inline persistent leaderboard, achievements, text-to-speech reading, chat ignoring, private and team messages, invitation links, offline play, and a service worker that caches the application and a 2,000-question offline sample.

## Answer checking

`shared/checker3.js` implements directive-aware answer validation:

- `{required}` and underlined portions
- `accept` alternatives
- `prompt on` clauses
- `do not accept` / `reject` clauses
- ordered numeric answers
- roman numerals, numeric words, abbreviations, nicknames, diacritics, punctuation, articles, and small typographical errors
- conservative fuzzy matching with explicit guards for confusable scientific near-neighbors such as carbonyl/carboxyl

Active answers are not sent to browsers. The server reveals the answer only when the question finishes, eliminating the old console/bookmark leak rather than merely obscuring it.

## Accounts

Mozilla Persona support has been removed. Self-hosted instances can use local email/password accounts. Accounts are stored in `data/accounts.json` with salted scrypt password hashes; first use of an email address registers it. Login attempts are throttled and signed cookies expire after thirty days. Use HTTPS in production because Socket.IO login traffic is otherwise not encrypted in transit.

## Persistence and administration

Inactive rooms are serialized atomically into `data/rooms/` and restored when revisited. Cookie-signing secrets are generated automatically in `data/cookie-secret` unless `PROTOBOWL_COOKIE_SECRET` is set.

The legacy stalkermode/admin interface is disabled unless `PROTOBOWL_ADMIN_KEY` is set. When enabled, pass the key as `?key=...` or the `x-protobowl-admin-key` header. The unauthenticated ninjacode disclosure endpoint has been removed. Set `PROTOBOWL_MODERATOR_KEY` (or reuse the admin key) to enable in-room escalation with the `@$> auth <key>` chat command. Legacy MongoDB-only administration screens are intentionally unavailable on the local datastore.

## Development

```bash
npm run dev
npm test
```

The watcher compiles the CoffeeScript/Jade/Less frontend and server files into `build/`. `npm run build` performs a one-shot release build and question-index build. Do not commit generated files in `build/`; they are ignored.

Useful maintenance commands:

```bash
npm run import:questions   # rebuild the legacy corpus portion
npm run index:questions    # rebuild the SQLite index
npm run export:offline     # regenerate offline sample shards
```

## Data notice

Packet text remains subject to the permissions of its original authors and archives. quizbowlpackets.com packets are generally released for study and practice use, not for tournament or commercial use without author consent. Review the source packet licenses before redistributing a modified database.
