#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

[ -f index.js ] || { echo "Run this from the Beatra folder (index.js not found)."; exit 1; }

cat > multi.js << 'JS'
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
JS
echo "✓ multi.js written"

if [ -f bots.json ]; then
    echo "✓ bots.json already exists, keeping it"
else
    echo "Paste the bot tokens for Secret Sounds 2-5 (input is hidden)."
    echo "Bot 1 keeps using the DISCORD_TOKEN already in your .env."
    tokens=()
    for n in 2 3 4 5; do
        read -r -s -p "Token for secret-sounds-$n: " t; echo
        t="$(echo "$t" | tr -d '[:space:]"')"
        [ -n "$t" ] || { echo "Empty token, aborting (nothing written)."; exit 1; }
        tokens+=("$t")
    done
    {
        echo '['
        echo '  { "name": "secret-sounds",   "dataDir": "data" },'
        echo "  { \"name\": \"secret-sounds-2\", \"token\": \"${tokens[0]}\" },"
        echo "  { \"name\": \"secret-sounds-3\", \"token\": \"${tokens[1]}\" },"
        echo "  { \"name\": \"secret-sounds-4\", \"token\": \"${tokens[2]}\" },"
        echo "  { \"name\": \"secret-sounds-5\", \"token\": \"${tokens[3]}\" }"
        echo ']'
    } > bots.json
    chmod 600 bots.json
    echo "✓ bots.json written"
fi

touch .gitignore
grep -qx 'bots.json' .gitignore || echo 'bots.json' >> .gitignore

node --check multi.js && node -e "JSON.parse(require('fs').readFileSync('bots.json','utf8'))" && echo "✓ checks passed"

if command -v pm2 >/dev/null 2>&1; then
    pm2 delete secret-sounds-fleet >/dev/null 2>&1 || true
    pm2 start multi.js --name secret-sounds-fleet
    pm2 save >/dev/null 2>&1 || true
    echo "✓ running. Logs: pm2 logs secret-sounds-fleet"
else
    echo "PM2 not found. Start manually with: node multi.js"
fi
