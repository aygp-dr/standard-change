// estate.mjs -- the entrypoint of the release image: start every app in
// router/routes.json and the router in front of them, the way ports.sh
// run-apps does on a host. Inside the container the apps listen on loopback
// and only the router listens wider, so the one published port is the router.
// Any process exiting takes the container down with it: a half-started estate
// must fail its health check, not pass it on the apps that did come up.
import { spawn } from 'node:child_process';
import { readFileSync, existsSync } from 'node:fs';

const base = Number(process.env.BASE_PORT || 9000);
const apps = JSON.parse(readFileSync('router/routes.json', 'utf8'));
const env = { ...process.env, BIND: '127.0.0.1' };
const kids = [];
const run = (file, extra) => {
  const k = spawn('node', [file], { env: { ...env, ...extra }, stdio: 'inherit' });
  k.on('exit', (code) => {
    console.error(`${file} exited ${code}; stopping the estate`);
    for (const o of kids) o.kill();
    process.exit(1);
  });
  kids.push(k);
};
for (const { app, port_offset } of apps) {
  const dir = existsSync(`apps/${app}`) ? `apps/${app}` : `external/${app}`;
  run(`${dir}/src/server.js`, { PORT: String(base + port_offset) });
}
run('router/server.js', { BIND: '0.0.0.0' });
for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => { for (const k of kids) k.kill(); process.exit(0); });
