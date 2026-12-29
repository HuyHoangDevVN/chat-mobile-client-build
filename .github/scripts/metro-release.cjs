// Run Metro during native compilation. The standard React Native Xcode phase
// still invokes Hermes, places the bytecode in the app and handles signing.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { isDeepStrictEqual } = require('node:util');
const { createHash } = require('node:crypto');

const args = process.argv.slice(2);
const root = process.cwd();
const rn = path.join(root, 'node_modules/react-native');
const cli = path.join(rn, 'scripts/bundle.js');
const dir = path.resolve(root, '../metro-release');
const ready = path.join(dir, 'ready.json');
const bundle = path.join(dir, 'main.jsbundle');
const assets = path.join(dir, 'resources');
const digest = file => createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const options = (out, dest, node) => [
  'bundle', '--entry-file', 'index.js', '--platform', 'ios', '--dev', 'false',
  '--reset-cache', '--bundle-output', out, '--assets-dest', dest, '--minify', 'false',
  '--config-cmd', "'" + node + "'  '" + rn + "/cli.js' config",
];
const run = argv => execFileSync(process.execPath, [cli, ...argv], { stdio: 'inherit' });

function prepare() {
  const start = Date.now();
  // The parent is a fresh private checkout outside every public cache.
  fs.mkdirSync(dir, { mode: 0o700 });
  fs.mkdirSync(assets);
  run([...options(bundle, assets, process.execPath), '--max-workers', '2']);
  if (!fs.statSync(bundle).size) throw new Error('Empty Metro output');
  fs.writeFileSync(ready + '.tmp', JSON.stringify({
    node: process.execPath, root, env: digest('.env.release'), hash: digest(bundle),
  }));
  fs.renameSync(ready + '.tmp', ready);
  console.log('Parallel Metro completed in ' + Math.round((Date.now() - start) / 1000) + 's');
}

function deliver() {
  // Never drop extra flags (e.g. a new source map or entry point).
  const out = args[args.indexOf('--bundle-output') + 1];
  const dest = args[args.indexOf('--assets-dest') + 1];
  const node = process.env.NODE_BINARY || process.execPath;
  const until = Date.now() + 120000;
  while (!fs.existsSync(ready) && !fs.existsSync(dir + '.failed') && Date.now() < until) {
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 500);
  }
  if (!fs.existsSync(ready)) throw new Error('Parallel Metro did not finish');
  const info = JSON.parse(fs.readFileSync(ready, 'utf8'));
  if (info.root !== root || info.node !== process.execPath || process.env.CONFIGURATION !== 'Release' ||
      !process.env.ENVFILE || digest(process.env.ENVFILE) !== info.env ||
      !isDeepStrictEqual(args, options(out, dest, node))) {
    console.log('Different Xcode inputs. Running the standard Metro command.');
    return run(args);
  }
  if (digest(bundle) !== info.hash) throw new Error('Metro output changed');
  fs.cpSync(assets, fs.realpathSync(dest), { recursive: true, force: false, errorOnExist: true });
  fs.copyFileSync(bundle, out);
  console.log('Using fresh parallel Metro output for Hermes');
}

if (args.length === 1 && args[0] === 'prepare') {
  try { prepare(); } catch (error) {
    fs.writeFileSync(dir + '.failed', '');
    throw error;
  }
} else {
  deliver();
}
