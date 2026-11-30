// Which system messages arrive when Claude starts a background Bash job and ends its turn?
import { query } from '@anthropic-ai/claude-agent-sdk';
import os from 'node:os'; import path from 'node:path';
const DATA = path.join(os.homedir(), '.multiclaude');
let push; const msgs = { [Symbol.asyncIterator]() { return this; }, next: () => new Promise(r => { push = r; }) };
const q = query({ prompt: msgs, options: { cwd: os.tmpdir(), model: 'haiku', env: { ...process.env, CLAUDE_CONFIG_DIR: path.join(DATA, process.argv[2] || 'account-1') }, settingSources: [], persistSession: false, permissionMode: 'bypassPermissions', allowDangerouslySkipPermissions: true } });
push({ value: { type: 'user', message: { role: 'user', content: 'Use the Bash tool with run_in_background: true to run `sleep 15`, then reply just "started". Do nothing else.' }, parent_tool_use_id: null, session_id: '' }, done: false });
const t0 = Date.now(); let results = 0;
for await (const m of q) {
  const s = ((Date.now() - t0) / 1000).toFixed(1);
  if (m.type === 'system') console.log(s, m.subtype, JSON.stringify(m.tasks || m.patch || m.description || m.status || '').slice(0, 150));
  if (m.type === 'result') { console.log(s, 'RESULT'); if (++results >= 2) break; }
}
q.close();
