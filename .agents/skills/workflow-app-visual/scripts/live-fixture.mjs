// Visual fixture. Every command goes to the real dw, except `run` without
// --simulate, which replays a fixed mid-run state and waits to be stopped.
import { spawnSync } from 'node:child_process';

const argv = process.argv.slice(2);
const cli = process.env.DW_VISUAL_RUNTIME;
const dw = (args) => spawnSync(process.execPath, [cli, ...args], { encoding: 'utf8', maxBuffer: 1 << 26 });

if (argv[0] !== 'run' || argv.includes('--simulate')) {
  const result = dw(argv);
  process.stdout.write(result.stdout ?? '');
  process.stderr.write(result.stderr ?? '');
  process.exit(result.status ?? 1);
}

const graph = JSON.parse(dw(['graph', argv[1], '--json']).stdout);
const agents = [];
let phase;
const visit = (nodes) => nodes.forEach((node) => {
  if (node.kind === 'phase') phase = node.title;
  if (node.agent) agents.push({ ...node, phase });
  visit(node.children);
});
visit(graph.nodes);

const start = Date.now() - 134_000;
let seq = 0;
const ids = { version: 1, runId: 'wf_demonstration', executionId: 'execution-demo' };
const emit = (event, at = 0) => process.stdout.write(`${JSON.stringify({ ...ids, seq: seq++, ts: start + at, ...event })}\n`);
const call = (index) => {
  const { id, title, agent, phase } = agents[index];
  return { callId: `a${index}`, path: '', index, slot: `a${index}`, label: title, phase, node: id, executor: agent.executor ?? 'claude-code' };
};
const activity = (index, activity, at) => emit({ type: 'agent.activity', call: call(index), attempt: 1, activity }, at);

emit({ type: 'run.start', meta: graph.meta, concurrency: 4, maxAgents: 1000, budget: null });
emit({ type: 'phase', title: 'Cadrage', workflowPath: '' }, 10);
emit({ type: 'agent.start', call: call(0), canWrite: false }, 20);
activity(0, { kind: 'tool-call', id: '1', tool: 'Read', input: { file_path: '/projet/src/signup/Form.tsx' } }, 900);
emit({ type: 'agent.end', call: call(0), status: 'ok', attempts: 1, durationMs: 41_200, usage: { input: 18_200, output: 2_140 } }, 41_300);
emit({ type: 'phase', title: 'Réalisation', workflowPath: '' }, 41_400);
for (const index of [1, 2, 3]) emit({ type: 'agent.start', call: call(index), canWrite: true }, 41_500);
activity(1, { kind: 'text', text: 'Je pars du plan validé. Le formulaire actuel mélange la **validation** et l’affichage : je sépare les deux.' }, 43_000);
activity(1, { kind: 'tool-call', id: '2', tool: 'bash', input: 'rg --files src/signup' }, 44_000);
activity(1, { kind: 'tool-result', id: '2', tool: 'bash', ok: true, output: 'src/signup/Form.tsx\nsrc/signup/validate.ts' }, 45_000);
activity(1, { kind: 'tool-call', id: '3', tool: 'edit', input: [{ path: '/projet/src/signup/Form.tsx' }] }, 60_000);
activity(3, { kind: 'tool-call', id: '4', tool: 'bash', input: { command: 'npx playwright test signup' } }, 70_000);
emit({ type: 'agent.usage', call: call(1), attempt: 1, usage: { input: 30_400, output: 3_900 } }, 80_000);
emit({ type: 'agent.error', call: call(2), error: { code: 'PROVIDER', message: 'La connexion au fournisseur a expiré.' }, thrown: false, attempts: 2, durationMs: 52_000, usage: { input: 9_000, output: 800 } }, 93_500);
const alive = setInterval(() => {}, 1_000);
process.once('SIGTERM', () => { clearInterval(alive); process.exit(143); });
