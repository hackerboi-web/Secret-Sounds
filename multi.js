'use strict';
const { spawn } = require('node:child_process');
const readline = require('node:readline');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = __dirname;
const STAGGER_MS = 15_000;
const bots = JSON.parse(fs.readFileSync(path.join(ROOT, 'bots.json'), 'utf8'));
const children = new Map();
let stopping = false;

const names = new Set();
for (const bot of bots) {
    if (!/^[\w-]+$/.test(bot.name || '') || names.has(bot.name)) throw new Error(`Bad or duplicate bot name: ${bot.name}`);
    names.add(bot.name);
}

function launch(bot, attempt = 0) {
    const dataDir = path.resolve(ROOT, bot.dataDir || 'data-' + bot.name);
    fs.mkdirSync(dataDir, { recursive: true });
    const tag = `[${bot.name}]`;
    const startedAt = Date.now();

    const child = spawn(process.execPath, [path.join(ROOT, 'index.js')], {
        cwd: ROOT,
        env: { ...process.env, ...bot.env, ...(bot.token ? { DISCORD_TOKEN: bot.token } : {}), DATA_DIR: dataDir, CLIENT_ID: '' },
        stdio: ['ignore', 'pipe', 'pipe'],
    });
    children.set(bot.name, child);

    for (const stream of [child.stdout, child.stderr]) {
        readline.createInterface({ input: stream }).on('line', (line) => console.log(`${tag} ${line}`));
    }

    child.on('exit', (code) => {
        children.delete(bot.name);
        if (stopping) return;
        const next = Date.now() - startedAt > 60_000 ? 0 : attempt + 1;
        const wait = Math.min(60_000, 5_000 * 2 ** next);
        console.log(`${tag} exited (code ${code}), restarting in ${wait / 1000}s`);
        setTimeout(() => launch(bot, next), wait);
    });
}

function stop() {
    if (stopping) return;
    stopping = true;
    console.log('Stopping all bots...');
    for (const child of children.values()) child.kill('SIGTERM');
    setTimeout(() => {
        for (const child of children.values()) child.kill('SIGKILL');
        process.exit(0);
    }, 15_000).unref();
    setInterval(() => { if (!children.size) process.exit(0); }, 250).unref();
}
process.on('SIGINT', stop);
process.on('SIGTERM', stop);

bots.forEach((bot, i) => setTimeout(() => launch(bot), i * STAGGER_MS));
