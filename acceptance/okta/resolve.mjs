import { appendFileSync } from 'node:fs';
const allowed = ['read-only','preflight','profile-update','app-lifecycle-preflight','app-lifecycle','user-readback','profile-update-verified','app-lifecycle-verified','group-preflight','group-lifecycle','group-recovery','security-closeout'];
let mode;
if (process.env.GITHUB_EVENT_NAME === 'workflow_dispatch') {
  mode = process.env.MANUAL_MODE;
} else if (process.env.GITHUB_EVENT_NAME === 'push') {
  const sha = process.env.GITHUB_SHA;
  if (!/^[a-f0-9]{40}$/.test(sha)) throw new Error('Invalid commit');
  const response = await fetch('https://api.github.com/repos/sergii/crmable/contents/acceptance/okta/trigger.json?ref='+sha, {
    redirect:'error', signal:AbortSignal.timeout(15000),
    headers:{Authorization:'Bearer '+process.env.GH_TOKEN,Accept:'application/vnd.github+json','X-GitHub-Api-Version':'2022-11-28'}
  });
  if (!response.ok) throw new Error('Request file fetch failed: '+response.status);
  const file = await response.json();
  if (file.type !== 'file' || file.encoding !== 'base64' || file.size > 512 || typeof file.content !== 'string' || file.content.length > 1024) throw new Error('Invalid request file');
  const raw = Buffer.from(file.content,'base64');
  if (raw.length !== file.size) throw new Error('Invalid request length');
  const request = JSON.parse(raw.toString('utf8'));
  if (!request || Object.keys(request).sort().join(',') !== 'run_id,scenario' || typeof request.run_id !== 'string' || !/^r3-[a-z0-9-]{1,60}$/.test(request.run_id)) throw new Error('Invalid request schema');
  mode = request.scenario;
  console.log('Acceptance request: '+request.run_id);
} else {
  throw new Error('Unsupported event');
}
if (!allowed.includes(mode)) throw new Error('Unsupported scenario');
if (['profile-update','app-lifecycle','profile-update-verified','app-lifecycle-verified','group-lifecycle','group-recovery','security-closeout'].includes(mode) && process.env.GITHUB_RUN_ATTEMPT !== '1') throw new Error('Use a new request for a write scenario, not rerun');
appendFileSync(process.env.GITHUB_OUTPUT,'mode='+mode+'\n');
console.log('Resolved scenario: '+mode);
