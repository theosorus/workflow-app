import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { access, mkdir, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { once } from "node:events";
import * as zlib from "node:zlib";
import assert from "node:assert/strict";

// Started by local-codex.sh. This process only serves two loopback sockets.
// Every child including the SwiftUI host, dw and Codex inherits the same network filter.
const [, , work, size] = process.argv;
assert(work && size, "Utilise scripts/local-codex.sh.");
assert(!process.execPath.startsWith("/Users/"), "Le filtre requiert Node.js installé hors de /Users.");
assert(typeof zlib.zstdDecompressSync === "function", "Node.js avec prise en charge de zstd est requis.");
const base = resolve(work);
const run = join(base, "run");
await mkdir(run, { mode: 0o700 });
const cli = join(base, "runtime", "dist", "cli.js");
const codex = join(base, "bin", "codex");
const model = "dw-codex-local";
const project = join(run, "project");
const home = join(run, "home");
const codexHome = join(home, ".codex");
const tmp = join(run, "tmp");
const requests = [];
const expectedPrompt = "DW_LOCAL_AUDIT";
const script = [
  'export const meta = {name:"Revue locale", description:"Relire un exemple sans modifier de fichier."};',
  'phase("Relecture");',
  'const note = await agent("DW_LOCAL_AUDIT Prépare la checklist du projet.", {',
  '  label:"Préparer la checklist", dw:{permissions:{mode:"read-only",tools:{allow:["read"]}}}',
  '});',
  'return {note};',
].join("\n");
const expectedAnswer = "Documentation relue. Deux tests à lancer.";
const question = {
  message: "Précise le format du livrable.",
  script: "",
  questions: [{ prompt: "Quel livrable veux-tu ?", choices: ["Une checklist", "Un compte rendu"] }],
};
const solution = { message: "Le workflow prépare ta checklist en lecture seule.", questions: [], script };

for (const path of [codexHome, tmp, project, join(home, ".config"), join(home, ".cache")]) {
  await mkdir(path, { recursive: true, mode: 0o700 });
}
await access(codex);
await access(cli);


function sendResponse(res, text) {
  const id = "resp_dw_" + requests.length;
  const frame = { type: "output_text", text, annotations: [], logprobs: [] };
  const item = { id: "msg_dw_" + requests.length, role: "assistant", phase: "final_answer", status: "completed", type: "message", content: [frame] };
  const response = { id, object: "response", created_at: Math.floor(Date.now() / 1000), model, output: [], status: "in_progress" };
  let sequence = 0;
  const event = (type, data) => {
    res.write("event: " + type + "\ndata: " + JSON.stringify({ type, sequence_number: sequence++, ...data }) + "\n\n");
  };
  res.writeHead(200, { "Content-Type": "text/event-stream", "Cache-Control": "no-cache" });
  event("response.created", { response });
  event("response.in_progress", { response });
  event("response.output_item.added", { output_index: 0, item: { ...item, content: [], status: "in_progress" } });
  const ref = { item_id: item.id, output_index: 0, content_index: 0 };
  event("response.content_part.added", { ...ref, part: { ...frame, text: "" } });
  event("response.output_text.delta", { ...ref, delta: text, logprobs: [] });
  event("response.output_text.done", { ...ref, text, logprobs: [] });
  event("response.content_part.done", { ...ref, part: frame });
  event("response.output_item.done", { output_index: 0, item });
  const usage = { input_tokens: 100, output_tokens: 15, total_tokens: 115, input_tokens_details: { cached_tokens: 5 }, output_tokens_details: { reasoning_tokens: 0 } };
  event("response.completed", { response: { ...response, status: "completed", output: [item], usage } });
  res.end();
}

const motor = createServer(async (req, res) => {
  try {
    assert.equal(req.socket.remoteAddress, "127.0.0.1");
    assert(["authorization", "cookie", "x-api-key"].every(key => !(key in req.headers)));
    if (req.url === "/health") return res.end("dw-ok");
    if (req.method === "GET" && req.url === "/v1/models") {
      requests.push({ operation: "models" });
      console.log("Catalogue HTTP local demandé.");
      res.writeHead(200, { "Content-Type": "application/json" });
      return res.end(JSON.stringify({ object: "list", data: [{ id: model, object: "model", name: "Codex de démonstration" }] }));
    }
    assert.equal(req.method, "POST");
    assert.equal(req.url, "/v1/responses");
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    let raw = Buffer.concat(chunks);
    if (req.headers["content-encoding"] === "zstd") raw = zlib.zstdDecompressSync(raw);
    if (req.headers["content-encoding"] === "gzip") raw = zlib.gunzipSync(raw);
    const data = JSON.parse(raw);
    assert.equal(data.model, model);
    assert.equal(data.stream, true);
    const input = JSON.stringify(data.input);
    const author = input.includes("Prépare une revue locale de mon projet.");
    const second = input.includes("Une checklist");
    if (!author) assert(input.includes(expectedPrompt), "Unexpected local workflow");
    const operation = author ? (second ? "proposal" : "question") : "execution";
    requests.push({ operation, model: data.model, streaming: data.stream === true });
    console.log("Codex → local", operation, model);
    sendResponse(res, author ? JSON.stringify(second ? solution : question) : expectedAnswer);
  } catch (error) {
    requests.push({ operation: "unexpected" });
    console.error("Requête inattendue", req.method, req.url?.split("?")[0], error.code ?? error.name);
    res.writeHead(400);
    res.end("Requête inattendue");
  }
});
const blocked = createServer((req, res) => { requests.push({ operation: "blocked-leak" }); res.end("unexpected"); });
for (const server of [motor, blocked]) {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
}
const port = motor.address().port;
const endpoint = "http://127.0.0.1:" + port;
const env = {
  PATH: [join(base, "bin"), dirname(process.execPath), "/usr/bin", "/bin", "/usr/sbin", "/sbin"].join(":"),
  LANG: "fr_FR.UTF-8", LC_ALL: "en_US.UTF-8",
  HOME: home, CFFIXED_USER_HOME: home, CODEX_HOME: codexHome, TMPDIR: tmp,
  XDG_CONFIG_HOME: join(home, ".config"), XDG_CACHE_HOME: join(home, ".cache"),
  GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null",
  WORKFLOW_DW: cli, WORKFLOW_STUDIO_HOME: join(run, "studio"), DW_CODEX_LOCAL_PROOF: "1",
  // The default points to a rejected path. Only the profile selected in the app can succeed.
  OPENAI_BASE_URL: endpoint + "/unconfigured", NO_COLOR: "1",
};
const lines = [
  'model_provider = "local_proof"',
  'model = "dw-unconfigured"',
  'web_search = "disabled"',
  'project_doc_max_bytes = 0',
  'cli_auth_credentials_store = "file"',
  'mcp_oauth_credentials_store = "file"',
  'check_for_update_on_startup = false',
  'analytics.enabled = false',
  'feedback.enabled = false',
  'mcp_servers = {}',
  'features.hooks = false',
  'features.shell_tool = false',
  'features.apps = false',
  'features.multi_agent = false',
  'features.multi_agent_v2 = false',
  '[model_providers.local_proof]',
  'name = "Local proof"',
  'base_url = "' + env.OPENAI_BASE_URL + '"',
  'wire_api = "responses"',
  'requires_openai_auth = false',
  'supports_websockets = false',
];
await writeFile(join(codexHome, "config.toml"), lines.join("\n") + "\n", { mode: 0o600 });
const profile = join(run, "network.sb");
await writeFile(profile, [
  "(version 1)",
  "(allow default)",
  "(deny network*)",
  '(allow network-outbound (remote ip "localhost:' + port + '"))',
  '(deny file-read* file-write* (subpath "/Users"))',
  '(deny mach-lookup (global-name "com.apple.securityd"))',
].join("\n") + "\n", { mode: 0o600 });

async function guarded(command, args) {
  const child = spawn("/usr/bin/sandbox-exec", ["-f", profile, command, ...args], {
    cwd: project, env, stdio: ["ignore", "pipe", "pipe"], timeout: 90000,
  });
  const output = [];
  child.stdout.on("data", data => output.push(data));
  child.stderr.on("data", data => process.stderr.write(data));
  const [code, signal] = await once(child, "close");
  const text = Buffer.concat(output).toString();
  if (code !== 0) throw new Error("Échec du processus isolé " + (code ?? signal) + ". " + text.slice(-3500));
  return text;
}

const report = { node: process.version, size, requests, passed: false };
try {
  // This probe touches only the two sockets just opened by this process.
  const check = [
    'const http = require("node:http");',
    'const read = url => new Promise((resolve, reject) => http.get(url, r => {',
    'let result=""; r.on("data", d => result+=d); r.on("end", () => resolve(result));',
    '}).on("error", reject));',
    '(async () => {',
    'if (await read(process.argv[1]) !== "dw-ok") throw new Error("Serveur de test absent.");',
    'const status = await read(process.argv[2]).then(() => "allowed", e => e.code);',
    'if (!["EPERM","EACCES"].includes(status)) throw new Error("Garde réseau inactive.");',
    'console.log(status);',
    '})();',
  ].join("\n");
  const denied = await guarded(process.execPath, ["-e", check, endpoint + "/health", "http://127.0.0.1:" + blocked.address().port]);
  assert.match(denied.trim(), /^(EPERM|EACCES)$/);
  console.log("Second port local bloqué", denied.trim());
  report.denied = denied.trim();
  report.codex = (await guarded(codex, ["--version"])).trim();
  console.log(report.codex);
  const host = join(base, "ProofHost");
  const log = await guarded(host, [cli, run, run, size, endpoint + "/v1", "codex-local"]);
  console.log(log.trim());
  assert.deepEqual(requests.map(entry => entry.operation), ["models", "models", "question", "proposal", "execution"]);
  report.passed = true;
  console.log("Trois générations locales, aucun appel supplémentaire à la reprise.");
} finally {
  for (const server of [motor, blocked]) {
    server.closeAllConnections();
    server.close();
  }
  await writeFile(join(run, "proof.json"), JSON.stringify(report, null, 2) + "\n");
}
