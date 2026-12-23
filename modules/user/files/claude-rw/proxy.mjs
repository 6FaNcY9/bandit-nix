// Pure logging proxy for the Anthropic API. No rewrite, no refusal handling.
// Forwards every POST unchanged to the upstream and streams the response back
// byte-for-byte, logging latency and usage tokens into one line per request.
import { createServer } from "node:http";
import { appendFile, mkdir } from "node:fs/promises";
import { hrtime } from "node:process";
import { homedir } from "node:os";

const UP = process.env.RW_UPSTREAM || "https://api.anthropic.com";
const PORT = Number(process.env.RW_PORT || "8787");
const STATE_DIR =
  (process.env.XDG_STATE_HOME || `${homedir()}/.local/state`) + "/claude";
const LOG = `${STATE_DIR}/rw.log`;

await mkdir(STATE_DIR, { recursive: true });

const log = (line) => appendFile(LOG, line + "\n").catch(() => {});

// Headers we never forward: hop-by-hop, length (body is re-streamed), and
// accept-encoding so the upstream returns identity and the passthrough stays
// byte-identical (undici would otherwise decompress and desync the headers).
const DROP_REQ = new Set(["host", "content-length", "connection", "accept-encoding"]);
const DROP_RES = new Set(["transfer-encoding", "content-length", "connection"]);

async function handle(req, res) {
  const sid = req.headers["x-session-id"] || "anon";
  const headers = {};
  for (const [k, v] of Object.entries(req.headers)) {
    if (!DROP_REQ.has(k.toLowerCase())) headers[k] = v;
  }

  const t0 = hrtime.bigint();
  const upstream = await fetch(UP + req.url, {
    method: "POST",
    headers,
    body: req, // request stream passed through unchanged
    duplex: "half",
  });

  const resHeaders = {};
  upstream.headers.forEach((v, k) => {
    if (!DROP_RES.has(k.toLowerCase())) resHeaders[k] = v;
  });
  res.writeHead(upstream.status, resHeaders);

  let inTok = 0;
  let outTok = 0;
  const dec = new TextDecoder();
  let buf = "";

  if (upstream.body) {
    for await (const chunk of upstream.body) {
      res.write(chunk); // unchanged passthrough
      buf += dec.decode(chunk, { stream: true });
      let nl;
      while ((nl = buf.indexOf("\n")) >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        if (!line.startsWith("data: ")) continue;
        try {
          const j = JSON.parse(line.slice(6));
          const u = j.usage || j.message?.usage;
          if (u) {
            if (u.input_tokens) inTok = u.input_tokens;
            if (u.output_tokens) outTok = u.output_tokens;
          }
        } catch {
          // keep-alive / non-JSON data lines
        }
      }
    }
  }
  res.end();

  // Non-streaming responses carry usage in the single JSON body.
  if (!outTok && buf.trim()) {
    try {
      const u = JSON.parse(buf).usage;
      if (u) {
        inTok = u.input_tokens || inTok;
        outTok = u.output_tokens || outTok;
      }
    } catch {
      // ignore
    }
  }

  const ms = Number(hrtime.bigint() - t0) / 1e6;
  log(
    `${new Date().toISOString()} sid=${sid} ${req.url} ` +
      `status=${upstream.status} ms=${ms.toFixed(1)} in=${inTok} out=${outTok}`,
  );
}

const server = createServer((req, res) => {
  if (req.method !== "POST") {
    res.writeHead(405).end();
    return;
  }
  handle(req, res).catch((e) => {
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain" });
    res.end(String(e));
    log(`ERROR ${req.url} ${e}`);
  });
});

log(`--- start :${PORT} upstream=${UP} ---`);
server.listen(PORT, "127.0.0.1");
