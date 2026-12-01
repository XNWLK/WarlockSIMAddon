// How many more local variables fit into WL.simulateOnce (Sim.lua) before Lua's limit of 200 per function is reached.
// The game's Lua 5.1 and the test runner share this limit. Run after adding to the fight function.
const fs = require('fs'), path = require('path');
const { newLua } = require('./lua-host.js');
const src = fs.readFileSync(path.join(__dirname, '..', 'WarlockSim', 'Sim.lua'), 'utf8');
const MARK = '  local petDmg = 0\n';
if (src.split(MARK).length !== 2) throw new Error('marker line not found in Sim.lua');
const h = newLua();
function fits(k) {
  let extra = ''; for (let i = 0; i < k; i++) extra += '  local zz' + i + ' = 0\n';
  h.run('__t = ' + JSON.stringify(src.replace(MARK, () => extra + MARK)));
  return h.eval('return load(__t, "@Sim.lua") ~= nil');
}
// What the game's Lua 5.1 does not know but the test runners accept: goto, and \x \z \u in texts.
const bad = [];
fs.readdirSync(path.join(__dirname, '..', 'WarlockSim')).filter(f => f.endsWith('.lua')).forEach(f => {
  fs.readFileSync(path.join(__dirname, '..', 'WarlockSim', f), 'utf8').split('\n').forEach((l, i) => {
    const code = l.replace(/\\\\/g, '');                              // an escaped backslash is no escape of what follows
    const bare = code.replace(/'(\\.|[^'\\])*'|"(\\.|[^"\\])*"/g, '""').replace(/--.*/, '');
    if (/(^|[^\w.])goto\s+[A-Za-z_]/.test(bare) || /\\[xzu]/.test(code.replace(/--.*/, ''))) bad.push(f + ':' + (i + 1));
  });
});
if (bad.length) { console.log('FAIL: not in the game\'s Lua 5.1 (goto, \\x, \\z, \\u): ' + bad.join(', ')); process.exit(1); }
let k = 0; while (k < 200 && fits(k + 1)) k++;
console.log('Room for ' + k + ' more local variables in the fight function (limit 200, used ' + (200 - k) + ')' + (k < 10 ? '  <-- TOO CLOSE: group some into a table' : ''));
process.exit(k < 10 ? 1 : 0);
