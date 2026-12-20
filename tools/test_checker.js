#!/usr/bin/env node
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const root = path.resolve(__dirname, '..');
const Coffee = require(path.join(root, 'tools/node_modules/coffee-script'));

const testsrc = fs.readFileSync(path.join(root, 'client/test.coffee'), 'utf8');
const body = testsrc.slice(testsrc.indexOf('testing = '), testsrc.indexOf(']\n\nfor [line') + 1);
const arrjs = Coffee.compile(body + '\nconsole.log ""\n', { bare: true });
const arrctx = { console };
vm.createContext(arrctx);
vm.runInContext(arrjs, arrctx);

const checksrc = fs.readFileSync(path.join(root, 'shared/checker2.coffee'), 'utf8');
const js = Coffee.compile(checksrc, { bare: true });
const req = (p) => p.indexOf('./lib/') === 0 ? require(path.join(root, 'shared', p.slice(2))) : require(p);
const ctx = { console, require: req, exports: {} };
vm.createContext(ctx);
vm.runInContext(js, ctx);

let total = 0, pass = 0;
const fail = [];
for (const row of arrctx.testing) {
  const [line, ...guesses] = row;
  const tokens = ctx.tokenize_line(line);
  for (let guess of guesses) {
    total++;
    const command = guess.trim()[0];
    let expected = null;
    if (['$', '!', '?'].includes(command)) {
      guess = guess.trim().slice(1);
      expected = { '$': 'accept', '!': 'reject', '?': 'prompt' }[command];
    }
    if (!expected) continue;
    const result = ctx.check_answer(tokens, guess);
    if (result === expected) pass++;
    else fail.push({ line, guess, expected, result });
  }
}
console.log(`pass ${pass}/${total} (${(100 * pass / total).toFixed(1)}%), fail ${fail.length}`);
for (const f of fail) console.log(f.result, 'expected', f.expected, '::', f.guess, '<=', f.line);
process.exit(fail.length ? 1 : 0);
