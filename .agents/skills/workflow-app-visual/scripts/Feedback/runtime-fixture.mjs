// No providers. The fixture only delegates graph analysis and successful simulations to dw.
import { readFileSync, writeFileSync } from "node:fs";
import { spawn, spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";

const file = name => new URL(name, import.meta.url);
const mode = readFileSync(file("mode.txt"), "utf8");
const cli = readFileSync(file("cli.txt"), "utf8");
const args = process.argv.slice(2);
const command = args[0];
const json = data => process.stdout.write(JSON.stringify(data) + "\n");
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

const simulated = args.includes("--simulate") && args.includes("fake");
if (command === "run" && simulated && mode === "drop-final") {
  // Keep the authentic journal and event stream. Drop only dw's terminal record.
  const child = spawnSync(process.execPath, [cli, ...args], { encoding: "utf8" });
  for (const line of child.stdout.split("\n")) {
    if (line && JSON.parse(line).type !== "run.result") process.stdout.write(line + "\n");
  }
  process.exitCode = child.status ?? 1;
} else if (command === "graph" && mode === "new-graph") {
  json({ version: 42, newShape: true });
} else if (command === "graph" || (command === "runs" && mode === "new-inspect")
    || (mode === "normal" && (["runs", "inspect"].includes(command)
    || (["run", "resume"].includes(command) && simulated)))) {
  const child = spawnSync(process.execPath, [cli, ...args], { stdio: "inherit" });
  process.exitCode = child.status ?? 1;
} else if (command === "runs") {
  json({ version: 42, runs: [] });
} else if (command === "inspect" && mode === "new-inspect") {
  json({ version: 42, runId: args[1], generations: [], replayEntries: [], incompleteTail: false });
} else if (command === "builder" && args.includes("fake")) {
  if (mode === "new-builder") {
    json({ version: 42, type: "builder.result", message: "Réponse incompatible." });
  } else if (mode === "builder-stop") {
    process.on("SIGTERM", async () => {
      await pause(800);
      writeFileSync(file("old-reply"), "late");
      json({ version: 1, type: "builder.result", message: "Ancienne réponse." });
      process.exit(0);
    });
    writeFileSync(file("builder-ready"), "ready");
    await pause(5000);
  } else {
    json({ version: 1, type: "builder.result", message: "Réponse de la relance." });
  }
} else if (command === "run" && simulated) {
  const runId = "wf_" + randomUUID().replaceAll("-", "").slice(0, 12);
  const executionId = randomUUID();
  const version = mode === "new-events" ? 42 : 1;
  const scope = { version, runId, executionId };
  let seq = 0;
  const emit = (type, fields = {}) => json({ ...scope, seq: seq++, ts: Date.now(), type, ...fields });
  const call = { callId: "a0", slot: "a0", label: "Lire le rapport", executor: "fake" };
  const final = { ...scope, type: "run.result", status: "completed", result: "Bilan reçu 🌱", exitCode: 0 };
  if (mode === "blocked") {
    process.on("SIGTERM", () => writeFileSync(file("blocked-stopping"), "term"));
    writeFileSync(file("blocked-ready"), "ready");
    await pause(5000);
  } else if (mode === "stderr") {
    process.stderr.write("Le module de démonstration ne peut pas démarrer.\n");
    process.exitCode = 42;
  } else if (mode === "early-failure") {
    json({ version: 1, type: "run.result", status: "failed", exitCode: 1,
           error: { code: "INVALID_ARGS", message: "Le dossier n’existe plus." } });
    process.exitCode = 1;
  } else {
    emit("run.start", { simulated: true, journal: { generation: 0 } });
    if (mode === "duplicate") {
      json({ ...scope, seq: 0, type: "run.start", simulated: true, journal: { generation: 0 } });
      const log = { ...scope, seq: seq++, type: "log", message: "Ligne unique" };
      json(log);
      json(log);
    }
    emit("agent.start", { call });
    if (mode === "truncated") {
      process.stdout.write('{"version":1,"type":"run.result","status":"compl');
    } else if (mode === "reported-uncertain") {
      const error = { code: "STOP_UNCONFIRMED", message: "L’agent peut encore être actif." };
      emit("run.end", { status: "failed", error });
      json({ ...scope, type: "run.result", status: "failed", exitCode: 1, error });
      process.exitCode = 1;
    } else if (mode === "stop" || mode === "no-confirmation") {
      process.on("SIGTERM", () => {
        if (mode === "stop") {
          emit("run.end", { status: "aborted" });
          json({ ...scope, type: "run.result", status: "aborted", exitCode: 143 });
        }
        process.exit(143);
      });
      await pause(5000);
    } else if (mode === "held-pipe") {
      // This child exits by itself, even when the application already closed its pipes.
      const script = `
        process.stdout.on("error", () => {});
        setTimeout(() => {
          console.log(process.argv[1]);
          require("node:fs").writeFileSync(new URL(process.argv[2]), "late");
        }, 1800);
      `;
      const child = spawn(process.execPath, ["-e", script, JSON.stringify(final), file("late-result").href], {
        stdio: ["ignore", "inherit", "inherit"], detached: true,
      });
      child.unref();
    } else {
      if (mode === "bad-line") process.stdout.write('{"activity":\n');
      if (mode === "skip") seq++;
      if (mode === "unnamed-gap") emit("permission.gap", { call, message: " " });
      if (mode === "unknown-status") emit("agent.end", { call });
      else if (mode !== "unfinished") emit("agent.end", { call, status: "ok" });
      if (mode !== "missing-end") emit("run.end", { status: "completed" });
      if (mode === "invalid-final") {
        json({ ...scope, type: "run.result", status: "completed" });
      } else if (mode === "partial") {
        const error = { code: "PARTIAL_FAILURE", message: "Une branche a échoué." };
        json({ ...final, exitCode: 1, error, issues: [{ error: { message: "Source introuvable." } }] });
        process.exitCode = 1;
      } else if (mode === "stale-execution") {
        json({ ...final, executionId: "ancienne-generation", result: "Bilan étranger" });
        json(final);
      } else if (mode === "wrong-result") {
        json({ ...final, runId: "wf_autre", executionId: "obsolete", result: "Bilan étranger" });
      } else if (mode === "split") {
        const bytes = Buffer.from(JSON.stringify(final));
        const cut = bytes.indexOf(Buffer.from("🌱")) + 1;
        process.stdout.write(bytes.subarray(0, cut));
        await pause(80);
        process.stdout.write(bytes.subarray(cut));
      } else {
        json(final);
        if (mode === "duplicate") json(final);
        if (mode === "conflict") json({ ...final, result: "Bilan contradictoire" });
        if (mode === "exit") process.exitCode = 23;
      }
    }
  }
} else {
  process.stderr.write("Commande réservée aux simulations du pilote.");
  process.exitCode = 2;
}
