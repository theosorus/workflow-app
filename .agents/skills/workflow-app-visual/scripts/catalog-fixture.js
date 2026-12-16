const { spawn } = require("node:child_process");

const command = process.argv.slice(2);
const runtime = process.env.DW_VISUAL_RUNTIME;
if (!runtime) {
  console.error("Indique le CLI compilé avec DW_VISUAL_RUNTIME.");
  process.exitCode = 2;
} else if (command[0] === "models") {
  const harness = command[command.indexOf("--executor") + 1];
  const prefix = harness === "opencode" ? "local/" : "";
  const models = [
    { id: prefix + "dw-fast", name: "Modèle rapide", isDefault: true },
    { id: prefix + "dw-balanced", name: "Modèle polyvalent" },
    { id: prefix + "dw-context", name: "Modèle à long contexte" },
  ];
  process.stdout.write(JSON.stringify({ version: 1, executor: harness, models }) + "\n");
} else {
  const child = spawn(process.execPath, [runtime, ...command], { stdio: "inherit" });
  for (const signal of ["SIGINT", "SIGTERM"]) {
    process.on(signal, () => child.kill(signal));
  }
  child.on("exit", (code) => { process.exitCode = code ?? 1; });
  child.on("error", (error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
