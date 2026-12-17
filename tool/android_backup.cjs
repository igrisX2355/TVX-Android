// Convert a trusted local Windows export to the storage version used on Android.
const {resolve, join} = require('node:path');
const {mkdtemp, copyFile, rm} = require('node:fs/promises');
const {constants} = require('node:fs');
const {tmpdir} = require('node:os');
const [root, input, output] = process.argv.slice(2);
if (!output) throw Error('Usage: node tool/android_backup.cjs WINDOWS_PROJECT INPUT.duckdb OUTPUT.duckdb');
const {DuckDBInstance} = require(require.resolve('@duckdb/node-api', {paths:[resolve(root)]}));
const quote = path => `'${resolve(path).replaceAll("'", "''")}'`;
async function convert() {
  const temp = await mkdtemp(join(tmpdir(), 'tvx-android-'));
  const archive = join(temp, 'portable.duckdb');
  try {
    const db = await DuckDBInstance.create(':memory:', {autoload_known_extensions:'false',autoinstall_known_extensions:'false'});
    try {
      const c = await db.connect();
      try {
        await c.run(`ATTACH ${quote(input)} AS original (READ_ONLY)`);
        await c.run(`ATTACH ${quote(archive)} AS portable (STORAGE_VERSION 'v1.4.0')`);
        await c.run('COPY FROM DATABASE original TO portable');
        await c.run('DETACH portable');
      } finally { c.closeSync(); }
    } finally { db.closeSync(); }
    await copyFile(archive,output,constants.COPYFILE_EXCL);
  } finally { await rm(temp,{recursive:true,force:true}); }
}
convert().catch(error=>{console.error(error.message);process.exitCode=1;});
