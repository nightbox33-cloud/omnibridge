// Compiles the Omnibridge contracts plus the PoC mocks with solc-js 0.7.5, using the same settings
// as foundry.toml / truffle-config.js for the deployed bytecode (optimizer 200 runs, istanbul).
//
//   node compile.js            # both builds: "current" (this repo) and "prefix" (v6 callback)
//
// The "prefix" build is a copy of contracts/ with BasicOmnibridge._receiverCallback restored to the
// version deployed in ForeignOmnibridge 0x8eB3b7D8498a6716904577b2579e1c313d48E347 and
// HomeOmnibridge 0x2dbdCC6CAd1a5a11FD6337244407bC06162aAf92 (see make-prefix.js).
const fs = require('fs');
const path = require('path');
const solc = require('solc');

const ROOT = path.join(__dirname, '..');
const OZ = path.join(__dirname, 'node_modules');
const EXTRA = path.join(__dirname, 'mocks');
const PREFIX = path.join(__dirname, '.build', 'src-prefix');

function findImports(p) {
  const candidates = [p, path.join(OZ, p), path.join(EXTRA, p)];
  for (const c of candidates) {
    try {
      return { contents: fs.readFileSync(c, 'utf8') };
    } catch (e) {}
  }
  return { error: 'not found: ' + p };
}

function compile(entries, outFile) {
  const sources = {};
  for (const e of entries) sources[e] = { content: fs.readFileSync(e, 'utf8') };
  const input = {
    language: 'Solidity',
    sources,
    settings: {
      optimizer: { enabled: true, runs: 200 },
      evmVersion: 'istanbul',
      outputSelection: { '*': { '*': ['abi', 'evm.bytecode.object', 'evm.deployedBytecode.object'] } },
    },
  };
  const out = JSON.parse(solc.compile(JSON.stringify(input), { import: findImports }));
  if (out.errors) {
    const fatal = out.errors.filter((e) => e.severity === 'error');
    for (const e of out.errors) console.error(e.formattedMessage);
    if (fatal.length) throw new Error('compilation failed');
  }
  const artifacts = {};
  for (const [file, contracts] of Object.entries(out.contracts || {})) {
    for (const [name, c] of Object.entries(contracts)) {
      artifacts[name] = {
        abi: c.abi,
        bytecode: '0x' + c.evm.bytecode.object,
        deployedBytecode: '0x' + c.evm.deployedBytecode.object,
        source: file,
      };
    }
  }
  fs.writeFileSync(outFile, JSON.stringify(artifacts, null, 1));
  console.log('wrote', path.relative(ROOT, outFile), '|', Object.keys(artifacts).length, 'contracts');
  return artifacts;
}

const CONTRACTS = [
  'mocks/AMBMock.sol',
  'mocks/WETH.sol',
  'mocks/TokenReceiver.sol',
  'upgradeable_contracts/ForeignOmnibridge.sol',
  'upgradeable_contracts/HomeOmnibridge.sol',
  'upgradeability/EternalStorageProxy.sol',
  'upgradeable_contracts/modules/fee_manager/OmnibridgeFeeManager.sol',
  'upgradeable_contracts/modules/factory/TokenFactory.sol',
  'upgradeable_contracts/modules/gas_limit/SelectorTokenGasLimitManager.sol',
  'upgradeable_contracts/modules/forwarding_rules/MultiTokenForwardingRulesManager.sol',
  'helpers/WETHOmnibridgeRouter.sol',
];

function build(repoRoot, tag) {
  const entries = CONTRACTS.map((p) => {
    const cands = [path.join(repoRoot, 'contracts', p), path.join(repoRoot, p)];
    for (const c of cands) if (fs.existsSync(c)) return c;
    throw new Error('missing ' + p + ' under ' + repoRoot);
  });
  entries.push(path.join(EXTRA, 'MockAMB.sol'));
  entries.push(path.join(EXTRA, 'MockUSDC.sol'));
  entries.push(path.join(EXTRA, 'MaliciousInterestImpl.sol'));
  return compile(entries, path.join(__dirname, `artifacts-${tag}.json`));
}

module.exports = { build };

if (require.main === module) {
  build(ROOT, 'current');
  if (fs.existsSync(path.join(PREFIX, 'upgradeable_contracts', 'BasicOmnibridge.sol'))) {
    build(PREFIX, 'prefix');
  } else {
    console.log('skip "prefix" build (run `node make-prefix.js` first)');
  }
}
