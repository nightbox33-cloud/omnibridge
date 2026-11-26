// Builds .build/src-prefix: a copy of contracts/ whose BasicOmnibridge._receiverCallback is the one
// that is actually deployed in ForeignOmnibridge 0x8eB3b7D8498a6716904577b2579e1c313d48E347
// (Ethereum) and HomeOmnibridge 0x2dbdCC6CAd1a5a11FD6337244407bC06162aAf92 (Gnosis Chain), i.e. the
// version before commit 2438b62 "fix: griefing attack vector on BasicOmnibridge callback".
const fs = require('fs');
const path = require('path');

const ROOT = path.join(__dirname, '..');
const SRC = path.join(ROOT, 'contracts');
const OUT = path.join(__dirname, '.build', 'src-prefix');

function copyDir(from, to) {
  fs.mkdirSync(to, { recursive: true });
  for (const e of fs.readdirSync(from, { withFileTypes: true })) {
    const f = path.join(from, e.name);
    const t = path.join(to, e.name);
    if (e.isDirectory()) copyDir(f, t);
    else fs.copyFileSync(f, t);
  }
}

copyDir(SRC, OUT);

const file = path.join(OUT, 'upgradeable_contracts', 'BasicOmnibridge.sol');
let src = fs.readFileSync(file, 'utf8');

const startMarker = '    function _receiverCallback(';
const endMarker = '    /**\n     * @dev Internal function for transforming the bridged token name';
const start = src.indexOf(startMarker);
const end = src.indexOf(endMarker);
if (start < 0 || end < 0 || end < start) throw new Error('markers not found');

const prefixCallback = `    function _receiverCallback(
        address _recipient,
        address _token,
        uint256 _value,
        bytes memory _data
    ) internal {
        if (Address.isContract(_recipient)) {
            _recipient.call(abi.encodeWithSelector(IERC20Receiver.onTokenBridged.selector, _token, _value, _data));
        }
    }

`;

src = src.slice(0, start) + prefixCallback + src.slice(end);
fs.writeFileSync(file, src);
console.log('wrote', path.relative(ROOT, file), '(pre-fix _receiverCallback)');
console.log(src.slice(start - 120, start + prefixCallback.length + 20));
