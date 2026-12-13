import { readFileSync, writeFileSync } from 'node:fs';
const root=new URL('../../',import.meta.url);
const workflow=new URL('.github/workflows/okta-readonly.yml',root);
const original=readFileSync(workflow,'utf8');
let rendered=original;
for(const [tag,name] of [['REQUEST','resolve.mjs'],['JS','smoke.mjs']]){
  const start="          node --input-type=module <<'"+tag+"'\n",end="\n          "+tag+"\n";
  const index=rendered.indexOf(start);
  if(index<0)throw new Error('Missing heredoc '+tag);
  const a=index+start.length,b=rendered.indexOf(end,a);
  if(b<a)throw new Error('Missing heredoc terminator '+tag);
  const source=readFileSync(new URL('acceptance/okta/'+name,root),'utf8');
  const body=source.trimEnd().split('\n').map(l=>l?'          '+l:'').join('\n');
  rendered=rendered.slice(0,a)+body+rendered.slice(b);
}
if(process.argv.includes('--write'))writeFileSync(workflow,rendered);
else if(rendered!==original)throw new Error('Generated workflow differs; run node acceptance/okta/sync-workflow.mjs --write');
else console.log('Generated workflow matches source: PASS');
