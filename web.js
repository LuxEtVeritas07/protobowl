// Minimal launcher: compile the application, then start the realtime
// question server and the static client server.

try {
	require('coffee-script');
} catch (err) {
	require('./tools/node_modules/coffee-script');
}

require('./tools/watcher');

const fs = require('fs');
const path = require('path');
const spawn = require('child_process').spawn;

const root = __dirname;
const target = process.env.PROTOBOWL_TARGET || 'debug';
const required = [
	path.join(root, 'build', 'server', 'main.js'),
	path.join(root, 'build', 'server', 'static.js'),
	path.join(root, 'build', target, 'app.html')
];

let started = false;
const children = [];

function launch(file) {
	const child = spawn(process.execPath, [file], {
		cwd: root,
		env: Object.assign({}, process.env, { PROTOBOWL_TARGET: target }),
		stdio: 'inherit'
	});
	children.push(child);
	child.on('exit', (code, signal) => {
		console.error(`${path.basename(file)} exited with ${signal || code}`);
	});
	return child;
}

function startWhenCompiled() {
	if (started) return;
	if (!required.every((file) => fs.existsSync(file))) {
		setTimeout(startWhenCompiled, 250);
		return;
	}
	started = true;
	launch(path.join(root, 'build', 'server', 'main.js'));
	launch(path.join(root, 'build', 'server', 'static.js'));
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

function shutdown() {
	for (const child of children) child.kill('SIGTERM');
	process.exit(0);
}

startWhenCompiled();
