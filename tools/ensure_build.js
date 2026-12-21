#!/usr/bin/env node
"use strict";

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const root = path.join(__dirname, '..');
const required = [
  'build/server/main.js',
  'build/release/app.html',
  'build/release/app.js',
  'build/release/protobowl.css'
];

function newestFile(entry) {
  const full = path.join(root, entry);
  if (!fs.existsSync(full)) return 0;
  const stat = fs.statSync(full);
  if (!stat.isDirectory()) return stat.mtimeMs;
  return fs.readdirSync(full).reduce((newest, child) => {
    if (child === 'node_modules') return newest;
    return Math.max(newest, newestFile(path.join(entry, child)));
  }, 0);
}

const stampFile = path.join(root, 'build/.build-complete');
const outputsReady = required.every((file) => fs.existsSync(path.join(root, file))) && fs.existsSync(stampFile);
const stampTime = outputsReady ? fs.statSync(stampFile).mtimeMs : 0;
const inputsNewest = Math.max(
  newestFile('server'),
  newestFile('shared'),
  newestFile('client'),
  newestFile('tools/watcher.coffee'),
  newestFile('protobowl.json')
);

if (outputsReady && inputsNewest <= stampTime) {
  process.exit(0);
}

function run(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: root,
    stdio: 'inherit',
    shell: options.shell === true,
    env: Object.assign({}, process.env, options.env || {})
  });
  if (result.error) throw result.error;
  if (result.status !== 0) process.exit(result.status || 1);
}

if (!fs.existsSync(path.join(root, 'tools/node_modules/coffee-script'))) {
  console.log('installing build tools');
  run('npm --prefix tools install', [], { shell: true });
}

console.log('building Protobowl before startup');
run(process.execPath, ['web.js'], {
  env: { PROTOBOWL_BUILD_ONCE: '1' }
});
fs.writeFileSync(stampFile, new Date().toISOString() + '\n');
