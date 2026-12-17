// Run with the path to an installed node_modules/pinets directory.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const pkg = path.resolve(process.argv[2]);
const {name, version, license} = JSON.parse(fs.readFileSync(path.join(pkg, 'package.json')));
if (name !== 'pinets' || version !== '0.13.1') throw Error('Expected pinets 0.13.1');
const target = path.join(__dirname, '../assets/pine');
fs.mkdirSync(target, {recursive: true});
for (const file of ['dist/pinets.min.browser.js', 'LICENSE']) {
  const bytes = fs.readFileSync(path.join(pkg, file));
  fs.writeFileSync(path.join(target, path.basename(file)), bytes);
  console.log(name, version, license, file, crypto.createHash('sha256').update(bytes).digest('hex'));
}
