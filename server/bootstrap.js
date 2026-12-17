// Zero-dependency bootstrap for shared hosting (Hostinger LiteSpeed/Passenger).
// A Git pull only updates files; it does not run `npm install`. If node_modules is
// missing the app would crash on `require('express')` and the domain would answer
// 503 forever. So we check first and install once, before anything else loads.
const path = require('path');
const fs = require('fs');
const { execFileSync } = require('child_process');

const REQUIRED = ['express', 'cors', 'jsonwebtoken', 'bcryptjs'];

function have(mod, root) {
  try { require.resolve(mod, { paths: [root] }); return true; } catch { return false; }
}

function ensureDeps(root) {
  const missing = REQUIRED.filter((m) => !have(m, root));
  if (!missing.length) return true;

  const pkg = path.join(root, 'package.json');
  console.error(`[yash-clinic] missing modules (${missing.join(', ')}) in ${root}`);
  if (!fs.existsSync(pkg)) {
    console.error(`[yash-clinic] no package.json in ${root}, cannot install`);
    return false;
  }

  const npm = process.platform === 'win32' ? 'npm.cmd' : 'npm';
  console.error('[yash-clinic] running npm install (one time)...');
  try {
    execFileSync(npm, ['install', '--omit=dev', '--no-audit', '--no-fund', '--loglevel=error'], {
      cwd: root,
      stdio: 'inherit',
      timeout: 420000,
      env: { ...process.env, NODE_ENV: 'production', npm_config_yes: 'true' },
    });
  } catch (e) {
    console.error('[yash-clinic] npm install failed:', (e && e.message) || e);
    return false;
  }

  const stillMissing = REQUIRED.filter((m) => !have(m, root));
  if (stillMissing.length) {
    console.error(`[yash-clinic] still missing after install: ${stillMissing.join(', ')}`);
    return false;
  }
  console.log(`[yash-clinic] dependencies ready in ${root}`);
  return true;
}

module.exports = { ensureDeps };
